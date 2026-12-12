"""Personal-space calendar, ownership and story settlement."""

from datetime import UTC, date, datetime, timedelta, timezone
from typing import Any

from fastapi import HTTPException
from sqlalchemy import and_, delete, func, or_, update
from sqlalchemy.orm import aliased
from sqlalchemy.sql import Select
from sqlmodel import Session, col, select

from app.models.identity_sequence import reserve_existing_ids
from app.models.personal import (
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


def lock_account(db: Session, uid: int) -> None:
    """Serialize balance and daily changes across workers on SQLite and PostgreSQL."""
    locked_id = db.execute(
        update(User).where(col(User.id) == uid).values(points=User.points).returning(col(User.id))
    ).scalar_one_or_none()
    if locked_id is None:
        raise HTTPException(401, "账号已注销，请重新登录")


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


def _goal_views(db: Session, uid: int, day: date) -> list[dict[str, Any]]:
    """Read today's goals and their check-ins together, including completed one-offs."""
    previous = aliased(CheckIn)
    rows = db.exec(
        select(DailyGoal, CheckIn.goal_id, previous.goal_id)
        .outerjoin(
            CheckIn,
            and_(col(CheckIn.goal_id) == col(DailyGoal.id), col(CheckIn.day) == day),
        )
        .outerjoin(
            previous,
            and_(
                col(DailyGoal.deferred_until) == day,
                col(previous.goal_id) == col(DailyGoal.id),
                col(previous.day) == day - timedelta(days=1),
            ),
        )
        .where(
            DailyGoal.user_id == uid,
            or_(col(DailyGoal.finished).is_(False), col(CheckIn.goal_id).is_not(None)),
        )
        .order_by(col(DailyGoal.id))
    )
    return [
        {
            **goal.model_dump(),
            "done": today is not None,
            "visible": today is not None or _scheduled(goal, day, yesterday is not None),
        }
        for goal, today, yesterday in rows
    ]


def _star_total(uid: int) -> Select[tuple[int]]:
    return select(func.coalesce(func.sum(StarEntry.amount), 0)).where(StarEntry.user_id == uid)


def balance(db: Session, uid: int) -> int:
    return int(db.execute(_star_total(uid)).scalar_one())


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
                db.add(other)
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


def _companion_summary(
    db: Session, uid: int, day: date
) -> tuple[Companion, bool, Journey | None] | None:
    """Return one row per companion, even without a daily setting or answered story."""
    latest_answer = (
        select(Journey.id)
        .where(Journey.user_id == uid, col(Journey.answer).is_not(None))
        .order_by(col(Journey.id).desc())
        .limit(1)
        .correlate(None)
        .scalar_subquery()
    )
    summary = db.exec(
        select(Companion, PetDay.gentle, Journey)
        .select_from(Companion)
        .outerjoin(
            PetDay,
            and_(col(PetDay.user_id) == col(Companion.user_id), col(PetDay.day) == day),
        )
        .outerjoin(Journey, col(Journey.id) == latest_answer)
        .where(Companion.user_id == uid)
    ).one_or_none()
    if summary is None:
        return None
    pet, gentle, memory = summary
    return pet, bool(gentle), memory


def home(db: Session, user: User, day: date, journey_limit: int | None = None) -> dict[str, Any]:
    """Load today's personal space, including memories outside the requested journey page."""
    uid = user.account_id
    summary = _companion_summary(db, uid, day)
    if summary is None:
        return {"adopted": False, "starter_goals": catalog.TEMPLATES[:3]}
    pet, gentle, memory = summary
    goals = _goal_views(db, uid, day)
    page = journey_page(db, uid, limit=journey_limit)
    first_discoveries = (
        select(
            func.coalesce(
                func.min(Journey.id).filter(col(Journey.new_keepsake).is_(True)),
                func.min(Journey.id).filter(col(Journey.new_keepsake).is_(None)),
            )
        )
        .where(Journey.user_id == uid, col(Journey.answer).is_not(None))
        .group_by(col(Journey.story))
    )
    discoveries = db.exec(select(Journey).where(col(Journey.id).in_(first_discoveries))).all()
    # Read the ledger and items in one snapshot, including a companion with an empty wardrobe.
    wardrobe = db.exec(
        select(
            Companion.companion_id,
            _star_total(uid).scalar_subquery(),
            Possession.item,
            Possession.equipped,
        )
        .select_from(Companion)
        .outerjoin(Possession, col(Possession.user_id) == col(Companion.user_id))
        .where(Companion.user_id == uid)
    ).all()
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
        "experience": pet.experience,
        "day": day,
        "stars": wardrobe[0][1],
        "gentle": gentle,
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


def _departure_conditions(db: Session, uid: int, day: date, now: datetime) -> tuple[bool, bool]:
    """Check departure rules and return whether this is the first trip and a gentle day."""
    trips = select(Journey.id).where(Journey.user_id == uid)
    # Only the threshold matters. Stop after enough qualifying check-ins.
    checkins = (
        select(CheckIn.goal_id)
        .join(DailyGoal)
        .where(DailyGoal.user_id == uid, CheckIn.day == day)
        .limit(max(catalog.GENTLE_GOALS, catalog.NORMAL_GOALS))
        .subquery()
    )
    in_transit, has_trips, gentle, energy = db.exec(
        select(
            trips.where(Journey.returns_at > now).exists(),
            trips.exists(),
            select(PetDay.gentle).where(PetDay.user_id == uid, PetDay.day == day).scalar_subquery(),
            select(func.count()).select_from(checkins).scalar_subquery(),
        )
    ).one()
    if in_transit:
        raise HTTPException(409, "伙伴还在路上")
    first = not has_trips
    needed = catalog.GENTLE_GOALS if gentle or first else catalog.NORMAL_GOALS
    if energy < needed:
        raise HTTPException(409, "再完成一件小事，就离出发更近了")
    return first, bool(gentle)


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
    first, gentle = _departure_conditions(db, uid, day, now)
    if place and not premium(db, user):
        raise HTTPException(403, "这个地点需要主题会员")
    count = db.exec(
        select(func.count())
        .select_from(Journey)
        .where(
            Journey.user_id == uid, Journey.story >= place * 14, Journey.story < (place + 1) * 14
        )
    ).one()
    index = count % 14
    trip = Journey(
        user_id=uid,
        day=day,
        story=place * 14 + index,
        returns_at=now + timedelta(minutes=0 if first else catalog.TRAVEL_MINUTES),
        stars=catalog.GENTLE_STARS if gentle else catalog.NORMAL_STARS,
    )
    db.add(trip)
    db.commit()
    db.refresh(trip)
    return trip


def respond(db: Session, uid: int, trip_id: int, answer: int, day: date) -> Journey:
    trip = db.get(Journey, trip_id)
    if not trip or trip.user_id != uid:
        raise HTTPException(404, "没有找到这段旅行")
    if as_utc(trip.returns_at) > datetime.now(UTC):
        raise HTTPException(409, "伙伴还在路上")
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
    db.add(trip)
    db.commit()
    return trip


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
