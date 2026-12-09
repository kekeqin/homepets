import logging
from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.exc import IntegrityError
from sqlmodel import Session, select

from app.core.config import settings
from app.core.dependencies import get_current_user, get_db
from app.core.family_names import default_family_name, default_family_names_for
from app.core.security import access_token_expires_in_seconds, create_access_token
from app.models.family import Family
from app.models.user import User
from app.schemas.auth import (
    AccountDeletionRequest,
    AppleLoginRequest,
    LoginRequest,
    SmsCodeRequest,
    SmsCodeResponse,
    TokenResponse,
    UserResponse,
)
from app.services.account_deletion import delete_account
from app.services.apple_identity import (
    AppleIdentityConfigurationError,
    AppleIdentityVerificationError,
    AppleIdentityVerifierProtocol,
    get_apple_identity_verifier,
    revoke_apple_authorization,
)
from app.services.personal_service import lock_account
from app.services.sms_rate_limiter import SmsRateLimiter
from app.services.sms_verification import (
    SmsVerificationClient,
    SmsVerificationConfigurationError,
    SmsVerificationError,
    get_sms_verification_client,
)
from app.services.subscription_service import ensure_subscription_for_user
from app.services.user_public_id import allocate_public_id, ensure_user_public_id

router = APIRouter(prefix="/api/auth", tags=["auth"])
logger = logging.getLogger(__name__)

sms_rate_limiter = SmsRateLimiter(
    send_cooldown_seconds=settings.ALIYUN_SMS_RESEND_INTERVAL_SECONDS,
    phone_send_limit_per_hour=settings.SMS_SEND_RATE_LIMIT_PER_PHONE_PER_HOUR,
    ip_send_limit_per_hour=settings.SMS_SEND_RATE_LIMIT_PER_IP_PER_HOUR,
    phone_verify_failure_limit=settings.SMS_VERIFY_FAILURE_LIMIT_PER_PHONE,
    ip_verify_failure_limit=settings.SMS_VERIFY_FAILURE_LIMIT_PER_IP,
    verify_failure_window_seconds=settings.SMS_VERIFY_FAILURE_WINDOW_SECONDS,
)


def _normalize_default_family_name(db: Session, user: User, family: Family) -> None:
    if family.owner_id != user.id:
        return
    if family.name not in default_family_names_for(user.nickname):
        return

    next_name = default_family_name(user.nickname)
    if family.name == next_name:
        return

    family.name = next_name
    db.add(family)
    db.commit()


def ensure_admin_family(db: Session, user: User) -> None:
    """Ensure each admin user owns or belongs to a family after login."""
    if user.role != "admin":
        return

    if user.family_id is None:
        lock_account(db, user.account_id)
        db.refresh(user)

    if user.family_id is not None:
        family = db.get(Family, user.family_id)
        if family is not None:
            _normalize_default_family_name(db, user, family)
        return

    existing = db.exec(select(Family).where(Family.owner_id == user.id)).first()
    if existing is not None:
        _normalize_default_family_name(db, user, existing)
        user.family_id = existing.id
        db.add(user)
        db.commit()
        return

    family = Family(name=default_family_name(user.nickname), owner_id=user.id)
    db.add(family)
    db.flush()

    user.family_id = family.id
    db.add(user)
    db.commit()


def _issue_access_token(user: User) -> TokenResponse:
    token = create_access_token(data={"sub": str(user.id)})
    return TokenResponse(
        access_token=token,
        expires_in=access_token_expires_in_seconds(),
    )


def _register_verified_user(db: Session, user: User) -> User:
    """Reuse an account when another verified first login commits the same identity."""
    identity = (
        User.phone == user.phone if user.phone is not None else User.apple_sub == user.apple_sub
    )
    db.add(user)
    try:
        db.commit()
    except IntegrityError:
        db.rollback()
        existing = db.exec(select(User).where(identity)).first()
        if existing is None:
            raise
        return existing
    db.refresh(user)
    return user


def _create_session_token(db: Session, user: User, personal: bool, journal: bool) -> TokenResponse:
    if journal:
        return TokenResponse(
            access_token=create_access_token({"journal_owner": str(user.id)}, timedelta(minutes=5)),
            expires_in=300,
        )
    if not personal:
        ensure_admin_family(db, user)
    ensure_subscription_for_user(db, user)
    return _issue_access_token(user)


@router.post("/apple", response_model=TokenResponse)
def login_with_apple(
    body: AppleLoginRequest,
    personal: bool = False,
    journal: bool = False,
    db: Session = Depends(get_db),
    apple_verifier: AppleIdentityVerifierProtocol = Depends(get_apple_identity_verifier),
) -> TokenResponse:
    try:
        identity = apple_verifier.verify(body.identity_token, body.nonce)
    except AppleIdentityConfigurationError as exc:
        logger.error("Apple Sign In is not configured: %s", exc)
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="\u82f9\u679c\u767b\u5f55\u670d\u52a1\u5c1a\u672a\u914d\u7f6e",
        ) from exc
    except AppleIdentityVerificationError as exc:
        logger.warning("Apple Sign In identity verification failed: %s", exc)
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="\u82f9\u679c\u767b\u5f55\u51ed\u8bc1\u65e0\u6548",
        ) from exc

    if journal and not identity.recent:
        raise HTTPException(403, "请重新使用 Apple 验证身份")
    user = db.exec(select(User).where(User.apple_sub == identity.subject)).first()
    if user is None and journal:
        raise HTTPException(status_code=403, detail="请使用当前账号验证")
    if user is None:
        user = User(
            apple_sub=identity.subject,
            email=identity.email,
            nickname=_apple_display_name(body.full_name),
            role="admin",
            public_id=allocate_public_id(db),
        )
        user = _register_verified_user(db, user)
    else:
        ensure_user_public_id(db, user)
        if identity.email and user.email != identity.email:
            user.email = identity.email
            db.add(user)
            db.commit()
            db.refresh(user)

    return _create_session_token(db, user, personal, journal)


@router.post(
    "/sms-code",
    response_model=SmsCodeResponse,
    response_model_exclude_none=True,
)
def send_sms_code(
    body: SmsCodeRequest,
    request: Request,
    sms_client: SmsVerificationClient = Depends(get_sms_verification_client),
) -> SmsCodeResponse:
    ip_address = _client_host(request)
    apply_send_rate_limit = _should_apply_sms_send_rate_limit()
    if apply_send_rate_limit:
        retry_after = sms_rate_limiter.retry_after_send(body.phone, ip_address)
        if retry_after > 0:
            raise _rate_limited(
                code="SMS_SEND_RATE_LIMITED",
                message="验证码发送太频繁，请稍后再试",
                retry_after_seconds=retry_after,
            )

    try:
        dev_code = sms_client.send_code(body.phone)
    except SmsVerificationConfigurationError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="短信服务尚未配置",
        ) from exc
    except SmsVerificationError as exc:
        logger.warning(
            "Aliyun SMS code send failed for phone_suffix=%s: %s",
            body.phone[-4:],
            exc,
        )
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="验证码发送失败，请稍后再试",
        ) from exc

    if apply_send_rate_limit:
        sms_rate_limiter.record_send(body.phone, ip_address)

    cooldown_seconds = settings.ALIYUN_SMS_RESEND_INTERVAL_SECONDS if apply_send_rate_limit else 0
    if not (settings.DEBUG or settings.SMS_VERIFICATION_MOCK_ENABLED):
        dev_code = None
    return SmsCodeResponse(cooldown_seconds=cooldown_seconds, dev_code=dev_code)


def verify_sms_code(
    body: LoginRequest, request: Request, sms_client: SmsVerificationClient
) -> None:
    """Verify an SMS challenge using the same retry limits as sign-in."""
    ip_address = _client_host(request)
    apply_verify_rate_limit = _should_apply_sms_verify_rate_limit()
    if apply_verify_rate_limit:
        retry_after = sms_rate_limiter.retry_after_verify(body.phone, ip_address)
    else:
        retry_after = 0
    if retry_after > 0:
        raise _rate_limited(
            code="SMS_VERIFY_RATE_LIMITED",
            message="验证码尝试过多，请稍后再试",
            retry_after_seconds=retry_after,
        )

    try:
        verified = sms_client.check_code(body.phone, body.code)
    except SmsVerificationConfigurationError as exc:
        raise HTTPException(
            status_code=status.HTTP_503_SERVICE_UNAVAILABLE,
            detail="短信服务尚未配置",
        ) from exc
    except SmsVerificationError as exc:
        raise HTTPException(
            status_code=status.HTTP_502_BAD_GATEWAY,
            detail="验证码校验失败，请稍后再试",
        ) from exc

    if not verified:
        if apply_verify_rate_limit:
            sms_rate_limiter.record_verify_failure(body.phone, ip_address)
        raise HTTPException(
            status_code=status.HTTP_401_UNAUTHORIZED,
            detail="验证码错误或已过期",
        )

    if apply_verify_rate_limit:
        sms_rate_limiter.clear_verify_failures(body.phone, ip_address)


@router.post("/login", response_model=TokenResponse)
def login(
    body: LoginRequest,
    request: Request,
    personal: bool = False,
    journal: bool = False,
    db: Session = Depends(get_db),
    sms_client: SmsVerificationClient = Depends(get_sms_verification_client),
) -> TokenResponse:
    verify_sms_code(body, request, sms_client)
    user = db.exec(select(User).where(User.phone == body.phone)).first()
    if user is None and journal:
        raise HTTPException(status_code=403, detail="请使用当前账号验证")
    if user is None:
        user = User(
            phone=body.phone,
            nickname="我",
            role="admin",
            public_id=allocate_public_id(db),
        )
        user = _register_verified_user(db, user)
    else:
        ensure_user_public_id(db, user)

    return _create_session_token(db, user, personal, journal)


@router.post("/refresh", response_model=TokenResponse)
def refresh_access_token(
    current_user: User = Depends(get_current_user),
) -> TokenResponse:
    """Issue a new access token while the current one is still valid."""
    return _issue_access_token(current_user)


@router.get("/me", response_model=UserResponse)
def get_me(
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
) -> UserResponse:
    ensure_user_public_id(db, current_user)
    result = UserResponse.model_validate(current_user, from_attributes=True)
    result.purchase_identity = ensure_subscription_for_user(db, current_user).revenuecat_app_user_id
    return result


@router.delete("/me")
def erase_account(
    body: AccountDeletionRequest,
    request: Request,
    current_user: User = Depends(get_current_user),
    db: Session = Depends(get_db),
    sms_client: SmsVerificationClient = Depends(get_sms_verification_client),
    apple_verifier: AppleIdentityVerifierProtocol = Depends(get_apple_identity_verifier),
) -> dict[str, bool]:
    if body.public_id.upper() != current_user.public_id:
        raise HTTPException(403, "请核对当前账号的专属 ID")
    manual_revocation = False
    if current_user.apple_sub and body.apple:
        try:
            identity = apple_verifier.verify(body.apple.identity_token, body.apple.nonce)
        except AppleIdentityVerificationError as exc:
            raise HTTPException(403, "请重新使用当前 Apple 账号验证") from exc
        if identity.subject != current_user.apple_sub or not identity.recent:
            raise HTTPException(403, "请重新使用当前 Apple 账号验证")
        manual_revocation = not revoke_apple_authorization(
            body.apple.authorization_code, identity, apple_verifier
        )
    elif current_user.phone and body.sms_code and not current_user.apple_sub:
        try:
            verify_sms_code(
                LoginRequest(phone=current_user.phone, code=body.sms_code), request, sms_client
            )
        except HTTPException as exc:
            if exc.status_code == 401:
                raise HTTPException(403, "验证码错误或已过期") from exc
            raise
    else:
        raise HTTPException(403, "请验证当前账号的登录身份")
    delete_account(db, current_user.account_id)
    return {"apple_manual_revocation": manual_revocation}


def _client_host(request: Request) -> str:
    return request.client.host if request.client else "unknown"


def _should_apply_sms_send_rate_limit() -> bool:
    return not (settings.DEBUG or settings.SMS_VERIFICATION_MOCK_ENABLED)


def _should_apply_sms_verify_rate_limit() -> bool:
    return not (settings.DEBUG or settings.SMS_VERIFICATION_MOCK_ENABLED)


def _apple_display_name(full_name: str | None) -> str:
    if full_name is None:
        return "我"

    display_name = " ".join(full_name.split())
    if not display_name:
        return "我"

    return display_name[:50]


def _rate_limited(code: str, message: str, retry_after_seconds: int) -> HTTPException:
    return HTTPException(
        status_code=status.HTTP_429_TOO_MANY_REQUESTS,
        detail={
            "code": code,
            "message": message,
            "retry_after_seconds": retry_after_seconds,
        },
        headers={"Retry-After": str(retry_after_seconds)},
    )
