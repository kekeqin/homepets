from datetime import UTC, datetime

from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlmodel import Session, col, select

from app.core.database import commit_snapshot, lock_row
from app.core.dependencies import (
    get_current_admin_with_active_access,
    get_current_user,
    get_current_user_with_active_access,
    get_db,
)
from app.models.pet import Pet
from app.models.task import Task, TaskCompletion
from app.models.user import User
from app.schemas.common import DatabaseId
from app.schemas.task import (
    CompletionLookup,
    CompletionLookupResult,
    CompletionResponse,
    CompletionSubmit,
    TaskCreate,
    TaskListItemResponse,
    TaskResponse,
    TaskUpdate,
)
from app.services.family_capacity import reserve_creation
from app.services.pet_service import calculate_level
from app.services.task_service import (
    active_tasks,
    completion_payload,
    find_submission,
    preserve_task_history,
    recent_completions,
    recent_task_counts,
)
from app.services.user_lock import lock_user

router = APIRouter(prefix="/api", tags=["tasks"])


def _require_family_access(family_id: int, current_user: User) -> None:
    if current_user.family_id != family_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权查看此家庭")


@router.post(
    "/families/{family_id}/tasks",
    response_model=TaskResponse,
    status_code=status.HTTP_201_CREATED,
)
def create_family_task(
    family_id: DatabaseId,
    body: TaskCreate,
    response: Response,
    db: Session = Depends(get_db),
    admin: User = Depends(get_current_admin_with_active_access),
) -> Task:
    if admin.family_id is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="您还没有家庭")
    if admin.family_id != family_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权操作此家庭")

    draft = reserve_creation(db, family_id, "tasks", body.submission_id, (body.title, body.points))
    if draft is not None and draft.created_id is not None:
        saved = db.get(Task, draft.created_id)
        if (
            saved is None
            or saved.family_id != family_id
            or not saved.is_active
            or saved.title != body.title
            or saved.points != body.points
        ):
            raise HTTPException(409, "这次添加的任务已变更，请刷新任务清单")
        response.status_code = status.HTTP_200_OK
        return saved

    task = Task(title=body.title, points=body.points, family_id=family_id)
    if draft is not None:
        db.add(task)
        db.flush()
        draft.created_id = task.id
        db.add(draft)
    return commit_snapshot(db, task)


# 列出家庭当前有效任务，分别标记近四小时和本周的完成情况。
@router.get("/families/{family_id}/tasks", response_model=list[TaskListItemResponse])
def list_tasks(
    family_id: DatabaseId,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
    mine: bool = False,
) -> list[TaskListItemResponse]:
    _require_family_access(family_id, current_user)
    return active_tasks(
        db, family_id, member_id=current_user.account_id if mine else None, now=datetime.now(UTC)
    )


def _get_managed_task(db: Session, task_id: int, admin: User) -> Task:
    task = lock_row(db, Task, col(Task.id) == task_id, sqlite_column=col(Task.points))
    if not task:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="任务不存在")
    if task.family_id != admin.family_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权操作此任务")
    return task


# 管理员修改任务标题或奖励分值。
@router.put("/tasks/{task_id}", response_model=TaskResponse)
def update_task(
    task_id: DatabaseId,
    body: TaskUpdate,
    db: Session = Depends(get_db),
    admin: User = Depends(get_current_admin_with_active_access),
) -> Task:
    task = _get_managed_task(db, task_id, admin)

    preserve_task_history(db, task)
    if body.title is not None:
        task.title = body.title
    if body.points is not None:
        task.points = body.points

    return commit_snapshot(db, task)


# 管理员删除任务；为保留历史完成记录，这里只做软删除。
@router.delete("/tasks/{task_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_task(
    task_id: DatabaseId,
    db: Session = Depends(get_db),
    admin: User = Depends(get_current_admin_with_active_access),
) -> None:
    task = _get_managed_task(db, task_id, admin)

    task.is_active = False
    db.add(task)
    db.commit()


def _completion_target(
    db: Session, task_id: int, member_id: int, current_user: User
) -> tuple[Task, User]:
    family_id = db.exec(select(Task.family_id).where(Task.id == task_id)).one_or_none()
    if family_id is None:
        raise HTTPException(status_code=404, detail="任务不存在")
    if current_user.family_id != family_id:
        raise HTTPException(status_code=403, detail="无权提交此任务")

    # A lookup must wait for an in-flight settlement for this member as well.
    member = lock_user(db, member_id, family_id=family_id)
    # Read the current task after waiting for the member lock. A shared lock
    # blocks edits but allows different members to complete the same task.
    task = db.get(Task, task_id, with_for_update={"read": True})
    if task is None or task.family_id != family_id:
        raise HTTPException(status_code=404, detail="任务不存在")
    # The person recording for someone else might have left while waiting.
    # Read the current membership without taking two member locks in reverse order.
    if current_user.account_id != member_id:
        actor = db.exec(
            select(User.id).where(User.id == current_user.account_id, User.family_id == family_id)
        ).first()
        if actor is None:
            raise HTTPException(status_code=403, detail="无权提交此任务")
    return task, member


@router.post("/tasks/{task_id}/completions/lookup", response_model=CompletionLookupResult)
def lookup_completion(
    task_id: DatabaseId,
    body: CompletionLookup,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
) -> dict[str, object]:
    """Read a lost receipt without creating or re-awarding a completion."""
    task, member = _completion_target(db, task_id, body.member_id, current_user)
    previous = find_submission(db, task_id, body.member_id, body.submission_id)
    return {"receipt": completion_payload(previous, task, member.nickname) if previous else None}


@router.post(
    "/tasks/{task_id}/completions",
    response_model=CompletionResponse,
    status_code=status.HTTP_201_CREATED,
)
def submit_completion(
    task_id: DatabaseId,
    response: Response,
    body: CompletionSubmit | None = None,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user_with_active_access),
) -> dict[str, object]:
    """Settle once, checking the selected member's latest receipt under the same lock."""
    member_id = body.member_id if body and body.member_id is not None else current_user.account_id
    task, member = _completion_target(db, task_id, member_id, current_user)
    submission_id = body.submission_id if body else None
    if submission_id:
        previous = find_submission(db, task_id, member_id, submission_id)
        if previous is not None:
            response.status_code = status.HTTP_200_OK
            return completion_payload(previous, task, member.nickname)
    if not task.is_active:
        raise HTTPException(status_code=404, detail="任务不存在")
    if body and (
        (body.expected_title is not None and task.title != body.expected_title)
        or (body.expected_points is not None and task.points != body.expected_points)
    ):
        raise HTTPException(
            status_code=409,
            detail={
                "message": "任务已修改，请核对后再确认",
                "task": {"id": task.id, "title": task.title, "points": task.points},
            },
        )
    if body and body.expected_recent_id is not None:
        recent = recent_task_counts(
            db, task.family_id, task_ids=[task_id], member_id=member_id, now=datetime.now(UTC)
        )
        if recent and recent[0][1].latest_id != body.expected_recent_id:
            raise HTTPException(
                status_code=409,
                detail={
                    "message": "刚有新的打卡记录，请确认是否再记一次",
                    "recent": recent[0][1].model_dump(mode="json"),
                },
            )

    completion = TaskCompletion(
        task_id=task_id,
        member_id=member_id,
        status="approved",
        reviewed_at=datetime.now(UTC),
        submission_id=submission_id,
        title_snapshot=task.title,
        points_snapshot=task.points,
    )
    db.add(completion)
    pets = db.exec(
        select(Pet).where(Pet.owner_id == member_id, Pet.family_id == task.family_id)
    ).all()
    for pet in pets:
        pet.experience = max(0, pet.experience + task.points)
        pet.level = calculate_level(pet.experience)
        db.add(pet)
    member.points = max(0, member.points + task.points)
    db.add(member)
    # Capture the response before commit expires the ORM objects and releases
    # the locks. Subsequent edits must not change this settlement's response.
    db.flush()
    result = completion_payload(completion, task, member.nickname)
    db.commit()
    return result


# 查询家庭近期任务完成动态，用于成员页或家庭动态展示。
@router.get(
    "/families/{family_id}/completions",
    response_model=list[CompletionResponse],
)
def list_completions(
    family_id: DatabaseId,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
    mine: bool = False,
) -> list[dict[str, object]]:
    _require_family_access(family_id, current_user)
    return recent_completions(db, family_id, member_id=current_user.account_id if mine else None)
