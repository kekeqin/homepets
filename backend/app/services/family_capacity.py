import hashlib
import json
from typing import Literal

from fastapi import HTTPException
from sqlalchemy import func
from sqlmodel import Session, col, select

from app.core.database import lock_row
from app.models.family import Family, FamilyCreation
from app.models.task import Task
from app.models.user import User


def reserve_creation(
    db: Session,
    family_id: int,
    resource: Literal["members", "tasks"],
    submission_id: str | None,
    values: tuple[str, int] | tuple[str, tuple[str, str] | None],
) -> FamilyCreation | None:
    """Serialize capacity checks and draft retries on the same family lock.

    A retry may own the last slot. New receipts are committed with the created row.
    """
    if lock_row(db, Family, col(Family.id) == family_id, sqlite_column=col(Family.name)) is None:
        raise HTTPException(404, "家庭不存在")
    if submission_id is not None:
        # Compare the original normalized inputs even if someone later edits
        # the resource. Do not duplicate task titles or children's names here.
        payload = json.dumps([submission_id, values], separators=(",", ":"))
        digest = hashlib.sha256(payload.encode()).hexdigest()
        receipt = db.get(FamilyCreation, (family_id, resource, submission_id))
        if receipt is not None:
            if receipt.created_id is None:
                raise HTTPException(409, "这次添加的成员已移除，请刷新家庭成员")
            if receipt.original_digest != digest:
                raise HTTPException(409, "这份草稿已经提交过，请刷新后核对")
            return receipt

    if resource == "members":
        members = select(func.count()).select_from(User).where(User.family_id == family_id)
        if db.exec(members).one() >= 8:
            raise HTTPException(409, "当前家庭最多支持 8 位成员")
    else:
        active_tasks = (
            select(func.count())
            .select_from(Task)
            .where(Task.family_id == family_id, Task.is_active)
        )
        if db.exec(active_tasks).one() >= 12:
            raise HTTPException(409, "最多可添加 12 个有效任务")

    if submission_id is None:
        return None
    return FamilyCreation(
        family_id=family_id,
        resource=resource,
        submission_id=submission_id,
        original_digest=digest,
    )
