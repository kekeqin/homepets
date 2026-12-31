from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from pathlib import Path
from threading import Barrier
from typing import Any
from uuid import uuid4

import pytest
from fastapi.testclient import TestClient
from sqlmodel import Session, SQLModel, create_engine, select

from app.core.config import settings
from app.models.personal import StarEntry
from app.tests import conftest
from app.tests.test_personal import login

BASE = "/api/personal"


class Member:
    def __init__(self, client: TestClient, index: int) -> None:
        self.client = client
        self.phone = f"1380000000{index}"
        self.headers = login(client, self.phone)
        self.uid = client.get("/api/auth/me", headers=self.headers).json()["id"]
        self.name = f"团团{index}"
        client.post(
            BASE + "/adopt", headers=self.headers, json={"name": self.name, "coat": "peach"}
        ).raise_for_status()
        home = self.home()
        self.headers.update({"X-Companion-Id": home["companion_id"], "X-Personal-Day": home["day"]})

    def home(self) -> dict[str, Any]:
        return dict(self.client.get(BASE, headers=self.headers).json())

    def board(self) -> dict[str, Any]:
        response = self.client.get(BASE + "/social", headers=self.headers)
        assert response.headers["Cache-Control"] == "no-store"
        response.raise_for_status()
        return dict(response.json())

    def post(self, path: str, status: int = 200, **data: Any) -> dict[str, Any]:
        response = self.client.request(
            "PUT" if path == "/settings" else "POST",
            BASE + "/social" + path,
            headers=self.headers,
            json=data,
        )
        assert response.status_code == status, response.text
        return dict(response.json())

    def approve(self, db: Session) -> None:
        from app.models.personal_social import SocialApproval

        db.add(
            SocialApproval(
                user_id=self.uid,
                verified_at=datetime.now(UTC) - timedelta(days=2),
                expires_at=datetime.now(UTC) + timedelta(days=30),
            )
        )
        db.commit()

    def goal(self, title: str = "喝水", weekdays: str = "1234567") -> int:
        return int(
            self.client.post(
                BASE + "/goals", headers=self.headers, json={"title": title, "weekdays": weekdays}
            ).json()["id"]
        )

    def connect(self, peer: "Member") -> str:
        peer.post("/request", code=self.post("/invite")["code"])
        key = str(self.board()["friends"][0]["id"])
        self.post(f"/friends/{key}/accept")
        return key


def test_off_by_default_even_for_admin_and_independent_approval_required(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, db: Session
) -> None:
    a = Member(client, 1)
    client.post(BASE + "/family", headers=a.headers).raise_for_status()
    assert a.home()["social_enabled"] is False
    assert a.board() == {"enabled": False}
    a.post("/invite", status=403)
    monkeypatch.setattr(settings, "PERSONAL_SOCIAL_OPEN", True)
    assert a.home()["social_enabled"] is False
    assert a.board() == {"enabled": False}
    a.post("/settings", status=403, allow_visits=True, verified=True)
    a.approve(db)
    assert a.home()["social_enabled"] is True
    assert a.board()["enabled"]
    monkeypatch.setattr(settings, "PERSONAL_SOCIAL_OPEN", False)
    assert a.home()["social_enabled"] is False
    assert a.board() == {"enabled": False}
    a.post("/invite", status=403)


@pytest.fixture
def pair(client: TestClient, monkeypatch: pytest.MonkeyPatch, db: Session) -> tuple[Member, Member]:
    monkeypatch.setattr(settings, "PERSONAL_SOCIAL_OPEN", True)
    a, b = Member(client, 1), Member(client, 2)
    a.approve(db)
    b.approve(db)
    return a, b


def test_invite_rotation_both_confirm_and_revoked_approval_hides_everything(
    pair: tuple[Member, Member], db: Session
) -> None:
    from app.models.personal_social import SocialApproval

    a, b = pair
    old = a.post("/invite")["code"]
    current = a.post("/invite")["code"]
    b.post("/preview", status=404, code=old)
    assert b.post("/preview", code=current) == {"nickname": a.name, "coat": "peach"}
    b.post("/request", code=current)
    assert a.board()["friends"][0]["state"] == "incoming"
    row = b.board()["friends"][0]
    assert row["state"] == "outgoing" and len(row["id"]) == 32
    key = row["id"]
    b.post(f"/friends/{key}/accept", status=409)
    b.post(f"/friends/{key}/greetings", status=409, kind="hug", submission_id=uuid4().hex)
    a.post(f"/friends/{key}/accept")
    assert b.board()["friends"][0]["state"] == "accepted"
    b.post("/preview", status=404, code=current)
    approved = db.get(SocialApproval, a.uid)
    assert approved
    approved.expires_at = datetime.now(UTC) - timedelta(hours=1)
    db.commit()
    assert not b.board()["friends"] and a.board() == {"enabled": False}
    b.post(f"/friends/{key}/greetings", status=404, kind="night", submission_id=uuid4().hex)


def test_closed_visits_muting_reporting_and_blocked_reentry(
    pair: tuple[Member, Member], db: Session
) -> None:
    from app.models.personal_social import SocialReport

    a, b = pair
    key = a.connect(b)
    path = f"/friends/{key}"
    b.post("/settings", allow_visits=False)
    assert not a.board()["friends"][0]["can_visit"]
    a.post(path + "/greetings", status=409, kind="night", submission_id=uuid4().hex)
    b.post("/settings", allow_visits=True)
    a.post(path + "/greetings", status=422, kind="free", text="私密", submission_id=uuid4().hex)
    event = uuid4().hex
    for _ in range(2):
        a.post(path + "/greetings", kind="highfive", submission_id=event)
    assert len(b.board()["greetings"]) == 1
    b.post(path + "/mute")
    assert not b.board()["greetings"]
    b.post(path + "/unmute")
    assert b.board()["greetings"][0]["kind"] == "highfive"
    b.post(path + "/report")
    assert not a.board()["friends"] and not b.board()["greetings"]
    assert db.exec(select(SocialReport)).one()
    a.post("/preview", code=b.post("/invite")["code"], status=404)
    a.post(path + "/greetings", status=404, kind="hug", submission_id=uuid4().hex)


@pytest.mark.parametrize("mode", ["share", "together"])
def test_single_goal_sharing_consent_isolation_and_revocation(
    pair: tuple[Member, Member], mode: str, db: Session
) -> None:
    a, b = pair
    c = Member(a.client, 3)
    c.approve(db)
    path = f"/friends/{a.connect(b)}/shares"
    gid = a.goal()
    a.goal("隐私内容")
    bgoal = b.goal("另一件私事")
    data: dict[str, Any] = {"mode": mode, "title": "喝水", "submission_id": uuid4().hex}
    a.post(path, status=409, goal_id=a.goal(weekdays="1"), **data)
    a.post(path, status=404, goal_id=bgoal, **data)
    a.post(path, status=409, goal_id=gid, mode=mode, title="错误标题", submission_id=uuid4().hex)
    for _ in range(2):
        a.post(path, goal_id=gid, **data)
    pending = b.board()["shares"][0]
    assert (
        pending["title"] == "喝水"
        and pending["state"] == "pending"
        and pending["owner_done"] is None
    )
    link = f"/shares/{pending['id']}"
    c.post(link + "/accept", status=404)
    a.post(link + "/accept", status=409)
    if mode == "together":
        b.post(link + "/accept", goal_id=bgoal, title="另一件私事")
    else:
        b.post(link + "/accept")
    a.client.post(f"{BASE}/goals/{gid}/complete", headers=a.headers).raise_for_status()
    active = b.board()["shares"][0]
    assert active["state"] == "active" and active["owner_done"] is True
    assert active["peer_done"] is (False if mode == "together" else None)
    for value in (
        a.phone,
        "隐私内容",
        "family_id",
        "goal_id",
        "user_id",
        "premium",
        "journal",
        "companion_id",
    ):
        assert value not in str(b.board())
    assert "另一件私事" not in str(a.board())
    b.post(link + "/revoke")
    a.post(path, goal_id=gid, **data, status=410)
    assert not a.board()["shares"] and not b.board()["shares"]
    assert a.home()["experience"] == 1


def test_resuming_consent_updates_the_calendar_after_an_inactive_visit(
    pair: tuple[Member, Member], db: Session
) -> None:
    from app.models.personal_social import SharingClock, SocialApproval

    a, b = pair
    goal = a.goal()
    key = a.connect(b)
    a.post(
        f"/friends/{key}/shares",
        mode="share",
        title="喝水",
        goal_id=goal,
        submission_id=uuid4().hex,
    )
    invitation = b.board()["shares"][0]["id"]
    b.post(f"/shares/{invitation}/accept")
    approved = db.get(SocialApproval, a.uid)
    assert approved
    approved.revoked = True
    db.commit()
    a.client.post(BASE + "/visits", headers=a.headers).raise_for_status()
    assert not b.board()["shares"]
    approved.revoked = False
    db.commit()
    a.client.post(f"{BASE}/goals/{goal}/complete", headers=a.headers).raise_for_status()
    assert b.board()["shares"][0]["owner_done"] is True
    b.client.post(BASE + "/visits", headers=b.headers).raise_for_status()
    assert db.get(SharingClock, b.uid) is None


def test_shared_checkins_follow_each_participant_not_the_reader(
    pair: tuple[Member, Member], monkeypatch: pytest.MonkeyPatch
) -> None:
    from datetime import date

    from app.services import personal_service

    a, b = pair
    today = date.fromisoformat(a.headers["X-Personal-Day"])
    yesterday = today - timedelta(days=1)
    monkeypatch.setattr(
        personal_service, "local_day", lambda offset: today if offset >= 480 else yesterday
    )
    a_goal = a.goal()
    b_goal = b.goal()
    path = f"/friends/{a.connect(b)}/shares"
    a.post(path, mode="together", title="喝水", goal_id=a_goal, submission_id=uuid4().hex)
    invitation = b.board()["shares"][0]["id"]
    b.post(f"/shares/{invitation}/accept", goal_id=b_goal, title="喝水")
    for member, goal in [(a, a_goal), (b, b_goal)]:
        member.client.post(
            f"{BASE}/goals/{goal}/complete", headers=member.headers
        ).raise_for_status()

    for reader in (a, b):
        reader.headers.update({"X-Utc-Offset": "0", "X-Personal-Day": str(yesterday)})
        share = reader.board()["shares"][0]
        assert share["owner_done"] is True and share["peer_done"] is True

    # A new local midnight for A. Neither reader can query A's old status.
    monkeypatch.setattr(
        personal_service,
        "local_day",
        lambda offset: today + timedelta(days=1) if offset >= 480 else today,
    )
    b.headers["X-Personal-Day"] = str(today)
    b.client.post(f"{BASE}/visits", headers=b.headers).raise_for_status()
    shown = b.board()["shares"][0]
    assert shown["owner_done"] is False and shown["peer_done"] is True


@pytest.mark.parametrize("all_shares", [True, False])
def test_can_withdraw_sharing_when_peer_no_longer_approved(
    pair: tuple[Member, Member], db: Session, all_shares: bool
) -> None:
    from app.models.personal_social import SocialApproval

    a, b = pair
    path = f"/friends/{a.connect(b)}/shares"
    a.post(path, mode="share", title="喝水", goal_id=a.goal(), submission_id=uuid4().hex)
    invitation = b.board()["shares"][0]["id"]
    b.post(f"/shares/{invitation}/accept")
    expired = db.get(SocialApproval, b.uid)
    assert expired
    expired.revoked = True
    db.commit()
    assert not a.board()["shares"]
    assert a.board()["can_stop_sharing"]
    a.post("/stop-sharing" if all_shares else f"/shares/{invitation}/revoke")
    expired.revoked = False
    db.commit()
    assert not b.board()["shares"]
    assert not a.board()["can_stop_sharing"]


def test_gift_retries_and_delete_do_not_transfer_or_revoke_owned_items(
    pair: tuple[Member, Member], db: Session
) -> None:
    a, b = pair
    path = f"/friends/{a.connect(b)}"
    event = uuid4().hex
    a.post(path + "/gifts", status=409, item="scarf", price=6, submission_id=event)
    db.add(StarEntry(user_id=a.uid, reference="journey/1", amount=30))
    db.commit()
    a.post(path + "/gifts", status=409, item="scarf", price=1, submission_id=event)
    a.post(path + "/gifts", status=404, item="rain_head", price=12, submission_id=event)
    for _ in range(2):
        a.post(path + "/gifts", item="scarf", price=6, submission_id=event)
    assert a.home()["stars"] == 24 and b.home()["owned"] == ["scarf"]
    a.post(path + "/gifts", status=409, item="scarf", price=6, submission_id=uuid4().hex)
    a.post(
        path + "/shares", goal_id=a.goal(), mode="share", title="喝水", submission_id=uuid4().hex
    )
    b.post(path + "/remove")
    assert not a.board()["friends"] and not b.board()["shares"]
    assert b.home()["owned"] == ["scarf"]
    a.connect(b)
    proof = a.client.post(
        "/api/auth/login?journal=true", json={"phone": a.phone, "code": "123456"}
    ).json()["access_token"]
    a.client.delete(BASE, headers={**a.headers, "X-Journal-Proof": proof}).raise_for_status()
    assert not b.board()["friends"] and b.home()["owned"] == ["scarf"]


def test_goal_changes_withdraw_social_consent_and_account_deletion_erases_links(
    pair: tuple[Member, Member], db: Session
) -> None:
    from app.models.personal_social import SocialFriend, SocialGreeting, SocialInvite, SocialShare

    a, b = pair
    path = f"/friends/{a.connect(b)}"
    goal = a.goal()
    a.post(path + "/shares", goal_id=goal, mode="share", title="喝水", submission_id=uuid4().hex)
    share_id = b.board()["shares"][0]["id"]
    b.post(f"/shares/{share_id}/accept")
    a.client.put(
        f"{BASE}/goals/{goal}", headers=a.headers, json={"title": "新私事", "weekdays": "1234567"}
    ).raise_for_status()
    assert not b.board()["shares"]
    a.post(path + "/shares", goal_id=goal, mode="share", title="新私事", submission_id=uuid4().hex)
    a.post(path + "/greetings", kind="night", submission_id=uuid4().hex)
    b.post("/invite")
    public_id = b.client.get("/api/auth/me", headers=b.headers).json()["public_id"]
    b.client.request(
        "DELETE",
        "/api/auth/me",
        headers=b.headers,
        json={"public_id": public_id, "sms_code": "123456"},
    ).raise_for_status()
    for table in (SocialFriend, SocialGreeting, SocialShare, SocialInvite):
        assert not db.exec(select(table)).all()
    assert not a.board()["friends"] and a.home()["goals"][0]["title"] == "新私事"


def test_concurrent_gifts_only_spend_once(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(settings, "PERSONAL_SOCIAL_OPEN", True)
    engine = conftest.test_engine
    sqlite = engine.url.database in (None, ":memory:")
    if sqlite:
        engine = create_engine(f"sqlite:///{tmp_path / 'gifts.db'}")
        SQLModel.metadata.create_all(engine)
        monkeypatch.setattr(conftest, "test_engine", engine)
    try:
        a, b = Member(client, 1), Member(client, 2)
        with Session(engine) as db:
            a.approve(db)
            b.approve(db)
            db.add(StarEntry(user_id=a.uid, reference="journey/1", amount=12))
            db.commit()
        key = a.connect(b)
        barrier = Barrier(4)
        event = uuid4().hex

        def send() -> None:
            barrier.wait(timeout=15)
            a.post(f"/friends/{key}/gifts", item="scarf", price=6, submission_id=event)

        with ThreadPoolExecutor(max_workers=4) as workers:
            tasks = [workers.submit(send) for _ in range(4)]
            for task in tasks:
                task.result()
        assert a.home()["stars"] == 6 and b.home()["owned"] == ["scarf"]
    finally:
        if sqlite:
            engine.dispose()
