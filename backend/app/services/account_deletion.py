from fastapi import HTTPException
from sqlalchemy import ColumnElement, column, delete, inspect, or_, table, update
from sqlalchemy import select as sa_select
from sqlmodel import Session, col, select

from app.models import Family, Pet, Subscription, Task, TaskCompletion, User
from app.models.family import FamilyCreation
from app.models.identity_sequence import reserve_existing_ids
from app.services.personal_service import erase_space_rows
from app.services.user_lock import lock_user

_legacy_events = table(
    "pet_history_events", column("pet_id"), column("owner_id"), column("family_id")
)
_legacy_items = table("user_items", column("user_id"))


def erase_pets(
    db: Session,
    pet_filter: ColumnElement[bool],
    *,
    other_history: ColumnElement[bool] | None = None,
) -> None:
    """Remove selected pets and their dependent events on older family databases."""
    if inspect(db.connection()).has_table(_legacy_events.name):
        history: ColumnElement[bool] = _legacy_events.c.pet_id.in_(select(Pet.id).where(pet_filter))
        if other_history is not None:
            history = or_(history, other_history)
        db.execute(delete(_legacy_events).where(history))
    db.execute(delete(Pet).where(pet_filter))


def _check_profile_links(db: Session, uid: int, family_id: int) -> None:
    """Block both erasure paths if a family-only profile has other household records."""
    conflict = "成员还有其他家庭记录，请联系支持人员核对"
    if (
        db.exec(select(Family.id).where(Family.owner_id == uid)).first() is not None
        or db.exec(select(Pet.id).where(Pet.owner_id == uid, Pet.family_id != family_id)).first()
        is not None
        or db.exec(
            select(Subscription.id).where(
                Subscription.user_id == uid, Subscription.family_id != family_id
            )
        ).first()
        is not None
        or db.exec(
            select(TaskCompletion.id)
            .join(Task, col(Task.id) == col(TaskCompletion.task_id))
            .where(TaskCompletion.member_id == uid, Task.family_id != family_id)
        ).first()
        is not None
    ):
        raise HTTPException(409, conflict)
    if inspect(db.connection()).has_table(_legacy_events.name):
        events = _legacy_events.c
        pets = select(Pet.id).where(Pet.owner_id == uid)
        other = (
            sa_select(events.family_id)
            .where(
                events.family_id != family_id, or_(events.owner_id == uid, events.pet_id.in_(pets))
            )
            .limit(1)
        )
        if db.execute(other).first() is not None:
            raise HTTPException(409, conflict)


def remove_family_member(db: Session, member: User, family_id: int) -> None:
    """Detach a sign-in or erase a family-only child under the caller's member lock."""
    if member.family_id != family_id:
        raise HTTPException(404, "成员不存在")
    uid = member.account_id
    pets = (col(Pet.owner_id) == uid) & (col(Pet.family_id) == family_id)
    db.execute(
        update(FamilyCreation)
        .where(
            col(FamilyCreation.family_id) == family_id,
            col(FamilyCreation.resource) == "members",
            col(FamilyCreation.created_id) == uid,
        )
        .values(created_id=None, original_digest=None)
    )
    if not member.family_profile:
        erase_pets(db, pets)
        member.family_id = None
        member.points = 0
        db.add(member)
        return

    _check_profile_links(db, uid, family_id)
    reserve_existing_ids(db.connection(), "users")
    erase_space_rows(db, uid)
    db.execute(delete(TaskCompletion).where(col(TaskCompletion.member_id) == uid))
    erase_pets(db, pets, other_history=_legacy_events.c.owner_id == uid)
    if inspect(db.connection()).has_table(_legacy_items.name):
        db.execute(delete(_legacy_items).where(_legacy_items.c.user_id == uid))
    db.execute(delete(Subscription).where(col(Subscription.user_id) == uid))
    db.delete(member)


def delete_account(db: Session, uid: int) -> None:
    """Erase the account and owned family profiles in one transaction."""
    lock_user(db, uid)
    for name in ("users", "families"):
        reserve_existing_ids(db.connection(), name)

    families = select(Family.id).where(Family.owner_id == uid)
    family_tasks = select(Task.id).where(col(Task.family_id).in_(families))
    if db.get_bind().dialect.name == "postgresql":
        # Freeze additions first. Match the member -> task -> history order of
        # settlements and edits before erasing any dependent records.
        # NO KEY UPDATE blocks joins (FOR UPDATE) but lets a member already
        # holding its own row finish the foreign-key check for a new pet.
        db.exec(families.order_by(col(Family.id)).with_for_update(key_share=True)).all()
        members = select(User.id).where(col(User.family_id).in_(families))
        db.exec(members.order_by(col(User.id)).with_for_update()).all()
        db.exec(family_tasks.order_by(col(Task.id)).with_for_update()).all()
    children = db.exec(
        select(User.id, User.family_id).where(
            col(User.family_id).in_(families),
            User.role == "child",
            col(User.phone).is_(None),
            col(User.apple_sub).is_(None),
        )
    ).all()
    removed = [uid]
    for child, family_id in children:
        assert child is not None and family_id is not None
        _check_profile_links(db, child, family_id)
        removed.append(child)
    for account_id in removed:
        erase_space_rows(db, account_id)

    db.execute(
        delete(TaskCompletion).where(
            or_(
                col(TaskCompletion.task_id).in_(family_tasks),
                col(TaskCompletion.member_id).in_(removed),
            )
        )
    )
    db.execute(delete(FamilyCreation).where(col(FamilyCreation.family_id).in_(families)))
    db.execute(delete(Task).where(col(Task.family_id).in_(families)))
    erase_pets(
        db,
        or_(col(Pet.family_id).in_(families), col(Pet.owner_id).in_(removed)),
        other_history=or_(
            _legacy_events.c.owner_id.in_(removed), _legacy_events.c.family_id.in_(families)
        ),
    )
    if inspect(db.connection()).has_table(_legacy_items.name):
        db.execute(delete(_legacy_items).where(_legacy_items.c.user_id.in_(removed)))
    db.execute(
        delete(Subscription).where(
            or_(
                col(Subscription.family_id).in_(families),
                col(Subscription.user_id).in_(removed),
            )
        )
    )
    db.execute(
        update(User).where(col(User.family_id).in_(families)).values(family_id=None, points=0)
    )
    db.execute(delete(Family).where(col(Family.owner_id) == uid))
    db.execute(delete(User).where(col(User.id).in_(removed)))
    db.commit()
