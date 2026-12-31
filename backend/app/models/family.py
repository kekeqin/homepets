from datetime import UTC, datetime

from sqlmodel import Field, SQLModel


class Family(SQLModel, table=True):
    __tablename__ = "families"

    id: int | None = Field(default=None, primary_key=True)
    name: str = Field(min_length=1, max_length=100)
    pet_title: str = Field(default="家庭宠物", max_length=50)
    owner_id: int = Field(foreign_key="users.id", index=True)
    created_at: datetime = Field(default_factory=lambda: datetime.now(UTC))


class FamilyCreation(SQLModel, table=True):
    """A draft can create at most one task or child in a family."""

    __tablename__ = "family_creations"

    family_id: int = Field(foreign_key="families.id", primary_key=True, ondelete="CASCADE")
    resource: str = Field(max_length=7, primary_key=True)
    submission_id: str = Field(max_length=64, primary_key=True)
    # Clear both fields when a child is erased. The draft stays spent.
    original_digest: str | None = Field(default=None, max_length=64)
    created_id: int | None = None
