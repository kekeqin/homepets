from datetime import UTC, date, datetime, timedelta
from typing import Annotated, Any, Literal
from uuid import uuid4

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Response
from pydantic import BaseModel, Field, StringConstraints
from sqlalchemy import and_, delete, update
from sqlmodel import Session, col, select

from app.api.auth import ensure_admin_family
from app.core.config import settings
from app.core.dependencies import get_current_user, get_db
from app.core.security import decode_access_token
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
from app.services import personal_service as service
from app.services.subscription_service import as_utc, require_subscription_access

router = APIRouter(prefix="/api/personal", tags=["personal"])
Database = Annotated[Session, Depends(get_db)]
Offset = Annotated[int, Header(alias="X-Utc-Offset", ge=-720, le=840)]
JournalKey = Annotated[str | None, Header(alias="X-Journal-Space")]
Text = Annotated[str, StringConstraints(strip_whitespace=True, min_length=1)]


def personal_owner(user: Annotated[User, Depends(get_current_user)]) -> User:
    """Allow independently signed-in members to use their own personal space."""
    if user.role != "admin" and not (user.phone or user.apple_sub):
        raise HTTPException(403, "请使用独立账号打开个人空间")
    return user


Owner = Annotated[User, Depends(personal_owner)]


class GoalInput(BaseModel):
    title: Text = Field(max_length=100)
    weekdays: str = Field(default="", pattern=r"^[1-7]{0,7}$")

    def for_day(self, uid: int, day: date) -> DailyGoal:
        return DailyGoal(
            user_id=uid,
            title=self.title,
            weekdays="".join(sorted(set(self.weekdays))),
            start_day=day,
        )


class Adoption(BaseModel):
    name: Text = Field(max_length=24)
    first_goal: GoalInput | None = None


class CompanionName(BaseModel):
    name: Text = Field(max_length=24)
    previous_name: Text = Field(max_length=24)
    companion_id: str = Field(pattern=r"^[0-9a-f]{32}$")


class NewGoal(GoalInput):
    submission_id: str | None = Field(default=None, pattern=r"^[0-9a-f]{32}$")


class Departure(BaseModel):
    place: int = Field(default=0, ge=0, le=1)


class ResponseChoice(BaseModel):
    answer: int = Field(ge=0, le=1)


class Mood(BaseModel):
    mood: Text = Field(max_length=24)
    note: str = Field(default="", max_length=300)
    submission_id: str | None = Field(default=None, pattern=r"^[0-9a-f]{32}$")
    journal_key: str | None = Field(default=None, pattern=r"^[0-9a-f]{32}$")


CompanionId = Annotated[str | None, Header(alias="X-Companion-Id")]


def check_companion(db: Session, uid: int, expected: str | None) -> None:
    if expected is not None:
        pet = db.get(Companion, uid)
        if expected != (pet.companion_id if pet is not None else "unadopted"):
            raise HTTPException(409, "个人空间已更换，请回到首页刷新")


def locked(db: Database, user: Owner, companion_id: CompanionId = None) -> User:
    require_subscription_access(db, user)
    service.lock_account(db, user.account_id)
    check_companion(db, user.account_id, companion_id)
    return user


Writer = Annotated[User, Depends(locked)]


def action_day(
    offset: Offset = 480,
    expected: Annotated[date | None, Header(alias="X-Personal-Day")] = None,
) -> date:
    """Keep actions from an old home screen on the calendar day the user saw."""
    day = service.local_day(offset)
    if expected is not None and expected != day:
        raise HTTPException(409, "日期已更新，请查看今天的安排后再试")
    return day


ActionDay = Annotated[date, Depends(action_day)]


def private_owner(
    user: Owner, response: Response, x_journal_proof: str = Header(default="")
) -> User:
    response.headers["Cache-Control"] = "no-store"
    proof = decode_access_token(x_journal_proof)
    if not proof or proof.get("journal_owner") != str(user.account_id):
        raise HTTPException(403, "请重新验证身份")
    return user


Private = Annotated[User, Depends(private_owner)]


@router.get("")
def home(
    db: Database,
    user: Owner,
    offset: Offset = 480,
    journey_limit: Annotated[int | None, Query(ge=1, le=50)] = None,
) -> dict[str, Any]:
    return {
        **service.home(db, user, service.local_day(offset), journey_limit),
        "enrollment_open": settings.PERSONAL_ENROLLMENT_OPEN,
    }


@router.post("/visits")
def visit(db: Database, user: Writer, offset: Offset = 480) -> dict[str, bool]:
    """Count a visible personal space once on the user's local calendar day."""
    day = service.local_day(offset)
    if db.get(PersonalVisit, (user.account_id, day)) is None:
        db.add(PersonalVisit(user_id=user.account_id, day=day))
        db.commit()
    return {"ok": True}


@router.post("/family")
def create_family(db: Database, user: Writer) -> dict[str, int]:
    db.refresh(user)
    if user.role != "admin" and user.family_id is None:
        user.role = "admin"
        db.add(user)
    ensure_admin_family(db, user)
    if user.family_id is None:
        raise HTTPException(409, "家庭尚未创建")
    return {"family_id": user.family_id}


@router.post("/adopt")
def adopt(body: Adoption, db: Database, user: Writer, offset: Offset = 480) -> dict[str, bool]:
    if not db.get(Companion, user.account_id):
        if not settings.PERSONAL_ENROLLMENT_OPEN:
            raise HTTPException(503, "个人空间暂缓开放领养，请稍后再来")
        day = service.local_day(offset)
        if db.get(PersonalVisit, (user.account_id, day)) is None:
            db.add(PersonalVisit(user_id=user.account_id, day=day))
        db.add(Companion(user_id=user.account_id, name=body.name, adopted_on=day))
        if body.first_goal is not None:
            db.flush()
            db.add(body.first_goal.for_day(user.account_id, day))
        db.commit()
    return {"ok": True}


@router.put("/companion/name")
def rename_companion(body: CompanionName, db: Database, user: Writer) -> dict[str, str]:
    check_companion(db, user.account_id, body.companion_id)
    pet = service.companion(db, user.account_id)
    if pet.name != body.name:
        if pet.name != body.previous_name:
            raise HTTPException(409, "伙伴名字已在另一台设备上更改，请重新打开伙伴资料")
        pet.name = body.name
        db.add(pet)
        db.commit()
    return {"name": pet.name}


@router.post("/goals")
def add_goal(
    body: NewGoal,
    db: Database,
    user: Writer,
    offset: Offset = 480,
    companion_id: CompanionId = None,
) -> DailyGoal:
    service.companion(db, user.account_id)
    if body.submission_id is not None:
        if companion_id is None:
            raise HTTPException(422, "保存这份目标草稿需要对应的伙伴")
        previous = db.exec(
            select(DailyGoal).where(
                DailyGoal.user_id == user.account_id, DailyGoal.submission_id == body.submission_id
            )
        ).first()
        if previous is not None:
            return previous
    goal = body.for_day(user.account_id, service.local_day(offset))
    goal.submission_id = body.submission_id
    db.add(goal)
    db.commit()
    db.refresh(goal)
    return goal


def owned_goal(db: Session, uid: int, goal_id: int) -> DailyGoal:
    goal = db.get(DailyGoal, goal_id)
    if not goal or goal.user_id != uid:
        raise HTTPException(404, "没有找到这个目标")
    return goal


@router.put("/goals/{goal_id}")
def edit_goal(
    goal_id: int, body: GoalInput, db: Database, user: Writer, offset: Offset = 480
) -> dict[str, bool]:
    goal = owned_goal(db, user.account_id, goal_id)
    weekdays = "".join(sorted(set(body.weekdays)))
    if goal.finished:
        if (goal.title, goal.weekdays) == (body.title, weekdays):
            return {"ok": True}
        raise HTTPException(409, "这个目标已经结束")
    goal.title = body.title
    goal.weekdays = weekdays
    if not goal.weekdays and db.get(CheckIn, (goal_id, service.local_day(offset))) is not None:
        goal.finished = True
    db.add(goal)
    db.commit()
    return {"ok": True}


@router.post("/goals/{goal_id}/{action}")
def change_goal(
    goal_id: int,
    action: Literal["complete", "snooze", "pause", "resume", "retire"],
    db: Database,
    user: Writer,
    day: ActionDay,
) -> dict[str, bool | int]:
    goal = owned_goal(db, user.account_id, goal_id)
    result: dict[str, bool | int] = {"ok": True}
    if action == "complete":
        pet = service.companion(db, user.account_id)
        if db.get(CheckIn, (goal_id, day)):
            return {"ok": True, "credited": False, "experience": pet.experience}
        if not service.scheduled_today(db, goal, day):
            raise HTTPException(409, "这个目标今天未安排")
        pet.experience += 1
        result.update(credited=True, experience=pet.experience)
        db.add(pet)
        db.add(CheckIn(goal_id=goal_id, day=day))
        goal.finished = not bool(goal.weekdays)
    elif action == "retire":
        goal.finished = True
    elif goal.finished:
        raise HTTPException(409, "这个目标已经结束")
    elif action == "snooze":
        if db.get(CheckIn, (goal_id, day)):
            raise HTTPException(409, "今天已经完成这个目标")
        if (
            not goal.paused
            and goal.skipped_day == day
            and goal.deferred_until == day + timedelta(days=1)
        ):
            return {"ok": True}
        if not service.scheduled_today(db, goal, day):
            raise HTTPException(409, "这个目标今天未安排")
        goal.skipped_day = day
        goal.deferred_until = day + timedelta(days=1)
    else:
        goal.paused = action == "pause"
    db.add(goal)
    db.commit()
    return result


@router.post("/gentle")
def gentle(db: Database, user: Writer, day: ActionDay) -> dict[str, bool]:
    service.companion(db, user.account_id)
    current = db.get(PetDay, (user.account_id, day))
    if current and current.gentle:
        return {"ok": True}
    departed = db.exec(
        select(Journey.id).where(Journey.user_id == user.account_id, Journey.day == day)
    ).first()
    if departed is not None:
        raise HTTPException(409, "今天已经出发，明天可以再选轻松日")
    db.merge(PetDay(user_id=user.account_id, day=day, gentle=True))
    db.commit()
    return {"ok": True}


@router.get("/journeys")
def archive(
    db: Database,
    user: Owner,
    before: Annotated[int | None, Query(gt=0)] = None,
    limit: Annotated[int, Query(ge=1, le=50)] = 12,
) -> dict[str, Any]:
    return service.journey_page(db, user.account_id, limit=limit, before=before, archived=True)


@router.post("/journeys")
def depart(body: Departure, db: Database, user: Writer, day: ActionDay) -> dict[str, Any]:
    service.companion(db, user.account_id)
    trip = service.start_trip(db, user, day, body.place)
    return service.travel_view(trip, datetime.now(UTC))


@router.post("/journeys/{trip_id}/read")
def read_story(trip_id: int, db: Database, user: Writer, offset: Offset = 480) -> dict[str, Any]:
    journey = db.get(Journey, trip_id)
    if not journey or journey.user_id != user.account_id:
        raise HTTPException(404, "没有找到这段旅行")
    if as_utc(journey.returns_at) > datetime.now(UTC):
        raise HTTPException(409, "伙伴还在路上")
    if journey.read_on is None:
        journey.read_on = service.local_day(offset)
        db.add(journey)
        db.commit()
    return {"ok": True, **service.travel_view(journey, datetime.now(UTC))}


@router.post("/journeys/{trip_id}/respond")
def reply(
    trip_id: int, body: ResponseChoice, db: Database, user: Writer, offset: Offset = 480
) -> dict[str, Any]:
    trip = service.respond(db, user.account_id, trip_id, body.answer, service.local_day(offset))
    return {"ok": True, **service.travel_view(trip, datetime.now(UTC))}


@router.post("/redeem/{item}")
def redeem(item: str, db: Database, user: Writer, wear: bool = False) -> dict[str, bool]:
    service.companion(db, user.account_id)
    listing = catalog.SHOP.get(item)
    if not listing or listing[2] == 0:
        raise HTTPException(404, "这件物品来自旅行")
    owned = db.get(Possession, (user.account_id, item))
    if owned is not None:
        # A retried purchase must not undo a later outfit change on another device.
        return {"ok": True, "equipped": owned.equipped}
    if listing[3] and not service.premium(db, user):
        raise HTTPException(403, "这件装扮需要主题会员")
    if service.balance(db, user.account_id) < listing[2]:
        raise HTTPException(409, "星星还不够")
    db.add(StarEntry(user_id=user.account_id, reference=f"shop/{item}", amount=-listing[2]))
    service.set_equipped(db, Possession(user_id=user.account_id, item=item), wear)
    db.commit()
    return {"ok": True, "equipped": wear}


@router.post("/equip/{item}")
def equip(item: str, db: Database, user: Writer, wear: bool = True) -> dict[str, bool]:
    owned = db.get(Possession, (user.account_id, item))
    if not owned or item not in catalog.SHOP:
        raise HTTPException(404, "还没有获得这件物品")
    service.set_equipped(db, owned, wear)
    db.commit()
    return {"ok": True}


@router.get("/moods")
def moods(
    db: Database, user: Private, response: Response, key: JournalKey = None
) -> list[MoodEntry]:
    uid = user.account_id
    query = (
        select(Companion.journal_key, MoodEntry)
        .outerjoin(
            MoodEntry,
            and_(
                col(Companion.journal_key).is_not(None),
                col(MoodEntry.user_id) == col(Companion.user_id),
            ),
        )
        .where(Companion.user_id == uid)
        .order_by(col(MoodEntry.id).desc())
    )
    if key is not None:
        query = query.where(Companion.journal_key == key)
    rows = db.exec(query).all()
    if rows and rows[0][0] is None and key is None:
        # An upgraded companion can have its journal opened on two devices at once.
        db.execute(
            update(Companion)
            .where(col(Companion.user_id) == uid, col(Companion.journal_key).is_(None))
            .values(journal_key=uuid4().hex)
        )
        db.commit()
        rows = db.exec(query).all()
    current_key = rows[0][0] if rows else None
    if key is not None and key != current_key:
        raise HTTPException(403, "个人空间已更换，请重新验证身份")
    if current_key is None:
        return []
    response.headers["X-Journal-Space"] = current_key
    return [entry for _, entry in rows if entry is not None]


@router.post("/moods")
def add_mood(body: Mood, db: Database, user: Private, offset: Offset = 480) -> dict[str, bool]:
    uid = user.account_id
    service.lock_account(db, uid)
    pet = service.companion(db, uid)
    if body.journal_key is not None and body.journal_key != pet.journal_key:
        raise HTTPException(403, "个人空间已更换，请重新验证身份")
    if body.submission_id is not None:
        if body.journal_key is None:
            raise HTTPException(403, "个人空间已更换，请重新验证身份")
        receipt = db.get(MoodSubmission, (uid, body.submission_id))
        if receipt is not None:
            existing = db.get(MoodEntry, receipt.entry_id)
            if existing is None:
                raise HTTPException(410, "这条心情已删除")
            if (existing.mood, existing.note) != (body.mood, body.note):
                raise HTTPException(409, "此前的心情已经保存，请重新查看手记")
            return {"ok": True}
    entry = MoodEntry(user_id=uid, day=service.local_day(offset), mood=body.mood, note=body.note)
    db.add(entry)
    if body.submission_id is not None:
        db.flush()
        assert entry.id is not None
        db.add(MoodSubmission(user_id=uid, submission_id=body.submission_id, entry_id=entry.id))
    db.commit()
    return {"ok": True}


@router.delete("/moods")
@router.delete("/moods/{entry_id}")
def erase_moods(
    db: Database, user: Private, entry_id: int | None = None, key: JournalKey = None
) -> dict[str, bool]:
    service.lock_account(db, user.account_id)
    if key is not None:
        pet = db.get(Companion, user.account_id)
        if pet is None or pet.journal_key != key:
            raise HTTPException(403, "个人空间已更换，请重新验证身份")
    reserve_existing_ids(db.connection(), "moodentry")
    query = delete(MoodEntry).where(col(MoodEntry.user_id) == user.account_id)
    if entry_id is not None:
        query = query.where(col(MoodEntry.id) == entry_id)
    db.execute(query)
    db.commit()
    return {"ok": True}


@router.delete("")
def erase_space(db: Database, user: Private, companion_id: CompanionId = None) -> dict[str, bool]:
    service.lock_account(db, user.account_id)
    check_companion(db, user.account_id, companion_id)
    service.erase_space_rows(db, user.account_id)
    db.commit()
    return {"ok": True}
