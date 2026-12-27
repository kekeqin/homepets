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
    fetch_store_snapshots,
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
    expected_id = body.revenuecat_app_user_id if body else None
    if expected_id is not None and expected_id != subscription.revenuecat_app_user_id:
        raise HTTPException(409, "购买账号已变更，请刷新后重试")
    [(subscription, customer_payload)] = fetch_store_snapshots(
        db, [subscription], fetch_revenuecat_customer_info
    )
    synced = customer_payload is not None
    sync_subscription_from_customer_payload(subscription, customer_payload)
    result = build_subscription_status(subscription)
    db.commit()
    return SubscriptionSyncResponse(
        synced=synced,
        message="订阅状态已刷新。" if synced else "暂时无法核对商店购买，请稍后重试。",
        subscription=result,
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
