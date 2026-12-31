from datetime import UTC, date, datetime
from unittest.mock import patch

import pytest
from fastapi import HTTPException
from fastapi.testclient import TestClient
from httpx import Response
from sqlalchemy import event, text
from sqlalchemy.exc import OperationalError
from sqlmodel import Session, select

from app.core.config import settings
from app.main import app
from app.models import Family, Pet, Subscription, Task, TaskCompletion, User
from app.models.family import FamilyCreation
from app.models.personal import CheckIn, Companion, DailyGoal, MoodEntry
from app.services.apple_identity import AppleIdentity, get_apple_identity_verifier
from app.services.sms_verification import get_sms_verification_client
from app.tests.test_personal import login


@pytest.mark.parametrize("remove_first", [False, True])
def test_family_profiles_are_erased_in_either_order(
    client: TestClient, db: Session, remove_first: bool
) -> None:
    headers = login(client)
    owner = client.get("/api/auth/me", headers=headers).json()
    family = client.post("/api/personal/family", headers=headers).json()["family_id"]
    url = f"/api/families/{family}/members"
    children = [
        client.post(
            url,
            headers=headers,
            json={"nickname": "小雨", "pet_type": "cat", "pet_name": pet, "submission_id": pet},
        ).json()
        for pet in ("团团", "圆圆")
    ]
    task = Task(title="浇花", family_id=family)
    db.add(task)
    db.flush()
    assert task.id is not None
    for child in children:
        db.add(TaskCompletion(task_id=task.id, member_id=child["id"]))
    db.commit()
    first, second = (child["id"] for child in children)
    if remove_first:
        client.delete(f"{url}/{first}", headers=headers).raise_for_status()
        db.expire_all()
        assert db.get(User, first) is None
        assert db.get(Pet, children[0]["pet_id"]) is None
        assert db.get(User, second) is not None
        receipts = db.exec(select(FamilyCreation)).all()
        assert {r.created_id for r in receipts} == {None, second}
        assert all((r.original_digest is None) == (r.created_id is None) for r in receipts)
        assert db.get(Pet, children[1]["pet_id"]) is not None
        assert db.exec(select(TaskCompletion.member_id)).all() == [second]
        assert client.delete(f"{url}/{first}", headers=headers).status_code == 404
    client.request(
        "DELETE",
        "/api/auth/me",
        headers=headers,
        json={"public_id": owner["public_id"], "sms_code": "123456"},
    ).raise_for_status()
    db.expire_all()
    for model in (Family, FamilyCreation, User, TaskCompletion, Task, Pet):
        assert not db.exec(select(model)).all()
    assert all(child["family_profile"] for child in children)


@pytest.mark.parametrize("link", ["task", "subscription", "legacy_pet"])
def test_removing_profile_with_records_from_another_family_preserves_both(
    client: TestClient, db: Session, link: str
) -> None:
    headers = login(client)
    owner = client.get("/api/auth/me", headers=headers).json()
    other = login(client, "13800000002")
    fid = client.post("/api/personal/family", headers=headers).json()["family_id"]
    second = client.post("/api/personal/family", headers=other).json()["family_id"]
    path = f"/api/families/{fid}/members"
    member = client.post(
        path, headers=headers, json={"nickname": "小雨", "pet_type": "cat", "pet_name": "团团"}
    ).json()
    uid = member["id"]
    if link == "task":
        task = Task(title="旧任务", family_id=second)
        db.add(task)
        db.flush()
        assert task.id is not None
        db.add(TaskCompletion(task_id=task.id, member_id=uid))
    elif link == "subscription":
        db.add(Subscription(user_id=uid, family_id=second, revenuecat_app_user_id="test"))
    else:
        db.execute(
            text("CREATE TABLE pet_history_events (pet_id int, owner_id int, family_id int)")
        )
        db.execute(
            text("INSERT INTO pet_history_events VALUES (:p, :u, :f)"),
            {"p": member["pet_id"], "u": uid, "f": second},
        )
    db.commit()
    result = client.delete(f"{path}/{uid}", headers=headers)
    assert result.status_code == 409
    result = client.request(
        "DELETE",
        "/api/auth/me",
        headers=headers,
        json={"public_id": owner["public_id"], "sms_code": "123456"},
    )
    assert result.status_code == 409
    db.expire_all()
    assert db.get(User, owner["id"]) is not None
    assert db.exec(select(User.family_id).where(User.id == uid)).one() == fid
    assert db.get(Pet, member["pet_id"]) is not None
    if link == "task":
        assert db.exec(select(TaskCompletion.member_id)).all() == [uid]
    elif link == "subscription":
        assert (
            db.exec(select(Subscription.family_id).where(Subscription.user_id == uid)).one()
            == second
        )
    else:
        assert db.execute(text("SELECT family_id FROM pet_history_events")).scalar_one() == second


@pytest.mark.parametrize("identity", [{"phone": "13800000002"}, {"apple_sub": "login-apple"}])
def test_removal_preserves_independent_sign_in_and_private_records(
    client: TestClient, db: Session, identity: dict[str, str]
) -> None:
    headers = login(client)
    fid = client.post("/api/personal/family", headers=headers).json()["family_id"]
    url = f"/api/families/{fid}/members"
    member = User(**identity, nickname="小雨", family_id=fid, role="child", points=10)
    db.add(member)
    db.flush()
    uid = member.account_id
    db.add(Companion(user_id=uid, name="独立伙伴"))
    db.add(MoodEntry(user_id=uid, day=date.today(), mood="开心", note="保留"))
    db.add(Pet(owner_id=uid, family_id=fid, name="家庭宠物"))
    db.commit()
    records = client.get(url, headers=headers).json()
    row = next(item for item in records if item["id"] == uid)
    assert not row["family_profile"]
    assert not {"phone", "apple_sub", "email"}.intersection(row)
    client.delete(f"{url}/{uid}", headers=headers).raise_for_status()
    db.refresh(member)
    assert member.family_id is None and member.points == 0
    assert db.get(Companion, uid) is not None
    assert db.exec(select(MoodEntry).where(MoodEntry.user_id == uid)).one().note == "保留"
    assert not db.exec(select(Pet).where(Pet.owner_id == uid)).all()


def test_delete_account_requires_owner_and_preserves_other_accounts(
    client: TestClient, db: Session
) -> None:
    other = login(client, "13800000002")
    headers = login(client)
    account = client.get("/api/auth/me", headers=headers).json()
    fid = client.post("/api/personal/family", headers=headers).json()["family_id"]
    child = client.post(
        f"/api/families/{fid}/members",
        headers=headers,
        json={"nickname": "小满", "pet_type": "cat", "pet_name": "小白"},
    ).json()["id"]
    client.post("/api/personal/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    gid = client.post("/api/personal/goals", headers=headers, json={"title": "喝水"}).json()["id"]
    client.post(f"/api/personal/goals/{gid}/complete", headers=headers).raise_for_status()
    other_user = db.exec(select(User).where(User.phone == "13800000002")).one()
    other_user.family_id = fid
    db.add(other_user)
    db.add(Companion(user_id=other_user.account_id, name="团团"))
    db.add(MoodEntry(user_id=account["id"], day=date.today(), mood="平静", note="私密"))
    task = Task(title="浇水", family_id=fid)
    db.add(task)
    db.flush()
    assert task.id is not None
    db.add(TaskCompletion(task_id=task.id, member_id=child))
    db.commit()

    def close(public_id: str, code: str) -> int:
        return client.request(
            "DELETE",
            "/api/auth/me",
            headers=headers,
            json={"public_id": public_id, "sms_code": code},
        ).status_code

    assert close(account["public_id"], "000000") == 403
    assert close("WRONG1", "123456") == 403
    assert client.get("/api/auth/me", headers=headers).is_success
    assert close(account["public_id"], "123456") == 200
    db.expire_all()
    assert db.get(User, account["id"]) is None
    assert db.get(User, child) is None
    assert db.get(Family, fid) is None
    for model in (TaskCompletion, Task, Pet, MoodEntry, DailyGoal, CheckIn):
        assert not db.exec(select(model)).all()
    assert db.get(Companion, other_user.account_id) is not None
    assert client.get("/api/auth/me", headers=other).json()["family_id"] is None
    fresh = login(client)
    fresh_me = client.get("/api/auth/me", headers=fresh).json()
    assert fresh_me["id"] > child
    assert fresh_me["purchase_identity"] != account["purchase_identity"]
    assert client.post("/api/personal/family", headers=fresh).json()["family_id"] > fid
    assert client.post("/api/auth/refresh", headers=headers).status_code == 401
    assert not db.exec(select(Subscription).where(Subscription.user_id == account["id"])).all()


@pytest.mark.parametrize("offline", [False, True])
def test_apple_deletion_requires_fresh_matching_identity(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, offline: bool
) -> None:
    class Verifier:
        def verify(self, identity_token: str, nonce: str | None = None) -> AppleIdentity:
            return AppleIdentity(
                subject="other" if identity_token == "wrong" else "apple-123",
                audience="bundle",
                issued_at=0 if identity_token == "old" else int(datetime.now(UTC).timestamp()),
            )

    # Apple credentials must work even when no SMS gateway is installed.
    app.dependency_overrides.pop(get_sms_verification_client)
    monkeypatch.setattr(settings, "DEBUG", False)
    monkeypatch.setattr(settings, "SMS_VERIFICATION_MOCK_ENABLED", False)
    monkeypatch.setattr(settings, "ALIBABA_CLOUD_ACCESS_KEY_ID", None)
    app.dependency_overrides[get_apple_identity_verifier] = Verifier
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_CLIENT_SECRET", "test-client-secret")
    try:
        login_response = client.post(
            "/api/auth/apple?personal=true", json={"identity_token": "fresh"}
        )
        headers = {"Authorization": "Bearer " + login_response.json()["access_token"]}
        public_id = client.get("/api/auth/me", headers=headers).json()["public_id"]

        def close(token: str) -> Response:
            return client.request(
                "DELETE",
                "/api/auth/me",
                headers=headers,
                json={
                    "public_id": public_id,
                    "apple": {"identity_token": token, "authorization_code": "code"},
                },
            )

        for invalid in ("old", "wrong"):
            assert close(invalid).status_code == 403
        # A profile linked to a different household can block the transaction.
        # Failed deletion must leave the owner able to sign in with Apple.
        with (
            patch("app.api.auth.delete_account", side_effect=HTTPException(409, "成员记录冲突")),
            patch(
                "app.services.apple_identity._apple_token_request", return_value=b"{}"
            ) as rejected,
        ):
            assert close("fresh").status_code == 409
            rejected.assert_not_called()
            assert client.get("/api/auth/me", headers=headers).is_success
        with patch(
            "app.services.apple_identity._apple_token_request",
            side_effect=[
                b'{"id_token":"fresh", "refresh_token":"test-refresh"}',
                TimeoutError() if offline else b"",
            ],
        ) as exchange:
            assert close("fresh").json() == {"apple_manual_revocation": offline}
            assert [call.args[0] for call in exchange.call_args_list] == ["token", "revoke"]
            assert exchange.call_args.args[1]["token"] == "test-refresh"
        assert client.get("/api/auth/me", headers=headers).status_code == 401
    finally:
        app.dependency_overrides.pop(get_apple_identity_verifier, None)


@pytest.mark.parametrize("erase_account", [True, False])
def test_remove_from_legacy_family_preserves_other_households(
    client: TestClient, db: Session, erase_account: bool
) -> None:
    db.execute(
        text(
            "CREATE TABLE pet_history_events (pet_id int REFERENCES pets(id), "
            "owner_id int REFERENCES users(id), family_id int REFERENCES families(id))"
        )
    )
    db.execute(text("CREATE TABLE user_items (user_id int REFERENCES users(id))"))
    db.commit()
    family_ids: list[int] = []
    for idx in (1, 2):
        headers = login(client, f"1380000000{idx}")
        owner = client.get("/api/auth/me", headers=headers).json()
        family = client.post("/api/personal/family", headers=headers).json()["family_id"]
        family_ids.append(family)
        member = client.post(
            f"/api/families/{family}/members",
            headers=headers,
            json={"nickname": "小禾", "pet_type": "cat", "pet_name": "点点"},
        ).json()
        db.execute(
            text("INSERT INTO pet_history_events VALUES (:p,:u,:f)"),
            {"p": member["pet_id"], "u": member["id"], "f": family},
        )
        db.execute(text("INSERT INTO user_items VALUES (:u)"), {"u": owner["id"]})
        db.commit()
    if erase_account:
        client.request(
            "DELETE",
            "/api/auth/me",
            headers=headers,
            json={"public_id": owner["public_id"], "sms_code": "123456"},
        ).raise_for_status()
    else:
        client.delete(
            f"/api/families/{family}/members/{member['id']}", headers=headers
        ).raise_for_status()
    assert (
        db.execute(text("SELECT family_id FROM pet_history_events")).scalars().all()
        == family_ids[:1]
    )
    assert db.execute(text("SELECT count(*) FROM user_items")).scalar_one() == (
        1 if erase_account else 2
    )


def test_erasure_locks_tasks_before_history_like_concurrent_edits(
    client: TestClient, db: Session
) -> None:
    """Prevent deletion and legacy snapshot updates waiting on each other's locks."""
    from app.services.account_deletion import delete_account

    engine = db.get_bind()
    if engine.dialect.name != "postgresql":
        pytest.skip("PostgreSQL row lock ordering")
    headers = login(client)
    uid = client.get("/api/auth/me", headers=headers).json()["id"]
    fid = client.post("/api/personal/family", headers=headers).json()["family_id"]
    task = Task(title="旧记录", family_id=fid)
    db.add(task)
    db.flush()
    task_id = task.id
    assert task_id is not None
    db.add(TaskCompletion(task_id=task_id, member_id=uid))
    db.commit()
    checked = False

    def check_order(conn: object, cursor: object, sql: str, *args: object) -> None:
        nonlocal checked
        if not sql.startswith("DELETE FROM task_completions"):
            return
        # A member that already holds its user lock may still need to check a
        # pet's family foreign key. Do not make it wait for the family lock.
        with Session(engine) as other:
            assert (
                other.execute(
                    text("SELECT id FROM families WHERE id=:fid FOR KEY SHARE NOWAIT"), {"fid": fid}
                ).scalar_one()
                == fid
            )
        # Joining the family and editing a task both require an exclusive lock.
        # Neither may slip in while the dependent rows are being removed.
        for statement, row_id in (
            ("SELECT id FROM families WHERE id=:id FOR UPDATE NOWAIT", fid),
            ("SELECT id FROM tasks WHERE id=:id FOR UPDATE NOWAIT", task_id),
        ):
            with Session(engine) as other, pytest.raises(OperationalError) as error:
                other.execute(text(statement), {"id": row_id})
            assert getattr(error.value.orig, "pgcode", None) == "55P03"
        checked = True

    event.listen(engine, "before_cursor_execute", check_order)
    try:
        delete_account(db, uid)
    finally:
        event.remove(engine, "before_cursor_execute", check_order)
    assert checked
