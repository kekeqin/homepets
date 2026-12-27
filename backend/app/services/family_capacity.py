from typing import Literal

from sqlalchemy import func
from sqlmodel import Session, col, select

from app.core.database import lock_row
from app.models.family import Family
from app.models.task import Task
from app.models.user import User


def has_family_capacity(db: Session, family_id: int, resource: Literal["members", "tasks"]) -> bool:
    """Keep the family's final slot reserved until the caller commits its new row."""
    if lock_row(db, Family, col(Family.id) == family_id, sqlite_column=col(Family.name)) is None:
        return False
    if resource == "members":
        members = select(func.count()).select_from(User).where(User.family_id == family_id)
        return db.exec(members).one() < 8
    active_tasks = (
        select(func.count()).select_from(Task).where(Task.family_id == family_id, Task.is_active)
    )
    return db.exec(active_tasks).one() < 12
