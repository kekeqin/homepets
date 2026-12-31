"""Calendar and event rules for personal goals. Callers hold the account lock on writes."""

import secrets
from collections.abc import Iterator
from datetime import UTC, date, datetime, timedelta
from typing import Any

from fastapi import HTTPException
from sqlalchemy import (
    ColumnElement,
    Date,
    Integer,
    and_,
    bindparam,
    case,
    func,
    or_,
    tuple_,
    update,
)
from sqlalchemy import select as sa_select
from sqlalchemy.orm import Mapped, aliased
from sqlmodel import Session, col, select

from app.core.time import as_utc
from app.models.personal import (
    CareEvent,
    CheckIn,
    Companion,
    DailyGoal,
    EnergyDay,
    GoalPlan,
    GoalProgress,
    Journey,
    PersonalProgress,
    PersonalVisit,
    PetDay,
)
from app.services import personal_catalog as catalog

HATCH_AT = 7
HATCHLINGS = ("团子兔", "团子鸡", "团子猫")
UNDO_WINDOW = timedelta(minutes=2)
ONE_DAY = timedelta(days=1)
PLAN_FIELDS = ("area", "period", "sort_order", "target")
SCHEDULE = ("title", "weekdays", "paused", "finished", "skipped_day", "deferred_until")


def profile(db: Session, uid: int, *, save: bool = True) -> PersonalProgress:
    """Initialize legacy streaks once from actual visit dates without counting a read."""
    row = db.get(PersonalProgress, uid)
    if row is not None:
        return row
    row = PersonalProgress(user_id=uid)
    visits = db.exec(
        select(col(PersonalVisit.day))
        .where(PersonalVisit.user_id == uid)
        .order_by(col(PersonalVisit.day).desc())
    )
    for day in visits:
        row.last_visit = row.last_visit or day
        if row.last_visit - timedelta(days=row.streak) != day:
            break
        row.streak += 1
    if save:
        db.add(row)
    return row


def streak(row: PersonalProgress, day: date) -> int:
    """Show the prior streak until a whole unpaused day has been missed."""
    return row.streak if row.paused or (row.last_visit and row.last_visit >= day - ONE_DAY) else 0


def visit(db: Session, uid: int, day: date, *, resume: bool = False) -> int:
    """Record a visible visit, ignoring duplicate and paused days."""
    row = None
    if db.get(Companion, uid):
        row = profile(db, uid)
        if row.paused and not resume:
            return row.streak
        if not row.last_visit or row.last_visit < day:
            row.streak = streak(row, day) + 1
            row.last_visit = day
        row.paused = False
    if not db.get(PersonalVisit, (uid, day)):
        db.add(PersonalVisit(user_id=uid, day=day))
    return row.streak if row else profile(db, uid, save=False).streak


def egg(row: PersonalProgress) -> dict[str, Any]:
    """Return the one persistent egg and its optional hatched companion."""
    return {
        "goal_id": row.egg_goal,
        "count": row.egg_count,
        "target": HATCH_AT,
        "pet": row.hatchling,
        "following": row.following,
    }


def _scheduled(goal: DailyGoal, day: date, checked_yesterday: bool) -> bool:
    # Older clients could postpone an occurrence another device had already finished.
    deferred = goal.deferred_until == day and not checked_yesterday
    return (
        not goal.paused
        and not goal.finished
        and goal.start_day <= day
        and goal.skipped_day != day
        and (deferred or not goal.weekdays or str(day.isoweekday()) in goal.weekdays)
    )


def scheduled_today(db: Session, goal: DailyGoal, day: date) -> bool:
    """Check one owned goal without loading other goals' check-ins."""
    checked_yesterday = (
        goal.deferred_until == day and db.get(CheckIn, (goal.id, day - ONE_DAY)) is not None
    )
    return _scheduled(goal, day, checked_yesterday)


def plan_at(db: Session, goal: DailyGoal, day: date) -> GoalPlan:
    """Look up the settings effective that day, including goals created by older clients."""
    assert goal.id is not None
    prior = db.exec(
        select(GoalPlan)
        .where(GoalPlan.goal_id == goal.id, GoalPlan.day <= day)
        .order_by(col(GoalPlan.day).desc())
        .limit(1)
    ).first()
    return prior or GoalPlan(
        goal_id=goal.id, day=goal.start_day, **{key: getattr(goal, key) for key in SCHEDULE}
    )


def _effective_goal(goal: DailyGoal, plan: GoalPlan | None) -> DailyGoal:
    """Read the whole schedule for one date without changing the latest saved goal."""
    if plan is None:
        return goal
    return goal.model_copy(update={key: getattr(plan, key) for key in SCHEDULE})


def _has_later_plan(db: Session, goal: DailyGoal, day: date) -> bool:
    return (
        db.exec(
            select(col(GoalPlan.day))
            .where(GoalPlan.goal_id == goal.id, GoalPlan.day > day)
            .limit(1)
        ).first()
        is not None
    )


def _action_plan(db: Session, goal: DailyGoal, day: date) -> GoalPlan:
    """Older writers update only DailyGoal, which remains authoritative on the latest date."""
    plan = plan_at(db, goal, day)
    if any(getattr(plan, key) != getattr(goal, key) for key in SCHEDULE) and not _has_later_plan(
        db, goal, day
    ):
        return plan.model_copy(update={key: getattr(goal, key) for key in SCHEDULE})
    return plan


def _snapshot(plan: GoalPlan, day: date) -> GoalProgress:
    return GoalProgress(
        goal_id=plan.goal_id, day=day, title=plan.title, area=plan.area, target=plan.target
    )


def progress_for_edit(db: Session, goal: DailyGoal, day: date) -> GoalProgress | None:
    """Freeze an old completion before its only copy of today's plan is overwritten."""
    record = db.get(GoalProgress, (goal.id, day))
    if record is None and db.get(CheckIn, (goal.id, day)) is not None:
        record = _snapshot(_action_plan(db, goal, day), day)
        # The pre-counter ledger always settled these check-ins under 日常.
        record.area = "日常"
        record.count = record.target
        db.add(record)
    return record


def preserve_legacy_plan(db: Session, goal: DailyGoal, day: date) -> None:
    """Capture an old goal's initial settings before the first upgraded write changes them."""
    if goal.start_day < day and db.get(GoalPlan, (goal.id, goal.start_day)) is None:
        db.add(plan_at(db, goal, goal.start_day))


def save_plan(
    db: Session, goal: DailyGoal, day: date, options: dict[str, Any] | None = None
) -> None:
    """Record schedule changes under the same lock as the legacy DailyGoal."""
    assert goal.id is not None
    if day < goal.start_day or _has_later_plan(db, goal, day):
        raise HTTPException(409, "目标日期已更新，请刷新后再试")
    plan = plan_at(db, goal, day)
    if plan.day != day:
        plan = GoalPlan(**{**plan.model_dump(), "day": day})
    for key in SCHEDULE:
        setattr(plan, key, getattr(goal, key))
    if options:
        for key in PLAN_FIELDS:
            if key in options:
                setattr(plan, key, options[key])
        if "focus" in options:
            if options["focus"]:
                # A second device may have backfilled today from a later time zone.
                counter = db.get(GoalProgress, (goal.id, day))
                if (
                    (counter is not None and counter.backfilled)
                    or not scheduled_today(db, goal, day)
                    or db.get(CheckIn, (goal.id, day)) is not None
                    or profile(db, goal.user_id, save=False).paused
                ):
                    raise HTTPException(422, "只有今天待做的小事才能设为今日重点")
                owned = select(DailyGoal.id).where(DailyGoal.user_id == goal.user_id)
                db.execute(
                    update(GoalPlan)
                    .where(col(GoalPlan.goal_id).in_(owned), col(GoalPlan.focus_day) == day)
                    .values(focus_day=None)
                )
            plan.focus_day = day if options["focus"] else None
    db.add(plan)


# Join only the active plan and the requested day's counter, independent of the number of goals.
_UID = bindparam("uid", type_=Integer)
_DAY = bindparam("day", type_=Date)
_PREVIOUS = aliased(CheckIn)
_PLAN_DAY = (
    select(func.max(GoalPlan.day))
    .where(col(GoalPlan.goal_id) == col(DailyGoal.id), col(GoalPlan.day) <= _DAY)
    .correlate(DailyGoal)
    .scalar_subquery()
)
_LATER_PLAN = (
    select(col(GoalPlan.day))
    .where(col(GoalPlan.goal_id) == col(DailyGoal.id), col(GoalPlan.day) > _DAY)
    .correlate(DailyGoal)
    .exists()
)
# The counter can return to its old value after an undo on another device.
# A revision derived from committed event receipts still moves forward.
_REVISIONS = (
    sa_select(col(CareEvent.goal_id), func.count().label("revision"))
    .where(
        col(CareEvent.user_id) == _UID,
        col(CareEvent.day) == _DAY,
        col(CareEvent.goal_id).is_not(None),
    )
    .group_by(col(CareEvent.goal_id))
    .subquery()
)
_GOALS = (
    sa_select(
        DailyGoal,
        col(CheckIn.goal_id),
        col(_PREVIOUS.goal_id),
        col(Companion.experience),
        GoalPlan,
        GoalProgress,
        func.coalesce(_REVISIONS.c.revision, 0),
        _LATER_PLAN,
    )
    .join_from(DailyGoal, Companion)
    .outerjoin(_REVISIONS, _REVISIONS.c.goal_id == col(DailyGoal.id))
    .outerjoin(
        GoalPlan, and_(col(GoalPlan.goal_id) == col(DailyGoal.id), col(GoalPlan.day) == _PLAN_DAY)
    )
    .outerjoin(
        GoalProgress,
        and_(col(GoalProgress.goal_id) == col(DailyGoal.id), col(GoalProgress.day) == _DAY),
    )
    .outerjoin(CheckIn, and_(col(CheckIn.goal_id) == col(DailyGoal.id), col(CheckIn.day) == _DAY))
    .outerjoin(
        _PREVIOUS,
        and_(
            col(_PREVIOUS.goal_id) == col(DailyGoal.id),
            col(_PREVIOUS.day) == bindparam("yesterday", type_=Date),
        ),
    )
    .where(col(DailyGoal.user_id) == _UID)
    .order_by(func.coalesce(GoalPlan.sort_order, 0), col(DailyGoal.id))
)
_HOME_GOALS = _GOALS.where(
    or_(
        case(
            (_LATER_PLAN, func.coalesce(GoalPlan.finished, DailyGoal.finished)),
            else_=col(DailyGoal.finished),
        ).is_(False),
        col(CheckIn.goal_id).is_not(None),
    )
)


def can_undo(record: GoalProgress | None) -> bool:
    """Only the latest still-unsettled action can be undone during its short window."""
    return bool(
        record
        and not record.backfilled
        and record.count
        and record.undo_until
        and as_utc(record.undo_until) >= datetime.now(UTC)
    )


def order_goals(db: Session, pet: Companion, day: date, ids: list[int]) -> None:
    """Reorder a visible group in its existing slots, with no partial writes on stale lists."""
    rows = db.execute(
        _HOME_GOALS, {"uid": pet.user_id, "day": day, "yesterday": day - ONE_DAY}
    ).all()
    selected = set(ids)
    visible = set()
    for original, today, yesterday, _, plan, record, _, later in rows:
        if record and record.backfilled:
            continue
        goal = _effective_goal(original, plan) if later else original
        if (today is not None and not (goal.finished and goal.weekdays)) or _scheduled(
            goal, day, yesterday is not None
        ):
            visible.add(goal.id)
    if len(selected) != len(ids) or not selected <= visible or profile(db, pet.user_id).paused:
        raise HTTPException(409, "清单已更新，请刷新后再排序")
    replacement = iter(ids)
    positions = {
        next(replacement) if goal.id in selected else goal.id: i
        for i, (goal, *_) in enumerate(rows)
    }
    for goal, _, _, _, plan, *_ in rows:
        order = positions[goal.id]
        if day < goal.start_day or (plan and plan.sort_order == order):
            continue
        if not plan:
            plan = GoalPlan(goal_id=goal.id, day=day, **{k: getattr(goal, k) for k in SCHEDULE})
        elif plan.day != day:
            plan = GoalPlan(**{**plan.model_dump(), "day": day})
        plan.sort_order = order
        db.add(plan)


def goal_views(
    db: Session,
    pet: Companion,
    day: date,
    *,
    history: bool = False,
    paused: bool = False,
) -> tuple[list[dict[str, Any]], int]:
    """Read experience, historical settings and check-ins in a single snapshot."""
    params = {"uid": pet.user_id, "day": day, "yesterday": day - ONE_DAY}
    rows = db.execute(_GOALS if history else _HOME_GOALS, params=params).all()
    goals = []
    for original, today, yesterday, _, plan, record, revision, later in rows:
        goal = _effective_goal(original, plan) if history or later else original
        backfilled = bool(record and record.backfilled)
        done = today is not None or (history and backfilled)
        scheduled = _scheduled(goal, day, yesterday is not None)
        # Finishing a one-off would overwrite a newer schedule. The write endpoint
        # disallows it, so don't offer it as today's action on an older device.
        if not history and later and not goal.weekdays:
            scheduled = False
        skipped = goal.skipped_day == day
        if history and not (done or scheduled or skipped or (record and record.count)):
            continue
        target = plan.target if plan else 1
        if record and (history or not backfilled):
            target = record.target
        recorded = {}
        area = plan.area if plan else "日常"
        if today is not None and not record:
            if history:
                area = "日常"
            elif area != "日常":
                recorded = {"recorded_title": goal.title, "recorded_area": "日常"}
        if (
            not history
            and record
            and (record.count or backfilled)
            and (record.title != goal.title or record.area != area)
        ):
            # A rename affects the plan, not the first check-in used for rewards.
            recorded = {"recorded_title": record.title, "recorded_area": record.area}
        goals.append(
            {
                **goal.model_dump(),
                **recorded,
                "can_bind_egg": bool(
                    original.weekdays
                    and original.start_day <= day
                    and not original.finished
                    and not original.paused
                ),
                "title": record.title if history and record else goal.title,
                "area": record.area if history and record else area,
                "period": plan.period if plan else "anytime",
                "focus": bool(plan and plan.focus_day == day and not backfilled),
                "sort_order": plan.sort_order if plan else 0,
                "target": target,
                "count": target if done else (record.count if record and not backfilled else 0),
                "revision": revision,
                "can_undo": not history and can_undo(record),
                "skipped": skipped,
                "backfilled": backfilled,
                "done": done,
                "visible": not paused and (done or (scheduled and not backfilled)),
            }
        )
    return goals, rows[0][3] if rows else pet.experience


def backfill(db: Session, goal: DailyGoal, day: date, today: date) -> None:
    """Record a missed day for history only. Never insert a CheckIn or advance the egg."""
    assert goal.id is not None
    if day >= today or day < goal.start_day:
        raise HTTPException(409, "只能补记目标开始后已经过去的日子")
    if db.get(CheckIn, (goal.id, day)):
        return
    record = db.get(GoalProgress, (goal.id, day))
    if record and record.backfilled:
        return
    plan = plan_at(db, goal, day)
    past = _effective_goal(goal, plan)
    partial = record and 0 < record.count < record.target
    if not partial and not scheduled_today(db, past, day) and past.skipped_day != day:
        raise HTTPException(409, "那一天没有安排这件小事")
    record = record or _snapshot(plan, day)
    record.backfilled = True
    record.undo_until = None
    db.add(record)


def record_event(
    db: Session,
    uid: int,
    day: date,
    event_id: str,
    kind: str,
    goal_id: int | None,
    *,
    expected_revision: int | None = None,
) -> bool:
    """De-duplicate even retries made after undo, and reject conflicting uses of an ID."""
    prior = db.get(CareEvent, (uid, event_id))
    if prior:
        if (prior.day, prior.kind, prior.goal_id) != (day, kind, goal_id):
            raise HTTPException(409, "这次操作已记录，请刷新后再试")
        return False
    if expected_revision is not None and goal_id is not None:
        revision = db.exec(
            select(func.count())
            .select_from(CareEvent)
            .where(CareEvent.user_id == uid, CareEvent.day == day, CareEvent.goal_id == goal_id)
        ).one()
        if revision != expected_revision:
            raise HTTPException(409, "小事的进度刚刚变了，请核对后再试")
    db.add(CareEvent(user_id=uid, submission_id=event_id, day=day, kind=kind, goal_id=goal_id))
    return True


def _energy_target(uid: int, day: date | Mapped[date]) -> ColumnElement[int]:
    """The first journey day and any earlier energy days use the introductory threshold."""
    earlier_trip = select(Journey.id).where(Journey.user_id == uid, col(Journey.day) < day).exists()
    gentle = (
        select(col(PetDay.day))
        .where(PetDay.user_id == uid, PetDay.day == day, col(PetDay.gentle).is_(True))
        .exists()
    )
    return case((or_(~earlier_trip, gentle), catalog.GENTLE_GOALS), else_=catalog.NORMAL_GOALS)


def update_energy(db: Session, uid: int, day: date) -> None:
    """Keep monthly participation in step with actual full-energy days, including gentle days."""
    earned = db.get(EnergyDay, (uid, day))
    if not earned and not profile(db, uid).monthly_enabled:
        return
    count, needed = db.exec(
        select(func.count(), _energy_target(uid, day))
        .select_from(CheckIn)
        .join(DailyGoal)
        .where(DailyGoal.user_id == uid, CheckIn.day == day)
    ).one()
    if count >= needed and not earned:
        db.add(EnergyDay(user_id=uid, day=day))
    elif count < needed and earned:
        db.delete(earned)


_COMPLETIONS = (
    sa_select(col(CheckIn.goal_id), col(CheckIn.day))
    .join_from(CheckIn, DailyGoal)
    .outerjoin(
        GoalProgress,
        and_(
            col(GoalProgress.goal_id) == col(CheckIn.goal_id),
            col(GoalProgress.day) == col(CheckIn.day),
        ),
    )
)
# Recover the title on the check-in date. Legacy awards were always issued under
# 日常, even if a different plan area was selected after the reward was paid.
_LEGACY_PLAN_DAY = (
    select(func.max(GoalPlan.day))
    .where(col(GoalPlan.goal_id) == col(CheckIn.goal_id), col(GoalPlan.day) <= col(CheckIn.day))
    .correlate(CheckIn)
    .scalar_subquery()
)
_WEEKLY_COMPLETIONS = _COMPLETIONS.outerjoin(
    GoalPlan,
    and_(
        col(GoalProgress.goal_id).is_(None),
        col(GoalPlan.goal_id) == col(CheckIn.goal_id),
        col(GoalPlan.day) == _LEGACY_PLAN_DAY,
    ),
)


def _completed_area() -> ColumnElement[str]:
    return func.coalesce(GoalProgress.area, "日常")


def completed_goals(
    db: Session, uid: int, start: date, end: date
) -> Iterator[tuple[date, str, str]]:
    """Yield the original date, area and title of each rewarded completion."""
    rows = db.execute(
        _WEEKLY_COMPLETIONS.add_columns(
            _completed_area(), func.coalesce(GoalProgress.title, GoalPlan.title, DailyGoal.title)
        )
        .where(col(DailyGoal.user_id) == uid, col(CheckIn.day).between(start, end))
        .order_by(col(CheckIn.day), col(CheckIn.goal_id))
    )
    for _, day, area, title in rows:
        yield day, area, title


def settle(
    db: Session,
    uid: int,
    start: date,
    end: date,
    *,
    needed: int,
    area: str | None = None,
    monthly: bool = False,
) -> None:
    """Lock only the qualifying check-ins needed for this reward or departure."""
    # Legacy check-ins have no counter. Count them and settled records first, then
    # take the oldest remaining completions so recent unrelated actions stay undoable.
    order = (
        col(GoalProgress.undo_until).asc().nulls_first(),
        col(CheckIn.day),
        col(CheckIn.goal_id),
    )
    candidates = _COMPLETIONS
    if area is not None:
        candidates = _WEEKLY_COMPLETIONS.where(_completed_area() == area)
    candidates = candidates.where(
        col(DailyGoal.user_id) == uid, col(CheckIn.day).between(start, end)
    )
    if monthly:
        earned = (
            select(col(EnergyDay.day))
            .where(EnergyDay.user_id == uid, col(EnergyDay.day).between(start, end))
            .order_by(col(EnergyDay.day))
            .limit(needed)
        )
        # Each milestone consumes days, each of which has its own energy threshold.
        ranked = (
            candidates.where(col(CheckIn.day).in_(earned))
            .add_columns(
                func.row_number().over(partition_by=col(CheckIn.day), order_by=order).label("rank"),
                _energy_target(uid, col(CheckIn.day)).label("target"),
            )
            .subquery()
        )
        used = sa_select(ranked.c.goal_id, ranked.c.day).where(ranked.c.rank <= ranked.c.target)
    else:
        used = candidates.order_by(*order).limit(needed)
    db.execute(
        update(GoalProgress)
        .where(
            tuple_(col(GoalProgress.goal_id), col(GoalProgress.day)).in_(used),
            col(GoalProgress.undo_until).is_not(None),
        )
        .values(undo_until=None)
    )


def check_in(
    db: Session,
    pet: Companion,
    goal: DailyGoal,
    day: date,
    *,
    has_event: bool,
) -> GoalProgress | None:
    """Return the advanced counter, or None when this goal was already completed."""
    assert goal.id is not None
    if db.get(CheckIn, (goal.id, day)):
        return None
    row = profile(db, pet.user_id)
    plan = _action_plan(db, goal, day)
    if not plan.weekdays and _has_later_plan(db, goal, day):
        raise HTTPException(409, "目标日期已更新，请刷新后再试")
    if row.paused or not scheduled_today(db, _effective_goal(goal, plan), day):
        raise HTTPException(409, "这个目标今天未安排")
    record = db.get(GoalProgress, (goal.id, day))
    if not record:
        record = _snapshot(plan, day)
        db.add(record)
    if record.backfilled:
        raise HTTPException(409, "已补记的日期不能再次领取进度")
    if record.target > 1 and not has_event:
        raise HTTPException(422, "多次目标需要本次打卡编号")
    record.count += 1
    record.undo_until = datetime.now(UTC) + UNDO_WINDOW
    if record.count < record.target:
        return record
    db.add(CheckIn(goal_id=goal.id, day=day))
    pet.experience += 1
    if not plan.weekdays:
        preserve_legacy_plan(db, goal, day)
        goal.finished = True
        save_plan(db, goal, day)
    if plan.weekdays and row.egg_goal == goal.id and not row.hatchling:
        record.egg_credit = True
        row.egg_count += 1
        if row.egg_count == HATCH_AT:
            row.hatchling = secrets.choice(HATCHLINGS)
            row.egg_goal = None
            # An egg may have gained several credits today through rebinding.
            owned = select(DailyGoal.id).where(DailyGoal.user_id == pet.user_id)
            db.execute(
                update(GoalProgress)
                .where(
                    col(GoalProgress.goal_id).in_(owned),
                    col(GoalProgress.egg_credit).is_(True),
                    col(GoalProgress.undo_until).is_not(None),
                )
                .values(undo_until=None)
            )
    update_energy(db, pet.user_id, day)
    return record


def undo(db: Session, pet: Companion, goal: DailyGoal, day: date) -> None:
    """Undo an unsettled recent counter increment, returning all dependent progress together."""
    record = db.get(GoalProgress, (goal.id, day))
    if not record or not can_undo(record):
        raise HTTPException(409, "只能在两分钟内撤销尚未结算的打卡")
    row = profile(db, pet.user_id)
    if record.egg_credit and row.hatchling:
        raise HTTPException(409, "小伙伴已孵化，不能撤销这次打卡")
    record.count -= 1
    record.undo_until = None
    if not record.count:
        db.delete(record)
    check = db.get(CheckIn, (goal.id, day))
    if check:
        db.delete(check)
        pet.experience -= 1
        if not _action_plan(db, goal, day).weekdays:
            goal.finished = False
            save_plan(db, goal, day)
        if record.egg_credit:
            record.egg_credit = False
            row.egg_count -= 1
        update_energy(db, pet.user_id, day)
