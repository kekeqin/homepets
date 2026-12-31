"""Read family tasks and their completion history within the caller's scope."""

from datetime import UTC, datetime, timedelta, timezone
from functools import cache

from sqlalchemy import ARRAY, DateTime, Integer, any_, bindparam, cast, func, true, update
from sqlalchemy import select as sa_select
from sqlalchemy.orm import aliased
from sqlmodel import Session, col, select
from sqlmodel.sql.expression import Select

from app.core.time import as_utc
from app.models.task import Task, TaskCompletion
from app.models.user import User
from app.schemas.task import RecentCompletion, TaskListItemResponse

LOCAL_DAY_ZONE = timezone(timedelta(hours=8), name="Asia/Shanghai")
TASK_COMPLETION_RESET_WINDOW = timedelta(hours=4)


# Only the scope and dialect vary. Bind all identifiers and dates at execution.
_FAMILY = bindparam("family", type_=Integer)
_MEMBER = bindparam("member", type_=Integer)


@cache
def _activity_query(member_only: bool, postgres: bool) -> Select[tuple[Task, datetime]]:
    # The weekly flag only needs the latest approved completion. The correlated
    # lookup stops at the first matching timestamp for each active task.
    latest = select(TaskCompletion.created_at).where(
        col(TaskCompletion.task_id) == col(Task.id),
        TaskCompletion.status == "approved",
        TaskCompletion.created_at >= bindparam("cutoff", type_=DateTime),
    )
    if member_only:
        latest = latest.where(TaskCompletion.member_id == _MEMBER)
    elif postgres:
        # Materialize the small household once. A semi-join can otherwise sort
        # every check-in per task before finding its most recent timestamp.
        household = (
            select(func.array_agg(User.id)).where(User.family_id == _FAMILY).scalar_subquery()
        )
        latest = latest.where(
            col(TaskCompletion.member_id) == any_(cast(household, ARRAY(Integer)))
        )
    else:
        members = select(User.id).where(User.family_id == _FAMILY)
        latest = latest.where(col(TaskCompletion.member_id).in_(members))
    last_time = latest.order_by(col(TaskCompletion.created_at).desc()).limit(1).scalar_subquery()
    return (
        select(Task, last_time)
        .where(Task.family_id == _FAMILY, Task.is_active)
        .order_by(col(Task.created_at).desc(), col(Task.id).desc())
    )


def active_tasks(
    db: Session, family_id: int, *, member_id: int | None, now: datetime
) -> list[TaskListItemResponse]:
    """Return visible tasks with independent rolling and Shanghai calendar-week flags."""
    now = as_utc(now)
    local_now = now.astimezone(LOCAL_DAY_ZONE)
    midnight = local_now.replace(hour=0, minute=0, second=0, microsecond=0)
    week_start = (midnight - timedelta(days=local_now.weekday())).astimezone(UTC)
    query = _activity_query(member_id is not None, db.get_bind().dialect.name == "postgresql")
    params = {"family": family_id, "member": member_id, "cutoff": week_start}
    tasks: dict[int, TaskListItemResponse] = {}
    for task, timestamp in db.exec(query, params=params):
        item = TaskListItemResponse.model_validate(task, from_attributes=True)
        if timestamp is not None:
            item.completed_this_week = as_utc(timestamp) >= week_start
        tasks[item.id] = item

    for task_id, recent in recent_task_counts(
        db, family_id, task_ids=list(tasks), member_id=member_id, now=now
    ):
        item = tasks[task_id]
        item.recent_completions.append(recent)
        item.completed_today = True
        item.status = "completed"
    return list(tasks.values())


def recent_task_counts(
    db: Session, family_id: int, *, task_ids: list[int], member_id: int | None, now: datetime
) -> list[tuple[int, RecentCompletion]]:
    """Count approved check-ins per current member for the given family's visible tasks."""
    if not task_ids:
        return []
    entry = TaskCompletion
    query = (
        sa_select(
            col(entry.task_id),
            col(entry.member_id),
            func.count(),
            func.max(entry.id),
            func.min(entry.created_at),
        )
        .join(User, col(User.id) == col(entry.member_id))
        .where(
            col(entry.task_id).in_(task_ids),
            col(entry.status) == "approved",
            col(entry.created_at) >= now - TASK_COMPLETION_RESET_WINDOW,
            col(User.family_id) == family_id,
        )
        .group_by(col(entry.task_id), col(entry.member_id))
        .order_by(func.max(entry.id).desc())
    )
    if member_id is not None:
        query = query.where(col(entry.member_id) == member_id)
    return [
        (
            task_id,
            RecentCompletion(
                member_id=uid,
                count=count,
                latest_id=latest,
                expires_at=as_utc(oldest) + TASK_COMPLETION_RESET_WINDOW,
            ),
        )
        for task_id, uid, count, latest, oldest in db.connection().execute(query)
        if latest is not None
    ]


def find_submission(
    db: Session, task_id: int, member_id: int, submission_id: str
) -> TaskCompletion | None:
    """Resolve the exact submission, independently of the four-hour display window."""
    return db.exec(
        select(TaskCompletion).where(
            TaskCompletion.task_id == task_id,
            TaskCompletion.member_id == member_id,
            TaskCompletion.submission_id == submission_id,
        )
    ).first()


_PRESERVE_HISTORY = (
    update(TaskCompletion)
    .where(
        col(TaskCompletion.task_id) == bindparam("edited_id"),
        col(TaskCompletion.title_snapshot).is_(None)
        | col(TaskCompletion.points_snapshot).is_(None),
    )
    .values(
        title_snapshot=func.coalesce(TaskCompletion.title_snapshot, bindparam("old_title")),
        points_snapshot=func.coalesce(TaskCompletion.points_snapshot, bindparam("old_points")),
    )
)


def preserve_task_history(db: Session, task: Task) -> None:
    """Fill missing values from the locked task before an edit changes its rewards."""
    db.exec(
        _PRESERVE_HISTORY,
        params={"edited_id": task.id, "old_title": task.title, "old_points": task.points},
    )


def completion_payload(
    completion: TaskCompletion, task: Task | None, nickname: str
) -> dict[str, object]:
    """Prefer the title and points recorded when the task was completed."""
    return {
        "id": completion.id,
        "task_id": completion.task_id,
        "member_id": completion.member_id,
        "status": completion.status,
        "created_at": as_utc(completion.created_at),
        "reviewed_at": as_utc(completion.reviewed_at) if completion.reviewed_at else None,
        "task_title": completion.recorded_title(task),
        "task_points": completion.recorded_points(task),
        "task_is_active": task.is_active if task else False,
        "member_nickname": nickname,
    }


@cache
def _history_query(member_only: bool, postgres: bool) -> Select[tuple[TaskCompletion, Task, str]]:
    """Reuse statement shapes only, with fresh household, member and limit on every call."""
    limit = bindparam("count", type_=Integer)
    newest = (col(TaskCompletion.created_at).desc(), col(TaskCompletion.id).desc())
    scoped = (
        select(TaskCompletion, Task, User.nickname)
        .outerjoin(Task, col(Task.id) == col(TaskCompletion.task_id))
        .where(
            col(TaskCompletion.member_id) == col(User.id),
            TaskCompletion.in_task_family(_FAMILY),
        )
        .order_by(*newest)
        .correlate(User)
    )
    if member_only:
        history = scoped.where(User.family_id == _FAMILY, TaskCompletion.member_id == _MEMBER)
    elif postgres:
        per_member = scoped.limit(limit).lateral()
        completion = aliased(TaskCompletion, per_member)
        history = (
            select(completion, aliased(Task, per_member), User.nickname)
            .select_from(User)
            .join(per_member, true())
            .where(User.family_id == _FAMILY)
            .order_by(col(completion.created_at).desc(), col(completion.id).desc())
        )
    else:
        # SQLite lacks LATERAL. Look up only the first N eligible keys per member
        # before merging them. A member's (N+1)th row cannot enter the top N.
        keys = scoped.with_only_columns(col(TaskCompletion.id)).limit(limit)
        history = (
            select(TaskCompletion, Task, User.nickname)
            .select_from(User)
            .join(TaskCompletion, col(TaskCompletion.id).in_(keys))
            .outerjoin(Task, col(Task.id) == col(TaskCompletion.task_id))
            .where(User.family_id == _FAMILY)
            .order_by(*newest)
        )
    return history.limit(limit)


def recent_completions(
    db: Session, family_id: int, *, member_id: int | None, limit: int = 20
) -> list[dict[str, object]]:
    """Apply family and optional member filters before limiting the history."""
    if limit <= 0:
        return []
    query = _history_query(member_id is not None, db.get_bind().dialect.name == "postgresql")
    rows = db.exec(query, params={"family": family_id, "member": member_id, "count": limit})
    return [completion_payload(completion, task, name) for completion, task, name in rows]
