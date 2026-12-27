from datetime import UTC, datetime

from sqlalchemy import ColumnElement, Index, func, text
from sqlmodel import Field, SQLModel, col


class Task(SQLModel, table=True):
    __tablename__ = "tasks"
    __table_args__ = (
        Index("ix_tasks_family_active_time", "family_id", "is_active", "created_at", "id"),
    )

    id: int | None = Field(default=None, primary_key=True)
    title: str = Field(min_length=1, max_length=200)
    points: int = Field(default=10, ge=-1000, le=1000)
    family_id: int = Field(foreign_key="families.id")
    is_active: bool = Field(default=True)
    created_at: datetime = Field(default_factory=lambda: datetime.now(UTC))


_missing_snapshot = text("title_snapshot IS NULL OR points_snapshot IS NULL")


class TaskCompletion(SQLModel, table=True):
    __tablename__ = "task_completions"
    __table_args__ = (
        Index("uq_completion_submission", "member_id", "task_id", "submission_id", unique=True),
        Index("ix_completion_task_status_time", "task_id", "status", "created_at", "member_id"),
        Index("ix_completion_member_time", "member_id", "created_at", "id"),
        Index(
            "ix_completion_missing_snapshot",
            "task_id",
            sqlite_where=_missing_snapshot,
            postgresql_where=_missing_snapshot,
        ),
    )

    id: int | None = Field(default=None, primary_key=True)
    task_id: int = Field(foreign_key="tasks.id")
    member_id: int = Field(foreign_key="users.id")
    status: str = Field(default="pending")  # pending, approved, rejected
    created_at: datetime = Field(default_factory=lambda: datetime.now(UTC))
    reviewed_at: datetime | None = Field(default=None)
    submission_id: str | None = Field(default=None, max_length=64)
    title_snapshot: str | None = Field(default=None, max_length=200)
    points_snapshot: int | None = None

    @classmethod
    def in_task_family(cls, family_id: int | ColumnElement[int]) -> ColumnElement[bool]:
        """Select this family's tasks and anonymous older rows with a missing task."""
        # Only fall back to legacy rows if the outer join found no family.
        # Keeping this as one predicate also avoids estimating the hit rate
        # from unrelated households when scanning a single member's history.
        return func.coalesce(
            col(Task.family_id) == family_id,
            col(Task.id).is_(None)
            & col(cls.title_snapshot).is_(None)
            & col(cls.points_snapshot).is_(None),
        )

    def recorded_title(self, task: Task | None) -> str:
        return (
            self.title_snapshot
            if self.title_snapshot is not None
            else (task.title if task else f"已删除任务 #{self.task_id}")
        )

    def recorded_points(self, task: Task | None) -> int:
        return (
            self.points_snapshot
            if self.points_snapshot is not None
            else (task.points if task else 0)
        )
