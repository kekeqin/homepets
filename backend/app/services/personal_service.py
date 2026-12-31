"""Personal-space calendar, ownership and story settlement."""

from datetime import UTC, date, datetime, timedelta, timezone
from typing import Any

from fastapi import HTTPException
from sqlalchemy import Date, Integer, and_, bindparam, delete, func
from sqlalchemy import select as sa_select
from sqlalchemy.orm import aliased
from sqlmodel import Session, col, select

from app.core.database import commit_snapshot
from app.models.identity_sequence import reserve_existing_ids
from app.models.personal import (
    DISCOVERY_ROWS,
    CareEvent,
    CheckIn,
    Companion,
    DailyGoal,
    EnergyDay,
    GoalPlan,
    GoalProgress,
    Journey,
    MoodEntry,
    MoodSubmission,
    PersonalProgress,
    PersonalVisit,
    PetDay,
    Possession,
    StarEntry,
)
from app.models.user import User
from app.services import personal_catalog as catalog
from app.services import personal_progress as progress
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


_UID = bindparam("uid", type_=Integer)
_DAY = bindparam("day", type_=Date)
_STAR_TOTAL = select(func.coalesce(func.sum(StarEntry.amount), 0)).where(
    col(StarEntry.user_id) == _UID
)


def balance(db: Session, uid: int) -> int:
    return int(db.execute(_STAR_TOTAL, {"uid": uid}).scalar_one())


def set_equipped(
    db: Session, owned: Possession, wear: bool, *, expected_keepsake: str | None = None
) -> None:
    """Apply an owned item to its slot as part of the caller's locked transaction."""
    if wear:
        slot = catalog.SHOP[owned.item][1]
        replaced = [
            other
            for other in db.exec(
                select(Possession).where(Possession.user_id == owned.user_id, Possession.equipped)
            )
            if (listing := catalog.SHOP.get(other.item))
            and listing[1] == slot
            and other.item != owned.item
        ]
        # An empty string means the story preview showed a vacant windowsill.
        # A retry after a lost acknowledgement can already be in place.
        if slot == "keepsake" and expected_keepsake is not None and not owned.equipped:
            previous = replaced[0].item if replaced else ""
            if expected_keepsake != previous:
                raise HTTPException(409, "窗边的纪念品已更换，请在背包里重新确认")
        for other in replaced:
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
    select(Companion, PetDay.gentle, Journey, PersonalProgress)
    .select_from(Companion)
    .outerjoin(PersonalProgress, col(PersonalProgress.user_id) == col(Companion.user_id))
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
    pet, gentle, memory, row = summary
    row = row or progress.profile(db, uid, save=False)
    goals, experience = progress.goal_views(db, pet, day, paused=row.paused)
    page = journey_page(db, uid, limit=journey_limit)
    discoveries = db.exec(_DISCOVERIES.order_by(_AWARDS.c.id.desc()), params={"uid": uid}).all()
    traits: dict[str, int] = {}
    preferences = []
    for discovery in discoveries:
        assert discovery.answer is not None
        story = catalog.STORIES[discovery.story]
        trait = catalog.STORY_TRAITS[discovery.story][discovery.answer]
        traits[trait] = traits.get(trait, 0) + 1
        preferences.append(f"{story.title} · {story.answers[discovery.answer]}")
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
        "coat": row.coat,
        "paused": row.paused,
        "visit_streak": progress.streak(row, day),
        "traits": traits,
        "preferences": preferences,
        "egg": progress.egg(row),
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
    last_return, gentle, energy, visits, paused = db.execute(
        sa_select(
            select(func.max(Journey.returns_at)).where(Journey.user_id == uid).scalar_subquery(),
            select(PetDay.gentle).where(PetDay.user_id == uid, PetDay.day == day).scalar_subquery(),
            select(func.count()).select_from(checkins).scalar_subquery(),
            select(func.count())
            .select_from(Journey)
            .where(Journey.user_id == uid, Journey.story >= start, Journey.story < start + 14)
            .scalar_subquery(),
            select(PersonalProgress.paused)
            .where(PersonalProgress.user_id == uid)
            .scalar_subquery(),
        )
    ).one()
    if paused:
        raise HTTPException(409, "恢复日常后再一起出发")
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
    progress.settle(
        db,
        uid,
        day,
        day,
        needed=catalog.GENTLE_GOALS if first or gentle else catalog.NORMAL_GOALS,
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
    from app.services.personal_social import erase_social

    erase_social(db, uid)
    for table in ("dailygoal", "journey", "moodentry"):
        reserve_existing_ids(db.connection(), table)
    goal_ids = select(DailyGoal.id).where(DailyGoal.user_id == uid)
    for record in (CheckIn, GoalProgress, GoalPlan):
        db.execute(delete(record).where(col(record.goal_id).in_(goal_ids)))
    for model in (
        PersonalProgress,
        CareEvent,
        EnergyDay,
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
