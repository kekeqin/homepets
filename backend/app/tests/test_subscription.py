from datetime import UTC, datetime, timedelta

import pytest
from fastapi.testclient import TestClient
from sqlmodel import Session, col, select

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


def test_revenuecat_webhook_updates_and_deduplicates(
    client: TestClient,
    db: Session,
    monkeypatch: pytest.MonkeyPatch,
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
    data = response.json()["subscription"]
    assert data["is_premium_active"] is False
    assert data["product_id"] is None
    assert data["subscription_expires_at"] is None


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


@pytest.mark.parametrize("store_data", [{"premium": None}, {"active": []}, {"active": None}])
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
