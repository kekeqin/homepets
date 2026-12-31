from fastapi import APIRouter, Depends, HTTPException, Response, status
from sqlmodel import Session, col, select

from app.core.dependencies import (
    get_current_admin_with_active_access,
    get_current_user,
    get_db,
)
from app.core.family_names import normalize_family_name
from app.models.family import Family
from app.models.pet import Pet
from app.models.user import User
from app.schemas.common import DatabaseId
from app.schemas.family import (
    FamilyResponse,
    FamilyUpdate,
    MemberCreate,
    MemberPetSelection,
    MemberResponse,
)
from app.services.account_deletion import remove_family_member
from app.services.family_capacity import reserve_creation
from app.services.pet_service import (
    VALID_SELECTABLE_PET_TYPES,
    build_pet_response,
    create_member_pet,
)
from app.services.user_lock import lock_user
from app.services.user_public_id import allocate_public_id

router = APIRouter(prefix="/api/families", tags=["families"])


def _get_member_pet(db: Session, member: User) -> Pet | None:
    return db.exec(
        select(Pet)
        .where(Pet.owner_id == member.id, Pet.family_id == member.family_id)
        .order_by(col(Pet.created_at).desc(), col(Pet.id).desc())
        .limit(1)
    ).first()


def _members_with_pets(db: Session, family_id: int) -> list[tuple[User, Pet | None]]:
    """Read each member with their latest pet in this family in one statement."""
    latest_pet_id = (
        select(Pet.id)
        .where(Pet.family_id == family_id, col(Pet.owner_id) == col(User.id))
        .order_by(col(Pet.created_at).desc(), col(Pet.id).desc())
        .limit(1)
        .correlate(User)
        .scalar_subquery()
    )
    rows = db.exec(
        select(User, Pet)
        .outerjoin(Pet, col(Pet.id) == latest_pet_id)
        .where(User.family_id == family_id)
        .order_by(col(User.id))
        .execution_options(populate_existing=True)
    ).all()
    return [(member, pet) for member, pet in rows]


def _build_member_response(member: User, pet: Pet | None) -> MemberResponse:
    return MemberResponse(
        id=member.id or 0,
        nickname=member.nickname,
        role=member.role,
        family_profile=member.family_profile,
        avatar_url=member.avatar_url,
        points=member.points,
        pet_id=pet.id if pet else None,
        pet_type=pet.pet_type if pet else None,
        needs_pet_selection=pet is None,
    )


def _build_family_response(family: Family, db: Session) -> FamilyResponse:
    if family.id is None:
        raise ValueError("Family must be persisted before serialization")
    rows = _members_with_pets(db, family.id)
    return FamilyResponse(
        id=family.id,
        name=family.name,
        pet_title=family.pet_title,
        owner_id=family.owner_id,
        created_at=family.created_at,
        members=[_build_member_response(member, pet) for member, pet in rows],
        pets=[build_pet_response(pet, member.nickname) for member, pet in rows if pet is not None],
    )


def _family_for(db: Session, family_id: int, user: User, *, manage: bool = False) -> Family:
    family = db.get(Family, family_id)
    if not family:
        raise HTTPException(404, "家庭不存在")
    if manage:
        if family.owner_id != user.id:
            raise HTTPException(403, "无权操作此家庭")
    elif user.family_id != family_id:
        raise HTTPException(403, "无权查看此家庭")
    return family


def _pet_selection(body: MemberCreate | MemberPetSelection) -> tuple[str, str] | None:
    pet_type = body.pet_type
    name = (body.pet_name or body.name) if isinstance(body, MemberCreate) else body.name
    if pet_type is None and name is None:
        return None
    if not pet_type:
        raise HTTPException(422, "请选择宠物类型")
    if pet_type.lower() not in VALID_SELECTABLE_PET_TYPES:
        raise HTTPException(422, "不支持的宠物类型，可选：cat、dog、hamster、rabbit、turtle")
    if not name:
        raise HTTPException(422, "宠物名称不能为空")
    return pet_type.lower(), name


def _save_member(db: Session, member: User, pet: Pet | None) -> MemberResponse:
    if pet:
        db.add(pet)
    db.flush()
    result = _build_member_response(member, pet)
    db.commit()
    return result


# 获取家庭资料和成员概览。
@router.get("/{family_id}", response_model=FamilyResponse)
def get_family(
    family_id: DatabaseId,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
) -> FamilyResponse:
    family = _family_for(db, family_id, current_user)
    owner = db.get(User, family.owner_id)
    if owner is not None:
        normalize_family_name(db, owner, family)
    return _build_family_response(family, db)


# 管理员向家庭添加儿童成员，新增成员需要后续选择宠物。
@router.post(
    "/{family_id}/members",
    response_model=MemberResponse,
    status_code=status.HTTP_201_CREATED,
)
def add_member(
    family_id: DatabaseId,
    body: MemberCreate,
    response: Response,
    db: Session = Depends(get_db),
    admin: User = Depends(get_current_admin_with_active_access),
) -> MemberResponse:
    _family_for(db, family_id, admin, manage=True)

    pet_selection = _pet_selection(body)
    draft = reserve_creation(
        db, family_id, "members", body.submission_id, (body.nickname, pet_selection)
    )
    if draft is not None and draft.created_id is not None:
        saved = db.get(User, draft.created_id)
        if (
            saved is None
            or saved.family_id != family_id
            or not saved.family_profile
            or saved.nickname != body.nickname
        ):
            raise HTTPException(409, "这次添加的成员已变更，请刷新家庭成员")
        saved_pet = _get_member_pet(db, saved)
        if (None if saved_pet is None else (saved_pet.pet_type, saved_pet.name)) != pet_selection:
            raise HTTPException(409, "这次添加的宠物已变更，请刷新家庭成员")
        response.status_code = status.HTTP_200_OK
        return _build_member_response(saved, saved_pet)

    member = User(
        nickname=body.nickname,
        role="child",
        family_id=family_id,
        public_id=allocate_public_id(db),
    )
    db.add(member)
    db.flush()
    if draft is not None:
        draft.created_id = member.account_id
        db.add(draft)

    pet = create_member_pet(family_id, member.account_id, *pet_selection) if pet_selection else None
    return _save_member(db, member, pet)


# 为家庭成员选择宠物；宠物创建后只能通过完成任务成长。
@router.put("/{family_id}/members/{member_id}/pet", response_model=MemberResponse)
def set_member_pet(
    family_id: DatabaseId,
    member_id: DatabaseId,
    body: MemberPetSelection,
    db: Session = Depends(get_db),
    admin: User = Depends(get_current_admin_with_active_access),
) -> MemberResponse:
    _family_for(db, family_id, admin, manage=True)

    member = lock_user(db, member_id, family_id=family_id)

    selection = _pet_selection(body)
    assert selection is not None  # Both fields are required by MemberPetSelection.
    if _get_member_pet(db, member) is not None:
        raise HTTPException(409, "该成员已经拥有宠物")
    return _save_member(db, member, create_member_pet(family_id, member_id, *selection))


# 列出家庭成员和每个成员的选宠状态。
@router.get("/{family_id}/members", response_model=list[MemberResponse])
def list_members(
    family_id: DatabaseId,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
) -> list[MemberResponse]:
    _family_for(db, family_id, current_user)
    return [
        _build_member_response(member, pet) for member, pet in _members_with_pets(db, family_id)
    ]


# 管理员删除家庭成员，同时删除该成员名下宠物。
@router.delete("/{family_id}/members/{member_id}", status_code=status.HTTP_204_NO_CONTENT)
def delete_member(
    family_id: DatabaseId,
    member_id: DatabaseId,
    db: Session = Depends(get_db),
    admin: User = Depends(get_current_admin_with_active_access),
) -> None:
    _family_for(db, family_id, admin, manage=True)
    member = lock_user(db, member_id, family_id=family_id)
    if member.id == admin.id:
        raise HTTPException(status_code=status.HTTP_400_BAD_REQUEST, detail="不能删除自己")

    remove_family_member(db, member, family_id)
    db.commit()


# 修改家庭名称或家庭宠物称呼。
@router.put("/{family_id}", response_model=FamilyResponse)
def update_family(
    family_id: DatabaseId,
    body: FamilyUpdate,
    db: Session = Depends(get_db),
    admin: User = Depends(get_current_admin_with_active_access),
) -> FamilyResponse:
    family = _family_for(db, family_id, admin, manage=True)

    if body.name is not None:
        family.name = body.name
    if body.pet_title is not None:
        family.pet_title = body.pet_title
    db.add(family)
    db.commit()
    db.refresh(family)
    return _build_family_response(family, db)
