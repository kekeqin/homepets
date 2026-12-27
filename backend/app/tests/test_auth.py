from collections.abc import Generator
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from pathlib import Path
from threading import Barrier, Event
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlmodel import Session, SQLModel, create_engine, select

from app.api import auth as auth_api
from app.core.config import settings
from app.main import app
from app.models.family import Family
from app.models.subscription import Subscription
from app.models.user import User
from app.services.apple_identity import (
    AppleIdentity,
    AppleIdentityVerificationError,
    get_apple_identity_verifier,
)
from app.services.sms_rate_limiter import SmsRateLimiter, SmsRateLimitError
from app.services.sms_verification import SmsVerificationError
from app.services.user_public_id import allocate_public_id
from app.tests import conftest


@pytest.fixture(autouse=True)
def clear_apple_verifier_override() -> Generator[None, None, None]:
    yield
    app.dependency_overrides.pop(get_apple_identity_verifier, None)


@pytest.fixture(autouse=True)
def use_real_sms_rate_limits_by_default(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(settings, "DEBUG", False)
    monkeypatch.setattr(settings, "SMS_VERIFICATION_MOCK_ENABLED", False)


def _create_admin(db: Session, phone: str = "13800000001") -> User:
    user = User(phone=phone, nickname="管理员", role="admin")
    db.add(user)
    db.commit()
    db.refresh(user)
    return user


@pytest.mark.parametrize("method", ["login", "apple"])
def test_concurrent_first_sign_in_reuses_account_and_family(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, tmp_path: Path, method: str
) -> None:
    original_engine = conftest.test_engine
    engine = original_engine
    if engine.url.database in (None, ":memory:"):
        engine = create_engine(f"sqlite:///{tmp_path / 'new_account.db'}")
        SQLModel.metadata.create_all(engine)
        monkeypatch.setattr(conftest, "test_engine", engine)
    first_sign_ins = Barrier(2)

    def simultaneous_registration(db: Session) -> str:
        public_id = allocate_public_id(db)
        first_sign_ins.wait(timeout=10)
        return public_id

    monkeypatch.setattr(auth_api, "allocate_public_id", simultaneous_registration)
    identity = AppleIdentity(subject="same-apple-account")
    app.dependency_overrides[get_apple_identity_verifier] = lambda: _FakeAppleVerifier(identity)
    body = (
        {"phone": "13800000001", "code": "123456"}
        if method == "login"
        else {"identity_token": "verified"}
    )

    def sign_in(_: int) -> int:
        response = client.post(f"/api/auth/{method}", json=body)
        response.raise_for_status()
        token = response.json()["access_token"]
        me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"})
        return int(me.json()["id"])

    try:
        with ThreadPoolExecutor(max_workers=2) as pool:
            users = list(pool.map(sign_in, range(2)))
        with Session(engine) as session:
            assert users[0] == users[1] == session.exec(select(User)).one().id
            family = session.exec(select(Family)).one()
            assert session.exec(select(Subscription)).one().family_id == family.id
    finally:
        if engine is not original_engine:
            engine.dispose()


def test_send_sms_code_success(client: TestClient, fake_sms_client: Any) -> None:
    response = client.post("/api/auth/sms-code", json={"phone": "13800000001"})

    assert response.status_code == 200
    assert response.json() == {"cooldown_seconds": 60}
    assert fake_sms_client.sent_phones == ["13800000001"]


def test_sms_send_reserves_slot_and_releases_on_failure(
    client: TestClient, fake_sms_client: Any, monkeypatch: pytest.MonkeyPatch
) -> None:
    entered, release = Event(), Event()
    original = fake_sms_client.send_code

    def blocked_send(phone: str) -> str:
        if entered.is_set():
            return str(original(phone))
        entered.set()
        assert release.wait(timeout=10)
        raise SmsVerificationError("provider unavailable")

    monkeypatch.setattr(fake_sms_client, "send_code", blocked_send)
    path, data = "/api/auth/sms-code", {"phone": "13800000001"}
    with ThreadPoolExecutor(max_workers=1) as pool:
        pending = pool.submit(client.post, path, json=data)
        try:
            assert entered.wait(timeout=10)
            duplicate = client.post(path, json=data)
            assert duplicate.status_code == 429
            assert int(duplicate.headers["Retry-After"]) > 0
        finally:
            release.set()
        assert pending.result().status_code == 502
    assert client.post(path, json=data).status_code == 200
    assert fake_sms_client.sent_phones == [data["phone"]]


def test_send_sms_code_rejects_invalid_phone(client: TestClient) -> None:
    response = client.post("/api/auth/sms-code", json={"phone": "abc"})

    assert response.status_code == 422


def test_send_sms_code_rate_limited_by_phone(
    client: TestClient,
    fake_sms_client: Any,
) -> None:
    first = client.post("/api/auth/sms-code", json={"phone": "13800000001"})
    second = client.post("/api/auth/sms-code", json={"phone": "13800000001"})

    assert first.status_code == 200
    assert second.status_code == 429
    assert second.json()["detail"]["retry_after_seconds"] > 0
    assert fake_sms_client.sent_phones == ["13800000001"]


def test_send_sms_code_mock_mode_skips_send_rate_limit(
    client: TestClient,
    fake_sms_client: Any,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(settings, "SMS_VERIFICATION_MOCK_ENABLED", True)

    first = client.post("/api/auth/sms-code", json={"phone": "13800000001"})
    second = client.post("/api/auth/sms-code", json={"phone": "13800000001"})

    assert first.status_code == 200
    assert first.json() == {"cooldown_seconds": 0, "dev_code": "123456"}
    assert second.status_code == 200
    assert second.json() == {"cooldown_seconds": 0, "dev_code": "123456"}
    assert fake_sms_client.sent_phones == ["13800000001", "13800000001"]


def test_send_sms_code_debug_mode_skips_send_rate_limit(
    client: TestClient,
    fake_sms_client: Any,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setattr(settings, "DEBUG", True)

    first = client.post("/api/auth/sms-code", json={"phone": "13800000001"})
    second = client.post("/api/auth/sms-code", json={"phone": "13800000001"})

    assert first.status_code == 200
    assert first.json() == {"cooldown_seconds": 0, "dev_code": "123456"}
    assert second.status_code == 200
    assert second.json() == {"cooldown_seconds": 0, "dev_code": "123456"}
    assert fake_sms_client.sent_phones == ["13800000001", "13800000001"]


def test_login_with_sms_code_existing_user(client: TestClient, db: Session) -> None:
    user = _create_admin(db, phone="13800000001")

    response = client.post(
        "/api/auth/login",
        json={"phone": "13800000001", "code": "123456"},
    )

    assert response.status_code == 200
    assert response.json()["token_type"] == "bearer"
    assert response.json()["expires_in"] == 60 * 24 * 30 * 60
    token = response.json()["access_token"]
    me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"}).json()
    assert me["id"] == user.id
    assert me["phone"] == "13800000001"


def test_refresh_access_token_issues_new_token(client: TestClient, db: Session) -> None:
    _create_admin(db, phone="13800000001")
    login_resp = client.post(
        "/api/auth/login",
        json={"phone": "13800000001", "code": "123456"},
    )
    old_token = login_resp.json()["access_token"]

    response = client.post(
        "/api/auth/refresh",
        headers={"Authorization": f"Bearer {old_token}"},
    )

    assert response.status_code == 200
    body = response.json()
    assert body["token_type"] == "bearer"
    assert body["expires_in"] == 60 * 24 * 30 * 60
    assert body["access_token"]
    assert body["access_token"] != old_token

    me = client.get(
        "/api/auth/me",
        headers={"Authorization": f"Bearer {body['access_token']}"},
    )
    assert me.status_code == 200
    assert me.json()["phone"] == "13800000001"


def test_refresh_access_token_requires_auth(client: TestClient) -> None:
    response = client.post("/api/auth/refresh")
    assert response.status_code == 401


def test_refresh_access_token_rejects_invalid_token(client: TestClient) -> None:
    response = client.post(
        "/api/auth/refresh",
        headers={"Authorization": "Bearer invalid"},
    )
    assert response.status_code == 401


def test_login_with_sms_code_auto_registers_new_phone(
    client: TestClient,
    db: Session,
) -> None:
    response = client.post(
        "/api/auth/login",
        json={"phone": "13800000002", "code": "123456"},
    )

    assert response.status_code == 200
    created = db.exec(select(User).where(User.phone == "13800000002")).first()
    assert created is not None
    assert created.nickname == "我"
    assert created.role == "admin"
    assert created.public_id is not None
    assert len(created.public_id) == 6
    assert created.public_id.isalnum()
    assert "password_hash" not in User.model_fields
    family = db.get(Family, created.family_id)
    assert family is not None
    assert family.owner_id == created.id

    token = response.json()["access_token"]
    me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"}).json()
    assert me["public_id"] == created.public_id


def test_login_with_apple_auto_registers_new_user(
    client: TestClient,
    db: Session,
) -> None:
    app.dependency_overrides[get_apple_identity_verifier] = lambda: _FakeAppleVerifier(
        AppleIdentity(subject="apple-sub-1", email="parent@example.com")
    )

    response = client.post(
        "/api/auth/apple",
        json={
            "identity_token": "valid-token",
            "authorization_code": "auth-code",
            "nonce": "nonce-123",
            "full_name": "Apple Parent",
        },
    )

    assert response.status_code == 200
    token = response.json()["access_token"]
    me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"}).json()
    created = db.exec(select(User).where(User.apple_sub == "apple-sub-1")).first()
    assert created is not None
    assert me["id"] == created.id
    assert me["public_id"] == created.public_id
    assert created.public_id is not None
    assert len(created.public_id) == 6
    assert created.email == "parent@example.com"
    assert created.nickname == "Apple Parent"
    assert created.role == "admin"
    family = db.get(Family, created.family_id)
    assert family is not None
    assert family.owner_id == created.id


def test_login_with_apple_reuses_existing_user(client: TestClient, db: Session) -> None:
    user = User(apple_sub="apple-sub-1", email="old@example.com", nickname="Apple", role="admin")
    db.add(user)
    db.commit()
    db.refresh(user)
    app.dependency_overrides[get_apple_identity_verifier] = lambda: _FakeAppleVerifier(
        AppleIdentity(subject="apple-sub-1", email="new@example.com")
    )

    response = client.post(
        "/api/auth/apple",
        json={"identity_token": "valid-token", "authorization_code": "auth-code"},
    )

    assert response.status_code == 200
    token = response.json()["access_token"]
    me = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"}).json()
    db.refresh(user)
    assert me["id"] == user.id
    assert user.email == "new@example.com"


def test_login_with_apple_rejects_invalid_identity(client: TestClient) -> None:
    app.dependency_overrides[get_apple_identity_verifier] = lambda: _RejectingAppleVerifier()

    response = client.post(
        "/api/auth/apple",
        json={"identity_token": "bad-token", "authorization_code": "auth-code"},
    )

    assert response.status_code == 401


def test_login_with_apple_unconfigured_returns_503(client: TestClient) -> None:
    app.dependency_overrides[get_apple_identity_verifier] = lambda: _UnconfiguredAppleVerifier()

    response = client.post(
        "/api/auth/apple",
        json={"identity_token": "any-token", "authorization_code": "auth-code"},
    )

    assert response.status_code == 503
    assert response.json()["detail"] == "苹果登录服务尚未配置"


def test_login_rejects_wrong_sms_code(client: TestClient, db: Session) -> None:
    _create_admin(db, phone="13800000001")

    response = client.post(
        "/api/auth/login",
        json={"phone": "13800000001", "code": "000000"},
    )

    assert response.status_code == 401
    assert response.json()["detail"] == "验证码错误或已过期"


def test_login_sms_code_rate_limited_after_failures(client: TestClient, db: Session) -> None:
    _create_admin(db, phone="13800000001")

    for _ in range(5):
        response = client.post(
            "/api/auth/login",
            json={"phone": "13800000001", "code": "000000"},
        )
        assert response.status_code == 401

    response = client.post(
        "/api/auth/login",
        json={"phone": "13800000001", "code": "000000"},
    )

    assert response.status_code == 429
    assert response.json()["detail"]["code"] == "SMS_VERIFY_RATE_LIMITED"


def test_password_register_route_removed(client: TestClient) -> None:
    response = client.post(
        "/api/auth/register",
        json={"phone": "13800000001", "password": "password123", "nickname": "爸爸"},
    )

    assert response.status_code == 404


def test_password_login_payload_removed(client: TestClient, db: Session) -> None:
    _create_admin(db, phone="13800000001")

    response = client.post(
        "/api/auth/login",
        json={"phone": "13800000001", "password": "testpass123"},
    )

    assert response.status_code == 422


def test_me_authenticated(client: TestClient, db: Session) -> None:
    user = _create_admin(db, phone="13800000001")
    login_resp = client.post(
        "/api/auth/login",
        json={"phone": "13800000001", "code": "123456"},
    )
    token = login_resp.json()["access_token"]

    response = client.get("/api/auth/me", headers={"Authorization": f"Bearer {token}"})

    assert response.status_code == 200
    data = response.json()
    assert data["id"] == user.id
    assert data["phone"] == "13800000001"
    assert data["nickname"] == "管理员"


def test_me_unauthenticated(client: TestClient) -> None:
    response = client.get("/api/auth/me")
    assert response.status_code == 401


def test_me_invalid_token(client: TestClient) -> None:
    response = client.get("/api/auth/me", headers={"Authorization": "Bearer invalid"})
    assert response.status_code == 401


def test_sms_rate_limiter_can_be_reset_for_test_isolation() -> None:
    auth_api.sms_rate_limiter.reset()
    assert auth_api.sms_rate_limiter.retry_after_send("13800000001", "testclient") == 0


def test_sms_limits_expire_and_success_does_not_reset_other_phones() -> None:
    now = datetime.now(UTC)
    limiter = SmsRateLimiter(
        send_cooldown_seconds=4000,
        phone_send_limit_per_hour=1,
        ip_send_limit_per_hour=2,
        phone_verify_failure_limit=2,
        ip_verify_failure_limit=2,
        verify_failure_window_seconds=60,
        now=lambda: now,
    )
    limiter.attempt("a", "ip", lambda: None, verify=False)
    limiter.attempt("a", "ip", lambda: False, verify=True)
    limiter.attempt("b", "ip", lambda: True, verify=True)
    limiter.attempt("c", "ip", lambda: False, verify=True)
    with pytest.raises(SmsRateLimitError) as error:
        limiter.attempt("b", "ip", lambda: True, verify=True)
    assert error.value.retry_after == 60
    now += timedelta(seconds=60)
    assert limiter.attempt("b", "ip", lambda: True, verify=True)
    now += timedelta(seconds=3600)
    assert limiter.retry_after_send("a", "ip") == 340
    assert limiter.retry_after_send("a", "ip") == 340
    now += timedelta(seconds=340)
    assert limiter.retry_after_send("a", "ip") == 0


class _FakeAppleVerifier:
    def __init__(self, identity: AppleIdentity) -> None:
        self._identity = identity

    def verify(self, identity_token: str, nonce: str | None = None) -> AppleIdentity:
        return self._identity


class _RejectingAppleVerifier:
    def verify(self, identity_token: str, nonce: str | None = None) -> AppleIdentity:
        raise AppleIdentityVerificationError("invalid identity token")


class _UnconfiguredAppleVerifier:
    def verify(self, identity_token: str, nonce: str | None = None) -> AppleIdentity:
        from app.services.apple_identity import AppleIdentityConfigurationError

        raise AppleIdentityConfigurationError("Apple Sign in client ids are not configured")


@pytest.mark.parametrize(("age", "expected"), [(600, 403), (0, 200)])
def test_private_journal_requires_recent_apple_verification(
    client: TestClient, db: Session, age: int, expected: int
) -> None:
    from datetime import UTC, datetime

    db.add(User(apple_sub="journal-owner", nickname="Apple", role="admin"))
    db.commit()
    identity = AppleIdentity(
        subject="journal-owner", issued_at=int(datetime.now(UTC).timestamp()) - age
    )
    app.dependency_overrides[get_apple_identity_verifier] = lambda: _FakeAppleVerifier(identity)
    response = client.post(
        "/api/auth/apple?journal=true", json={"identity_token": "test-identity-token"}
    )
    assert response.status_code == expected, response.text
