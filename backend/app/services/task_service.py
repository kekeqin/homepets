"""Read family tasks and their completion history within the caller's scope."""

from datetime import UTC, datetime, timedelta, timezone

from sqlalchemy import ARRAY, Integer, any_, cast, func, true
from sqlalchemy.orm import aliased
from sqlmodel import Session, col, select

from app.models.task import Task, TaskCompletion
from app.models.user import User
from app.schemas.task import TaskListItemResponse

LOCAL_DAY_ZONE = timezone(timedelta(hours=8), name="Asia/Shanghai")
TASK_COMPLETION_RESET_WINDOW = timedelta(hours=4)


def _as_utc(value: datetime) -> datetime:
    """Naive database timestamps represent UTC."""
    if value.tzinfo is None:
        return value.replace(tzinfo=UTC)
    return value.astimezone(UTC)


def active_tasks(
    db: Session, family_id: int, *, member_id: int | None, now: datetime
) -> list[TaskListItemResponse]:
    """Return visible tasks with independent rolling and Shanghai calendar-week flags."""
    local_now = _as_utc(now).astimezone(LOCAL_DAY_ZONE)
    midnight = local_now.replace(hour=0, minute=0, second=0, microsecond=0)
    week_start = (midnight - timedelta(days=local_now.weekday())).astimezone(UTC)
    reset_cutoff = _as_utc(now) - TASK_COMPLETION_RESET_WINDOW

    # Both flags depend only on the latest approved completion. The correlated
    # lookup stops at the first matching timestamp for each active task.
    latest = select(TaskCompletion.created_at).where(
        col(TaskCompletion.task_id) == col(Task.id),
        TaskCompletion.status == "approved",
        TaskCompletion.created_at >= min(week_start, reset_cutoff),
    )
    if member_id is not None:
        latest = latest.where(TaskCompletion.member_id == member_id)
    elif db.get_bind().dialect.name == "postgresql":
        # Materialize the small household once. A semi-join can otherwise sort
        # every check-in per task before finding its most recent timestamp.
        household = (
            select(func.array_agg(User.id)).where(User.family_id == family_id).scalar_subquery()
        )
        latest = latest.where(
            col(TaskCompletion.member_id) == any_(cast(household, ARRAY(Integer)))
        )
    else:
        members = select(User.id).where(User.family_id == family_id)
        latest = latest.where(col(TaskCompletion.member_id).in_(members))
    last_time = latest.order_by(col(TaskCompletion.created_at).desc()).limit(1).scalar_subquery()
    query = (
        select(Task, last_time)
        .where(Task.family_id == family_id, Task.is_active)
        .order_by(col(Task.created_at).desc(), col(Task.id).desc())
    )

    tasks = []
    for task, timestamp in db.exec(query):
        item = TaskListItemResponse.model_validate(task, from_attributes=True)
        if timestamp is not None:
            completed_at = _as_utc(timestamp)
            item.completed_this_week = completed_at >= week_start
            item.completed_today = completed_at >= reset_cutoff
            if item.completed_today:
                item.status = "completed"
        tasks.append(item)
    return tasks


def completion_payload(
    completion: TaskCompletion, task: Task | None, nickname: str
) -> dict[str, object]:
    """Prefer the title and points recorded when the task was completed."""
    return {
        "id": completion.id,
        "task_id": completion.task_id,
        "member_id": completion.member_id,
        "status": completion.status,
        "created_at": _as_utc(completion.created_at),
        "reviewed_at": _as_utc(completion.reviewed_at) if completion.reviewed_at else None,
        "task_title": completion.recorded_title(task),
        "task_points": completion.recorded_points(task),
        "task_is_active": task.is_active if task else False,
        "member_nickname": nickname,
    }


def recent_completions(
    db: Session, family_id: int, *, member_id: int | None, limit: int = 20
) -> list[dict[str, object]]:
    """Apply family and optional member filters before limiting the history."""
    if member_id is None and db.get_bind().dialect.name == "postgresql":
        # A member's 21st record cannot be in the household's top 20. First
        # filter out old households, then stop each member's index scan early.
        per_member = (
            select(TaskCompletion, Task)
            .outerjoin(Task, col(Task.id) == col(TaskCompletion.task_id))
            .where(
                col(TaskCompletion.member_id) == col(User.id),
                TaskCompletion.in_task_family(family_id),
            )
            .order_by(col(TaskCompletion.created_at).desc(), col(TaskCompletion.id).desc())
            .limit(limit)
            .correlate(User)
            .lateral()
        )
        completion = aliased(TaskCompletion, per_member)
        history = (
            select(completion, aliased(Task, per_member), User.nickname)
            .select_from(User)
            .join(per_member, true())
            .where(User.family_id == family_id)
            .order_by(col(completion.created_at).desc(), col(completion.id).desc())
        )
    else:
        history = (
            select(TaskCompletion, Task, User.nickname)
            .join(User, col(User.id) == col(TaskCompletion.member_id))
            .outerjoin(Task, col(Task.id) == col(TaskCompletion.task_id))
            .where(User.family_id == family_id, TaskCompletion.in_task_family(family_id))
            .order_by(col(TaskCompletion.created_at).desc(), col(TaskCompletion.id).desc())
        )
        if member_id is not None:
            history = history.where(TaskCompletion.member_id == member_id)
    rows = db.exec(history.limit(limit))
    return [completion_payload(completion, task, name) for completion, task, name in rows]
