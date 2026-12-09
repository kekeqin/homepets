from typing import Any

from fastapi import APIRouter, Depends, Header, HTTPException, status
from sqlmodel import Session

from app.core.config import settings
from app.core.dependencies import get_current_user, get_db
from app.models.user import User
from app.schemas.subscription import (
    SubscriptionStatusResponse,
    SubscriptionSyncRequest,
    SubscriptionSyncResponse,
)
from app.services.subscription_service import (
    apply_revenuecat_event,
    build_subscription_status,
    ensure_subscription_for_user,
    fetch_revenuecat_customer_info,
    lock_subscription,
    sync_subscription_from_customer_payload,
)

router = APIRouter(tags=["subscription"])


@router.get("/api/subscription/status", response_model=SubscriptionStatusResponse)
def get_subscription_status(
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
) -> SubscriptionStatusResponse:
    subscription = ensure_subscription_for_user(db, current_user)
    return build_subscription_status(subscription)


@router.post("/api/subscription/sync", response_model=SubscriptionSyncResponse)
def sync_subscription(
    body: SubscriptionSyncRequest | None = None,
    db: Session = Depends(get_db),
    current_user: User = Depends(get_current_user),
) -> SubscriptionSyncResponse:
    subscription = ensure_subscription_for_user(db, current_user)
    lock_subscription(db, subscription)
    customer_payload = fetch_revenuecat_customer_info(subscription.revenuecat_app_user_id)
    if customer_payload is not None:
        sync_subscription_from_customer_payload(subscription, customer_payload)
    db.add(subscription)
    db.commit()
    db.refresh(subscription)
    return SubscriptionSyncResponse(
        synced=True,
        message="订阅状态已刷新。",
        subscription=build_subscription_status(subscription),
    )


@router.post("/api/revenuecat/webhook")
def revenuecat_webhook(
    payload: dict[str, Any],
    authorization: str | None = Header(default=None),
    db: Session = Depends(get_db),
) -> dict[str, Any]:
    expected_auth = settings.REVENUECAT_WEBHOOK_AUTH
    if not expected_auth:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="RevenueCat webhook 鉴权未配置",
        )
    if authorization != expected_auth:
        raise HTTPException(status_code=status.HTTP_401_UNAUTHORIZED, detail="无效的 webhook 鉴权")

    subscription, changed = apply_revenuecat_event(db, payload)
    return {
        "received": True,
        "processed": changed,
        "subscription_id": subscription.id if subscription else None,
    }
