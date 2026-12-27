"""Independent, revocable social access. No client route grants or renews an approval."""

from datetime import date, datetime
from uuid import uuid4

from sqlalchemy import UniqueConstraint
from sqlmodel import Field, SQLModel


def _id() -> str:
    return uuid4().hex


class SocialApproval(SQLModel, table=True):
    """Only a trusted external verification process may set the validity interval."""

    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    verified_at: datetime
    expires_at: datetime
    revoked: bool = False
    allow_visits: bool = True


class SharingClock(SQLModel, table=True):
    """Last calendar offset supplied by a sharing participant, never by the viewer."""

    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    offset: int


class SocialInvite(SQLModel, table=True):
    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    code: str = Field(max_length=12, unique=True)
    expires_at: datetime


class SocialFriend(SQLModel, table=True):
    __table_args__ = (UniqueConstraint("low_id", "high_id"),)
    id: str = Field(default_factory=_id, max_length=32, primary_key=True)
    low_id: int = Field(foreign_key="companion.user_id")
    high_id: int = Field(foreign_key="companion.user_id", index=True)
    requester: int
    accepted: bool = False
    blocked_by: int | None = None
    low_muted: bool = False
    high_muted: bool = False

    def peer(self, uid: int) -> int:
        return self.high_id if uid == self.low_id else self.low_id

    def muted(self, uid: int) -> bool:
        return self.low_muted if uid == self.low_id else self.high_muted


class SocialReport(SQLModel, table=True):
    friend_id: str = Field(primary_key=True, foreign_key="socialfriend.id")
    reporter: int
    created_at: datetime


class SocialGreeting(SQLModel, table=True):
    __table_args__ = (UniqueConstraint("sender", "submission_id"),)
    id: str = Field(default_factory=_id, max_length=32, primary_key=True)
    friend_id: str = Field(foreign_key="socialfriend.id", index=True)
    sender: int
    submission_id: str = Field(max_length=32)
    day: date
    kind: str = Field(max_length=12)


class SocialShare(SQLModel, table=True):
    __table_args__ = (UniqueConstraint("friend_id", "owner_goal"),)
    id: str = Field(default_factory=_id, max_length=32, primary_key=True)
    friend_id: str = Field(foreign_key="socialfriend.id")
    owner: int
    owner_goal: int = Field(foreign_key="dailygoal.id", index=True)
    peer_goal: int | None = Field(default=None, foreign_key="dailygoal.id", index=True)
    title: str = Field(max_length=100)
    mode: str = Field(max_length=12)
    active: bool = False


class SocialShareReceipt(SQLModel, table=True):
    """Remember revoked proposals without storing the private goal or its title."""

    owner: int = Field(primary_key=True, foreign_key="companion.user_id")
    submission_id: str = Field(primary_key=True, max_length=32)
    friend_id: str = Field(foreign_key="socialfriend.id", index=True)
    share_id: str = Field(max_length=32)
