from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, date, datetime, timedelta
from pathlib import Path
from threading import Barrier
from typing import Any
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient
from sqlmodel import Session, SQLModel, create_engine, select

from app.models.personal import (
    CareEvent,
    CheckIn,
    Companion,
    DailyGoal,
    EnergyDay,
    GoalPlan,
    GoalProgress,
    PersonalProgress,
)
from app.models.subscription import Subscription
from app.services import personal_service
from app.tests import conftest
from app.tests.test_personal import login

BASE = "/api/personal"


class Space:
    def __init__(self, client: TestClient, monkeypatch: pytest.MonkeyPatch) -> None:
        self.day = date(2026, 11, 23)
        monkeypatch.setattr(personal_service, "local_day", lambda offset: self.day)
        self.client = client
        self.auth = login(client)
        self.post("/adopt", name="团团", coat="cream")
        self.auth["X-Companion-Id"] = self.get()["companion_id"]

    @property
    def headers(self) -> dict[str, str]:
        return {**self.auth, "X-Personal-Day": self.day.isoformat()}

    def get(self, path: str = "") -> dict[str, Any]:
        response = self.client.get(BASE + path, headers=self.headers)
        response.raise_for_status()
        return dict(response.json())

    def post(self, path: str, status: int = 200, **body: Any) -> dict[str, Any]:
        return self.write("POST", path, status, body)

    def put(self, path: str, status: int = 200, **body: Any) -> dict[str, Any]:
        return self.write("PUT", path, status, body)

    def write(self, method: str, path: str, status: int, body: dict[str, Any]) -> dict[str, Any]:
        response = self.client.request(method, BASE + path, headers=self.headers, json=body)
        assert response.status_code == status, response.text
        return dict(response.json())

    def goal(self, title: str = "喝水", **values: Any) -> int:
        return int(self.post("/goals", title=title, weekdays="1234567", **values)["id"])


@pytest.fixture
def space(client: TestClient, monkeypatch: pytest.MonkeyPatch) -> Space:
    return Space(client, monkeypatch)


def test_coat_journey_choices_and_legacy_defaults(space: Space, db: Session) -> None:
    assert space.get()["coat"] == "cream"
    space.put("/companion/coat", coat="blue", status=422)
    space.put("/companion/coat", coat="peach")
    gid = space.goal()
    space.post(f"/goals/{gid}/complete")
    trip = space.post("/journeys", place=0)
    assert space.get()["traits"] == {} and space.get()["preferences"] == []
    space.post(f"/goals/{gid}/undo", status=409, submission_id=uuid4().hex)
    for _ in range(2):
        space.post(f"/journeys/{trip['id']}/respond", answer=1)
    home = space.get()
    assert home["coat"] == "peach" and sum(home["traits"].values()) == 1
    assert trip["answers"][1] in home["preferences"][0]
    assert home["stars"] == trip["stars"] and home["experience"] == 1
    other = login(space.client, "13800000002")
    uid = space.client.get("/api/auth/me", headers=other).json()["id"]
    db.add(Companion(user_id=uid, name="旧伙伴", experience=14))
    db.flush()
    db.add(DailyGoal(user_id=uid, title="旧目标", weekdays="", start_day=space.day))
    db.commit()
    home = space.client.get(BASE, headers=other).json()
    assert (home["coat"], home["experience"], home["goals"][0]["target"]) == ("rose", 14, 1)


def test_goal_metadata_order_focus_across_edits_and_skip(space: Space) -> None:
    first = space.goal(area="饮食", period="morning", focus=True, target=3)
    second = space.goal("散步", sort_order=-1, focus=True)
    space.put(f"/goals/{first}", title="喝温水", weekdays="1234567")
    a, b = space.get()["goals"]
    assert (a["id"], a["focus"], b["focus"]) == (second, True, False)
    assert (b["area"], b["period"], b["target"]) == ("饮食", "morning", 3)
    space.post("/goals", title="过量", target=21, status=422)
    space.post(f"/goals/{second}/skip")
    space.post(f"/goals/{second}/skip")
    space.post(f"/goals/{second}/complete", status=409)
    assert not space.get()["goals"][0]["visible"]
    previous = space.day
    space.day += timedelta(days=1)
    assert all(g["visible"] and not g["focus"] for g in space.get()["goals"])
    assert space.get(f"/history?day={previous}")["goals"][0]["skipped"]


def test_focus_rejects_future_only_schedule_without_losing_today(space: Space) -> None:
    current = space.goal("喝水", focus=True)
    result = space.post("/goals", status=422, title="散步", weekdays="2", focus=True)
    assert "今日重点" in result["detail"]
    assert [(g["id"], g["focus"]) for g in space.get()["goals"]] == [(current, True)]

    future = space.post("/goals", title="散步", weekdays="2")["id"]
    space.put(f"/goals/{future}", title="跑步", weekdays="2", focus=True, status=422)
    assert [(g["title"], g["focus"]) for g in space.get()["goals"]] == [
        ("喝水", True),
        ("散步", False),
    ]
    space.put(f"/goals/{future}", title="跑步", weekdays="1", focus=True)
    assert [g["id"] for g in space.get()["goals"] if g["focus"]] == [future]


@pytest.mark.parametrize("action", ["pause", "skip", "snooze", "complete", "pause_space"])
def test_focus_rejects_unavailable_goal_without_replacing_existing(
    space: Space, action: str
) -> None:
    current = space.goal("喝水", focus=True)
    other = space.goal("散步")
    if action == "pause_space":
        space.put("/pause", paused=True)
    else:
        space.post(f"/goals/{other}/{action}")
    space.put(f"/goals/{other}", title="散步", weekdays="1234567", focus=True, status=422)
    if action == "pause_space":
        space.put("/pause", paused=False)
    assert [g["id"] for g in space.get()["goals"] if g["focus"]] == [current]


def test_backfilled_goal_cannot_replace_focus_when_local_date_goes_back(space: Space) -> None:
    current = space.goal("散步", focus=True)
    other = space.goal("浇花")
    path = f"/goals/{other}"
    previous = space.day
    space.day += timedelta(days=1)
    space.post(path + "/backfill", day=str(previous))
    space.day = previous
    home = space.get()
    item = next(g for g in home["goals"] if g["id"] == other)
    assert item["backfilled"] and not item["visible"] and not item["can_undo"]
    space.put(path, title="浇花", weekdays="1234567", focus=True, status=422)
    space.post(path + "/complete", submission_id=uuid4().hex, status=409)
    space.post("/practices", kind="focus", goal_id=other, submission_id=uuid4().hex, status=409)
    home = space.get()
    assert [g["id"] for g in home["goals"] if g["focus"]] == [current]
    assert home["energy"] == home["experience"] == home["stars"] == 0
    old = space.get(f"/history?day={previous}")["goals"]
    assert next(g for g in old if g["id"] == other)["done"]
    space.day += timedelta(days=1)
    space.put(path, title="浇花", weekdays="1234567", focus=True)
    assert [g["id"] for g in space.get()["goals"] if g["focus"]] == [other]


@pytest.mark.parametrize("count", [0, 1])
def test_backfilled_day_keeps_history_separate_from_editable_plan(
    space: Space, db: Session, count: int
) -> None:
    day = space.day
    gid = space.goal("喝水", area="饮食", target=2, focus=True)
    path = f"/goals/{gid}"
    if count:
        space.post(path + "/complete", submission_id=uuid4().hex)
    space.day += timedelta(days=1)
    space.post(path + "/backfill", day=str(day))
    space.day = day
    edit: dict[str, Any] = dict(title="散步", area="活动", target=4, weekdays="1234567")
    space.put(path, **edit)
    home = space.get()
    [item] = home["goals"]
    assert (item["title"], item["area"], item["count"], item["target"]) == ("散步", "活动", 0, 4)
    assert item["backfilled"] and not any(item[k] for k in ("visible", "done", "can_undo", "focus"))
    [history] = space.get(f"/history?day={day}")["goals"]
    assert (history["title"], history["area"], history["count"], history["target"]) == (
        "喝水",
        "饮食",
        2,
        2,
    )
    assert history["done"] and history["backfilled"]
    assert (item["recorded_title"], item["recorded_area"]) == (history["title"], history["area"])
    space.put(path, **edit, focus=True, status=422)
    space.post(path + "/complete", status=409)
    space.post(path + "/complete", submission_id=uuid4().hex, status=409)
    space.post("/practices", kind="focus", goal_id=gid, submission_id=uuid4().hex, status=409)
    space.post(path + "/undo", submission_id=uuid4().hex, status=409)
    space.put("/goal-order", ids=[gid], status=409)
    assert db.get(CheckIn, (gid, day)) is None
    assert home["energy"] == home["experience"] == home["stars"] == 0
    assert all(not item["count"] for item in space.get("/rewards")["weekly"])
    space.day += timedelta(days=1)
    [next_day] = space.get()["goals"]
    assert next_day["visible"] and not next_day["backfilled"]
    assert (next_day["target"], next_day["count"]) == (4, 0)
    assert "recorded_title" not in next_day and "recorded_area" not in next_day


@pytest.mark.parametrize("action", ["skip", "snooze"])
def test_backfilled_day_rejects_stale_skip_and_snooze(space: Space, action: str) -> None:
    day = space.day
    gid = space.post("/goals", title="喝水", weekdays="1")["id"]
    path = f"/goals/{gid}"
    space.day += timedelta(days=1)
    space.post(path + "/backfill", day=str(day))
    space.day = day
    space.post(path + "/" + action, status=409)
    assert not space.get()["goals"][0]["skipped"]
    space.day += timedelta(days=1)
    assert not space.get()["goals"][0]["visible"]


@pytest.mark.parametrize("linked", [False, True])
def test_check_in_after_date_rollback_uses_the_entire_effective_plan(
    space: Space, linked: bool
) -> None:
    day = space.day
    gid = space.post("/goals", title="喝水", area="饮食", weekdays="1", period="morning")["id"]
    path = f"/goals/{gid}"
    space.day += timedelta(days=1)
    space.put(path, title="散步", area="活动", target=4, weekdays="2", period="evening")
    space.day = day
    space.put(path, title="旧设备", weekdays="1", status=409)
    [item] = space.get()["goals"]
    assert item["visible"] and (item["title"], item["area"], item["target"]) == ("喝水", "饮食", 1)
    assert (item["weekdays"], item["period"]) == ("1", "morning")
    if linked:
        result = space.post("/practices", kind="focus", goal_id=gid, submission_id=uuid4().hex)
    else:
        result = space.post(path + "/complete", submission_id=uuid4().hex)
    assert result["credited"] and result["count"] == result["target"] == 1
    [history] = space.get(f"/history?day={day}")["goals"]
    assert (history["title"], history["area"], history["count"]) == ("喝水", "饮食", 1)
    [weekly] = space.get("/rewards")["weekly"]
    assert weekly["goals"] == ["喝水"] and "饮食" in weekly["title"]
    space.day += timedelta(days=1)
    [future] = space.get()["goals"]
    assert (future["title"], future["area"], future["target"], future["count"]) == (
        "散步",
        "活动",
        4,
        0,
    )
    assert (future["weekdays"], future["period"]) == ("2", "evening")


@pytest.mark.parametrize("action", ["pause", "retire"])
def test_date_rollback_reordering_keeps_future_and_unstarted_plans_intact(
    space: Space, db: Session, action: str
) -> None:
    gid = space.goal("喝水", area="饮食", sort_order=3)
    path = f"/goals/{gid}"
    space.day += timedelta(days=2)
    space.put(path, title="散步", area="活动", target=4, weekdays="1234567")
    space.post(path + "/" + action)
    future = space.goal("写日记", area="记录", target=2)
    space.day -= timedelta(days=1)
    space.post(f"/goals/{future}/complete", submission_id=uuid4().hex, status=409)
    space.put(f"/goals/{future}", title="过早编辑", weekdays="1234567", status=409)
    space.put("/goal-order", ids=[future], status=409)
    space.put("/goal-order", ids=[gid])
    assert db.get(GoalPlan, (future, space.day)) is None
    [active] = [item for item in space.get()["goals"] if item["visible"]]
    assert (active["title"], active["area"], active["target"]) == ("喝水", "饮食", 1)
    assert active["can_bind_egg"] is False
    space.put("/egg", goal_id=gid, status=409)
    assert space.post(path + "/complete")["credited"]
    space.day += timedelta(days=1)
    goals = {item["id"]: item for item in space.get()["goals"]}
    if action == "retire":
        assert gid not in goals
    else:
        assert goals[gid]["paused"] and goals[gid]["title"] == "散步" and goals[gid]["target"] == 4
    assert (goals[future]["area"], goals[future]["target"]) == ("记录", 2)


def test_rollback_does_not_offer_a_one_time_goal_that_cannot_finish(space: Space) -> None:
    gid = space.post("/goals", title="喝水", weekdays="")["id"]
    space.day += timedelta(days=1)
    space.put(f"/goals/{gid}", title="喝茶", weekdays="1234567")
    space.day -= timedelta(days=1)
    assert not space.get()["goals"][0]["visible"]
    space.post(f"/goals/{gid}/complete", status=409)
    space.day += timedelta(days=1)
    assert space.get()["goals"][0]["visible"]


def test_date_rollback_undo_of_repeating_goal_keeps_future_one_time_plan(space: Space) -> None:
    gid = space.goal("喝水")
    path = f"/goals/{gid}"
    space.day += timedelta(days=1)
    space.put(path, title="散步", weekdays="")
    space.day -= timedelta(days=1)
    assert space.post(path + "/complete")["credited"]
    space.post(path + "/undo", submission_id=uuid4().hex)
    assert space.get()["experience"] == 0
    space.day += timedelta(days=1)
    [item] = space.get()["goals"]
    assert item["visible"] and (item["title"], item["weekdays"]) == ("散步", "")


def test_pre_counter_reward_stays_in_its_paid_area_after_upgrade(space: Space, db: Session) -> None:
    ids = [space.goal(f"喝水{i}") for i in range(3)]
    db.add_all(CheckIn(goal_id=gid, day=space.day) for gid in ids)
    db.commit()
    [daily] = space.get("/rewards")["weekly"]
    assert space.post("/rewards/claim", id=daily["id"])["credited"]
    # Older writers could change the plan even after settlement, with no counter.
    for gid in ids:
        plan = db.get(GoalPlan, (gid, space.day))
        assert plan is not None
        plan.area = "活动"
    db.commit()
    for gid in ids:
        space.put(f"/goals/{gid}", title="散步", area="活动", weekdays="1234567")
    weekly = space.get("/rewards")["weekly"]
    assert not [item for item in weekly if item["state"] == "ready"]
    assert next(item for item in weekly if item["id"] == daily["id"])["count"] == 3
    assert space.get()["stars"] == 2


@pytest.mark.parametrize("area", ["日常", "饮食"])
def test_legacy_checkins_keep_original_history_and_weekly_credit_after_edit(
    space: Space, db: Session, area: str
) -> None:
    day = space.day
    gid = space.goal("喝水", area=area)
    if area == "日常":
        plan = db.get(GoalPlan, (gid, day))
        assert plan is not None
        db.delete(plan)
    space.day += timedelta(days=1)
    db.add_all([CheckIn(goal_id=gid, day=day), CheckIn(goal_id=gid, day=space.day)])
    db.commit()
    # Before counters, every check-in was paid as 日常 even for a custom plan.
    paid_area = "日常"
    extra = space.goal("吃饭", area=paid_area)
    space.post(f"/goals/{extra}/complete")
    path = f"/goals/{gid}"
    for _ in range(2):
        space.put(path, title="散步", weekdays="1234567", area="活动")
    [item, _] = space.get()["goals"]
    assert item["done"] and not item["can_undo"]
    assert (item["recorded_title"], item["recorded_area"]) == ("喝水", paid_area)
    for when in (day, space.day):
        [history, *_] = space.get(f"/history?day={when}")["goals"]
        assert (history["title"], history["area"], history["count"]) == ("喝水", paid_area, 1)
    assert not space.post(path + "/complete", submission_id=uuid4().hex)["credited"]
    space.post(path + "/undo", submission_id=uuid4().hex, status=409)
    weekly = space.get("/rewards")["weekly"]
    prize = next(item for item in weekly if paid_area in item["title"])
    assert prize["goals"] == ["喝水", "喝水", "吃饭"]
    assert [item["count"] for item in weekly if "活动" in item["title"]] == [0]
    surplus = space.goal("吃水果", area=paid_area)
    space.post(f"/goals/{surplus}/complete")
    assert space.post("/rewards/claim", id=prize["id"])["credited"]
    assert not space.post("/rewards/claim", id=prize["id"])["credited"]
    space.post(f"/goals/{extra}/undo", submission_id=uuid4().hex, status=409)
    space.post(f"/goals/{surplus}/undo", submission_id=uuid4().hex)
    assert space.get()["stars"] == prize["stars"]


def test_omitting_focus_while_paused_keeps_today_choice(space: Space) -> None:
    original = space.goal("散步", focus=True)
    space.put("/pause", paused=True)
    space.put(f"/goals/{original}", title="走两圈", weekdays="1234567")
    space.put("/pause", paused=False)
    [same] = space.get()["goals"]
    assert same["title"] == "走两圈" and same["focus"]


def test_focus_accepts_goal_deferred_to_today(space: Space) -> None:
    deferred = space.post("/goals", title="散步", weekdays="1")["id"]
    space.post(f"/goals/{deferred}/snooze")
    space.day += timedelta(days=1)
    space.goal("喝水", focus=True)
    space.put(f"/goals/{deferred}", title="散步", weekdays="1", focus=True)
    assert [g["id"] for g in space.get()["goals"] if g["focus"]] == [deferred]


def test_edit_after_progress_explains_which_title_and_area_were_credited(space: Space) -> None:
    gid = space.goal("喝水", area="饮食", target=2)
    path = f"/goals/{gid}"
    space.post(path + "/complete", submission_id=uuid4().hex)
    space.put(path, title="倒一杯水", area="日常", weekdays="1234567", target=2)
    first = space.get()["goals"][0]
    assert (first["title"], first["area"], first["count"]) == ("倒一杯水", "日常", 1)
    assert (first["recorded_title"], first["recorded_area"]) == ("喝水", "饮食")
    space.post(path + "/complete", submission_id=uuid4().hex)
    space.post(path + "/complete", submission_id=uuid4().hex)
    assert space.get()["experience"] == 1
    previous = space.day
    space.day += timedelta(days=1)
    history = space.get(f"/history?day={previous}")["goals"][0]
    assert (history["title"], history["area"], history["count"]) == ("喝水", "饮食", 2)
    assert "recorded_title" not in history
    space.post(path + "/complete", submission_id=uuid4().hex)
    current = space.get()["goals"][0]
    assert (current["title"], current["area"], current["count"]) == ("倒一杯水", "日常", 1)
    assert "recorded_title" not in current
    assert "recorded_area" not in current


def test_goal_receipt_distinguishes_partial_progress_from_replay(space: Space) -> None:
    goal = space.goal(target=2)
    path = f"/goals/{goal}/complete"
    first = uuid4().hex
    partial = space.post(path, submission_id=first, expected_revision=0)
    assert partial["advanced"] and not partial["credited"]
    assert (partial["count"], partial["target"]) == (1, 2)
    again = space.post(path, submission_id=first, expected_revision=0)
    assert not again["advanced"] and not again["credited"]
    final = space.post(path, submission_id=uuid4().hex, expected_revision=1)
    assert final["advanced"] and final["credited"]
    assert (final["count"], final["target"], final["experience"]) == (2, 2, 1)
    duplicate = space.post(path, submission_id=uuid4().hex, expected_revision=2)
    assert not duplicate["advanced"] and not duplicate["credited"]
    assert space.get()["experience"] == 1


def test_goal_revision_survives_undo_and_stale_double_submit(space: Space) -> None:
    goal = space.goal(target=2)
    initial = space.get()["goals"][0]["revision"]
    assert initial == 0
    path = f"/goals/{goal}"
    first = uuid4().hex
    for _ in range(2):
        space.post(path + "/complete", submission_id=first, expected_revision=initial)
    after = space.get()["goals"][0]
    assert after["count"] == after["revision"] == 1
    space.post(path + "/complete", submission_id=uuid4().hex, expected_revision=initial, status=409)
    space.post(path + "/undo", submission_id=uuid4().hex, expected_revision=after["revision"])
    restored = space.get()["goals"][0]
    assert restored["count"] == 0 and restored["revision"] == 2
    space.post(path + "/complete", submission_id=first, expected_revision=initial)
    assert space.get()["goals"][0]["count"] == 0
    space.post(path + "/complete", submission_id=uuid4().hex, expected_revision=2)
    assert space.get()["goals"][0]["count"] == 1
    space.post(path + "/undo", submission_id=uuid4().hex, expected_revision=1, status=409)
    assert space.get()["goals"][0]["count"] == 1
    single = space.goal(title="读一页")
    space.post(f"/goals/{single}/complete", expected_revision=0, status=422)
    space.post(f"/goals/{single}/complete")


def test_multi_checkin_retries_undo_and_history_without_awards(space: Space) -> None:
    gid = space.goal(target=2, area="饮食")
    path = f"/goals/{gid}"
    first, second, undo = [uuid4().hex for _ in range(3)]
    space.post(path + "/complete", status=422)
    for _ in range(2):
        space.post(path + "/complete", submission_id=first)
    home = space.get()
    assert home["goals"][0]["count"] == 1 and home["experience"] == home["energy"] == 0
    space.post(path + "/complete", submission_id=second)
    home = space.get()
    assert home["goals"][0]["can_undo"] and home["experience"] == home["energy"] == 1
    for _ in range(2):
        space.post(path + "/undo", submission_id=undo)
    space.post(path + "/complete", submission_id=second)
    assert space.get()["goals"][0]["count"] == 1
    assert space.get()["experience"] == 0
    previous = space.day
    space.day += timedelta(days=1)
    for _ in range(2):
        space.post(path + "/backfill", day=str(previous))
    history = space.get(f"/history?day={previous}")["goals"][0]
    assert history["backfilled"] and history["done"] and history["count"] == 2
    space.post(path + "/backfill", day=str(space.day), status=409)
    space.post(path + "/backfill", day=str(previous - timedelta(days=1)), status=409)
    assert space.get()["experience"] == space.get()["energy"] == 0
    assert space.get("/rewards")["months"][0]["days"] == 0
    space.post("/journeys", place=0, status=409)


@pytest.mark.parametrize("action", ["pause", "retire"])
def test_backfill_partial_goal_after_same_day_schedule_change(
    space: Space, db: Session, action: str
) -> None:
    day = space.day
    gid = space.goal(target=2)
    path = f"/goals/{gid}"
    other = space.goal("散步", target=2)
    space.put("/egg", goal_id=gid)
    space.post(path + "/complete", submission_id=uuid4().hex)
    space.post(path + "/" + action)
    space.post(f"/goals/{other}/{action}")
    space.day += timedelta(days=1)
    history = space.get(f"/history?day={day}")["goals"]
    assert [(g["id"], g["count"], g["done"]) for g in history] == [(gid, 1, False)]
    space.post(f"/goals/{other}/backfill", day=str(day), status=409)
    for _ in range(2):
        space.post(path + "/backfill", day=str(day))
    result = space.get(f"/history?day={day}")["goals"][0]
    assert result["backfilled"] and result["done"] and result["count"] == 2
    assert db.get(CheckIn, (gid, day)) is None
    home = space.get()
    assert home["experience"] == home["stars"] == home["egg"]["count"] == 0
    assert space.get("/rewards")["months"][0]["days"] == 0


def test_pause_freezes_streak_keeps_practices_available_and_checks_space(space: Space) -> None:
    gid = space.goal()
    stale = space.headers
    space.day += timedelta(days=1)
    assert space.post("/visits")["visit_streak"] == 2
    assert space.get()["visit_streak"] == 2
    space.put("/pause", paused=True)
    space.day += timedelta(days=4)
    space.post("/visits")
    home = space.get()
    assert home["paused"] and home["visit_streak"] == 2 and not home["goals"][0]["visible"]
    space.post(f"/goals/{gid}/complete", status=409)
    space.post("/practices", kind="breathing", submission_id=uuid4().hex)
    space.put("/pause", paused=False)
    space.post("/visits")
    assert space.get()["visit_streak"] == 3
    assert (
        space.client.put(BASE + "/pause", headers=stale, json={"paused": True}).status_code == 409
    )
    space.day += timedelta(days=2)
    space.post("/visits")
    assert space.get()["visit_streak"] == 1


def test_practice_reports_only_new_goal_progress_and_never_replays_feedback(space: Space) -> None:
    gid = space.goal(target=2)
    practice: dict[str, Any] = {"kind": "stretch", "submission_id": uuid4().hex, "goal_id": gid}
    first = space.post("/practices", **practice)
    assert first["advanced"] is True and first["credited"] is False
    assert (first["count"], first["target"], first["experience"]) == (1, 2, 0)
    repeat = space.post("/practices", **practice)
    assert repeat["advanced"] is False and repeat["credited"] is False
    assert space.get()["experience"] == 0
    last = space.post("/practices", **{**practice, "submission_id": uuid4().hex})
    assert last["advanced"] is True and last["credited"] is True
    assert (last["count"], last["target"], last["experience"]) == (2, 2, 1)
    space.post("/practices", status=409, **{**practice, "submission_id": uuid4().hex})
    solo = space.post("/practices", kind="focus", submission_id=uuid4().hex)
    assert solo["ok"] and not solo.get("advanced")
    assert space.get()["experience"] == 1


def test_practice_and_rewards_validate_real_progress_and_clear_all_data(space: Space) -> None:
    gid = space.goal()
    space.post("/rewards/claim", id="goal", status=409)
    space.post("/rewards/claim", id="invented", status=404)
    practice: dict[str, Any] = dict(kind="focus", submission_id=uuid4().hex, goal_id=gid)
    space.post("/practices", **practice, note="不会保存", status=422)
    for _ in range(2):
        space.post("/practices", **practice)
    space.post("/practices", **{**practice, "kind": "stretch"}, status=409)
    assert space.get(f"/history?day={space.day}")["practices"] == ["focus"]
    rewards = space.get("/rewards")
    assert {r["id"]: r["state"] for r in rewards["daily"]} == {
        "goal": "ready",
        "practice": "ready",
        "pet": "locked",
    }
    for _ in range(2):
        space.post("/rewards/claim", id="goal")
    assert space.get()["stars"] == 1
    space.post(f"/goals/{gid}/undo", submission_id=uuid4().hex, status=409)
    other = login(space.client, "13800000002")
    token = space.auth["X-Companion-Id"]
    wrong = {**space.headers, **other}
    assert (
        space.client.post(BASE + "/rewards/claim", headers=wrong, json={"id": "goal"}).status_code
        == 409
    )
    proof = space.client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    space.client.delete(
        BASE, headers={**space.headers, "X-Journal-Proof": proof}
    ).raise_for_status()
    del space.auth["X-Companion-Id"]
    space.post("/adopt", name="新伙伴")
    space.auth["X-Companion-Id"] = space.get()["companion_id"]
    assert token != space.auth["X-Companion-Id"]
    assert space.get()["stars"] == 0 and not space.get()["goals"]
    assert not space.get(f"/history?day={space.day}")["practices"]
    assert all(r["state"] == "locked" for r in space.get("/rewards")["daily"])


def test_weekly_claim_settles_only_three_matching_completion_snapshots(space: Space) -> None:
    food = [space.goal(name, area="饮食") for name in ("喝水", "吃饭", "吃水果")]
    for gid in food:
        space.post(f"/goals/{gid}/complete")
    space.put(f"/goals/{food[0]}", title="喝水", weekdays="1234567", area="活动")
    space.day += timedelta(days=1)
    walk = space.goal("散步", area="活动")
    for gid in (walk, food[1]):
        space.post(f"/goals/{gid}/complete")
    prize = next(r for r in space.get("/rewards")["weekly"] if "饮食" in r["title"])
    assert space.post("/rewards/claim", id=prize["id"])["credited"]
    assert {g["id"] for g in space.get()["goals"] if g["can_undo"]} == {walk, food[1]}
    for gid in (walk, food[1]):
        space.post(f"/goals/{gid}/undo", submission_id=uuid4().hex)
    assert not space.post("/rewards/claim", id=prize["id"])["credited"]
    assert space.get()["stars"] == prize["stars"]
    space.day -= timedelta(days=1)
    for gid in food:
        space.post(f"/goals/{gid}/undo", submission_id=uuid4().hex, status=409)


@pytest.mark.parametrize("award", ["daily", "first_trip", "trip", "gentle", "monthly"])
def test_settlement_keeps_surplus_goals_undoable(space: Space, award: str) -> None:
    goals = [space.goal(name) for name in ("喝水", "散步", "画画", "唱歌")]
    if award in ("trip", "gentle", "monthly"):
        space.put("/rewards", enabled=False)
        space.post(f"/goals/{goals[0]}/complete")
        space.post("/journeys", place=0)
        space.day += timedelta(days=1)
        space.put("/rewards", enabled=True)
    if award == "gentle":
        space.post("/gentle")
    for gid in reversed(goals):
        space.post(f"/goals/{gid}/complete")
    if award == "daily":
        space.post("/rewards/claim", id="goal")
    elif award == "monthly":
        space.post("/rewards/claim", id="month/2026-11/1/free")
    else:
        space.post("/journeys", place=0)
    needed = 3 if award in ("trip", "monthly") else 1
    assert [g["can_undo"] for g in space.get()["goals"]] == [True] * (4 - needed) + [False] * needed
    for gid in goals[: 4 - needed]:
        space.post(f"/goals/{gid}/undo", submission_id=uuid4().hex)
    space.post(f"/goals/{goals[-1]}/undo", submission_id=uuid4().hex, status=409)
    assert space.get()["energy"] == needed
    assert space.get("/rewards")["months"][0]["days"] == 1


def test_monthly_claim_uses_only_first_earned_day(space: Space) -> None:
    goal = space.goal()
    path = f"/goals/{goal}"
    space.put("/rewards", enabled=False)
    space.post(path + "/complete")
    space.day += timedelta(days=1)
    space.put("/rewards", enabled=True)
    space.post(path + "/complete")
    space.day += timedelta(days=1)
    space.post(path + "/complete")
    key = "month/2026-11/1/free"
    space.post("/rewards/claim", id=key)
    space.post(path + "/undo", submission_id=uuid4().hex)
    assert space.get("/rewards")["months"][0]["days"] == 1
    assert not space.post("/rewards/claim", id=key)["credited"]
    space.day -= timedelta(days=1)
    space.post(path + "/undo", submission_id=uuid4().hex, status=409)
    space.day -= timedelta(days=1)
    space.post(path + "/undo", submission_id=uuid4().hex)
    assert space.get()["experience"] == space.get()["stars"] == 1


def test_seven_day_reward_uses_each_days_energy_requirement(space: Space) -> None:
    goals = [space.goal(name) for name in ("喝水", "散步", "画画")]
    start = space.day
    for offset in range(8):
        space.day = start + timedelta(days=offset)
        if offset == 2:
            space.post("/gentle")
        for gid in goals:
            space.post(f"/goals/{gid}/complete")
        if offset == 0:
            space.post("/journeys", place=0)
    space.post("/rewards/claim", id="month/2026-11/7/free")
    for offset, needed in enumerate((1, 3, 1, 3, 3, 3, 3, 0)):
        space.day = start + timedelta(days=offset)
        assert sum(not g["can_undo"] for g in space.get()["goals"]) == needed


def test_settlement_counts_legacy_checkins_before_recent_goals(space: Space, db: Session) -> None:
    extra = space.goal("散步")
    for _ in range(3):
        gid = space.goal()
        db.add(CheckIn(goal_id=gid, day=space.day))
        db.commit()
    space.post(f"/goals/{extra}/complete")
    key = space.get("/rewards")["weekly"][0]["id"]
    for prize in ("goal", key, "month/2026-11/1/free"):
        space.post("/rewards/claim", id=prize)
    space.post("/journeys", place=0)
    space.post(f"/goals/{extra}/undo", submission_id=uuid4().hex)
    assert space.get()["energy"] == 3


def test_monthly_catchup_membership_and_disabling(space: Space, db: Session) -> None:
    gid = space.goal()
    space.post(f"/goals/{gid}/complete")
    month = space.get("/rewards")["months"][0]
    assert month["days"] == 1 and month["claim_until"] == "2026-12-14"
    free, plus = [r for r in month["rewards"] if r["target"] == 1]
    assert free["state"] == "ready" and plus["state"] == "premium"
    space.post("/rewards/claim", id=plus["id"], status=403)
    space.put("/rewards", enabled=False)
    space.post("/rewards/claim", id=free["id"], status=409)
    space.day = date(2026, 12, 1)
    space.post(f"/goals/{gid}/complete")
    space.put("/rewards", enabled=True)
    assert space.get("/rewards")["months"][0]["days"] == 0
    space.post("/rewards/claim", id=free["id"])
    sub = db.exec(select(Subscription)).one()
    sub.status = "subscribed_active"
    db.commit()
    for _ in range(2):
        space.post("/rewards/claim", id=plus["id"])
    sub.status = "subscription_expired"
    db.commit()
    assert space.get()["stars"] == free["stars"] + plus["stars"]
    assert all(
        r["state"] == "claimed"
        for r in space.get("/rewards")["months"][1]["rewards"]
        if r["target"] == 1
    )
    space.day = date(2026, 12, 15)
    assert len(space.get("/rewards")["months"]) == 1
    space.post("/rewards/claim", id=free["id"], status=404)


def test_egg_rebinding_once_per_completion_and_weekly_area_snapshots(space: Space) -> None:
    gid = space.goal(area="饮食")
    other = space.goal("吃早餐", area="饮食")
    once = space.post("/goals", title="一次")["id"]
    space.put("/egg", goal_id=once, status=409)
    space.put("/egg", goal_id=gid)
    for n in range(7):
        if n == 2:
            space.post(f"/goals/{gid}/pause")
            space.put("/egg", goal_id=other)
            gid = other
        event = uuid4().hex
        for attempt in range(2):
            receipt = space.post(f"/goals/{gid}/complete", submission_id=event)
            assert receipt.get("hatched", False) == (n == 6 and attempt == 0)
        assert space.get()["egg"]["count"] == n + 1
        if n == 2:
            item = next(r for r in space.get("/rewards")["weekly"] if "饮食" in r["title"])
            assert item["state"] == "ready" and "吃早餐" in item["goals"]
            space.post("/rewards/claim", id=item["id"])
        space.day += timedelta(days=1)
    egg = space.get("/rewards")["egg"]
    assert egg["pet"] in {"团子兔", "团子鸡", "团子猫"}
    space.put("/egg", following=True)
    assert space.get()["egg"]["following"]


def test_hatching_locks_all_rebound_egg_credits_only(space: Space) -> None:
    a, b, other = (space.goal(name) for name in ("喝水", "散步", "画画"))
    space.put("/egg", goal_id=a)
    for _ in range(5):
        space.post(f"/goals/{a}/complete")
        space.day += timedelta(days=1)
    for gid in (other, a):
        space.post(f"/goals/{gid}/complete")
    assert space.get()["goals"][0]["can_undo"]
    space.put("/egg", goal_id=b)
    space.post(f"/goals/{b}/complete")
    home = space.get()
    assert home["egg"]["pet"] and home["egg"]["count"] == 7
    assert [g["can_undo"] for g in home["goals"]] == [False, False, True]
    for gid in (a, b):
        space.post(f"/goals/{gid}/undo", submission_id=uuid4().hex, status=409)
    space.post(f"/goals/{other}/undo", submission_id=uuid4().hex)
    assert space.get()["egg"]["count"] == 7


def test_concurrent_goal_and_claim_retries_settle_once(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    engine = conftest.test_engine
    sqlite = engine.url.database in (None, ":memory:")
    if sqlite:
        engine = create_engine(f"sqlite:///{tmp_path / 'progress.db'}")
        SQLModel.metadata.create_all(engine)
        monkeypatch.setattr(conftest, "test_engine", engine)
    try:
        space = Space(client, monkeypatch)
        goal = space.goal(target=2)
        space.put("/egg", goal_id=goal)
        barrier = Barrier(4)

        def submit(payload: str) -> bool:
            barrier.wait(timeout=15)
            if payload == "claim":
                return bool(space.post("/rewards/claim", id="goal")["credited"])
            return bool(space.post(f"/goals/{goal}/complete", submission_id=payload)["credited"])

        with ThreadPoolExecutor(max_workers=4) as workers:
            assert sum(workers.map(submit, [uuid4().hex, uuid4().hex] * 2)) == 1
            assert sum(workers.map(submit, ["claim"] * 4)) == 1
        home = space.get()
        assert home["stars"] == home["experience"] == home["energy"] == home["egg"]["count"] == 1
    finally:
        if sqlite:
            engine.dispose()


def test_undo_deadline_and_archiving_do_not_affect_other_goals(space: Space, db: Session) -> None:
    first = space.goal()
    second = space.goal()
    for gid in (first, second):
        space.post(f"/goals/{gid}/complete", submission_id=uuid4().hex)
    space.post(f"/goals/{first}/retire")
    assert space.get()["goals"][1]["can_undo"]
    record = db.get(GoalProgress, (second, space.day))
    assert record
    record.undo_until = datetime.now(UTC) - timedelta(seconds=1)
    db.commit()
    space.post(f"/goals/{second}/undo", submission_id=uuid4().hex, status=409)
    assert not space.get()["goals"][1]["can_undo"]


def test_failed_practice_rolls_back_receipt_and_undo_resets_target(space: Space) -> None:
    goal = space.goal()
    path = f"/goals/{goal}"
    space.put("/egg", goal_id=goal)
    space.post(path + "/pause")
    event: dict[str, Any] = dict(submission_id=uuid4().hex, kind="focus")
    rejected = space.client.post(
        BASE + "/practices",
        headers={**space.headers, "Origin": "https://test.invalid"},
        json={**event, "goal_id": goal},
    )
    assert rejected.status_code == 409
    assert rejected.headers.get("X-Practice-Conflict") == "goal-unavailable"
    assert (
        "x-practice-conflict" in rejected.headers.get("Access-Control-Expose-Headers", "").lower()
    )
    assert not space.get(f"/history?day={space.day}")["practices"]
    space.post(path + "/resume")
    space.post("/practices", goal_id=goal, **event)
    assert space.get()["egg"]["count"] == 1
    space.post(path + "/undo", submission_id=uuid4().hex)
    assert space.get()["egg"]["count"] == 0
    space.put(path, title="早晚喝水", weekdays="1234567", target=2)
    space.post(path + "/complete", submission_id=uuid4().hex)
    home = space.get()
    assert home["energy"] == 0 and home["goals"][0]["target"] == 2


def test_reset_removes_progress_tables_and_rejects_stale_identity(
    space: Space, db: Session
) -> None:
    gid = space.goal()
    space.put("/egg", goal_id=gid)
    space.post(f"/goals/{gid}/complete", submission_id=uuid4().hex)
    proof = space.client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    verified = {**space.headers, "X-Journal-Proof": proof}
    journal_space = space.client.get(BASE + "/moods", headers=verified).headers["X-Journal-Space"]
    space.client.delete(BASE, headers=verified).raise_for_status()
    for model in (GoalProgress, GoalPlan, EnergyDay, PersonalProgress, CareEvent):
        assert not db.exec(select(model)).all()
    space.client.post(
        BASE + "/adopt",
        headers={"Authorization": space.auth["Authorization"]},
        json={"name": "新宠"},
    ).raise_for_status()
    space.post("/practices", kind="pet", submission_id=uuid4().hex, status=409)
    stale = {**verified, "X-Journal-Space": journal_space}
    assert (
        space.client.post(BASE + "/moods", headers=stale, json={"mood": "旧心情"}).status_code
        == 403
    )
    assert space.client.get(BASE + "/moods", headers=verified).json() == []


def test_bulk_order_rejects_foreign_paused_duplicate_and_outdated_ids(space: Space) -> None:
    a, b, c = [space.goal(title=title) for title in ("喝水", "吃饭", "散步")]
    other = login(space.client, "13800000002")
    space.client.post(BASE + "/adopt", headers=other, json={"name": "小猪"}).raise_for_status()
    foreign = space.client.post(BASE + "/goals", headers=other, json={"title": "他人"}).json()["id"]
    space.put("/goal-order", ids=[c, a, b])
    space.put("/goal-order", ids=[c, a, b])
    assert [g["id"] for g in space.get()["goals"]] == [c, a, b]
    space.post(f"/goals/{b}/pause")
    for ids in ([a, c, b], [a, c, c], [a, c, foreign], [a, c, 90000]):
        space.put("/goal-order", ids=ids, status=409)
    assert [g["id"] for g in space.get()["goals"]] == [c, a, b]
    old = space.headers
    space.day += timedelta(days=1)
    assert (
        space.client.put(BASE + "/goal-order", headers=old, json={"ids": [a, c]}).status_code == 409
    )


def test_story_replies_suit_pig_and_preserve_discovery_ids() -> None:
    from app.services import personal_catalog as catalog

    assert len(catalog.STORIES) == len(catalog.STORY_TRAITS) == 28
    for index, story in enumerate(catalog.STORIES):
        assert "爪" not in str(story)
        assert catalog.SHOP[f"find_{index}"][0] == story.title


def test_startup_adds_tables_to_existing_progress_without_resetting_old_space(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    from sqlalchemy import inspect

    from app.core import database
    from app.core.security import create_access_token
    from app.main import app
    from app.models.personal import Journey, PersonalVisit, Possession, StarEntry
    from app.models.user import User

    day = date(2026, 12, 3)
    prior = day - timedelta(days=1)
    monkeypatch.setattr(personal_service, "local_day", lambda offset: day)
    engine = create_engine(f"sqlite:///{tmp_path / 'legacy-personal.db'}")
    monkeypatch.setattr(database, "engine", engine)
    monkeypatch.setattr(conftest, "test_engine", engine)
    added = {"personalprogress", "goalplan", "goalprogress", "careevent", "energyday"}
    old = [
        table
        for name, table in SQLModel.metadata.tables.items()
        if name not in added and not name.startswith("social")
    ]
    try:
        SQLModel.metadata.create_all(engine, tables=old)
        assert not added.intersection(inspect(engine).get_table_names())
        with Session(engine) as db:
            user = User(role="admin", nickname="小明", phone="13800000001")
            db.add(user)
            db.flush()
            uid = user.account_id
            pet = Companion(user_id=uid, name="年糕", experience=9, adopted_on=prior)
            db.add(pet)
            db.flush()
            identity = pet.companion_id
            goal = DailyGoal(user_id=uid, title="散步", weekdays="1234567", start_day=prior)
            db.add(goal)
            db.flush()
            gid = goal.id
            db.add_all(
                [
                    CheckIn(goal_id=gid, day=prior),
                    PersonalVisit(user_id=uid, day=prior),
                    Journey(
                        user_id=uid,
                        day=prior,
                        story=0,
                        answer=0,
                        stars=6,
                        returns_at=datetime.now(UTC) - timedelta(minutes=5),
                    ),
                    StarEntry(user_id=uid, reference="journey/1", amount=6),
                    Possession(user_id=uid, item="find_0", equipped=True),
                ]
            )
            db.commit()
        headers = {
            "Authorization": "Bearer " + create_access_token({"sub": str(uid)}),
            "X-Companion-Id": identity,
            "X-Personal-Day": str(day),
        }
        for i in range(2):
            with TestClient(app) as client:
                tables = inspect(engine).get_table_names()
                assert added.issubset(tables) and "socialapproval" in tables
                home = client.get(BASE, headers=headers).json()
                assert home["companion_id"] == identity and home["name"] == "年糕"
                assert home["coat"] == ("rose" if i == 0 else "cream")
                assert (
                    home["experience"] == 9
                    and home["stars"] == 6
                    and home["equipped"] == ["find_0"]
                )
                assert home["last_memory"]["answer"] == 0 and home["goals"][0]["target"] == 1
                assert client.get(BASE + "/social", headers=headers).json() == {"enabled": False}
                client.put(
                    BASE + "/companion/coat", headers=headers, json={"coat": "cream"}
                ).raise_for_status()
                client.post(BASE + "/visits", headers=headers).raise_for_status()
                client.put(
                    f"{BASE}/goals/{gid}",
                    headers=headers,
                    json={"title": "做操", "weekdays": "1234567"},
                ).raise_for_status()
                assert client.get(BASE, headers=headers).json()["visit_streak"] == 2
                historical = client.get(f"{BASE}/history?day={prior}", headers=headers).json()
                assert historical["goals"][0]["title"] == "散步"
    finally:
        engine.dispose()
