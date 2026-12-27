from datetime import UTC, datetime

from fastapi import APIRouter, Depends, HTTPException, status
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
    CompletionResponse,
    CompletionSubmit,
    TaskCreate,
    TaskListItemResponse,
    TaskResponse,
    TaskUpdate,
)
from app.services.family_capacity import has_family_capacity
from app.services.pet_service import calculate_level
from app.services.task_service import (
    active_tasks,
    completion_payload,
    preserve_task_history,
    recent_completions,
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
    db: Session = Depends(get_db),
    admin: User = Depends(get_current_admin_with_active_access),
) -> Task:
    if admin.family_id is None:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="您还没有家庭")
    if admin.family_id != family_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权操作此家庭")

    if not has_family_capacity(db, family_id, "tasks"):
        raise HTTPException(status_code=409, detail="最多可添加 12 个有效任务")
    task = Task(title=body.title, points=body.points, family_id=family_id)
    return commit_snapshot(db, task)


# 列出家庭当前有效任务，并标记今日和本周是否完成过。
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


# 提交任务完成记录，并立即给成员和名下宠物结算奖励。
@router.post(
    "/tasks/{task_id}/completions",
    response_model=CompletionResponse,
    status_code=status.HTTP_201_CREATED,
)
def submit_completion(
    task_id: DatabaseId,
    body: CompletionSubmit | None = None,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user_with_active_access),
) -> dict[str, object]:
    family_id = db.exec(select(Task.family_id).where(Task.id == task_id)).one_or_none()
    if family_id is None:
        raise HTTPException(status_code=404, detail="任务不存在")
    if current_user.family_id != family_id:
        raise HTTPException(status_code=403, detail="无权提交此任务")

    member_id = body.member_id if body and body.member_id is not None else current_user.account_id
    # Serialize submissions to this member, including rewards from different tasks.
    member = lock_user(db, member_id, family_id=family_id)
    # Read the current task after waiting for the member lock. A shared lock
    # blocks edits but allows different members to complete the same task.
    task = db.get(Task, task_id, with_for_update={"read": True})
    if task is None or task.family_id != family_id:
        raise HTTPException(status_code=404, detail="任务不存在")
    submission_id = body.submission_id if body else None
    if submission_id:
        previous = db.exec(
            select(TaskCompletion).where(
                TaskCompletion.task_id == task_id,
                TaskCompletion.member_id == member_id,
                TaskCompletion.submission_id == submission_id,
            )
        ).first()
        if previous is not None:
            return completion_payload(previous, task, member.nickname)
    if not task.is_active:
        raise HTTPException(status_code=404, detail="任务不存在")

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
