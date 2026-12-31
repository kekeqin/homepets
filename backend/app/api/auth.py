import logging
from collections.abc import Callable
from datetime import timedelta

from fastapi import APIRouter, Depends, HTTPException, Request, status
from sqlalchemy.exc import IntegrityError
from sqlmodel import Session, select

from app.core.config import settings
from app.core.dependencies import get_current_user, get_db
from app.core.family_names import default_family_name, normalize_family_name
from app.core.security import access_token_expires_in_seconds, create_access_token
from app.models.family import Family
from app.models.personal import Companion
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
    AppleIdentity,
    AppleIdentityConfigurationError,
    AppleIdentityProviderError,
    AppleIdentityVerificationError,
    AppleIdentityVerifierProtocol,
    get_apple_identity_verifier,
    revoke_apple_authorization,
)
from app.services.sms_rate_limiter import SmsRateLimiter, SmsRateLimitError
from app.services.sms_verification import (
    SmsVerificationClient,
    SmsVerificationConfigurationError,
    SmsVerificationError,
    get_sms_verification_client,
)
from app.services.subscription_service import ensure_subscription_for_user
from app.services.user_lock import lock_user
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


def ensure_admin_family(db: Session, user: User) -> None:
    """Ensure each admin user owns or belongs to a family after login."""
    if user.role != "admin":
        return

    if user.family_id is None:
        user = lock_user(db, user.account_id)

    if user.family_id is not None:
        family = db.get(Family, user.family_id)
        if family is not None:
            normalize_family_name(db, user, family)
        return

    existing = db.exec(select(Family).where(Family.owner_id == user.id)).first()
    if existing is not None:
        normalize_family_name(db, user, existing)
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
        pet = db.get(Companion, user.account_id)
        # Older clients may omit the journal key, even after an empty read.
        claims = {
            "journal_owner": str(user.account_id),
            "journal_companion": pet.companion_id if pet is not None else "unadopted",
        }
        return TokenResponse(
            access_token=create_access_token(claims, timedelta(minutes=5)),
            expires_in=300,
        )
    if not personal:
        ensure_admin_family(db, user)
    ensure_subscription_for_user(db, user)
    return _issue_access_token(user)


def _verify_apple(
    body: AppleLoginRequest,
    verifier: AppleIdentityVerifierProtocol,
    *,
    deleting: bool = False,
) -> AppleIdentity:
    try:
        return verifier.verify(body.identity_token, body.nonce)
    except AppleIdentityConfigurationError as exc:
        logger.error("Apple Sign In is not configured")
        raise HTTPException(503, "苹果登录服务尚未配置") from exc
    except AppleIdentityProviderError as exc:
        logger.warning("Apple Sign In service unavailable: %s", exc)
        raise HTTPException(502, "苹果登录服务暂不可用，请稍后重试") from exc
    except AppleIdentityVerificationError as exc:
        logger.warning("Apple Sign In identity verification failed: %s", exc)
        if deleting:
            raise HTTPException(403, "请重新使用当前 Apple 账号验证") from exc
        raise HTTPException(401, "苹果登录凭证无效") from exc


@router.post("/apple", response_model=TokenResponse)
def login_with_apple(
    body: AppleLoginRequest,
    personal: bool = False,
    journal: bool = False,
    db: Session = Depends(get_db),
    apple_verifier: AppleIdentityVerifierProtocol = Depends(get_apple_identity_verifier),
) -> TokenResponse:
    identity = _verify_apple(body, apple_verifier)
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
    dev_code = _sms_attempt(body.phone, request, lambda: sms_client.send_code(body.phone))
    if _sms_limits_enabled():
        return SmsCodeResponse(cooldown_seconds=settings.ALIYUN_SMS_RESEND_INTERVAL_SECONDS)
    return SmsCodeResponse(cooldown_seconds=0, dev_code=dev_code)


def _sms_attempt[T](
    phone: str, request: Request, operation: Callable[[], T], *, verify: bool = False
) -> T:
    try:
        if not _sms_limits_enabled():
            return operation()
        ip = request.client.host if request.client else "unknown"
        return sms_rate_limiter.attempt(phone, ip, operation, verify=verify)
    except SmsRateLimitError as exc:
        raise _rate_limited(
            code="SMS_VERIFY_RATE_LIMITED" if verify else "SMS_SEND_RATE_LIMITED",
            message="验证码尝试过多，请稍后再试" if verify else "验证码发送太频繁，请稍后再试",
            retry_after_seconds=exc.retry_after,
        ) from exc
    except SmsVerificationConfigurationError as exc:
        raise HTTPException(503, "短信服务尚未配置") from exc
    except SmsVerificationError as exc:
        logger.warning("SMS operation failed: %s", type(exc).__name__)
        detail = "验证码校验失败，请稍后重试" if verify else "验证码发送失败，请稍后重试"
        raise HTTPException(502, detail) from exc


def verify_sms_code(
    body: LoginRequest, request: Request, sms_client: SmsVerificationClient
) -> None:
    """Verify an SMS challenge using the same retry limits as sign-in."""
    if not _sms_attempt(
        body.phone, request, lambda: sms_client.check_code(body.phone, body.code), verify=True
    ):
        raise HTTPException(401, "验证码错误或已过期")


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
    identity = None
    if current_user.apple_sub and body.apple:
        identity = _verify_apple(body.apple, apple_verifier, deleting=True)
        if identity.subject != current_user.apple_sub or not identity.recent:
            raise HTTPException(403, "请重新使用当前 Apple 账号验证")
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
    # A family consistency check may refuse deletion. Keep Apple sign-in intact
    # until the local transaction has committed and released its locks.
    delete_account(db, current_user.account_id)
    manual_revocation = False
    if identity is not None and body.apple:
        manual_revocation = not revoke_apple_authorization(
            body.apple.authorization_code, identity, apple_verifier
        )
    return {"apple_manual_revocation": manual_revocation}


def _sms_limits_enabled() -> bool:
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
