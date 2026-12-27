from datetime import date, datetime
from uuid import uuid4

from sqlalchemy import Index, UniqueConstraint, text
from sqlmodel import Field, SQLModel


class Companion(SQLModel, table=True):
    user_id: int = Field(primary_key=True, foreign_key="users.id")
    companion_id: str = Field(
        default_factory=lambda: uuid4().hex, max_length=32, sa_column_kwargs={"server_default": ""}
    )
    name: str = Field(max_length=24)
    experience: int = 0
    adopted_on: date = Field(default_factory=date.today)
    journal_key: str | None = Field(default_factory=lambda: uuid4().hex, max_length=32)


class DailyGoal(SQLModel, table=True):
    __table_args__ = (Index("uq_dailygoal_submission", "user_id", "submission_id", unique=True),)
    id: int | None = Field(default=None, primary_key=True)
    user_id: int = Field(index=True, foreign_key="companion.user_id")
    title: str = Field(max_length=100)
    weekdays: str  # ISO weekday digits for repeating goals; empty for one-time goals
    start_day: date
    paused: bool = False
    finished: bool = False
    skipped_day: date | None = None
    deferred_until: date | None = None
    submission_id: str | None = Field(default=None, max_length=32, exclude=True)


class CheckIn(SQLModel, table=True):
    goal_id: int = Field(primary_key=True, foreign_key="dailygoal.id")
    day: date = Field(primary_key=True)


class PersonalVisit(SQLModel, table=True):
    user_id: int = Field(primary_key=True, foreign_key="users.id")
    day: date = Field(primary_key=True)


class PetDay(SQLModel, table=True):
    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    day: date = Field(primary_key=True)
    gentle: bool = False


# Repeats never award a second keepsake. Older workers left the marker NULL.
DISCOVERY_ROWS = text("answer IS NOT NULL AND new_keepsake IS NOT FALSE")


class Journey(SQLModel, table=True):
    __table_args__ = (
        UniqueConstraint("user_id", "day"),
        Index("ix_journey_user_page", "user_id", "id"),
        Index("ix_journey_user_story", "user_id", "story"),
        Index(
            "ix_journey_discoveries",
            "user_id",
            "story",
            "id",
            sqlite_where=DISCOVERY_ROWS,
            postgresql_where=DISCOVERY_ROWS,
        ),
    )
    id: int | None = Field(default=None, primary_key=True)
    user_id: int = Field(foreign_key="companion.user_id")
    day: date
    story: int
    returns_at: datetime
    stars: int
    answer: int | None = None
    read_on: date | None = None
    new_keepsake: bool | None = None


class StarEntry(SQLModel, table=True):
    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    reference: str = Field(primary_key=True)
    amount: int


class Possession(SQLModel, table=True):
    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    item: str = Field(primary_key=True)
    equipped: bool = False


class MoodEntry(SQLModel, table=True):
    id: int | None = Field(default=None, primary_key=True)
    user_id: int = Field(index=True, foreign_key="companion.user_id")
    day: date
    mood: str
    note: str


class MoodSubmission(SQLModel, table=True):
    """Keep retries of a confirmed save from recreating a deleted journal entry."""

    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    submission_id: str = Field(primary_key=True, max_length=32)
    entry_id: int


class PersonalProgress(SQLModel, table=True):
    """Optional companion data. Existing companions start with neutral defaults."""

    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    coat: str = Field(default="rose", max_length=12)
    paused: bool = False
    streak: int = 0
    last_visit: date | None = None
    monthly_enabled: bool = True
    egg_goal: int | None = Field(default=None, foreign_key="dailygoal.id")
    egg_count: int = 0
    hatchling: str | None = Field(default=None, max_length=12)
    following: bool = False


class GoalPlan(SQLModel, table=True):
    """Effective-dated goal settings preserve earlier schedules when the goal changes."""

    goal_id: int = Field(primary_key=True, foreign_key="dailygoal.id")
    day: date = Field(primary_key=True)
    area: str = Field(default="日常", max_length=20)
    period: str = Field(default="anytime", max_length=12)
    sort_order: int = 0
    target: int = 1
    focus_day: date | None = None
    title: str = Field(max_length=100)
    weekdays: str
    paused: bool = False
    finished: bool = False
    skipped_day: date | None = None
    deferred_until: date | None = None


class GoalProgress(SQLModel, table=True):
    """One local day's counter. Only CheckIn is authoritative for energy and experience."""

    goal_id: int = Field(primary_key=True, foreign_key="dailygoal.id")
    day: date = Field(primary_key=True)
    title: str = Field(max_length=100)
    area: str = Field(max_length=20)
    target: int
    count: int = 0
    backfilled: bool = False
    egg_credit: bool = False
    undo_until: datetime | None = None


class CareEvent(SQLModel, table=True):
    """Idempotency receipts and completed exercise kinds, never journal content."""

    __table_args__ = (Index("ix_careevent_user_day", "user_id", "day"),)
    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    submission_id: str = Field(primary_key=True, max_length=32)
    day: date
    kind: str = Field(max_length=16)
    goal_id: int | None = Field(default=None, foreign_key="dailygoal.id")


class EnergyDay(SQLModel, table=True):
    """A day earned by filling the energy meter while monthly activities were enabled."""

    user_id: int = Field(primary_key=True, foreign_key="companion.user_id")
    day: date = Field(primary_key=True)
