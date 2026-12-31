from datetime import UTC, date, datetime, timedelta
from typing import Annotated, Any, Literal, NamedTuple
from uuid import uuid4

from fastapi import APIRouter, Depends, Header, HTTPException, Query, Response
from pydantic import BaseModel, Field, field_validator
from sqlalchemy import and_, delete, update
from sqlmodel import Session, col, select

from app.api.auth import ensure_admin_family
from app.core.config import settings
from app.core.database import commit_snapshot
from app.core.dependencies import get_current_user, get_db
from app.core.security import decode_access_token
from app.models.identity_sequence import reserve_existing_ids
from app.models.personal import (
    CareEvent,
    CheckIn,
    Companion,
    DailyGoal,
    GoalProgress,
    Journey,
    MoodEntry,
    MoodSubmission,
    PetDay,
    Possession,
    StarEntry,
)
from app.models.user import User
from app.schemas.common import DatabaseId, DatabaseText, NonBlankText
from app.services import personal_catalog as catalog
from app.services import personal_progress as progress
from app.services import personal_rewards
from app.services import personal_service as service
from app.services import personal_social as social
from app.services.subscription_service import require_subscription_access
from app.services.user_lock import lock_user

router = APIRouter(prefix="/api/personal", tags=["personal"])
Database = Annotated[Session, Depends(get_db)]
Offset = Annotated[int, Header(alias="X-Utc-Offset", ge=-720, le=840)]
JournalKey = Annotated[DatabaseText | None, Header(alias="X-Journal-Space")]
SpaceKey = Annotated[str, Field(pattern=r"^[0-9a-f]{32}$")]


def personal_owner(user: Annotated[User, Depends(get_current_user)]) -> User:
    """Allow independently signed-in members to use their own personal space."""
    if user.role != "admin" and not (user.phone or user.apple_sub):
        raise HTTPException(403, "请使用独立账号打开个人空间")
    return user


Owner = Annotated[User, Depends(personal_owner)]


class GoalInput(BaseModel):
    title: NonBlankText = Field(max_length=100)
    weekdays: str = Field(default="", pattern=r"^[1-7]{0,7}$")

    area: NonBlankText = Field(default="日常", max_length=20)
    period: Literal["anytime", "morning", "afternoon", "evening"] = "anytime"
    sort_order: int = Field(default=0, ge=-2147483648, le=2147483647)
    target: int = Field(default=1, ge=1, le=20)
    focus: bool = False

    @field_validator("weekdays")
    @classmethod
    def normalize_days(cls, days: str) -> str:
        return "".join(sorted(set(days)))

    def matches(self, db: Session, goal: DailyGoal, day: date) -> bool:
        if (goal.title, goal.weekdays) != (self.title, self.weekdays):
            return False
        plan = progress.plan_at(db, goal, day)
        return all(
            getattr(plan, k) == getattr(self, k)
            for k in progress.PLAN_FIELDS
            if k in self.model_fields_set
        )

    def save(self, db: Session, goal: DailyGoal, day: date) -> None:
        db.add(goal)
        db.flush()
        progress.save_plan(db, goal, day, self.model_dump(exclude_unset=True))

    def for_day(self, uid: int, day: date) -> DailyGoal:
        return DailyGoal(user_id=uid, title=self.title, weekdays=self.weekdays, start_day=day)


Coat = Literal["rose", "cream", "peach"]


class CoatChange(BaseModel):
    coat: Coat


class Pause(BaseModel):
    paused: bool


class Event(BaseModel):
    submission_id: SpaceKey | None = None
    expected_revision: int | None = Field(default=None, ge=0, le=2_147_483_647)


class Backfill(BaseModel):
    day: date


class GoalOrder(BaseModel):
    ids: list[DatabaseId] = Field(min_length=1)


class Practice(BaseModel, extra="forbid"):
    kind: Literal["pet", "breathing", "focus", "note", "gratitude", "stretch"]
    goal_id: DatabaseId | None = None
    submission_id: SpaceKey


class Adoption(BaseModel):
    coat: Coat = "rose"
    name: NonBlankText = Field(max_length=24)
    first_goal: GoalInput | None = None


class CompanionName(BaseModel):
    name: NonBlankText = Field(max_length=24)
    previous_name: NonBlankText = Field(max_length=24)
    companion_id: SpaceKey


class NewGoal(GoalInput):
    submission_id: SpaceKey | None = None


class Departure(BaseModel):
    place: int = Field(default=0, ge=0, le=1)


class ResponseChoice(BaseModel):
    answer: int = Field(ge=0, le=1)


class Mood(BaseModel):
    mood: NonBlankText = Field(max_length=24)
    note: DatabaseText = Field(default="", max_length=300)
    submission_id: SpaceKey | None = None
    journal_key: SpaceKey | None = None


CompanionId = Annotated[str | None, Header(alias="X-Companion-Id")]


def check_companion(db: Session, uid: int, expected: str | None) -> None:
    if expected is not None:
        pet = db.get(Companion, uid)
        if expected != (pet.companion_id if pet is not None else "unadopted"):
            raise HTTPException(409, "个人空间已更换，请回到首页刷新")


def locked(db: Database, user: Owner, companion_id: CompanionId = None) -> User:
    require_subscription_access(db, user)
    user = lock_user(db, user.account_id)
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


class VerifiedOwner(NamedTuple):
    account_id: int
    companion_id: str


def private_owner(
    user: Owner, response: Response, x_journal_proof: str = Header(default="")
) -> VerifiedOwner:
    response.headers["Cache-Control"] = "no-store"
    proof = decode_access_token(x_journal_proof)
    if not proof or proof.get("journal_owner") != str(user.account_id):
        raise HTTPException(403, "请重新验证身份")
    companion_id = proof.get("journal_companion")
    if not isinstance(companion_id, str) or not companion_id:
        raise HTTPException(403, "请重新验证身份")
    return VerifiedOwner(user.account_id, companion_id)


Private = Annotated[VerifiedOwner, Depends(private_owner)]


def current_pet(
    db: Database,
    user: Writer,
    day: ActionDay,
    companion_id: CompanionId = None,
    expected: Annotated[date | None, Header(alias="X-Personal-Day")] = None,
) -> Companion:
    """New mutations require explicit identity and day. Legacy endpoints allow old clients."""
    if companion_id is None or expected is None:
        raise HTTPException(422, "请带上当前伙伴和日期")
    return service.companion(db, user.account_id)


CurrentPet = Annotated[Companion, Depends(current_pet)]


@router.get("")
def home(
    db: Database,
    user: Owner,
    offset: Offset = 480,
    journey_limit: Annotated[int | None, Query(ge=1, le=50)] = None,
) -> dict[str, Any]:
    data = service.home(db, user, service.local_day(offset), journey_limit)
    # Navigation hint only. Board reads and writes still check live approval.
    data["social_enabled"] = bool(data.get("adopted") and social.approval(db, user.account_id))
    data["enrollment_open"] = settings.PERSONAL_ENROLLMENT_OPEN
    return data


@router.post("/visits")
def visit(
    db: Database, user: Writer, day: ActionDay, offset: Offset = 480
) -> dict[str, bool | int]:
    """Count a visible personal space once on the user's local calendar day."""
    streak = progress.visit(db, user.account_id, day)
    social.update_clock(db, user.account_id, offset)
    db.commit()
    return {"ok": True, "visit_streak": streak}


@router.post("/family")
def create_family(db: Database, user: Writer) -> dict[str, int]:
    if user.role != "admin" and user.family_id is None:
        user.role = "admin"
    ensure_admin_family(db, user)
    if user.family_id is None:
        raise HTTPException(409, "家庭尚未创建")
    return {"family_id": user.family_id}


@router.post("/adopt")
def adopt(body: Adoption, db: Database, user: Writer, day: ActionDay) -> dict[str, bool]:
    pet = db.get(Companion, user.account_id)
    if pet is None:
        if not settings.PERSONAL_ENROLLMENT_OPEN:
            raise HTTPException(503, "个人空间暂缓开放领养，请稍后再来")
        db.add(Companion(user_id=user.account_id, name=body.name, adopted_on=day))
        db.flush()
        progress.visit(db, user.account_id, day)
        progress.profile(db, user.account_id).coat = body.coat
        if body.first_goal is not None:
            body.first_goal.save(db, body.first_goal.for_day(user.account_id, day), day)
        db.commit()
    elif pet.name != body.name or (
        "coat" in body.model_fields_set
        and progress.profile(db, user.account_id, save=False).coat != body.coat
    ):
        raise HTTPException(409, "已领养其他伙伴，请回到首页刷新")
    elif body.first_goal is not None:
        first = db.exec(
            select(DailyGoal)
            .where(DailyGoal.user_id == user.account_id, DailyGoal.start_day == pet.adopted_on)
            .order_by(col(DailyGoal.id))
            .limit(1)
        ).first()
        if first is None or not body.first_goal.matches(db, first, pet.adopted_on):
            raise HTTPException(409, "已经领养伙伴，请回到首页核对首个目标")
    return {"ok": True}


@router.put("/companion/coat")
def change_coat(body: CoatChange, db: Database, pet: CurrentPet) -> dict[str, bool]:
    progress.profile(db, pet.user_id).coat = body.coat
    db.commit()
    return {"ok": True}


@router.put("/pause")
def pause_space(body: Pause, db: Database, pet: CurrentPet, day: ActionDay) -> dict[str, bool]:
    row = progress.profile(db, pet.user_id)
    if body.paused and not row.paused:
        row.streak = progress.streak(row, day)
        row.paused = True
    elif not body.paused and row.paused:
        progress.visit(db, pet.user_id, day, resume=True)
    db.commit()
    return {"ok": True}


@router.put("/companion/name")
def rename_companion(body: CompanionName, db: Database, user: Writer) -> dict[str, str]:
    pet = service.companion(db, user.account_id)
    if pet.companion_id != body.companion_id:
        raise HTTPException(409, "个人空间已更换，请回到首页刷新")
    if pet.name != body.name:
        if pet.name != body.previous_name:
            raise HTTPException(409, "伙伴名字已在另一台设备上更改，请重新打开伙伴资料")
        pet.name = body.name
        db.commit()
    return {"name": body.name}


@router.post("/goals")
def add_goal(
    body: NewGoal,
    db: Database,
    user: Writer,
    day: ActionDay,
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
            if not body.matches(db, previous, previous.start_day):
                raise HTTPException(409, "这份目标草稿已经保存过，请回到首页核对")
            return previous
    goal = body.for_day(user.account_id, day)
    goal.submission_id = body.submission_id
    body.save(db, goal, day)
    return commit_snapshot(db, goal)


def owned_goal(db: Session, uid: int, goal_id: int) -> DailyGoal:
    goal = db.get(DailyGoal, goal_id)
    if not goal or goal.user_id != uid:
        raise HTTPException(404, "没有找到这个目标")
    return goal


@router.put("/goal-order")
def order_goals(body: GoalOrder, db: Database, pet: CurrentPet, day: ActionDay) -> dict[str, bool]:
    progress.order_goals(db, pet, day, body.ids)
    db.commit()
    return {"ok": True}


@router.put("/goals/{goal_id}")
def edit_goal(
    goal_id: DatabaseId, body: GoalInput, db: Database, user: Writer, day: ActionDay
) -> dict[str, bool]:
    goal = owned_goal(db, user.account_id, goal_id)
    if goal.finished:
        if body.matches(db, goal, day):
            return {"ok": True}
        raise HTTPException(409, "这个目标已经结束")
    record = progress.progress_for_edit(db, goal, day)
    if (
        "target" in body.model_fields_set
        and record
        and record.count
        and not record.backfilled
        and record.target != body.target
    ):
        raise HTTPException(409, "今天已有打卡，明天可以调整次数")
    progress.preserve_legacy_plan(db, goal, day)
    if goal.title != body.title or goal.weekdays != body.weekdays:
        social.revoke_for_goal(db, goal_id)
    goal.title = body.title
    goal.weekdays = body.weekdays
    if not goal.weekdays and db.get(CheckIn, (goal_id, day)) is not None:
        goal.finished = True
    body.save(db, goal, day)
    db.commit()
    return {"ok": True}


@router.post("/goals/{goal_id}/backfill")
def backfill_goal(
    goal_id: DatabaseId, body: Backfill, db: Database, pet: CurrentPet, day: ActionDay
) -> dict[str, bool]:
    progress.backfill(db, owned_goal(db, pet.user_id, goal_id), body.day, day)
    db.commit()
    return {"ok": True}


def _progress_receipt(
    db: Session, pet: Companion, changed: GoalProgress | None
) -> dict[str, bool | int]:
    """The same progress and milestone signals for a tap or a linked practice."""
    result: dict[str, bool | int] = {
        "advanced": changed is not None,
        "credited": changed is not None and changed.count >= changed.target,
        "experience": pet.experience,
    }
    if changed is not None:
        result.update(count=changed.count, target=changed.target)
        if changed.egg_credit and progress.profile(db, pet.user_id).hatchling:
            result["hatched"] = True
    return result


@router.post("/goals/{goal_id}/{action}")
def change_goal(
    goal_id: DatabaseId,
    action: Literal["complete", "undo", "skip", "snooze", "pause", "resume", "retire"],
    db: Database,
    user: Writer,
    day: ActionDay,
    body: Event | None = None,
    offset: Offset = 480,
    companion_id: CompanionId = None,
    expected: Annotated[date | None, Header(alias="X-Personal-Day")] = None,
) -> dict[str, bool | int]:
    goal = owned_goal(db, user.account_id, goal_id)
    result: dict[str, bool | int] = {"ok": True}
    if action not in ("complete", "undo"):
        progress.preserve_legacy_plan(db, goal, day)
    if action in ("complete", "undo"):
        pet = service.companion(db, user.account_id)
        event_id = body.submission_id if body else None
        if event_id or action == "undo" or (body and body.expected_revision is not None):
            if not event_id or companion_id is None or expected is None:
                raise HTTPException(422, "请带上当前伙伴、日期和打卡编号")
            if not progress.record_event(
                db,
                user.account_id,
                day,
                event_id,
                action,
                goal_id,
                expected_revision=body.expected_revision if body else None,
            ):
                if action == "complete":
                    result["advanced"] = False
                return {**result, "credited": False, "experience": pet.experience}
        if action == "undo":
            progress.undo(db, pet, goal, day)
            result.update(credited=False, experience=pet.experience)
        else:
            changed = progress.check_in(db, pet, goal, day, has_event=bool(event_id))
            if event_id:
                result.update(_progress_receipt(db, pet, changed))
            else:
                result.update(
                    credited=changed is not None and changed.count >= changed.target,
                    experience=pet.experience,
                )
        social.update_clock(db, user.account_id, offset)
    elif action == "retire":
        goal.finished = True
        record = db.get(GoalProgress, (goal_id, day))
        if record:
            record.undo_until = None
    elif goal.finished:
        raise HTTPException(409, "这个目标已经结束")
    elif action in ("skip", "snooze"):
        defer = day + timedelta(days=1) if action == "snooze" else None
        record = db.get(GoalProgress, (goal_id, day))
        if record and record.backfilled:
            raise HTTPException(409, "这一天已经补记，不能再跳过或推迟")
        if db.get(CheckIn, (goal_id, day)):
            raise HTTPException(409, "今天已经完成这个目标")
        if not goal.paused and goal.skipped_day == day and goal.deferred_until == defer:
            return {"ok": True}
        if not progress.scheduled_today(db, goal, day):
            raise HTTPException(409, "这个目标今天未安排")
        goal.skipped_day = day
        goal.deferred_until = defer
    else:
        goal.paused = action == "pause"
    if action in ("pause", "retire"):
        social.revoke_for_goal(db, goal_id)
    if action not in ("complete", "undo"):
        progress.save_plan(db, goal, day)
    db.commit()
    return result


@router.post("/practices")
def practice(
    body: Practice, db: Database, pet: CurrentPet, day: ActionDay, offset: Offset = 480
) -> dict[str, bool | int]:
    goal = owned_goal(db, pet.user_id, body.goal_id) if body.goal_id is not None else None
    result: dict[str, bool | int] = {"ok": True}
    fresh = progress.record_event(db, pet.user_id, day, body.submission_id, body.kind, body.goal_id)
    if goal and fresh:
        try:
            changed = progress.check_in(db, pet, goal, day, has_event=True)
            if changed is None:
                raise HTTPException(409, "这件小事已经完成")
            result.update(_progress_receipt(db, pet, changed))
        except HTTPException as conflict:
            if conflict.status_code != 409:
                raise
            # This is a new receipt and the entire transaction rolls back. The
            # exercise may safely be retried without linking the unavailable goal.
            raise HTTPException(
                409,
                "关联的小事已更新，请重新选择",
                headers={"X-Practice-Conflict": "goal-unavailable"},
            ) from conflict
        social.update_clock(db, pet.user_id, offset)
    elif goal:
        result.update(advanced=False, credited=False)
    db.commit()
    return result


@router.get("/history")
def history(
    db: Database,
    user: Owner,
    day: date,
    today: ActionDay,
    response: Response,
    companion_id: CompanionId = None,
) -> dict[str, Any]:
    response.headers["Cache-Control"] = "no-store"
    check_companion(db, user.account_id, companion_id)
    pet = service.companion(db, user.account_id)
    if day > today or day == date.min:
        raise HTTPException(422, "请选择今天或过去的日期")
    goals, _ = progress.goal_views(db, pet, day, history=True)
    kinds = db.exec(
        select(CareEvent.kind).where(
            CareEvent.user_id == pet.user_id,
            CareEvent.day == day,
            col(CareEvent.kind).not_in(("complete", "undo")),
        )
    ).all()
    journeys = db.exec(select(Journey).where(Journey.user_id == pet.user_id, Journey.day == day))
    return {
        "day": day,
        "goals": goals,
        "practices": kinds,
        "journeys": [service.travel_view(trip, datetime.now(UTC)) for trip in journeys],
    }


class Claim(BaseModel, extra="forbid"):
    id: NonBlankText = Field(max_length=100)


class RewardsSetting(BaseModel):
    enabled: bool


class EggBinding(BaseModel, extra="forbid"):
    goal_id: DatabaseId


class Following(BaseModel, extra="forbid"):
    following: bool


@router.get("/rewards")
def rewards(
    db: Database, user: Owner, day: ActionDay, response: Response, companion_id: CompanionId = None
) -> dict[str, Any]:
    response.headers["Cache-Control"] = "no-store"
    check_companion(db, user.account_id, companion_id)
    return personal_rewards.rewards(db, user, day)


@router.put("/rewards")
def rewards_settings(body: RewardsSetting, db: Database, pet: CurrentPet) -> dict[str, bool]:
    progress.profile(db, pet.user_id).monthly_enabled = body.enabled
    db.commit()
    return {"ok": True}


@router.post("/rewards/claim")
def claim(
    body: Claim, db: Database, user: Writer, pet: CurrentPet, day: ActionDay
) -> dict[str, bool]:
    credited = personal_rewards.claim(db, user, day, body.id)
    db.commit()
    return {"ok": True, "credited": credited}


@router.put("/egg")
def update_egg(body: EggBinding | Following, db: Database, pet: CurrentPet) -> dict[str, bool]:
    row = progress.profile(db, pet.user_id)
    if isinstance(body, EggBinding):
        goal = owned_goal(db, pet.user_id, body.goal_id)
        if row.hatchling:
            raise HTTPException(409, "小伙伴已经孵化")
        if not goal.weekdays or goal.paused or goal.finished:
            raise HTTPException(409, "请选择正在进行的重复目标")
        row.egg_goal = goal.id
    else:
        if not row.hatchling:
            raise HTTPException(409, "小伙伴还没孵化")
        row.following = body.following
    db.commit()
    return {"ok": True}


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
    progress.update_energy(db, user.account_id, day)
    db.commit()
    return {"ok": True}


@router.get("/journeys")
def archive(
    db: Database,
    user: Owner,
    before: DatabaseId | None = None,
    limit: Annotated[int, Query(ge=1, le=50)] = 12,
) -> dict[str, Any]:
    return service.journey_page(db, user.account_id, limit=limit, before=before, archived=True)


@router.post("/journeys")
def depart(body: Departure, db: Database, user: Writer, day: ActionDay) -> dict[str, Any]:
    service.companion(db, user.account_id)
    trip = service.start_trip(db, user, day, body.place)
    return service.travel_view(trip, datetime.now(UTC))


@router.post("/journeys/{trip_id}/read")
def read_story(
    trip_id: DatabaseId, db: Database, user: Writer, offset: Offset = 480
) -> dict[str, Any]:
    journey = service.read_story(db, user.account_id, trip_id, service.local_day(offset))
    return {"ok": True, **service.travel_view(journey, datetime.now(UTC))}


@router.post("/journeys/{trip_id}/respond")
def reply(
    trip_id: DatabaseId, body: ResponseChoice, db: Database, user: Writer, offset: Offset = 480
) -> dict[str, Any]:
    trip = service.read_story(db, user.account_id, trip_id, service.local_day(offset), body.answer)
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
        return {"ok": True, "equipped": owned.equipped, "changed": False}
    if listing[3] and not service.premium(db, user):
        raise HTTPException(403, "这件装扮需要主题会员")
    if service.balance(db, user.account_id) < listing[2]:
        raise HTTPException(409, "星星还不够")
    db.add(StarEntry(user_id=user.account_id, reference=f"shop/{item}", amount=-listing[2]))
    service.set_equipped(db, Possession(user_id=user.account_id, item=item), wear)
    db.commit()
    return {"ok": True, "equipped": wear, "changed": True}


@router.post("/equip/{item}")
def equip(
    item: DatabaseText,
    db: Database,
    user: Writer,
    wear: bool = True,
    expected_keepsake: Annotated[str | None, Query(pattern=r"^(find_[0-9]{1,5})?$")] = None,
) -> dict[str, bool]:
    owned = db.get(Possession, (user.account_id, item))
    if not owned or item not in catalog.SHOP:
        raise HTTPException(404, "还没有获得这件物品")
    changed = owned.equipped != wear
    service.set_equipped(db, owned, wear, expected_keepsake=expected_keepsake)
    db.commit()
    return {"ok": True, "equipped": wear, "changed": changed}


def _journal_changed() -> HTTPException:
    return HTTPException(
        403, "伙伴已更新，请重新打开手记", headers={"X-Journal-Conflict": "companion"}
    )


@router.get("/moods")
def moods(
    db: Database,
    user: Private,
    response: Response,
    key: JournalKey = None,
    companion_id: CompanionId = None,
) -> list[MoodEntry]:
    # Match the proof and the initiating home page in the same query as the
    # entries, including a second read after initializing a legacy journal.
    scope = and_(
        col(Companion.user_id) == user.account_id,
        col(Companion.companion_id) == user.companion_id,
    )
    if companion_id is not None:
        scope = and_(scope, col(Companion.companion_id) == companion_id)
    query = (
        select(Companion.journal_key, MoodEntry)
        .outerjoin(
            MoodEntry,
            and_(
                col(Companion.journal_key).is_not(None),
                col(MoodEntry.user_id) == col(Companion.user_id),
            ),
        )
        .where(scope)
        .order_by(col(MoodEntry.id).desc())
    )
    if key is not None:
        query = query.where(Companion.journal_key == key)
    rows = db.exec(query).all()
    if rows and rows[0][0] is None and key is None:
        # An upgraded companion can have its journal opened on two devices at once.
        db.execute(
            update(Companion)
            .where(scope, col(Companion.journal_key).is_(None))
            .values(journal_key=uuid4().hex)
        )
        db.commit()
        rows = db.exec(query).all()
    current_key = rows[0][0] if rows else None
    if key is not None and key != current_key:
        raise _journal_changed()
    if not current_key:
        return []
    response.headers["X-Companion-Id"] = user.companion_id
    response.headers["X-Journal-Space"] = current_key
    return [entry for _, entry in rows if entry is not None]


def _lock_journal(
    db: Session, user: VerifiedOwner, companion_id: str | None, *keys: str | None
) -> None:
    """Recheck ownership under the same account lock as deletion and adoption."""
    lock_user(db, user.account_id)
    pet = db.get(Companion, user.account_id)
    if (
        pet is None
        or pet.companion_id != user.companion_id
        # Only clients predating X-Companion-Id may rely on the scoped proof alone.
        or (companion_id is not None and (companion_id != pet.companion_id or not any(keys)))
        or not pet.journal_key
        or any(key is not None and key != pet.journal_key for key in keys)
    ):
        raise _journal_changed()


@router.post("/moods")
def add_mood(
    body: Mood,
    db: Database,
    user: Private,
    day: ActionDay,
    key: JournalKey = None,
    companion_id: CompanionId = None,
) -> dict[str, bool]:
    uid = user.account_id
    _lock_journal(db, user, companion_id, key, body.journal_key)
    if body.submission_id is not None:
        if body.journal_key is None:
            raise _journal_changed()
        receipt = db.get(MoodSubmission, (uid, body.submission_id))
        if receipt is not None:
            existing = db.get(MoodEntry, receipt.entry_id)
            if existing is None or existing.user_id != uid:
                raise HTTPException(410, "这条心情已删除")
            if (existing.mood, existing.note) != (body.mood, body.note):
                raise HTTPException(409, "此前的心情已经保存，请重新查看手记")
            return {"ok": True}
    entry = MoodEntry(user_id=uid, day=day, mood=body.mood, note=body.note)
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
    db: Database,
    user: Private,
    entry_id: DatabaseId | None = None,
    key: JournalKey = None,
    companion_id: CompanionId = None,
) -> dict[str, bool]:
    _lock_journal(db, user, companion_id, key)
    reserve_existing_ids(db.connection(), "moodentry")
    query = delete(MoodEntry).where(col(MoodEntry.user_id) == user.account_id)
    if entry_id is not None:
        query = query.where(col(MoodEntry.id) == entry_id)
    db.execute(query)
    db.commit()
    return {"ok": True}


@router.delete("")
def erase_space(db: Database, user: Private, companion_id: CompanionId = None) -> dict[str, bool]:
    lock_user(db, user.account_id)
    # Even a client that omits the header must not reuse a proof issued for a
    # deleted companion (or before the new companion was adopted).
    check_companion(db, user.account_id, user.companion_id)
    if companion_id is not None and companion_id != user.companion_id:
        raise HTTPException(409, "个人空间已更换，请回到首页刷新")
    service.erase_space_rows(db, user.account_id)
    db.commit()
    return {"ok": True}
