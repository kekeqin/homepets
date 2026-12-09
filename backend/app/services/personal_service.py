"""Personal-space calendar, ownership and story settlement."""

from collections.abc import Sequence
from datetime import UTC, date, datetime, timedelta, timezone
from typing import Any

from fastapi import HTTPException
from sqlalchemy import delete, func, or_, update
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


def completed(db: Session, uid: int, day: date) -> set[int]:
    return set(
        db.exec(
            select(CheckIn.goal_id)
            .join(DailyGoal)
            .where(DailyGoal.user_id == uid, CheckIn.day == day)
        ).all()
    )


def scheduled_goal_ids(db: Session, uid: int, day: date, goals: Sequence[DailyGoal]) -> set[int]:
    """Combine the regular schedule with legitimate one-day postponements."""
    deferred = {g.id for g in goals if g.deferred_until == day}
    if deferred:
        # Older clients could postpone an occurrence another device had already finished.
        deferred.difference_update(completed(db, uid, day - timedelta(days=1)))
    weekday = str(day.isoweekday())
    return {
        goal.id
        for goal in goals
        if goal.id is not None
        and not goal.paused
        and not goal.finished
        and goal.start_day <= day
        and goal.skipped_day != day
        and (goal.id in deferred or not goal.weekdays or weekday in goal.weekdays)
    }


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


def home(db: Session, user: User, day: date, journey_limit: int | None = None) -> dict[str, Any]:
    uid = user.account_id
    pet = db.get(Companion, uid)
    if not pet:
        return {"adopted": False, "starter_goals": catalog.TEMPLATES[:3]}
    done = completed(db, uid, day)
    daily = db.get(PetDay, (uid, day))
    goals = db.exec(
        select(DailyGoal)
        .where(
            DailyGoal.user_id == uid,
            or_(col(DailyGoal.finished).is_(False), col(DailyGoal.id).in_(done)),
        )
        .order_by(col(DailyGoal.id))
    ).all()
    visible = done | scheduled_goal_ids(db, uid, day, goals)
    page = journey_page(db, uid, limit=journey_limit)
    answered = select(Journey).where(Journey.user_id == uid, col(Journey.answer).is_not(None))
    memory = db.exec(answered.order_by(col(Journey.id).desc()).limit(1)).first()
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
        select(Companion.companion_id, _star_total(uid).scalar_subquery(), Possession)
        .select_from(Companion)
        .outerjoin(Possession, col(Possession.user_id) == col(Companion.user_id))
        .where(Companion.user_id == uid)
    ).all()
    if not wardrobe:
        return {"adopted": False}
    if wardrobe[0][0] != pet.companion_id:
        raise HTTPException(409, "个人空间已更换，请回到首页刷新")
    owned = [item for _, _, item in wardrobe if item is not None]
    equipped = {i.item for i in owned if i.equipped}
    keepsake_memory = next((j for j in discoveries if f"find_{j.story}" in equipped), None)
    gentle = bool(daily and daily.gentle)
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
        "energy": len(done),
        "needed": 1 if gentle or not page["journeys"] else catalog.NORMAL_GOALS,
        "premium": premium(db, user),
        "templates": catalog.TEMPLATES,
        "places": catalog.PLACES,
        "goals": [
            {**g.model_dump(), "done": g.id in done, "visible": g.id in visible} for g in goals
        ],
        **page,
        "last_memory": travel_view(memory, now) if memory else None,
        "keepsake_memory": travel_view(keepsake_memory, now) if keepsake_memory else None,
        "discoveries": {
            f"find_{j.story}": {"id": j.id, "day": j.day, "place": catalog.PLACES[j.story // 14]}
            for j in discoveries
        },
        "owned": [i.item for i in owned],
        "equipped": sorted(equipped),
        "shop": [
            {"id": key, "title": v[0], "slot": v[1], "price": v[2], "premium": v[3]}
            for key, v in catalog.SHOP.items()
        ],
    }


def start_trip(db: Session, user: User, day: date, place: int) -> Journey:
    uid = user.account_id
    trips = select(Journey).where(Journey.user_id == uid)
    existing = db.exec(trips.where(Journey.day == day)).first()
    if existing is not None:
        if existing.story // 14 != place:
            raise HTTPException(409, "今天已经为伙伴选择了其他目的地")
        return existing
    now = datetime.now(UTC)
    if db.exec(trips.where(Journey.returns_at > now).limit(1)).first() is not None:
        raise HTTPException(409, "伙伴还在路上")
    first = db.exec(trips.limit(1)).first() is None
    daily = db.get(PetDay, (uid, day))
    gentle = bool(daily and daily.gentle)
    needed = catalog.GENTLE_GOALS if gentle or first else catalog.NORMAL_GOALS
    if len(completed(db, uid, day)) < needed:
        raise HTTPException(409, "再完成一件小事，就离出发更近了")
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
