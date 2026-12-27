from sqlalchemy import update
from sqlmodel import Session, col

from app.models.family import Family
from app.models.user import User


def default_family_name(nickname: str) -> str:
    return f"{nickname.strip()}的家"


def default_family_names_for(nickname: str) -> set[str]:
    trimmed = nickname.strip()
    return {f"{trimmed}的家", f"{trimmed}的家庭"}


def normalize_family_name(db: Session, owner: User, family: Family) -> None:
    """Upgrade only a legacy default that has not been renamed concurrently."""
    if family.owner_id != owner.id or family.name not in default_family_names_for(owner.nickname):
        return
    name = default_family_name(owner.nickname)
    if name != family.name:
        db.execute(
            update(Family)
            .where(col(Family.id) == family.id, col(Family.name) == family.name)
            .values(name=name)
        )
        db.commit()
