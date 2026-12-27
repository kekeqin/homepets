from sqlalchemy import ColumnElement, column, delete, inspect, or_, table, update
from sqlmodel import Session, col, select

from app.models import Family, Pet, Subscription, Task, TaskCompletion, User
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
        select(User.id).where(
            col(User.family_id).in_(families),
            User.role == "child",
            col(User.phone).is_(None),
            col(User.apple_sub).is_(None),
        )
    ).all()
    removed = [uid, *(child for child in children if child is not None)]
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
