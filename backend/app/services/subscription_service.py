import http.client
import json
from collections.abc import Callable, Sequence
from datetime import UTC, datetime, timedelta
from typing import Any
from urllib import parse, request
from uuid import uuid4

from fastapi import HTTPException, status
from sqlmodel import Session, col, select

from app.core.config import settings
from app.core.database import lock_row
from app.core.time import as_utc as as_utc
from app.models.family import Family
from app.models.subscription import Subscription
from app.models.user import User
from app.schemas.subscription import SubscriptionStatusResponse
from app.services.user_lock import lock_user

REVENUECAT_PURCHASE_EVENTS = {
    "INITIAL_PURCHASE",
    "RENEWAL",
    "UNCANCELLATION",
    "PRODUCT_CHANGE",
    "NON_RENEWING_PURCHASE",
}
REVENUECAT_BLOCKING_EVENTS = {"EXPIRATION", "CANCELLATION"}
_SANDBOX_PREFIX = "sandbox_"


def now_utc() -> datetime:
    """Return the server authorization clock in UTC."""
    return datetime.now(UTC)


def owned_family_id(db: Session, user: User) -> int | None:
    """Only the purchasing family owner inherits the legacy personal entitlement."""
    family = db.get(Family, user.family_id) if user.family_id is not None else None
    return family.id if family and family.owner_id == user.id else None


def existing_subscription(db: Session, user: User) -> Subscription | None:
    """Preserve an existing personal purchase identity when a family is created later."""
    personal = db.exec(select(Subscription).where(Subscription.user_id == user.account_id)).first()
    if personal is not None:
        return personal
    family_id = owned_family_id(db, user)
    if family_id is None:
        return None
    return db.exec(select(Subscription).where(Subscription.family_id == family_id)).first()


def ensure_subscription_for_user(db: Session, user: User) -> Subscription:
    """Create or return the purchasing account's stable entitlement record."""
    subscription = existing_subscription(db, user)
    if subscription is not None:
        return subscription
    current_user = lock_user(db, user.account_id)
    subscription = existing_subscription(db, current_user)
    if subscription is not None:
        return subscription
    family_id = owned_family_id(db, current_user)
    started_at = now_utc()
    # Two databases can both assign family_1. Keep existing purchases stable,
    # and give a fresh test database its own identities even after a reset.
    identity = f"family_{family_id}" if family_id is not None else f"user_{current_user.account_id}"
    if settings.PERSONAL_TESTFLIGHT:
        identity = f"{_SANDBOX_PREFIX}{uuid4().hex}"
    subscription = Subscription(
        user_id=current_user.account_id if family_id is None else None,
        family_id=family_id,
        trial_started_at=started_at,
        trial_ends_at=started_at + timedelta(days=7),
        status="trial_active",
        entitlement_id=settings.REVENUECAT_ENTITLEMENT_ID,
        revenuecat_app_user_id=identity,
        last_verified_at=started_at,
    )
    db.add(subscription)
    db.commit()
    db.refresh(subscription)
    return subscription


def ensure_family_trial(db: Session, user: User) -> Subscription | None:
    """Ensure an admin-owned family has the initial seven-day trial entitlement."""
    if user.family_id is None:
        return None
    return ensure_subscription_for_user(db, user)


def calculate_status(subscription: Subscription, *, at: datetime | None = None) -> str:
    current_time = as_utc(at or now_utc())
    configured_status = subscription.status

    if configured_status in {"blocked", "offline_unverified_or_expired"}:
        return configured_status

    expires_at = subscription.expires_at
    if configured_status in {"subscribed_active", "subscription_grace_period"}:
        if expires_at is None or as_utc(expires_at) > current_time:
            return configured_status
        return "subscription_expired"

    if configured_status == "subscription_expired":
        return configured_status

    trial_ends_at = as_utc(subscription.trial_ends_at)
    if trial_ends_at <= current_time:
        return "trial_expired_unsubscribed"
    if trial_ends_at - current_time <= timedelta(days=2):
        return "trial_expiring"
    return "trial_active"


def trial_days_remaining(subscription: Subscription, *, at: datetime | None = None) -> int:
    remaining = as_utc(subscription.trial_ends_at) - as_utc(at or now_utc())
    if remaining.total_seconds() <= 0:
        return 0
    return max(1, (remaining.days + (1 if remaining.seconds or remaining.microseconds else 0)))


def reason_for(status_value: str) -> str | None:
    return {
        "trial_expired_unsubscribed": "trial_expired",
        "subscription_expired": "subscription_expired",
        "offline_unverified_or_expired": "offline_unverified_or_expired",
        "blocked": "blocked",
    }.get(status_value)


def build_subscription_status(
    subscription: Subscription,
    *,
    at: datetime | None = None,
) -> SubscriptionStatusResponse:
    computed_status = calculate_status(subscription, at=at)
    access_allowed = computed_status != "blocked"
    return SubscriptionStatusResponse(
        status=computed_status,
        access_allowed=access_allowed,
        paywall_required=not access_allowed,
        reason=reason_for(computed_status),
        scope="family" if subscription.family_id is not None else "user",
        family_id=subscription.family_id,
        user_id=subscription.user_id,
        trial_started_at=as_utc(subscription.trial_started_at),
        trial_ends_at=as_utc(subscription.trial_ends_at),
        trial_days_remaining=trial_days_remaining(subscription, at=at),
        is_premium_active=computed_status in {"subscribed_active", "subscription_grace_period"},
        entitlement_id=subscription.entitlement_id,
        product_id=subscription.product_id,
        subscription_expires_at=as_utc(subscription.expires_at)
        if subscription.expires_at
        else None,
        will_renew=subscription.will_renew,
        last_verified_at=as_utc(subscription.last_verified_at)
        if subscription.last_verified_at
        else None,
        revenuecat_app_user_id=subscription.revenuecat_app_user_id,
    )


def sync_subscription_from_customer_payload(
    subscription: Subscription,
    payload: dict[str, Any] | None,
) -> None:
    """Update a subscription from a RevenueCat-style current entitlement payload."""
    if subscription.provider == "admin" or subscription.status == "blocked" or payload is None:
        return
    current_time = now_utc()
    subscriber = payload.get("subscriber", payload)
    if not isinstance(subscriber, dict) or not isinstance(subscriber.get("entitlements"), dict):
        raise HTTPException(502, "商店返回的会员信息不完整，请稍后重试")
    entitlement = _extract_entitlement(subscriber["entitlements"], subscription.entitlement_id)
    if entitlement is None:
        if subscription.status in {"subscribed_active", "subscription_grace_period"}:
            subscription.status = "subscription_expired"
        subscription.will_renew = False
    else:
        expiry_fields = ("expires_date", "expires_at", "expiration_at_ms", "expires_date_ms")
        expiry_key = next((field for field in expiry_fields if field in entitlement), None)
        product = _string_or_none(
            entitlement.get("product_identifier") or entitlement.get("product_id")
        )
        if expiry_key is None or not product:
            raise HTTPException(502, "商店尚未返回完整的会员期限，请稍后重试")
        expires_at = _store_expiry(entitlement[expiry_key])
        plans = subscriber.get("subscriptions") or {}
        plan = plans.get(product) if isinstance(plans, dict) else None
        if not isinstance(plan, dict):
            plan = {}
        status_value = "subscribed_active"
        if expires_at is not None and expires_at <= current_time:
            raw_grace = entitlement.get("grace_period_expires_date")
            if raw_grace is None:
                raw_grace = plan.get("grace_period_expires_date")
            grace = _store_expiry(raw_grace)
            if grace is not None and grace > current_time:
                expires_at = grace
                status_value = "subscription_grace_period"
            else:
                status_value = "subscription_expired"
        will_renew = entitlement.get("will_renew")
        subscription.will_renew = (
            expires_at is not None
            and status_value != "subscription_expired"
            and (
                will_renew
                if isinstance(will_renew, bool)
                else not any(
                    details.get(field)
                    for details in (entitlement, plan)
                    for field in ("unsubscribe_detected_at", "billing_issues_detected_at")
                )
            )
        )
        subscription.expires_at = expires_at
        subscription.product_id = product
        subscription.status = status_value
    subscription.last_verified_at = current_time
    subscription.updated_at = current_time


def fetch_store_snapshots(
    db: Session,
    subscriptions: Sequence[Subscription],
    fetch: Callable[[str], dict[str, Any] | None],
    *,
    webhook: bool = False,
) -> list[tuple[Subscription, dict[str, Any] | None]]:
    """Fetch outside the transaction, then lock in ID order and reject stale store replies."""
    if any(
        sub.revenuecat_app_user_id.startswith(_SANDBOX_PREFIX) != settings.PERSONAL_TESTFLIGHT
        for sub in subscriptions
    ):
        raise HTTPException(409, "购买账号与当前环境不匹配，请核对测试账号")
    # A conflicting commit might be older OR newer than our store response.
    # Refresh manually once. For webhooks, let the sender retry the entire event.
    for _ in range(1 if webhook else 2):
        versions = [sub.model_dump() for sub in subscriptions]
        # Release the connection while all lookups (including transfers) run.
        db.rollback()
        payloads = [fetch(row["revenuecat_app_user_id"]) for row in versions]
        results = []
        for row, payload in zip(versions, payloads, strict=True):
            current = lock_row(
                db,
                Subscription,
                col(Subscription.id) == row["id"],
                sqlite_column=col(Subscription.updated_at),
            )
            if not current or current.revenuecat_app_user_id != row["revenuecat_app_user_id"]:
                raise HTTPException(409, "购买账号已变更，请重试")
            if current.model_dump() != row:
                break
            results.append((current, payload))
        else:
            return results
    raise HTTPException(409, "会员状态已更新，请重试")


def fetch_revenuecat_customer_info(app_user_id: str) -> dict[str, Any] | None:
    """Fetch current RevenueCat subscriber state when server credentials exist."""
    secret_api_key = (settings.REVENUECAT_SECRET_API_KEY or "").strip()
    if not secret_api_key:
        return None

    encoded_app_user_id = parse.quote(app_user_id, safe="")
    url = f"https://api.revenuecat.com/v1/subscribers/{encoded_app_user_id}"
    revenuecat_request = request.Request(
        url,
        headers={
            "Accept": "application/json",
            "Authorization": f"Bearer {secret_api_key}",
        },
        method="GET",
    )
    try:
        with request.urlopen(revenuecat_request, timeout=8) as response:
            payload = json.loads(response.read().decode("utf-8"))
    except (OSError, http.client.HTTPException, ValueError) as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="RevenueCat 订阅状态验证失败",
        ) from exc

    if not isinstance(payload, dict):
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="RevenueCat 订阅状态响应异常",
        )
    return dict(payload)


def _field(event: dict[str, Any], key: str, legacy: str) -> object:
    """Accept omitted or null current fields without hiding malformed non-null values."""
    value = event.get(key)
    return event.get(legacy) if value is None else value


def _matches_entitlement(event: dict[str, Any], sub: Subscription, *, refund: bool) -> bool:
    legacy = event.get("entitlement_id")
    ids = event.get("entitlement_ids")
    if "entitlement_ids" not in event:
        if "entitlement_id" not in event:
            return True
        if legacy is not None:
            return isinstance(legacy, str) and legacy == sub.entitlement_id
    elif ids not in (None, []):
        return (
            isinstance(ids, list)
            and all(isinstance(item, str) for item in ids)
            and sub.entitlement_id in ids
        )

    # A product can lose its mapping after a sale. Only recheck that purchase
    # against the store, never grant access from an unmapped event or alias.
    owner = _field(event, "app_user_id", "original_app_user_id")
    product = _field(event, "product_id", "product_identifier")
    return (
        refund
        and legacy in (None, sub.entitlement_id)
        and owner == sub.revenuecat_app_user_id
        and bool(sub.product_id)
        and product == sub.product_id
    )


def apply_revenuecat_event(
    db: Session,
    payload: dict[str, Any],
) -> tuple[Subscription | None, bool]:
    """Apply one RevenueCat webhook event and return whether it changed state."""
    event_payload = payload.get("event")
    event: dict[str, Any] = dict(event_payload) if isinstance(event_payload, dict) else payload
    kind = str(event.get("type", ""))
    supported = (
        REVENUECAT_PURCHASE_EVENTS
        | REVENUECAT_BLOCKING_EVENTS
        | {"TRANSFER", "BILLING_ISSUE", "REFUND_REVERSED"}
    )
    if kind not in supported:
        return None, False
    raw_id = _field(event, "id", "event_id")
    event_id = _string_or_none(raw_id)
    if raw_id is not None and event_id is None:
        return None, False
    identities: set[str] = set()
    for key in (
        ("transferred_from", "transferred_to")
        if kind == "TRANSFER"
        else ("app_user_id", "original_app_user_id", "aliases")
    ):
        value = event.get(key)
        if value is None:
            continue
        for identity in value if isinstance(value, list) else [value]:
            if not isinstance(identity, str) or "\x00" in identity or len(identity) > 150:
                return None, False
            if identity:
                identities.add(identity)
    # Never let an alias or a transfer bridge the personal beta and live users.
    sandbox = any(identity.startswith(_SANDBOX_PREFIX) for identity in identities)
    if sandbox != settings.PERSONAL_TESTFLIGHT:
        return None, False
    if sandbox and (
        event.get("environment") == "PRODUCTION"
        or any(identity.startswith(("user_", "family_")) for identity in identities)
    ):
        return None, False
    matches = db.exec(
        select(Subscription)
        .where(col(Subscription.revenuecat_app_user_id).in_(identities))
        .order_by(col(Subscription.id))
    ).all()
    if kind != "TRANSFER" and len(matches) > 1:
        by_identity = {record.revenuecat_app_user_id: record for record in matches}
        # Aliases are lookup hints. A purchase updates only the identified local owner.
        owner = by_identity.get(str(event.get("app_user_id"))) or by_identity.get(
            str(event.get("original_app_user_id"))
        )
        if owner is None:
            return None, False
        matches = [owner]
    refund = kind == "REFUND_REVERSED" or (
        kind == "CANCELLATION" and event.get("cancel_reason") == "CUSTOMER_SUPPORT"
    )
    targets = [
        sub
        for sub in matches
        if sub.provider != "admin"
        and sub.status != "blocked"
        and not (event_id and sub.last_event_id == event_id)
        and (kind == "TRANSFER" or _matches_entitlement(event, sub, refund=refund))
    ]
    if not targets:
        return (matches[0] if matches else None), False

    # A refund can leave access in place. Only the current subscriber record
    # tells us whether it was revoked or restored.
    changed = False
    for sub, snapshot in fetch_store_snapshots(
        db, targets, fetch_revenuecat_customer_info, webhook=True
    ):
        if snapshot is not None:
            sync_subscription_from_customer_payload(sub, snapshot)
        elif kind == "TRANSFER" or refund:
            raise HTTPException(503, "需要配置商店订阅查询以核对购买权益")
        elif not _apply_dated_event(sub, event, kind):
            continue
        sub.last_event_id = event_id
        db.add(sub)
        changed = True
    if changed:
        db.commit()
    return (matches[0] if matches else None), changed


def _apply_dated_event(sub: Subscription, event: dict[str, Any], kind: str) -> bool:
    """Handle dated single-owner notifications when the subscriber API is unavailable."""
    current_time = now_utc()
    stamp = _parse_datetime(event.get("event_timestamp_ms"))
    if event.get("event_timestamp_ms") is not None and stamp is None:
        return False
    verified = sub.status in {
        "subscribed_active",
        "subscription_grace_period",
        "subscription_expired",
    }
    previous = (
        as_utc(sub.last_verified_at)
        if sub.last_verified_at and (verified or sub.last_event_id)
        else None
    )
    if stamp and previous and stamp < previous:
        return False
    expires = _parse_datetime(
        event.get("expiration_at_ms")
        or event.get("expiration_date_ms")
        or event.get("expires_date_ms")
        or event.get("expires_at")
        or event.get("expiration_date")
    )
    if expires is None:
        return False
    raw_product = _field(event, "product_id", "product_identifier")
    product = _string_or_none(raw_product)
    if raw_product is not None and product is None:
        return False
    if sub.product_id and product != sub.product_id and kind in REVENUECAT_BLOCKING_EVENTS:
        return False
    if kind == "BILLING_ISSUE":
        grace = _parse_datetime(event.get("grace_period_expiration_at_ms"))
        if grace and grace > expires:
            expires = grace
    # Without event order, an older receipt must not shorten verified coverage.
    if (
        (stamp is None or stamp == previous)
        and sub.status in {"subscribed_active", "subscription_grace_period"}
        and (sub.expires_at is None or expires < as_utc(sub.expires_at))
    ):
        return False
    sub.status = (
        "subscription_expired"
        if expires <= current_time
        else "subscription_grace_period"
        if kind == "BILLING_ISSUE"
        else "subscribed_active"
    )
    sub.expires_at = expires
    sub.product_id = product or sub.product_id
    sub.original_app_user_id = (
        _string_or_none(event.get("original_app_user_id")) or sub.original_app_user_id
    )
    sub.will_renew = (
        kind in REVENUECAT_PURCHASE_EVENTS
        and kind != "NON_RENEWING_PURCHASE"
        and event.get("will_renew", True) is True
        and expires > current_time
    )
    sub.last_verified_at = stamp or current_time
    sub.updated_at = current_time
    return True


def require_subscription_access(db: Session, current_user: User) -> Subscription:
    """Keep family and personal core features accessible unless the account is blocked."""
    subscription = ensure_subscription_for_user(db, current_user)
    entitlement = build_subscription_status(subscription)
    if entitlement.access_allowed:
        return subscription

    raise HTTPException(
        status_code=status.HTTP_402_PAYMENT_REQUIRED,
        detail={
            "code": "ENTITLEMENT_REQUIRED",
            "message": "账号访问受限，请联系客服。",
            "reason": entitlement.reason,
            "trial_ends_at": entitlement.trial_ends_at.isoformat()
            if entitlement.trial_ends_at
            else None,
        },
    )


def _extract_entitlement(
    entitlements: dict[str, Any], entitlement_id: str
) -> dict[str, Any] | None:
    active = entitlements.get("active", {})
    if not isinstance(active, dict):
        raise HTTPException(502, "商店返回的会员信息不完整，请稍后重试")
    for entries in (active, entitlements):
        if entitlement_id in entries:
            entitlement = entries[entitlement_id]
            if not isinstance(entitlement, dict):
                raise HTTPException(502, "商店返回的会员信息不完整，请稍后重试")
            return dict(entitlement)
    return None


def _store_expiry(value: object) -> datetime | None:
    expiry = _parse_datetime(value)
    if value is not None and expiry is None:
        raise HTTPException(502, "无法确认商店会员的到期时间，请稍后重试")
    return expiry


def _parse_datetime(value: Any) -> datetime | None:
    if value is None:
        return None
    if isinstance(value, datetime):
        return as_utc(value)
    if isinstance(value, int | float):
        if isinstance(value, bool):
            return None
        try:
            timestamp = value / 1000 if value > 10_000_000_000 else value
            return datetime.fromtimestamp(timestamp, UTC)
        except (ValueError, OverflowError, OSError):
            return None
    if isinstance(value, str):
        normalized = value.replace("Z", "+00:00")
        try:
            return as_utc(datetime.fromisoformat(normalized))
        except (ValueError, OverflowError):
            return None
    return None


def _string_or_none(value: object) -> str | None:
    if not isinstance(value, str) or "\x00" in value:
        return None
    text = value.strip()
    return text if 0 < len(text) <= 200 else None
