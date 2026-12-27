from fastapi import HTTPException
from sqlmodel import Session, col

from app.core.database import lock_row
from app.models.user import User


def lock_user(db: Session, uid: int, *, family_id: int | None = None) -> User:
    """Reload the account under a transaction lock, rechecking membership after waiting."""
    conditions = [col(User.id) == uid]
    if family_id is not None:
        conditions.append(col(User.family_id) == family_id)
    user = lock_row(db, User, *conditions, sqlite_column=col(User.points))
    if user is not None:
        return user
    if family_id is not None:
        raise HTTPException(404, "成员不存在")
    raise HTTPException(401, "账号已注销，请重新登录")
