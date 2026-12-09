from fastapi import APIRouter, Depends, HTTPException, status
from sqlmodel import Session, col, select

from app.core.dependencies import get_current_user, get_db
from app.models.pet import Pet
from app.models.task import Task, TaskCompletion
from app.models.user import User
from app.schemas.pet import PetHistoryEntryResponse, PetResponse
from app.services.pet_service import get_emoji, get_image, get_next_level_threshold

router = APIRouter(prefix="/api", tags=["pets"])


def _build_pet_response(pet: Pet, nickname: str) -> PetResponse:
    next_threshold = get_next_level_threshold(pet.level)
    next_image = get_image(pet.pet_type, pet.level + 1) if next_threshold else None
    return PetResponse(
        id=pet.id,
        name=pet.name,
        pet_type=pet.pet_type,
        level=pet.level,
        experience=pet.experience,
        owner_id=pet.owner_id,
        owner_nickname=nickname,
        family_id=pet.family_id,
        created_at=pet.created_at,
        level_threshold=next_threshold or 0,
        next_level_image=next_image,
        emoji=get_emoji(pet.pet_type),
    )


# 列出当前登录用户所在家庭的所有宠物。
@router.get("/families/{family_id}/pets", response_model=list[PetResponse])
def list_pets(
    family_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
) -> list[PetResponse]:
    if current_user.family_id != family_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权查看此家庭的宠物")
    pets = db.exec(
        select(Pet, User.nickname)
        .join(User, col(Pet.owner_id) == col(User.id))
        .where(Pet.family_id == family_id, User.family_id == family_id)
    ).all()
    return [_build_pet_response(pet, name) for pet, name in pets]


@router.get("/pets/{pet_id}/history", response_model=list[PetHistoryEntryResponse])
def list_pet_history(
    pet_id: int,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
) -> list[dict[str, object]]:
    pet = db.get(Pet, pet_id)
    if not pet:
        raise HTTPException(status_code=status.HTTP_404_NOT_FOUND, detail="宠物不存在")
    if current_user.family_id != pet.family_id:
        raise HTTPException(status_code=status.HTTP_403_FORBIDDEN, detail="无权查看此宠物")

    rows = db.exec(
        select(TaskCompletion, Task)
        .outerjoin(Task, col(Task.id) == col(TaskCompletion.task_id))
        .where(
            TaskCompletion.member_id == pet.owner_id,
            TaskCompletion.status == "approved",
            TaskCompletion.in_task_family(pet.family_id),
        )
        .order_by(col(TaskCompletion.created_at).desc(), col(TaskCompletion.id).desc())
        .limit(20)
    ).all()

    payload: list[dict[str, object]] = []
    for completion, task in rows:
        task_title = completion.recorded_title(task)
        task_points = completion.recorded_points(task)
        payload.append(
            {
                "id": completion.id,
                "event_type": "task",
                "title": task_title,
                "task_title": task_title,
                "points": task_points,
                "task_points": task_points,
                "description": "完成任务",
                "created_at": completion.created_at,
            }
        )
    return payload
