"""Offline checks for the app's real sign-in, account deletion and store flows."""

from math import isfinite
from typing import TYPE_CHECKING
from urllib.parse import urlsplit

from pydantic import HttpUrl, ValidationError

if TYPE_CHECKING:
    from app.core.config import Settings


def _valid_endpoint(value: str) -> bool:
    # Check the raw value too. A URL parser can normalize input that urllib rejects.
    if not value.isascii() or not value.isprintable() or any(c in value for c in " \\#"):
        return False
    try:
        authority = urlsplit(value).netloc
        url = HttpUrl(value)
    except ValueError:
        return False
    return (
        url.scheme == "https"
        and bool(authority)
        and not authority.endswith(":")
        and "@" not in authority
        and url.port != 0
    )


def release_issues(config: "Settings") -> list[str]:
    """Return setup issues without calling providers or displaying setting values."""
    from app.core.config import EXAMPLE_SIGNING_KEYS
    from app.services.sms_verification import (
        AliyunSmsVerificationClient,
        SmsVerificationConfigurationError,
    )

    issues = []
    if config.SECRET_KEY.strip() in EXAMPLE_SIGNING_KEYS:
        issues.append("SECRET_KEY 仍使用示例值")
    if config.DEBUG:
        issues.append("DEBUG 仍开启，登录会使用模拟短信")
    if config.SMS_VERIFICATION_MOCK_ENABLED:
        issues.append("SMS_VERIFICATION_MOCK_ENABLED 仍开启")
    for field in ("ALIYUN_SMS_ENDPOINT", "APPLE_SIGN_IN_KEYS_URL"):
        if not _valid_endpoint(getattr(config, field)):
            issues.append(f"{field} 需要有效的 HTTPS 服务地址")
    for field in (
        "ACCESS_TOKEN_EXPIRE_MINUTES",
        "ALIYUN_SMS_CODE_VALID_SECONDS",
        "ALIYUN_SMS_RESEND_INTERVAL_SECONDS",
        "ALIYUN_SMS_TIMEOUT_SECONDS",
        "APPLE_SIGN_IN_TIMEOUT_SECONDS",
        "SMS_VERIFY_FAILURE_WINDOW_SECONDS",
        "SMS_SEND_RATE_LIMIT_PER_PHONE_PER_HOUR",
        "SMS_SEND_RATE_LIMIT_PER_IP_PER_HOUR",
        "SMS_VERIFY_FAILURE_LIMIT_PER_PHONE",
        "SMS_VERIFY_FAILURE_LIMIT_PER_IP",
    ):
        value = getattr(config, field)
        if value <= 0 or not isfinite(value):
            issues.append(f"{field} 必须是有限正数")
    try:
        AliyunSmsVerificationClient.from_settings(config)
    except SmsVerificationConfigurationError as exc:
        # The adapter reports missing field names only.
        issues.append(str(exc))
    if "com.kkqin.pickstarpet" not in config.apple_sign_in_client_ids:
        issues.append("APPLE_SIGN_IN_CLIENT_IDS 缺少本项目的 iOS 应用标识")
    if not (config.APPLE_SIGN_IN_CLIENT_SECRET or "").strip():
        issues.append("缺少 APPLE_SIGN_IN_CLIENT_SECRET，无法自动撤销 Apple 授权")
    store_key = (config.REVENUECAT_SECRET_API_KEY or "").strip()
    if not store_key or store_key.startswith(("test_", "appl_", "goog_", "amzn_")):
        issues.append("REVENUECAT_SECRET_API_KEY 需要服务端凭据")
    if not (config.REVENUECAT_WEBHOOK_AUTH or "").strip():
        issues.append("缺少 REVENUECAT_WEBHOOK_AUTH，无法接收商店通知")
    entitlement = config.REVENUECAT_ENTITLEMENT_ID
    if not entitlement or entitlement != entitlement.strip() or len(entitlement) > 100:
        issues.append("REVENUECAT_ENTITLEMENT_ID 应有 1 到 100 个字符，首尾不要留空格")
    return issues


def main() -> int:
    """Read the same settings as FastAPI. Do not load the database or start a server."""
    try:
        from app.core.config import settings
    except ValidationError as exc:
        for error in exc.errors(include_input=False, include_context=False):
            print("配置无效", *error["loc"])
        return 1
    issues = release_issues(settings)
    if issues:
        print(*issues, sep="\n")
        return 1
    if settings.PERSONAL_TESTFLIGHT:
        print("个人内测模式已开启，新账号使用独立的购买编号。")
    else:
        print("个人内测模式已关闭，沿用常规购买编号。")
    print("本地配置检查通过。没有连接外部服务，请另行验证真实登录和沙盒交易。")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
