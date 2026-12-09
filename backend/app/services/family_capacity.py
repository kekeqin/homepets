from typing import Literal

from sqlalchemy import func, update
from sqlmodel import Session, col, select

from app.models.family import Family
from app.models.task import Task
from app.models.user import User


def has_family_capacity(db: Session, family_id: int, resource: Literal["members", "tasks"]) -> bool:
    """Keep the family's final slot reserved until the caller commits its new row."""
    # A write locks this family on PostgreSQL and serializes writers on SQLite.
    db.execute(update(Family).where(col(Family.id) == family_id).values(name=Family.name))
    if resource == "members":
        members = select(func.count()).select_from(User).where(User.family_id == family_id)
        return db.exec(members).one() < 8
    active_tasks = (
        select(func.count()).select_from(Task).where(Task.family_id == family_id, Task.is_active)
    )
    return db.exec(active_tasks).one() < 12
