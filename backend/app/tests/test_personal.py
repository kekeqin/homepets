from datetime import UTC, date, datetime, timedelta
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import Engine, event
from sqlmodel import Session, select

from app.core.config import settings
from app.core.security import create_access_token
from app.models.family import Family
from app.models.personal import CheckIn, Companion, DailyGoal, Journey, MoodEntry, PersonalVisit
from app.models.subscription import Subscription
from app.models.user import User
from app.services import personal_catalog, personal_service


def login(client: TestClient, phone: str = "13800000001") -> dict[str, str]:
    response = client.post("/api/auth/login?personal=true", json={"phone": phone, "code": "123456"})
    return {"Authorization": "Bearer " + response.json()["access_token"]}


@pytest.mark.parametrize("identity", [{"phone": "13800000002"}, {"apple_sub": "member-apple"}])
def test_separately_signed_in_member_has_own_space_and_preserves_family_role(
    client: TestClient, db: Session, identity: dict[str, str]
) -> None:
    owner = login(client)
    family = client.post("/api/personal/family", headers=owner).json()["family_id"]
    member = User(**identity, nickname="独立成员", role="child", family_id=family)
    db.add(member)
    db.commit()
    uid = member.account_id
    headers = {"Authorization": "Bearer " + create_access_token({"sub": str(uid)})}
    assert client.get("/api/personal", headers=headers).json()["adopted"] is False
    client.post("/api/personal/adopt", headers=headers, json={"name": "小满"}).raise_for_status()
    assert client.get("/api/personal", headers=headers).json()["name"] == "小满"
    assert client.get("/api/personal", headers=owner).json()["adopted"] is False
    assert client.post("/api/personal/family", headers=headers).json()["family_id"] == family
    db.refresh(member)
    assert member.role == "child"
    client.delete(f"/api/families/{family}/members/{uid}", headers=owner).raise_for_status()
    assert client.get("/api/personal", headers=headers).json()["name"] == "小满"
    created = client.post("/api/personal/family", headers=headers).json()["family_id"]
    db.refresh(member)
    new_family = db.get(Family, created)
    assert created != family and new_family is not None and new_family.owner_id == uid
    assert member.role == "admin"


def test_family_only_profile_cannot_open_a_personal_space(client: TestClient, db: Session) -> None:
    profile = User(nickname="家庭档案", role="child")
    db.add(profile)
    db.commit()
    headers = {"Authorization": "Bearer " + create_access_token({"sub": str(profile.id)})}
    assert client.get("/api/personal", headers=headers).status_code == 403
    assert (
        client.post("/api/personal/adopt", headers=headers, json={"name": "星星"}).status_code
        == 403
    )
    assert client.post("/api/personal/family", headers=headers).status_code == 403


def test_journal_retry_and_stale_deletion_leave_only_the_intended_entry(
    client: TestClient, db: Session
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "点点"}).raise_for_status()
    proof = client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    verified = {**headers, "X-Journal-Proof": proof}
    pet = db.exec(select(Companion)).one()
    pet.journal_key = None
    db.add(pet)
    db.add(MoodEntry(id=81, user_id=pet.user_id, day=date.today(), mood="平静", note="旧日记"))
    db.commit()
    opened = client.get(base + "/moods", headers=verified)
    space = opened.headers["X-Journal-Space"]
    assert opened.json()[0]["note"] == "旧日记"
    client.delete(base + "/moods", headers=verified).raise_for_status()
    first = {
        "mood": "期待",
        "note": "明天出去走走",
        "submission_id": "a" * 32,
        "journal_key": space,
    }

    def save(body: dict[str, str]) -> int:
        return client.post(base + "/moods", headers=verified, json=body).status_code

    def entries() -> list[dict[str, Any]]:
        return list(client.get(base + "/moods", headers=verified).json())

    assert save(first) == save(first) == 200
    (first_entry,) = entries()
    assert save({**first, "note": "另一件事"}) == 409
    assert save({"mood": "期待", "note": "无效\0内容"}) == 422
    assert client.delete(base + f"/moods/{2**70}", headers=verified).status_code == 422
    assert entries() == [first_entry]
    old_id = first_entry["id"]
    assert old_id != 81
    if db.get_bind().dialect.name == "sqlite":
        assert old_id > 81
    client.delete(base + f"/moods/{old_id}", headers=verified).raise_for_status()
    assert save(first) == 410
    second = {**first, "submission_id": "b" * 32}
    assert save(second) == 200
    client.delete(base + f"/moods/{old_id}", headers=verified).raise_for_status()
    (next_entry,) = entries()
    assert next_entry["id"] != old_id
    client.delete(base + "/moods", headers=verified).raise_for_status()
    assert save(second) == 410
    assert entries() == []
    client.delete(base, headers=verified).raise_for_status()
    client.post(base + "/adopt", headers=headers, json={"name": "新伙伴"}).raise_for_status()
    assert save(second) == 403
    assert save({"mood": "期待", "journal_key": space}) == 403
    assert (
        client.get(base + "/moods", headers={**verified, "X-Journal-Space": space}).status_code
        == 403
    )
    assert (
        client.delete(base + "/moods", headers={**verified, "X-Journal-Space": space}).status_code
        == 403
    )
    assert entries() == []


def test_home_and_departure_bound_queries_with_checkins_and_old_journeys(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    day = date(2026, 11, 23)
    monkeypatch.setattr(personal_service, "local_day", lambda offset: day)
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "团团"}).raise_for_status()
    pet = db.exec(select(Companion)).one()
    uid = pet.user_id
    headers["X-Companion-Id"] = pet.companion_id
    yesterday = day - timedelta(days=1)
    goals = [
        DailyGoal(user_id=uid, title="散步", weekdays="", start_day=day, finished=True)
        for _ in range(128)
    ]
    db.add_all(goals)
    db.add(
        DailyGoal(user_id=uid, title="伸展", weekdays="7", start_day=yesterday, deferred_until=day)
    )
    db.flush()
    db.add_all(CheckIn(goal_id=goal.id, day=day) for goal in goals)
    for gap in range(1, 101):
        db.add(
            Journey(
                user_id=uid,
                day=day - timedelta(days=gap),
                story=0,
                returns_at=datetime.now(UTC) - timedelta(days=gap),
                stars=6,
                answer=1 if gap == 1 else None,
            )
        )
    db.commit()
    queries: list[int] = []

    def record_select(_conn: Any, _cursor: Any, sql: str, params: Any, *_args: Any) -> None:
        if sql.lstrip().lower().startswith(("select", "with")):
            queries.append(len(params))

    engine = db.get_bind()
    event.listen(engine, "before_cursor_execute", record_select)
    try:
        response = client.get(base, headers=headers, params={"journey_limit": 12})
        response.raise_for_status()
        home = response.json()
        assert home["energy"] == 128 and len(home["goals"]) == 129
        assert home["goals"][-1]["visible"] and not home["goals"][-1]["done"]
        assert len(home["journeys"]) == 12 and home["next_before"] is not None
        assert home["last_memory"]["id"] == home["discoveries"]["find_0"]["id"]
        home_queries = queries.copy()
        queries.clear()
        client.post(base + "/journeys", headers=headers, json={"place": 0}).raise_for_status()
        assert len(home_queries) <= 7
        assert len(queries) <= 7
        assert max(home_queries) < 20  # No IN (...) containing every completed goal.
    finally:
        event.remove(engine, "before_cursor_execute", record_select)


def test_home_compression_preserves_json_and_skips_small_responses(client: TestClient) -> None:
    headers = login(client)
    base = "/api/personal"
    compressed = {**headers, "Accept-Encoding": "gzip"}
    starter = client.get(base, headers=compressed)
    assert "content-encoding" not in starter.headers
    client.post(base + "/adopt", headers=headers, json={"name": "团团"}).raise_for_status()
    plain = client.get(base, headers={**headers, "Accept-Encoding": "identity"})
    encoded = client.get(base, headers=compressed)
    assert "Accept-Encoding" in plain.headers["vary"]
    assert encoded.json() == plain.json()
    assert encoded.headers.get("content-encoding") == "gzip"
    assert "Accept-Encoding" in encoded.headers["vary"]
    assert int(encoded.headers["content-length"]) < len(plain.content)
    refused = client.get(base, headers={**headers, "Accept-Encoding": "gzip;q=0, identity"})
    assert "content-encoding" not in refused.headers
    assert "Accept-Encoding" in refused.headers["vary"]
    assert refused.json() == plain.json()
    for encoding in ("GZip, identity;q=0", "gzip;q=1, identity;q=0", "br, gzip;q=0.8"):
        weighted = client.get(base, headers={**headers, "Accept-Encoding": encoding})
        assert weighted.headers["content-encoding"] == "gzip"
        assert weighted.json() == plain.json()


def test_new_goal_returns_its_own_commit_when_another_device_edits_it(
    client: TestClient, isolated_engine: Engine
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()

    def edit_after_commit(_session: Session) -> None:
        with isolated_engine.begin() as connection:
            connection.exec_driver_sql("UPDATE dailygoal SET title='changed'")

    event.listen(Session, "after_commit", edit_after_commit)
    try:
        added = client.post(base + "/goals", headers=headers, json={"title": "喝水"}).json()
    finally:
        event.remove(Session, "after_commit", edit_after_commit)
    assert added["title"] == "喝水"
    assert client.get(base, headers=headers).json()["goals"][0]["title"] == "changed"


def test_old_goal_and_journey_ids_are_invalid_after_readoption(client: TestClient) -> None:
    headers = login(client)
    base = "/api/personal"
    proof = client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]

    def start() -> tuple[int, int]:
        client.post(base + "/adopt", headers=headers, json={"name": "圆圆"}).raise_for_status()
        gid = client.post(base + "/goals", headers=headers, json={"title": "伸懒腰"}).json()["id"]
        client.post(base + f"/goals/{gid}/complete", headers=headers).raise_for_status()
        jid = client.post(base + "/journeys", headers=headers, json={"place": 0}).json()["id"]
        return gid, jid

    old_goal, old_trip = start()
    assert client.delete(base, headers={**headers, "X-Journal-Proof": proof}).status_code == 409
    proof = client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    client.delete(base, headers={**headers, "X-Journal-Proof": proof}).raise_for_status()
    new_goal, new_trip = start()
    assert new_goal != old_goal and new_trip != old_trip
    assert client.post(base + f"/goals/{old_goal}/retire", headers=headers).status_code == 404
    assert (
        client.post(
            base + f"/journeys/{old_trip}/respond", headers=headers, json={"answer": 0}
        ).status_code
        == 404
    )


def test_story_replies_match_each_choice_and_replay_after_settlement(client: TestClient) -> None:
    now = datetime.now(UTC)
    for index in range(len(personal_catalog.STORIES)):
        trip = Journey(user_id=1, day=date.today(), story=index, returns_at=now, stars=3)
        assert personal_service.travel_view(trip, now)["companion_reply"] is None
        lines = []
        for choice in (0, 1):
            trip.answer = choice
            view = personal_service.travel_view(trip, now)
            assert len(view["answers"]) == 2
            line = view["companion_reply"]
            assert line and line not in view["answers"]
            lines.append(line)
        assert lines[0] != lines[1]
        assert (
            personal_service.travel_view(trip, now - timedelta(minutes=1))["companion_reply"]
            is None
        )

    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    goal = client.post(base + "/goals", headers=headers, json={"title": "喝水"}).json()["id"]
    client.post(f"{base}/goals/{goal}/complete", headers=headers).raise_for_status()
    journey = client.post(base + "/journeys", headers=headers, json={"place": 0}).json()
    url = f"{base}/journeys/{journey['id']}"
    receipt = client.post(url + "/respond", headers=headers, json={"answer": 1}).json()
    assert "窗" in receipt["companion_reply"]
    assert client.post(url + "/respond", headers=headers, json={"answer": 1}).json() == receipt
    assert (
        client.post(url + "/read", headers=headers).json()["companion_reply"]
        == receipt["companion_reply"]
    )
    assert (
        client.get(base + "/journeys", headers=headers).json()["journeys"][0]["companion_reply"]
        == receipt["companion_reply"]
    )
    assert client.get(base, headers=headers).json()["stars"] == journey["stars"]


@pytest.mark.parametrize("legacy_claim", [False, True])
def test_late_response_preserves_the_trip_that_awarded_a_keepsake(
    client: TestClient, db: Session, legacy_claim: bool
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    uid = client.get("/api/auth/me", headers=headers).json()["id"]
    now = datetime.now(UTC)
    trips = [
        Journey(
            user_id=uid, day=(now - timedelta(days=gap)).date(), story=0, returns_at=now, stars=6
        )
        for gap in (15, 1)
    ]
    db.add_all(trips)
    db.commit()
    earlier, first_claim = (trip.id for trip in trips)

    def respond(trip_id: int | None, answer: int) -> dict[str, Any]:
        result = client.post(
            f"{base}/journeys/{trip_id}/respond", headers=headers, json={"answer": answer}
        )
        result.raise_for_status()
        return dict(result.json())

    respond(first_claim, 1)
    if legacy_claim:
        # An older worker in a rolling deployment can still settle a trip without the marker.
        claimed_trip = db.get(Journey, first_claim)
        assert claimed_trip is not None
        db.refresh(claimed_trip)
        claimed_trip.new_keepsake = None
        db.add(claimed_trip)
        db.commit()
    respond(earlier, 0)
    home = client.get(base, headers=headers).json()
    assert home["discoveries"]["find_0"]["id"] == first_claim
    assert home["owned"].count("find_0") == 1 and home["stars"] == 12
    assert respond(earlier, 0)["new_keepsake"] is False
    assert respond(first_claim, 1)["new_keepsake"] is (None if legacy_claim else True)
    assert client.get(base, headers=headers).json()["stars"] == 12
    another = Journey(user_id=uid, day=now.date(), story=1, returns_at=now, stars=6)
    db.add(another)
    db.commit()
    respond(another.id, 0)
    place = base + "/equip/find_0?expected_keepsake="
    assert client.post(place, headers=headers).json()["changed"] is True
    assert client.post(place, headers=headers).json()["changed"] is False
    assert (
        client.post(base + "/equip/find_1?expected_keepsake=", headers=headers).status_code == 409
    )
    room = client.get(base, headers=headers, params={"journey_limit": 1}).json()
    assert room["last_memory"]["id"] == another.id
    assert (room["keepsake_memory"]["id"], room["keepsake_memory"]["answer"]) == (first_claim, 1)
    replace = client.post(base + "/equip/find_1?expected_keepsake=find_0", headers=headers)
    assert replace.json()["changed"] is True
    replaced = client.get(base, headers=headers).json()
    assert replaced["equipped"] == ["find_1"]
    assert "find_0" in replaced["owned"]
    client.post(base + "/equip/find_1?wear=false", headers=headers).raise_for_status()
    assert client.get(base, headers=headers).json()["keepsake_memory"] is None


def test_first_evening_and_private_journal(client: TestClient, db: Session) -> None:
    headers = login(client)
    base = "/api/personal"

    def post(path: str, body: dict[str, Any] | None = None) -> dict[str, Any]:
        response = client.post(base + path, headers=headers, json=body or {})
        assert response.is_success, response.text
        return dict(response.json())

    assert client.get("/api/auth/me", headers=headers).json()["family_id"] is None
    post("/adopt", {"name": "团团"})
    goal = post("/goals", {"title": "喝水", "weekdays": "1234567"})
    for _ in range(2):
        post(f"/goals/{goal['id']}/complete")
    post("/gentle")
    trip = post("/journeys", {"place": 0})
    assert post("/journeys", {"place": 0})["id"] == trip["id"]
    for _ in range(2):
        post(f"/journeys/{trip['id']}/respond", {"answer": 1})
    post("/equip/find_0")
    home = client.get(base, headers=headers).json()
    assert (home["experience"], home["stars"], home["equipped"]) == (1, 3, ["find_0"])
    assert client.post(base + "/redeem/cap", headers=headers).status_code == 409
    assert client.post(base + "/redeem/rain_head", headers=headers).status_code == 403
    assert client.get(base + "/moods", headers=headers).status_code == 403
    proof = client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    verified = {**headers, "X-Journal-Proof": proof}
    assert client.post(
        base + "/moods", headers=verified, json={"mood": "平静", "note": "今天的回忆"}
    ).is_success
    assert "今天的回忆" not in client.get(base, headers=headers).text
    assert (
        client.get(
            base + "/moods", headers={**login(client, "13800000002"), "X-Journal-Proof": proof}
        ).status_code
        == 403
    )
    assert client.delete(base + "/moods", headers=verified).is_success
    post("/family")
    assert (
        client.get("/api/auth/me", headers=headers).json()["purchase_identity"].startswith("user_")
    )
    assert client.delete(base, headers=verified).is_success
    assert client.get("/api/auth/me", headers=headers).json()["family_id"] is not None


def test_archive_after_expiry(client: TestClient, db: Session) -> None:
    headers = login(client)
    client.post("/api/personal/adopt", headers=headers, json={"name": "点点"})
    sub = db.exec(select(Subscription)).one()
    sub.status = "subscribed_active"
    db.add(sub)
    db.commit()
    goal = client.post("/api/personal/goals", headers=headers, json={"title": "伸懒腰"}).json()
    client.post(f"/api/personal/goals/{goal['id']}/complete", headers=headers)
    trip = client.post("/api/personal/journeys", headers=headers, json={"place": 1}).json()
    sub.status = "subscription_expired"
    journey = db.exec(select(Journey)).one()
    journey.returns_at = datetime.now(UTC) - timedelta(days=1)
    db.add(journey)
    db.add(sub)
    db.commit()
    assert client.post(
        f"/api/personal/journeys/{trip['id']}/respond", headers=headers, json={"answer": 0}
    ).is_success


def test_normal_day_rewards_and_owned_wardrobe_after_expiry(
    client: TestClient, db: Session
) -> None:
    headers = login(client)
    client.post("/api/personal/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    sub = db.exec(select(Subscription)).one()
    sub.status = "subscribed_active"
    db.add(sub)
    db.commit()
    goal = client.post(
        "/api/personal/goals", headers=headers, json={"title": "喝水", "weekdays": "1234567"}
    ).json()
    done_url = f"/api/personal/goals/{goal['id']}/complete"
    client.post(done_url, headers=headers).raise_for_status()
    trip = client.post("/api/personal/journeys", headers=headers, json={"place": 0}).json()
    client.post(
        f"/api/personal/journeys/{trip['id']}/respond", headers=headers, json={"answer": 0}
    ).raise_for_status()
    # Advance the calendar without moving the server clock used for travel.
    old = db.get(Journey, trip["id"])
    assert old is not None
    old.day -= timedelta(days=1)
    db.add(old)
    db.commit()
    assert (
        client.post("/api/personal/journeys", headers=headers, json={"place": 0}).status_code == 409
    )
    for title in ("散步", "伸展"):
        goal = client.post("/api/personal/goals", headers=headers, json={"title": title}).json()
        client.post(
            f"/api/personal/goals/{goal['id']}/complete", headers=headers
        ).raise_for_status()
    trip = client.post("/api/personal/journeys", headers=headers, json={"place": 1}).json()
    assert trip["ready"] is False
    response_url = f"/api/personal/journeys/{trip['id']}/respond"
    assert client.post(response_url, headers=headers, json={"answer": 1}).status_code == 409
    current = db.get(Journey, trip["id"])
    assert current is not None
    current.returns_at = datetime.now(UTC) - timedelta(minutes=1)
    db.add(current)
    db.commit()
    client.post(response_url, headers=headers, json={"answer": 1}).raise_for_status()
    for _ in range(2):
        client.post("/api/personal/redeem/rain_head", headers=headers).raise_for_status()
    sub.status = "subscription_expired"
    db.add(sub)
    db.commit()
    client.post("/api/personal/equip/rain_head", headers=headers).raise_for_status()
    home = client.get("/api/personal", headers=headers).json()
    assert home["experience"] == 3 and home["stars"] == 0
    assert "rain_head" in home["equipped"]
    assert client.post("/api/personal/redeem/rain_neck", headers=headers).status_code == 403


def test_paused_enrollment_keeps_existing_family_access(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = login(client)
    monkeypatch.setattr(settings, "PERSONAL_ENROLLMENT_OPEN", False)
    assert client.get("/api/personal", headers=headers).json()["enrollment_open"] is False
    assert (
        client.post("/api/personal/adopt", headers=headers, json={"name": "团团"}).status_code
        == 503
    )
    first = client.post("/api/personal/family", headers=headers).json()
    assert client.post("/api/personal/family", headers=headers).json() == first


def test_edit_and_retire_goal_preserves_earned_progress(client: TestClient) -> None:
    headers = login(client)
    other = login(client, "13800000002")
    client.post("/api/personal/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    url = "/api/personal/goals"
    gid = client.post(url, headers=headers, json={"title": "喝水", "weekdays": "1234567"}).json()[
        "id"
    ]
    path = f"{url}/{gid}"
    client.post(path + "/complete", headers=headers).raise_for_status()
    change = {"title": "几口温水", "weekdays": "753"}
    assert client.put(path, headers=other, json=change).status_code == 404
    assert client.post(path + "/retire", headers=other).status_code == 404
    client.put(path, headers=headers, json=change).raise_for_status()
    home = client.get("/api/personal", headers=headers).json()
    assert home["goals"][0]["weekdays"] == "357"
    client.post(path + "/retire", headers=headers).raise_for_status()
    client.post(path + "/retire", headers=headers).raise_for_status()
    home = client.get("/api/personal", headers=headers).json()
    assert home["goals"][0]["done"] and home["goals"][0]["finished"]
    assert (home["energy"], home["experience"]) == (1, 1)


def test_retry_editing_a_checked_goal_to_once_confirms_saved_result(client: TestClient) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    goal = client.post(
        base + "/goals", headers=headers, json={"title": "喝水", "weekdays": "1234567"}
    ).json()
    path = f"{base}/goals/{goal['id']}"
    client.post(path + "/complete", headers=headers).raise_for_status()

    change = {"title": "喝一杯温水", "weekdays": ""}
    client.put(path, headers=headers, json=change).raise_for_status()
    assert client.put(path, headers=headers, json=change).status_code == 200
    assert client.put(path, headers=headers, json={**change, "weekdays": "1"}).status_code == 409
    home = client.get(base, headers=headers).json()
    saved = home["goals"][0]
    assert (saved["title"], saved["weekdays"], saved["done"], saved["finished"]) == (
        "喝一杯温水",
        "",
        True,
        True,
    )
    assert (home["energy"], home["experience"]) == (1, 1)


def test_visits_include_unadopted_and_do_not_reappear_after_deletion(
    client: TestClient, db: Session
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.get(base, headers=headers).raise_for_status()
    assert not db.exec(select(PersonalVisit)).all()
    for _ in range(2):
        client.post(base + "/visits", headers=headers).raise_for_status()
    assert len(db.exec(select(PersonalVisit)).all()) == 1
    proof = client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    client.delete(base, headers={**headers, "X-Journal-Proof": proof}).raise_for_status()
    client.get(base, headers=headers).raise_for_status()
    assert not db.exec(select(PersonalVisit)).all()


def test_archive_pagination_and_gentle_day_cutoff(client: TestClient, db: Session) -> None:
    base = "/api/personal"
    headers = login(client)
    other = login(client, "13800000002")
    client.post(base + "/adopt", headers=headers, json={"name": "团团"}).raise_for_status()
    uid = client.get("/api/auth/me", headers=headers).json()["id"]
    today = datetime.fromisoformat(client.get(base, headers=headers).json()["day"]).date()
    now = datetime.now(UTC)
    for gap in (3, 2, 1):
        db.add(
            Journey(
                user_id=uid,
                day=today - timedelta(days=gap),
                story=3 - gap,
                returns_at=now - timedelta(days=gap),
                stars=6,
                answer=0 if gap == 3 else None,
            )
        )
    db.commit()
    preview = client.get(base, headers=headers, params={"journey_limit": 1}).json()
    assert len(preview["journeys"]) == 1
    page = client.get(
        base + "/journeys", headers=headers, params={"before": preview["next_before"], "limit": 1}
    ).json()
    trip = page["journeys"][0]
    assert not trip["read"] and page["next_before"] == trip["id"]
    assert trip["day"] == str(today - timedelta(days=2))
    read = client.post(f"{base}/journeys/{trip['id']}/read", headers=headers).json()
    assert read["read"] and read["answer"] is None
    last = client.get(base + "/journeys", headers=headers, params={"before": trip["id"]}).json()
    assert last["next_before"] is None
    assert last["journeys"][0]["id"] == preview["discoveries"]["find_0"]["id"]
    assert preview["last_memory"]["id"] == last["journeys"][0]["id"]
    assert not client.get(base + "/journeys", headers=other).json()["journeys"]
    journey = db.exec(select(Journey).where(Journey.day == today - timedelta(days=1))).one()
    journey.returns_at = now + timedelta(hours=1)
    db.add(journey)
    db.commit()
    client.post(base + "/gentle", headers=headers).raise_for_status()
    journey.day = today
    db.add(journey)
    db.commit()
    client.post(base + "/gentle", headers=headers).raise_for_status()
    from app.models.personal import PetDay

    settings_row = db.get(PetDay, (uid, today))
    assert settings_row is not None
    db.delete(settings_row)
    db.commit()
    assert client.post(base + "/gentle", headers=headers).status_code == 409


def test_snooze_rejects_completed_paused_and_unscheduled_goals(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    day = date(2026, 11, 23)  # Monday
    monkeypatch.setattr(personal_service, "local_day", lambda offset: day)
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    for state in ("completed", "paused", "on_tuesday"):
        goal = client.post(
            base + "/goals",
            headers=headers,
            json={"title": "喝水", "weekdays": "2" if state == "on_tuesday" else "1"},
        ).json()
        path = f"{base}/goals/{goal['id']}"
        if state == "paused":
            client.post(path + "/pause", headers=headers).raise_for_status()
        if state == "completed":
            client.post(path + "/complete", headers=headers).raise_for_status()
        assert client.post(path + "/snooze", headers=headers).status_code == 409
    day += timedelta(days=1)
    home = client.get(base, headers=headers).json()
    assert [g["visible"] for g in home["goals"]] == [False, False, True]
    assert (home["energy"], home["experience"]) == (0, 1)


def test_snoozing_a_weekly_goal_across_weeks_keeps_its_schedule(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    day = date(2026, 11, 22)  # Sunday
    monkeypatch.setattr(personal_service, "local_day", lambda offset: day)
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    goal = client.post(
        base + "/goals", headers=headers, json={"title": "散步", "weekdays": "7"}
    ).json()
    path = f"{base}/goals/{goal['id']}"
    for _ in range(2):
        client.post(path + "/snooze", headers=headers).raise_for_status()
    assert client.get(base, headers=headers).json()["goals"][0]["visible"] is False
    day += timedelta(days=1)
    assert client.get(base, headers=headers).json()["goals"][0]["visible"] is True
    for _ in range(2):
        client.post(path + "/complete", headers=headers).raise_for_status()
    home = client.get(base, headers=headers).json()
    assert (home["energy"], home["experience"]) == (1, 1)
    day += timedelta(days=6)
    goal = client.get(base, headers=headers).json()["goals"][0]
    assert goal["visible"] and not goal["done"] and goal["weekdays"] == "7"


def test_old_snooze_of_a_completed_goal_does_not_create_an_extra_day(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    day = date(2026, 11, 23)
    monkeypatch.setattr(personal_service, "local_day", lambda offset: day)
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    goal_id = client.post(
        base + "/goals", headers=headers, json={"title": "散步", "weekdays": "1"}
    ).json()["id"]
    path = f"{base}/goals/{goal_id}/complete"
    client.post(path, headers=headers).raise_for_status()
    # Earlier versions accepted a stale snooze from another device after check-in.
    saved = db.get(DailyGoal, goal_id)
    assert saved is not None
    saved.skipped_day = day
    saved.deferred_until = day + timedelta(days=1)
    db.add(saved)
    db.commit()
    day += timedelta(days=1)
    assert not client.get(base, headers=headers).json()["goals"][0]["visible"]
    assert client.post(path, headers=headers).status_code == 409
    day += timedelta(days=6)
    assert client.get(base, headers=headers).json()["goals"][0]["visible"]


def test_previous_day_actions_do_not_change_todays_energy_or_departure(
    client: TestClient, monkeypatch: pytest.MonkeyPatch
) -> None:
    day = date(2026, 11, 23)
    monkeypatch.setattr(personal_service, "local_day", lambda offset: day)
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    goal = client.post(
        base + "/goals", headers=headers, json={"title": "喝水", "weekdays": "1234567"}
    ).json()
    path = f"{base}/goals/{goal['id']}"
    yesterday = {**headers, "X-Personal-Day": day.isoformat()}
    day += timedelta(days=1)
    for suffix in ("/complete", "/snooze"):
        assert client.post(path + suffix, headers=yesterday).status_code == 409
    assert client.post(base + "/gentle", headers=yesterday).status_code == 409
    home = client.get(base, headers=headers).json()
    assert not home["gentle"] and home["energy"] == home["experience"] == 0
    today = {**headers, "X-Personal-Day": day.isoformat()}
    client.post(path + "/complete", headers=today).raise_for_status()
    assert client.post(base + "/journeys", headers=yesterday, json={"place": 0}).status_code == 409
    assert not client.get(base, headers=headers).json()["journeys"]
    client.post(base + "/journeys", headers=today, json={"place": 0}).raise_for_status()


def test_conflicting_journey_choices_do_not_claim_success_or_change_rewards(
    client: TestClient,
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    goal = client.post(base + "/goals", headers=headers, json={"title": "休息"}).json()
    client.post(f"{base}/goals/{goal['id']}/complete", headers=headers).raise_for_status()
    trip = client.post(base + "/journeys", headers=headers, json={"place": 0}).json()
    assert client.post(base + "/journeys", headers=headers, json={"place": 1}).status_code == 409
    reply = f"{base}/journeys/{trip['id']}/respond"
    for _ in range(2):
        client.post(reply, headers=headers, json={"answer": 0}).raise_for_status()
    assert client.post(reply, headers=headers, json={"answer": 1}).status_code == 409
    home = client.get(base, headers=headers).json()
    assert home["stars"] == trip["stars"] and home["last_memory"]["answer"] == 0
