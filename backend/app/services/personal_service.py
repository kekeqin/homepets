"""Personal-space calendar, ownership and story settlement."""

from datetime import UTC, date, datetime, timedelta, timezone
from typing import Any

from fastapi import HTTPException
from sqlalchemy import Date, Integer, and_, bindparam, delete, func, or_
from sqlalchemy.orm import aliased
from sqlmodel import Session, col, select

from app.core.database import commit_snapshot
from app.models.identity_sequence import reserve_existing_ids
from app.models.personal import (
    DISCOVERY_ROWS,
    CheckIn,
    Companion,
    DailyGoal,
    Journey,
    MoodEntry,
    MoodSubmission,
    PersonalVisit,
    PetDay,
    Possession,
    StarEntry,
)
from app.models.user import User
from app.services import personal_catalog as catalog
from app.services.subscription_service import as_utc, calculate_status, ensure_subscription_for_user


def companion(db: Session, uid: int) -> Companion:
    pet = db.get(Companion, uid)
    if pet is None:
        raise HTTPException(409, "请先领养你的伙伴")
    return pet


def local_day(offset: int) -> date:
    return datetime.now(timezone(timedelta(minutes=offset))).date()


def premium(db: Session, user: User) -> bool:
    return calculate_status(ensure_subscription_for_user(db, user)) in {
        "subscribed_active",
        "subscription_grace_period",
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
        goal.deferred_until == day
        and db.get(CheckIn, (goal.id, day - timedelta(days=1))) is not None
    )
    return _scheduled(goal, day, checked_yesterday)


# Reuse immutable statements on every home refresh. Only bound values vary by request.
_UID = bindparam("uid", type_=Integer)
_DAY = bindparam("day", type_=Date)
_PREVIOUS = aliased(CheckIn)
_GOALS = (
    select(DailyGoal, CheckIn.goal_id, _PREVIOUS.goal_id, Companion.experience)
    .join_from(DailyGoal, Companion)
    .outerjoin(CheckIn, and_(col(CheckIn.goal_id) == col(DailyGoal.id), col(CheckIn.day) == _DAY))
    .outerjoin(
        _PREVIOUS,
        and_(
            col(DailyGoal.deferred_until) == _DAY,
            col(_PREVIOUS.goal_id) == col(DailyGoal.id),
            col(_PREVIOUS.day) == bindparam("yesterday", type_=Date),
        ),
    )
    .where(
        col(DailyGoal.user_id) == _UID,
        or_(col(DailyGoal.finished).is_(False), col(CheckIn.goal_id).is_not(None)),
    )
    .order_by(col(DailyGoal.id))
)


def _goal_views(db: Session, pet: Companion, day: date) -> tuple[list[dict[str, Any]], int]:
    """Read experience and goals from the same snapshot in case another device just checked in."""
    params = {"uid": pet.user_id, "day": day, "yesterday": day - timedelta(days=1)}
    rows = db.exec(_GOALS, params=params).all()
    goals = [
        {
            **goal.model_dump(),
            "done": today is not None,
            "visible": today is not None or _scheduled(goal, day, yesterday is not None),
        }
        for goal, today, yesterday, _ in rows
    ]
    return goals, rows[0][3] if rows else pet.experience


_STAR_TOTAL = select(func.coalesce(func.sum(StarEntry.amount), 0)).where(
    col(StarEntry.user_id) == _UID
)


def balance(db: Session, uid: int) -> int:
    return int(db.execute(_STAR_TOTAL, {"uid": uid}).scalar_one())


def set_equipped(db: Session, owned: Possession, wear: bool) -> None:
    """Apply an owned item to its slot as part of the caller's locked transaction."""
    if wear:
        slot = catalog.SHOP[owned.item][1]
        for other in db.exec(
            select(Possession).where(Possession.user_id == owned.user_id, Possession.equipped)
        ):
            listing = catalog.SHOP.get(other.item)
            if listing and listing[1] == slot and other.item != owned.item:
                other.equipped = False
    owned.equipped = wear
    db.add(owned)


def travel_view(journey: Journey, now: datetime) -> dict[str, Any]:
    ready = as_utc(journey.returns_at) <= now
    story = catalog.STORIES[journey.story]
    return {
        "id": journey.id,
        "day": journey.day,
        "ready": ready,
        "read": journey.read_on is not None or journey.answer is not None,
        "returns_at": as_utc(journey.returns_at),
        "place": catalog.PLACES[journey.story // 14],
        "answer": journey.answer,
        "stars": journey.stars,
        "title": story.title if ready else "",
        "text": story.text if ready else "",
        "answers": list(story.answers) if ready else [],
        "companion_reply": story.replies[journey.answer]
        if ready and journey.answer is not None
        else None,
        "keepsake": f"find_{journey.story}" if ready else None,
        "new_keepsake": journey.new_keepsake if ready else None,
    }


def journey_page(
    db: Session, uid: int, *, limit: int | None, before: int | None = None, archived: bool = False
) -> dict[str, Any]:
    """Return a stable page of journeys, omitting journeys still in progress from the archive."""
    now = datetime.now(UTC)
    query = select(Journey).where(Journey.user_id == uid).order_by(col(Journey.id).desc())
    if archived:
        query = query.where(Journey.returns_at <= now)
    if before is not None:
        query = query.where(col(Journey.id) < before)
    if limit is not None:
        query = query.limit(limit + 1)
    trips = db.exec(query).all()
    more = limit is not None and len(trips) > limit
    views = [travel_view(trip, now) for trip in trips[:limit]]
    return {"journeys": views, "next_before": views[-1]["id"] if more else None}


_LATEST_ANSWER = (
    select(Journey.id)
    .where(col(Journey.user_id) == _UID, col(Journey.answer).is_not(None))
    .order_by(col(Journey.id).desc())
    .limit(1)
    .correlate(None)
    .scalar_subquery()
)
_SUMMARY = (
    select(Companion, PetDay.gentle, Journey)
    .select_from(Companion)
    .outerjoin(PetDay, and_(col(PetDay.user_id) == col(Companion.user_id), col(PetDay.day) == _DAY))
    .outerjoin(Journey, col(Journey.id) == _LATEST_ANSWER)
    .where(col(Companion.user_id) == _UID)
)
# Prefer an explicit award to the earliest legacy reply, even when stories were read late.
_AWARD_RANK = func.row_number().over(
    partition_by=col(Journey.story),
    order_by=(col(Journey.new_keepsake).desc().nulls_last(), col(Journey.id)),
)
_AWARDS = (
    select(Journey, _AWARD_RANK.label("rank"))
    .where(col(Journey.user_id) == _UID, DISCOVERY_ROWS)
    .subquery()
)
_DISCOVERIES = select(aliased(Journey, _AWARDS)).where(_AWARDS.c.rank == 1)
# The ledger and wardrobe must reflect the same purchase, even with an empty wardrobe.
_WARDROBE = (
    select(
        Companion.companion_id, _STAR_TOTAL.scalar_subquery(), Possession.item, Possession.equipped
    )
    .select_from(Companion)
    .outerjoin(Possession, col(Possession.user_id) == col(Companion.user_id))
    .where(col(Companion.user_id) == _UID)
)


def home(db: Session, user: User, day: date, journey_limit: int | None = None) -> dict[str, Any]:
    """Load today's personal space, including memories outside the requested journey page."""
    uid = user.account_id
    summary = db.exec(_SUMMARY, params={"uid": uid, "day": day}).one_or_none()
    if summary is None:
        return {"adopted": False, "starter_goals": catalog.TEMPLATES[:3]}
    pet, gentle, memory = summary
    goals, experience = _goal_views(db, pet, day)
    page = journey_page(db, uid, limit=journey_limit)
    discoveries = db.exec(_DISCOVERIES, params={"uid": uid}).all()
    wardrobe = db.exec(_WARDROBE, params={"uid": uid}).all()
    if not wardrobe:
        return {"adopted": False}
    if wardrobe[0][0] != pet.companion_id:
        raise HTTPException(409, "个人空间已更换，请回到首页刷新")
    owned = [item for _, _, item, _ in wardrobe if item is not None]
    equipped = {item for _, _, item, worn in wardrobe if worn}
    keepsake_memory = next((j for j in discoveries if f"find_{j.story}" in equipped), None)
    now = datetime.now(UTC)
    return {
        "adopted": True,
        "companion_id": pet.companion_id,
        "adopted_on": pet.adopted_on,
        "name": pet.name,
        "experience": experience,
        "day": day,
        "stars": wardrobe[0][1],
        "gentle": bool(gentle),
        "energy": sum(goal["done"] for goal in goals),
        "needed": catalog.GENTLE_GOALS if gentle or not page["journeys"] else catalog.NORMAL_GOALS,
        "templates": catalog.TEMPLATES,
        "places": catalog.PLACES,
        "goals": goals,
        **page,
        "last_memory": travel_view(memory, now) if memory else None,
        "keepsake_memory": travel_view(keepsake_memory, now) if keepsake_memory else None,
        "discoveries": {
            f"find_{j.story}": {"id": j.id, "day": j.day, "place": catalog.PLACES[j.story // 14]}
            for j in discoveries
        },
        "owned": owned,
        "equipped": sorted(equipped),
        "shop": [
            {"id": key, "title": v[0], "slot": v[1], "price": v[2], "premium": v[3]}
            for key, v in catalog.SHOP.items()
        ],
        # Initializing a missing subscription can commit and expire ORM instances.
        "premium": premium(db, user),
    }


def _departure_conditions(
    db: Session, uid: int, day: date, now: datetime, place: int
) -> tuple[bool, bool, int]:
    """Check departure rules and select the next story for this destination."""
    # Only the threshold matters. Stop after enough qualifying check-ins.
    checkins = (
        select(CheckIn.goal_id)
        .join(DailyGoal)
        .where(DailyGoal.user_id == uid, CheckIn.day == day)
        .limit(max(catalog.GENTLE_GOALS, catalog.NORMAL_GOALS))
        .subquery()
    )
    start = place * 14
    last_return, gentle, energy, visits = db.exec(
        select(
            select(func.max(Journey.returns_at)).where(Journey.user_id == uid).scalar_subquery(),
            select(PetDay.gentle).where(PetDay.user_id == uid, PetDay.day == day).scalar_subquery(),
            select(func.count()).select_from(checkins).scalar_subquery(),
            select(func.count())
            .select_from(Journey)
            .where(Journey.user_id == uid, Journey.story >= start, Journey.story < start + 14)
            .scalar_subquery(),
        )
    ).one()
    if last_return is not None and as_utc(last_return) > now:
        raise HTTPException(409, "伙伴还在路上")
    first = last_return is None
    needed = catalog.GENTLE_GOALS if gentle or first else catalog.NORMAL_GOALS
    if energy < needed:
        raise HTTPException(409, "再完成一件小事，就离出发更近了")
    return first, bool(gentle), start + visits % 14


def start_trip(db: Session, user: User, day: date, place: int) -> Journey:
    """Check eligibility and create a journey under the caller's account lock."""
    uid = user.account_id
    existing = db.exec(
        select(Journey).where(Journey.user_id == uid, Journey.day == day)
    ).one_or_none()
    if existing is not None:
        if existing.story // 14 != place:
            raise HTTPException(409, "今天已经为伙伴选择了其他目的地")
        return existing
    now = datetime.now(UTC)
    first, gentle, story = _departure_conditions(db, uid, day, now, place)
    if place and not premium(db, user):
        raise HTTPException(403, "这个地点需要主题会员")
    trip = Journey(
        user_id=uid,
        day=day,
        story=story,
        returns_at=now + timedelta(minutes=0 if first else catalog.TRAVEL_MINUTES),
        stars=catalog.GENTLE_STARS if gentle else catalog.NORMAL_STARS,
    )
    return commit_snapshot(db, trip)


def read_story(
    db: Session, uid: int, trip_id: int, day: date, answer: int | None = None
) -> Journey:
    """Mark a returned story as read and optionally settle its first reply once."""
    trip = db.get(Journey, trip_id)
    if not trip or trip.user_id != uid:
        raise HTTPException(404, "没有找到这段旅行")
    if as_utc(trip.returns_at) > datetime.now(UTC):
        raise HTTPException(409, "伙伴还在路上")
    if answer is None:
        if trip.read_on is not None:
            return trip
        trip.read_on = day
        return commit_snapshot(db, trip)
    if trip.answer is not None:
        if trip.answer != answer:
            raise HTTPException(409, "这段故事已经选过另一句回应了")
        return trip
    trip.read_on = trip.read_on or day
    trip.answer = answer
    item = f"find_{trip.story}"
    trip.new_keepsake = db.get(Possession, (uid, item)) is None
    if trip.new_keepsake:
        db.add(Possession(user_id=uid, item=item))
    db.add(StarEntry(user_id=uid, reference=f"journey/{trip_id}", amount=trip.stars))
    return commit_snapshot(db, trip)


def erase_space_rows(db: Session, uid: int) -> None:
    """Remove one personal space inside the caller's transaction."""
    for table in ("dailygoal", "journey", "moodentry"):
        reserve_existing_ids(db.connection(), table)
    goal_ids = select(DailyGoal.id).where(DailyGoal.user_id == uid)
    db.execute(delete(CheckIn).where(col(CheckIn.goal_id).in_(goal_ids)))
    for model in (
        DailyGoal,
        PersonalVisit,
        PetDay,
        Journey,
        StarEntry,
        Possession,
        MoodSubmission,
        MoodEntry,
        Companion,
    ):
        db.execute(delete(model).where(col(model.user_id) == uid))
