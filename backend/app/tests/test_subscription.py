import json
from datetime import UTC, datetime, timedelta
from http.client import IncompleteRead
from io import BytesIO
from unittest.mock import call, patch

import pytest
from fastapi.testclient import TestClient
from sqlmodel import Session, col, select

from app.core.config import settings
from app.models.subscription import Subscription
from app.models.user import User
from app.services.subscription_service import as_utc


def _create_admin(db: Session, phone: str = "13800000001") -> User:
    user = User(
        phone=phone,
        nickname="Admin",
        role="admin",
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    return user


def _login(client: TestClient, phone: str = "13800000001") -> str:
    response = client.post(
        "/api/auth/login",
        json={"phone": phone, "code": "123456"},
    )
    return str(response.json()["access_token"])


def _auth_header(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _subscription(db: Session) -> Subscription:
    subscription = db.exec(select(Subscription).order_by(col(Subscription.id).desc())).first()
    assert subscription is not None
    db.refresh(subscription)
    return subscription


def test_sms_login_auto_register_creates_family_trial(client: TestClient, db: Session) -> None:
    before = datetime.now(UTC)
    response = client.post(
        "/api/auth/login",
        json={"phone": "13800000001", "code": "123456"},
    )
    after = datetime.now(UTC)

    assert response.status_code == 200
    headers = _auth_header(response.json()["access_token"])
    me = client.get("/api/auth/me", headers=headers).json()
    subscription = _subscription(db)
    assert subscription.family_id == me["family_id"]
    assert subscription.revenuecat_app_user_id == f"family_{subscription.family_id}"
    trial_started_at = as_utc(subscription.trial_started_at)
    assert before <= trial_started_at <= after
    assert subscription.trial_ends_at == subscription.trial_started_at + timedelta(days=7)


@pytest.mark.parametrize("personal", [True, False])
def test_testflight_accounts_have_separate_stable_store_ids(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, personal: bool
) -> None:
    monkeypatch.setattr(settings, "PERSONAL_TESTFLIGHT", True)
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", "test")
    path = "/api/auth/login?personal=true" if personal else "/api/auth/login"
    response = client.post(path, json={"phone": "13800000001", "code": "123456"})
    headers = _auth_header(response.json()["access_token"])
    identity = client.get("/api/auth/me", headers=headers).json()["purchase_identity"]
    assert identity.startswith("sandbox_")
    assert identity == _subscription(db).revenuecat_app_user_id
    status = client.get("/api/subscription/status", headers=headers).json()
    assert status["revenuecat_app_user_id"] == identity
    with patch("app.services.subscription_service.fetch_revenuecat_customer_info") as store:
        event = {
            "app_user_id": "family_1",
            "aliases": [identity],
            "environment": "PRODUCTION",
            "type": "RENEWAL",
            "id": "other-store",
        }
        mixed_transfer = {
            "type": "TRANSFER",
            "transferred_from": ["user_1"],
            "transferred_to": [identity],
        }
        for mixed in (event, {**event, "environment": "SANDBOX"}, mixed_transfer):
            result = client.post(
                "/api/revenuecat/webhook", headers={"Authorization": "test"}, json={"event": mixed}
            )
            assert result.status_code == 200
            assert not result.json()["processed"]
        store.assert_not_called()


def test_testflight_database_does_not_contact_store_with_unscoped_legacy_id(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = _auth_header(_login(client))
    legacy = _subscription(db).revenuecat_app_user_id
    monkeypatch.setattr(settings, "PERSONAL_TESTFLIGHT", True)
    with patch("app.api.subscription.fetch_revenuecat_customer_info") as store:
        assert client.post("/api/subscription/sync", headers=headers).status_code == 409
        store.assert_not_called()
    assert client.get("/api/auth/me", headers=headers).json()["purchase_identity"] == legacy
    assert client.get("/api/subscription/status", headers=headers).json()["access_allowed"]


def test_live_account_ignores_testflight_alias(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", "test")
    _login(client)
    alias = _subscription(db).revenuecat_app_user_id
    event = {
        "app_user_id": "sandbox_fixture",
        "aliases": [alias],
        "type": "RENEWAL",
        "id": "testflight",
    }
    with patch("app.services.subscription_service.fetch_revenuecat_customer_info") as store:
        result = client.post(
            "/api/revenuecat/webhook", headers={"Authorization": "test"}, json={"event": event}
        )
        assert result.status_code == 200
        assert not result.json()["processed"]
        store.assert_not_called()


def test_subscription_status_returns_trial_active(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)

    response = client.get("/api/subscription/status", headers=_auth_header(token))

    assert response.status_code == 200
    data = response.json()
    assert data["status"] == "trial_active"
    assert data["access_allowed"] is True
    assert data["paywall_required"] is False
    assert data["trial_days_remaining"] == 7
    assert data["scope"] == "family"


def test_expired_trial_allows_family_reads_and_writes(
    client: TestClient,
    db: Session,
) -> None:
    _create_admin(db)
    token = _login(client)
    headers = _auth_header(token)
    family_id = client.get("/api/auth/me", headers=_auth_header(token)).json()["family_id"]
    member_response = client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming", "pet_type": "cat", "pet_name": "Mimi"},
        headers=headers,
    )
    assert member_response.status_code == 201
    task_response = client.post(
        f"/api/families/{family_id}/tasks",
        json={"title": "Water plants", "points": 10},
        headers=headers,
    )
    assert task_response.status_code == 201
    completion_response = client.post(
        f"/api/tasks/{task_response.json()['id']}/completions",
        json={"member_id": member_response.json()["id"]},
        headers=headers,
    )
    assert completion_response.status_code == 201

    subscription = _subscription(db)
    subscription.trial_started_at = datetime.now(UTC) - timedelta(days=8)
    subscription.trial_ends_at = datetime.now(UTC) - timedelta(days=1)
    subscription.status = "trial_active"
    db.add(subscription)
    db.commit()

    family_response = client.get(f"/api/families/{family_id}", headers=headers)
    members_response = client.get(f"/api/families/{family_id}/members", headers=headers)
    pets_response = client.get(f"/api/families/{family_id}/pets", headers=headers)
    tasks_response = client.get(f"/api/families/{family_id}/tasks", headers=headers)
    completions_response = client.get(
        f"/api/families/{family_id}/completions",
        headers=headers,
    )

    assert family_response.status_code == 200
    assert members_response.status_code == 200
    assert pets_response.status_code == 200
    assert tasks_response.status_code == 200
    assert completions_response.status_code == 200
    assert [member["nickname"] for member in family_response.json()["members"]] == [
        "Admin",
        "Ming",
    ]
    assert any(member["nickname"] == "Ming" for member in members_response.json())
    assert any(pet["name"] == "Mimi" for pet in pets_response.json())
    assert any(task["title"] == "Water plants" for task in tasks_response.json())
    assert any(
        completion["task_title"] == "Water plants" for completion in completions_response.json()
    )

    write_response = client.post(
        f"/api/families/{family_id}/tasks",
        json={"title": "Free family task", "points": 10},
        headers=headers,
    )

    assert write_response.status_code == 201


def test_expired_trial_still_allows_status_query(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    subscription = _subscription(db)
    subscription.trial_started_at = datetime.now(UTC) - timedelta(days=8)
    subscription.trial_ends_at = datetime.now(UTC) - timedelta(days=1)
    db.add(subscription)
    db.commit()

    response = client.get("/api/subscription/status", headers=_auth_header(token))

    assert response.status_code == 200
    assert response.json()["status"] == "trial_expired_unsubscribed"
    assert response.json()["paywall_required"] is False


def test_active_subscription_unlocks_expired_trial(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = client.get("/api/auth/me", headers=_auth_header(token)).json()["family_id"]
    subscription = _subscription(db)
    subscription.trial_started_at = datetime.now(UTC) - timedelta(days=8)
    subscription.trial_ends_at = datetime.now(UTC) - timedelta(days=1)
    subscription.status = "subscribed_active"
    subscription.expires_at = datetime.now(UTC) + timedelta(days=30)
    subscription.product_id = "pickstarpet_monthly"
    subscription.will_renew = True
    db.add(subscription)
    db.commit()

    response = client.get(f"/api/families/{family_id}/tasks", headers=_auth_header(token))

    assert response.status_code == 200


def test_revenuecat_webhook_auth_failure(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_WEBHOOK_AUTH", "secret")
    _create_admin(db)
    _login(client)

    response = client.post(
        "/api/revenuecat/webhook",
        json={"event": {"id": "evt_1", "app_user_id": "family_1", "type": "EXPIRATION"}},
        headers={"Authorization": "wrong"},
    )

    assert response.status_code == 401


def test_revenuecat_webhook_requires_configured_auth(client: TestClient, db: Session) -> None:
    _create_admin(db)
    _login(client)

    response = client.post(
        "/api/revenuecat/webhook",
        json={"event": {"id": "evt_1", "app_user_id": "family_1", "type": "EXPIRATION"}},
    )

    assert response.status_code == 503


@pytest.mark.parametrize("use_legacy_fields", [False, True])
def test_revenuecat_webhook_updates_and_deduplicates(
    client: TestClient,
    db: Session,
    monkeypatch: pytest.MonkeyPatch,
    use_legacy_fields: bool,
) -> None:
    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_WEBHOOK_AUTH", "secret")
    _create_admin(db)
    _login(client)
    subscription = _subscription(db)

    payload = {
        "event": {
            "id": "evt_1",
            "app_user_id": subscription.revenuecat_app_user_id,
            "type": "INITIAL_PURCHASE",
            "product_id": "pickstarpet_monthly",
            "expiration_at_ms": int((datetime.now(UTC) + timedelta(days=30)).timestamp() * 1000),
            "will_renew": True,
        }
    }
    if use_legacy_fields:
        payload["event"].update(
            id=None, event_id="evt_1", product_id=None, product_identifier="pickstarpet_monthly"
        )
    first = client.post(
        "/api/revenuecat/webhook",
        json=payload,
        headers={"Authorization": "secret"},
    )
    second = client.post(
        "/api/revenuecat/webhook",
        json=payload,
        headers={"Authorization": "secret"},
    )

    assert first.status_code == 200
    assert first.json()["processed"] is True
    assert second.status_code == 200
    assert second.json()["processed"] is False
    db.refresh(subscription)
    assert subscription.status == "subscribed_active"
    assert subscription.product_id == "pickstarpet_monthly"
    assert subscription.last_event_id == "evt_1"


def test_subscription_sync_uses_revenuecat_payload(
    client: TestClient,
    db: Session,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _create_admin(db)
    token = _login(client)
    subscription = _subscription(db)
    subscription.trial_started_at = datetime.now(UTC) - timedelta(days=8)
    subscription.trial_ends_at = datetime.now(UTC) - timedelta(days=1)
    db.add(subscription)
    db.commit()

    expires_at = (datetime.now(UTC) + timedelta(days=30)).isoformat()

    def fake_customer_info(app_user_id: str) -> dict[str, object]:
        assert app_user_id == subscription.revenuecat_app_user_id
        return {
            "subscriber": {
                "entitlements": {
                    "premium": {
                        "expires_date": expires_at,
                        "product_identifier": "pickstarpet_monthly",
                        "will_renew": True,
                    }
                }
            }
        }

    monkeypatch.setattr(
        "app.api.subscription.fetch_revenuecat_customer_info",
        fake_customer_info,
    )

    response = client.post("/api/subscription/sync", headers=_auth_header(token))

    assert response.status_code == 200
    data = response.json()["subscription"]
    assert data["status"] == "subscribed_active"
    assert data["access_allowed"] is True
    assert data["product_id"] == "pickstarpet_monthly"


def test_subscription_sync_rejects_unverified_client_entitlement(
    client: TestClient,
    db: Session,
) -> None:
    _create_admin(db)
    token = _login(client)
    subscription = _subscription(db)
    subscription.trial_started_at = datetime.now(UTC) - timedelta(days=8)
    subscription.trial_ends_at = datetime.now(UTC) - timedelta(days=1)
    db.add(subscription)
    db.commit()

    expires_at = datetime.now(UTC) + timedelta(days=365)
    response = client.post(
        "/api/subscription/sync",
        json={
            "revenuecat_app_user_id": subscription.revenuecat_app_user_id,
            "entitlement_id": "premium",
            "product_id": "pickstarpet_annual",
            "subscription_expires_at": expires_at.isoformat(),
            "will_renew": True,
            "is_active": True,
        },
        headers=_auth_header(token),
    )

    assert response.status_code == 200
    assert response.json()["synced"] is False
    data = response.json()["subscription"]
    assert data["is_premium_active"] is False
    assert data["product_id"] is None
    assert data["subscription_expires_at"] is None


def test_purchase_restore_refund_and_reversal_use_current_store_access(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = _auth_header(_login(client))
    customer = _subscription(db).revenuecat_app_user_id
    monkeypatch.setattr(settings, "REVENUECAT_SECRET_API_KEY", "test-only")
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", "test")
    now = datetime.now(UTC)
    expiry = (now + timedelta(days=20)).isoformat()
    premium = {"product_identifier": "monthly", "expires_date": expiry}
    entitlements = {"premium": premium}
    plan: dict[str, str] = {}
    subscriber = {"entitlements": entitlements, "subscriptions": {"monthly": plan}}

    def notify(kind: str, event_id: str, **fields: object) -> bool:
        event = {"id": event_id, "app_user_id": customer, "type": kind, **fields}
        response = client.post(
            "/api/revenuecat/webhook", json={"event": event}, headers={"Authorization": "test"}
        )
        response.raise_for_status()
        return bool(response.json()["processed"])

    def active() -> bool:
        return bool(
            client.get("/api/subscription/status", headers=headers).json()["is_premium_active"]
        )

    with patch("urllib.request.urlopen") as store:

        def snapshot(*args: object, **kwargs: object) -> BytesIO:
            return BytesIO(json.dumps({"subscriber": subscriber}).encode())

        store.side_effect = snapshot
        assert notify("INITIAL_PURCHASE", "purchase") and active()
        assert not notify("INITIAL_PURCHASE", "purchase")
        store.assert_called_once()
        request = store.call_args.args[0]
        assert request.full_url == f"https://api.revenuecat.com/v1/subscribers/{customer}"
        assert request.get_header("Authorization") == "Bearer test-only"
        assert store.call_args.kwargs["timeout"] > 0

        plan["unsubscribe_detected_at"] = now.isoformat()
        assert notify("CANCELLATION", "cancel", cancel_reason="UNSUBSCRIBE")
        restored = client.post("/api/subscription/sync", headers=headers).json()
        assert restored["synced"] and restored["subscription"]["is_premium_active"]
        assert not restored["subscription"]["will_renew"]
        assert datetime.fromisoformat(restored["subscription"]["subscription_expires_at"]) == (
            datetime.fromisoformat(expiry)
        )

        # Some refunds do not revoke access. The subscriber snapshot decides.
        assert notify("CANCELLATION", "partial", cancel_reason="CUSTOMER_SUPPORT") and active()
        entitlements.clear()
        assert notify(
            "CANCELLATION", "refund", cancel_reason="CUSTOMER_SUPPORT", entitlement_ids=["premium"]
        )
        assert not active()
        entitlements["premium"] = premium
        assert notify("REFUND_REVERSED", "reversed") and active()
        assert not notify("REFUND_REVERSED", "reversed")
        assert store.call_count == 6


@pytest.mark.parametrize("kind", ["CANCELLATION", "REFUND_REVERSED"])
def test_refund_notification_requires_a_store_lookup(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, kind: str
) -> None:
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", "test")
    _login(client)
    sub = _subscription(db)
    event = {
        "type": kind,
        "id": "pending",
        "app_user_id": sub.revenuecat_app_user_id,
        "expires_at": (datetime.now(UTC) + timedelta(days=7)).isoformat(),
    }
    if kind == "CANCELLATION":
        event["cancel_reason"] = "CUSTOMER_SUPPORT"
    result = client.post(
        "/api/revenuecat/webhook", json={"event": event}, headers={"Authorization": "test"}
    )
    assert result.status_code == 503
    db.refresh(sub)
    assert sub.status == "trial_active" and sub.last_event_id is None


@pytest.mark.parametrize(
    "mapping",
    [{"entitlement_ids": None}, {"entitlement_ids": []}, {"entitlement_id": None}],
)
def test_unmapped_refunds_retry_and_recheck_the_known_purchase(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, mapping: dict[str, object]
) -> None:
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", "test")
    _login(client)
    sub = _subscription(db)
    sub.status = "subscribed_active"
    sub.product_id = "monthly"
    db.commit()
    customer = sub.revenuecat_app_user_id
    event = {
        "app_user_id": customer,
        "product_id": "monthly",
        "type": "CANCELLATION",
        "cancel_reason": "CUSTOMER_SUPPORT",
        "id": "refund",
        **mapping,
    }

    def notify(expected_status: int = 200) -> bool:
        response = client.post(
            "/api/revenuecat/webhook", headers={"Authorization": "test"}, json={"event": event}
        )
        assert response.status_code == expected_status
        db.refresh(sub)
        return bool(response.json().get("processed"))

    premium = {"product_identifier": "monthly", "expires_date": None}
    with patch("app.services.subscription_service.fetch_revenuecat_customer_info") as store:
        store.side_effect = [None, {"entitlements": {}}, {"entitlements": {"premium": premium}}]
        assert not notify(503)
        assert sub.status == "subscribed_active" and sub.last_event_id is None
        assert notify() and not notify()
        assert sub.status == "subscription_expired" and sub.last_event_id == "refund"
        event.update(type="REFUND_REVERSED", id="reversal")
        assert notify() and not notify()
        assert sub.status == "subscribed_active" and sub.last_event_id == "reversal"
        assert store.call_args_list == [call(customer)] * 3


def test_unmapped_refunds_require_same_owner_and_product_without_conflicting_mapping(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", "test")
    _login(client)
    sub = _subscription(db)
    sub.product_id = "monthly"
    db.commit()
    event = {
        "app_user_id": sub.revenuecat_app_user_id,
        "product_id": "monthly",
        "type": "CANCELLATION",
        "cancel_reason": "CUSTOMER_SUPPORT",
        "id": "other",
        "entitlement_ids": None,
    }
    cases: list[dict[str, object]] = [
        {"app_user_id": "other", "aliases": [sub.revenuecat_app_user_id]},
        {"product_id": None},
        {"product_id": "annual"},
        {"entitlement_ids": ["other"]},
        {"entitlement_ids": ["premium", 7]},
        {"entitlement_ids": "premium"},
        {"entitlement_id": "other"},
        {"cancel_reason": "UNSUBSCRIBE"},
        {"type": "RENEWAL"},
    ]
    with patch("app.services.subscription_service.fetch_revenuecat_customer_info") as store:
        for fields in cases:
            response = client.post(
                "/api/revenuecat/webhook",
                headers={"Authorization": "test"},
                json={"event": {**event, **fields}},
            )
            assert response.json()["processed"] is False
        store.assert_not_called()


@pytest.mark.parametrize(
    "error",
    [TimeoutError(), IncompleteRead(b"part"), b"\xff", b"{", b"[]"],
    ids=["timeout", "truncated", "encoding", "json", "shape"],
)
def test_store_failure_does_not_revoke_or_consume_the_notification(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, error: Exception | bytes
) -> None:
    headers = _auth_header(_login(client))
    sub = _subscription(db)
    sub.status = "subscribed_active"
    db.commit()
    monkeypatch.setattr(settings, "REVENUECAT_SECRET_API_KEY", "test-only")
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", "test")
    event = {"app_user_id": sub.revenuecat_app_user_id, "type": "EXPIRATION", "id": "retry"}
    with patch("urllib.request.urlopen") as store:
        store.side_effect = [
            BytesIO(error) if isinstance(error, bytes) else error for _ in range(2)
        ]
        response = client.post("/api/subscription/sync", headers=headers)
        assert response.status_code == 502
        failed = client.post(
            "/api/revenuecat/webhook", json={"event": event}, headers={"Authorization": "test"}
        )
        assert failed.status_code == 502
    db.refresh(sub)
    assert sub.status == "subscribed_active" and sub.last_event_id is None


def test_subscription_sync_preserves_verified_expiration(
    client: TestClient,
    db: Session,
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    _create_admin(db)
    token = _login(client)
    subscription = _subscription(db)
    subscription.trial_started_at = datetime.now(UTC) - timedelta(days=8)
    subscription.trial_ends_at = datetime.now(UTC) - timedelta(days=1)
    db.add(subscription)
    db.commit()

    short_expires_at = datetime.now(UTC) + timedelta(hours=1)
    client_expires_at = datetime.now(UTC) + timedelta(days=365)

    def fake_customer_info(app_user_id: str) -> dict[str, object]:
        assert app_user_id == subscription.revenuecat_app_user_id
        return {
            "subscriber": {
                "entitlements": {
                    "premium": {
                        "expires_date": short_expires_at.isoformat(),
                        "product_identifier": "pickstarpet_annual",
                        "will_renew": True,
                    }
                }
            }
        }

    monkeypatch.setattr(
        "app.api.subscription.fetch_revenuecat_customer_info",
        fake_customer_info,
    )

    response = client.post(
        "/api/subscription/sync",
        json={
            "revenuecat_app_user_id": subscription.revenuecat_app_user_id,
            "entitlement_id": "premium",
            "product_id": "pickstarpet_annual",
            "subscription_expires_at": client_expires_at.isoformat(),
            "will_renew": True,
            "is_active": True,
        },
        headers=_auth_header(token),
    )

    assert response.status_code == 200
    data = response.json()["subscription"]
    assert data["status"] == "subscribed_active"
    assert data["access_allowed"] is True
    assert as_utc(datetime.fromisoformat(data["subscription_expires_at"])) == short_expires_at


def test_subscription_sync_does_not_unlock_expired_client_entitlement(
    client: TestClient,
    db: Session,
) -> None:
    _create_admin(db)
    token = _login(client)
    subscription = _subscription(db)
    subscription.trial_started_at = datetime.now(UTC) - timedelta(days=8)
    subscription.trial_ends_at = datetime.now(UTC) - timedelta(days=1)
    db.add(subscription)
    db.commit()

    response = client.post(
        "/api/subscription/sync",
        json={
            "revenuecat_app_user_id": subscription.revenuecat_app_user_id,
            "entitlement_id": "premium",
            "product_id": "pickstarpet_monthly",
            "subscription_expires_at": (datetime.now(UTC) - timedelta(days=1)).isoformat(),
            "will_renew": False,
            "is_active": True,
        },
        headers=_auth_header(token),
    )

    assert response.status_code == 200
    data = response.json()["subscription"]
    assert data["is_premium_active"] is False
    assert data["access_allowed"] is True
    assert data["paywall_required"] is False


def test_only_legacy_purchaser_receives_personal_membership(
    client: TestClient, db: Session
) -> None:
    owner = _create_admin(db)
    headers = _auth_header(_login(client, owner.phone or ""))
    family = client.get("/api/auth/me", headers=headers).json()["family_id"]
    legacy = db.exec(select(Subscription).where(Subscription.family_id == family)).one()
    legacy.status = "subscribed_active"
    db.add(legacy)
    second = User(phone="13800000003", nickname="家人", role="admin", family_id=family)
    db.add(second)
    db.commit()
    member_headers = _auth_header(_login(client, second.phone or ""))
    member = client.get("/api/subscription/status", headers=member_headers).json()
    assert member["access_allowed"] and not member["is_premium_active"]
    assert member["revenuecat_app_user_id"] != legacy.revenuecat_app_user_id
    assert client.get("/api/subscription/status", headers=headers).json()["is_premium_active"]

    # Restoring on a shared device must check the purchaser before querying the store.
    identities = (legacy.revenuecat_app_user_id, member["revenuecat_app_user_id"])
    with patch("app.api.subscription.fetch_revenuecat_customer_info", return_value=None) as store:
        path = "/api/subscription/sync"
        wrong = client.post(
            path, headers=member_headers, json={"revenuecat_app_user_id": identities[0]}
        )
        assert wrong.status_code == 409
        store.assert_not_called()
        for auth, identity in zip((headers, member_headers), identities, strict=True):
            response = client.post(path, headers=auth, json={"revenuecat_app_user_id": identity})
            assert response.status_code == 200
            store.assert_called_with(identity)


def test_webhook_ignores_unrelated_and_incomplete_events(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_WEBHOOK_AUTH", "test")
    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_SECRET_API_KEY", "")
    _login(client)
    sub = _subscription(db)
    events: list[dict[str, object]] = [
        {"type": "TEST"},
        {"type": "RENEWAL"},
        {"type": "RENEWAL", "entitlement_ids": ["another"], "expiration_at_ms": 1999999999000},
        {"type": "RENEWAL", "product_id": [], "expiration_at_ms": 1999999999000},
        {"type": "RENEWAL", "id": "malformed\x00", "expiration_at_ms": 1999999999000},
        {"type": "RENEWAL", "original_app_user_id": "a" * 151, "expiration_at_ms": 1999999999000},
    ]
    for fields in events:
        result = client.post(
            "/api/revenuecat/webhook",
            headers={"Authorization": "test"},
            json={"event": {"id": "unused", "app_user_id": sub.revenuecat_app_user_id, **fields}},
        )
        assert result.json()["processed"] is False
    db.refresh(sub)
    assert sub.status == "trial_active" and sub.last_event_id is None


@pytest.mark.parametrize(
    ("mapping", "grants"),
    [
        ({}, True),
        ({"entitlement_id": "premium"}, True),
        ({"entitlement_id": "other"}, False),
        ({"entitlement_id": None}, False),
        ({"entitlement_ids": None}, False),
        ({"entitlement_ids": None, "entitlement_id": "premium"}, False),
        ({"entitlement_ids": "premium"}, False),
        ({"entitlement_ids": ["premium", 7]}, False),
        ({"entitlement_ids": [], "entitlement_id": "premium"}, False),
        ({"entitlement_ids": ["other", "premium"], "entitlement_id": "other"}, True),
    ],
)
def test_webhook_only_grants_the_mapped_entitlement(
    client: TestClient,
    db: Session,
    monkeypatch: pytest.MonkeyPatch,
    mapping: dict[str, object],
    grants: bool,
) -> None:
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", "test")
    headers = _auth_header(_login(client))
    sub = _subscription(db)
    event = {
        "type": "INITIAL_PURCHASE",
        "id": "purchase",
        "app_user_id": sub.revenuecat_app_user_id,
        "expires_at": (datetime.now(UTC) + timedelta(days=30)).isoformat(),
        **mapping,
    }
    response = client.post(
        "/api/revenuecat/webhook", headers={"Authorization": "test"}, json={"event": event}
    )
    assert response.json()["processed"] is grants
    assert (
        client.get("/api/subscription/status", headers=headers).json()["is_premium_active"]
        is grants
    )
    db.refresh(sub)
    assert sub.last_event_id == ("purchase" if grants else None)


def test_store_grace_cancellation_and_malformed_expiry(client: TestClient, db: Session) -> None:
    from app.services.subscription_service import sync_subscription_from_customer_payload

    _login(client)
    sub = _subscription(db)
    end = datetime.now(UTC) - timedelta(days=1)
    grace = end + timedelta(days=3)

    def sync(expiry: str) -> None:
        sync_subscription_from_customer_payload(
            sub,
            {
                "subscriber": {
                    "entitlements": {
                        "premium": {
                            "product_identifier": "monthly",
                            "will_renew": False,
                            "expires_date": expiry,
                        }
                    },
                    "subscriptions": {"monthly": {"grace_period_expires_date": grace.isoformat()}},
                }
            },
        )

    sync(end.isoformat())
    assert sub.status == "subscription_grace_period" and not sub.will_renew
    assert sub.expires_at == grace
    from fastapi import HTTPException

    with pytest.raises(HTTPException):
        sync("invalid date")
    assert sub.expires_at == grace


def test_grace_period_on_store_entitlement_applies_without_a_matching_plan(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    headers = _auth_header(_login(client))
    grace = datetime.now(UTC) + timedelta(days=1)
    premium = {
        "product_identifier": "monthly",
        "expires_date": (grace - timedelta(days=2)).isoformat(),
        "grace_period_expires_date": grace.isoformat(),
    }
    monkeypatch.setattr(
        "app.api.subscription.fetch_revenuecat_customer_info",
        lambda _: {"subscriber": {"entitlements": {"premium": premium}}},
    )
    response = client.post("/api/subscription/sync", headers=headers)
    response.raise_for_status()
    status = response.json()["subscription"]
    assert status["status"] == "subscription_grace_period"
    assert datetime.fromisoformat(status["subscription_expires_at"]) == grace
    assert status["is_premium_active"]

    premium["grace_period_expires_date"] = "invalid"
    assert client.post("/api/subscription/sync", headers=headers).status_code == 502
    recorded = _subscription(db).expires_at
    assert recorded is not None and as_utc(recorded) == grace


def test_purchase_transfer_reconciles_both_accounts_atomically(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    from fastapi import HTTPException

    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_WEBHOOK_AUTH", "test")
    _login(client)
    original = _subscription(db)
    original.status = "subscribed_active"
    db.add(original)
    db.commit()
    _login(client, "13800000002")
    recipient = _subscription(db)
    sender_id, recipient_id = original.revenuecat_app_user_id, recipient.revenuecat_app_user_id
    unavailable = True

    def lookup(identity: str) -> dict[str, object]:
        if identity == recipient_id and unavailable:
            raise HTTPException(502, "商店暂不可用")
        entitlements = (
            {}
            if identity == sender_id
            else {"premium": {"product_identifier": "lifetime", "expires_date": None}}
        )
        return {"subscriber": {"entitlements": entitlements}}

    monkeypatch.setattr("app.services.subscription_service.fetch_revenuecat_customer_info", lookup)
    payload = {
        "event": {
            "type": "TRANSFER",
            "id": "transfer-1",
            "entitlement_ids": None,
            "transferred_from": [sender_id],
            "transferred_to": [recipient_id],
        }
    }

    def notify() -> int:
        return client.post(
            "/api/revenuecat/webhook", headers={"Authorization": "test"}, json=payload
        ).status_code

    assert notify() == 502
    db.refresh(original)
    assert original.status == "subscribed_active"
    unavailable = False
    assert notify() == 200
    db.refresh(original)
    db.refresh(recipient)
    assert original.status == "subscription_expired"
    assert recipient.status == "subscribed_active" and recipient.expires_at is None
    assert not recipient.will_renew
    assert notify() == 200


def test_purchase_alias_does_not_grant_another_local_account(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_WEBHOOK_AUTH", "test")
    _login(client)
    purchaser = _subscription(db)
    _login(client, "13800000002")
    other = _subscription(db)

    def snapshot(identity: str) -> dict[str, object]:
        return {
            "subscriber": {
                "entitlements": {
                    "premium": {"expires_date": None, "product_identifier": "lifetime"}
                }
            }
        }

    monkeypatch.setattr(
        "app.services.subscription_service.fetch_revenuecat_customer_info", snapshot
    )
    event = {
        "id": "alias-1",
        "type": "RENEWAL",
        "app_user_id": purchaser.revenuecat_app_user_id,
        "aliases": [other.revenuecat_app_user_id],
    }
    response = client.post(
        "/api/revenuecat/webhook", headers={"Authorization": "test"}, json={"event": event}
    )
    response.raise_for_status()
    db.refresh(purchaser)
    db.refresh(other)
    assert purchaser.status == "subscribed_active"
    assert other.status == "trial_active"


def test_first_membership_lookup_keeps_family_purchase_created_by_parallel_login(
    db: Session,
) -> None:
    from app.api.auth import ensure_admin_family
    from app.services.subscription_service import ensure_subscription_for_user

    user = _create_admin(db)
    uid = user.account_id
    assert user.family_id is None
    with Session(db.get_bind()) as other:
        current = other.get(User, uid)
        assert current is not None
        ensure_admin_family(other, current)
        purchase = ensure_subscription_for_user(other, current)
        purchase.status = "subscribed_active"
        other.add(purchase)
        other.commit()
        identity = purchase.revenuecat_app_user_id

    result = ensure_subscription_for_user(db, user)
    assert result.revenuecat_app_user_id == identity
    assert result.status == "subscribed_active"
    assert len(db.exec(select(Subscription)).all()) == 1


@pytest.mark.parametrize(
    "store_data",
    [
        {"premium": None},
        {"active": []},
        {"active": None},
        *[
            {"premium": {"product_identifier": value, "expires_date": None}}
            for value in (["monthly"], "a\x00b", "a" * 201)
        ],
    ],
)
def test_malformed_store_entitlement_preserves_active_membership_until_verified(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, store_data: dict[str, object]
) -> None:
    token = _login(client)
    sub = _subscription(db)
    sub.status = "subscribed_active"
    sub.product_id = "lifetime"
    db.add(sub)
    db.commit()
    entitlements = dict(store_data)
    monkeypatch.setattr(
        "app.api.subscription.fetch_revenuecat_customer_info",
        lambda _: {"subscriber": {"entitlements": entitlements}},
    )
    response = client.post("/api/subscription/sync", headers=_auth_header(token))
    assert response.status_code == 502
    db.refresh(sub)
    assert sub.status == "subscribed_active"
    entitlements.clear()
    response = client.post("/api/subscription/sync", headers=_auth_header(token))
    response.raise_for_status()
    assert response.json()["subscription"]["status"] == "subscription_expired"


def test_membership_dates_preserve_utc_across_database_and_app(
    client: TestClient, db: Session
) -> None:
    token = _login(client)
    sub = _subscription(db)
    sub.status = "subscribed_active"
    expiry = datetime.now(UTC).replace(hour=22, minute=0, second=0, microsecond=0) + timedelta(
        days=1
    )
    sub.expires_at = expiry
    db.add(sub)
    db.commit()
    data = client.get("/api/subscription/status", headers=_auth_header(token)).json()
    assert datetime.fromisoformat(data["subscription_expires_at"]) == expiry
    for field in ["trial_started_at", "trial_ends_at", "last_verified_at"]:
        assert datetime.fromisoformat(data[field]).tzinfo is not None


@pytest.mark.parametrize("mode", ["webhook", "stale", "purchase", "conflict"])
def test_slow_store_reply_cannot_replace_newer_membership(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch, mode: str
) -> None:
    from sqlalchemy import event

    token = _login(client)
    sub = _subscription(db)
    identity, sid = sub.revenuecat_app_user_id, sub.id
    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_WEBHOOK_AUTH", "test")
    writes: list[str] = []

    def record_lock(conn: object, cursor: object, sql: str, *args: object) -> None:
        if "UPDATE subscriptions" in sql or "FOR UPDATE" in sql:
            writes.append(sql)

    webhook = mode == "webhook"
    calls = 0
    purchase: dict[str, object] = {
        "subscriber": {
            "entitlements": {"premium": {"product_identifier": "lifetime", "expires_date": None}}
        }
    }
    empty: dict[str, object] = {"subscriber": {"entitlements": {}}}

    def lookup(key: str) -> dict[str, object]:
        nonlocal calls
        calls += 1
        assert key == identity
        if calls == 1:
            assert not writes, "A database write lock was held during the store call"
        elif mode != "conflict":
            return purchase
        assert calls <= 2
        with Session(db.get_bind()) as other:
            current = other.get(Subscription, sid)
            assert current
            if mode != "purchase":
                current.status = "subscribed_active"
                current.product_id = "lifetime"
            current.last_event_id = "newer"
            current.updated_at = datetime.now(UTC) + timedelta(seconds=calls)
            other.add(current)
            other.commit()
        return purchase if mode == "purchase" else empty

    module = "app.services.subscription_service" if webhook else "app.api.subscription"
    monkeypatch.setattr(f"{module}.fetch_revenuecat_customer_info", lookup)
    event.listen(db.get_bind(), "before_cursor_execute", record_lock)
    try:
        if webhook:
            response = client.post(
                "/api/revenuecat/webhook",
                headers={"Authorization": "test"},
                json={"event": {"app_user_id": identity, "type": "EXPIRATION", "id": "older"}},
            )
            assert response.status_code == 409
        else:
            response = client.post("/api/subscription/sync", headers=_auth_header(token))
            if mode == "conflict":
                assert response.status_code == 409
            else:
                assert response.json()["subscription"]["is_premium_active"]
            assert calls == 2
    finally:
        event.remove(db.get_bind(), "before_cursor_execute", record_lock)
    db.refresh(sub)
    assert sub.status == "subscribed_active" and sub.last_event_id == "newer"


def test_undated_expiration_cannot_undo_a_verified_renewal(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_WEBHOOK_AUTH", "test")
    _login(client)
    sub = _subscription(db)
    now = datetime.now(UTC)
    common = {"app_user_id": sub.revenuecat_app_user_id, "product_id": "monthly"}

    def send(**fields: object) -> bool:
        result = client.post(
            "/api/revenuecat/webhook",
            headers={"Authorization": "test"},
            json={"event": {**common, **fields}},
        )
        result.raise_for_status()
        return bool(result.json()["processed"])

    assert send(
        id="ok",
        type="RENEWAL",
        event_timestamp_ms=int(now.timestamp() * 1000),
        expires_at=(now + timedelta(days=30)).isoformat(),
    )
    for stamp in (None, "bad", True, 10**400, "0001-01-01T00:00:00+14:00"):
        assert not send(
            id="old",
            type="EXPIRATION",
            event_timestamp_ms=stamp,
            expires_at=(now - timedelta(days=1)).isoformat(),
        )
    db.refresh(sub)
    assert sub.status == "subscribed_active" and sub.last_event_id == "ok"
    assert send(
        id="refund",
        type="EXPIRATION",
        event_timestamp_ms=int(now.timestamp() * 1000) + 1,
        expires_at=now.isoformat(),
    )
    assert send(id="extend", type="RENEWAL", expires_at=(now + timedelta(days=60)).isoformat())
    db.refresh(sub)
    assert sub.status == "subscribed_active" and sub.last_event_id == "extend"


def test_renewal_without_event_id_still_orders_expiration_by_time(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    monkeypatch.setattr("app.api.subscription.settings.REVENUECAT_WEBHOOK_AUTH", "test")
    _login(client)
    sub = _subscription(db)
    now = datetime.now(UTC)
    stamp = int(now.timestamp() * 1000)
    for kind, time, days, processed in [
        ("RENEWAL", stamp, 30, True),
        ("EXPIRATION", stamp - 1, -1, False),
        ("EXPIRATION", stamp, -1, False),
        ("EXPIRATION", stamp + 1, -1, True),
    ]:
        payload = {
            "app_user_id": sub.revenuecat_app_user_id,
            "type": kind,
            "product_id": "monthly",
            "event_timestamp_ms": time,
            "expires_at": (now + timedelta(days=days)).isoformat(),
        }
        response = client.post(
            "/api/revenuecat/webhook", headers={"Authorization": "test"}, json={"event": payload}
        )
        assert response.json()["processed"] is processed
