import pytest
from pydantic import ValidationError

from app.core.config import Settings


def test_access_token_expire_minutes_defaults_to_30_days(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.delenv("ACCESS_TOKEN_EXPIRE_MINUTES", raising=False)

    settings = Settings(_env_file=None)

    assert settings.ACCESS_TOKEN_EXPIRE_MINUTES == 60 * 24 * 30


def test_database_url_defaults_to_local_sqlite(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.delenv("DATABASE_URL", raising=False)

    settings = Settings(_env_file=None)

    assert settings.database_url == "sqlite:///./pickstarpet.db"


def test_database_url_prefers_explicit_env(monkeypatch: pytest.MonkeyPatch) -> None:
    expected_database_url = "postgresql://pickstarpet:pickstarpet@db:5432/pickstarpet"
    monkeypatch.setenv("DATABASE_URL", expected_database_url)

    settings = Settings(_env_file=None)

    assert settings.database_url == expected_database_url


def test_apple_sign_in_client_ids_default_matches_bundle_id(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.delenv("APPLE_SIGN_IN_CLIENT_IDS", raising=False)

    settings = Settings(_env_file=None)

    assert settings.apple_sign_in_client_ids == ["com.kkqin.pickstarpet"]


def test_apple_sign_in_client_ids_parses_comma_separated_values(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv(
        "APPLE_SIGN_IN_CLIENT_IDS",
        "com.kkqin.pickstarpet, com.kkqin.pickstarpet.service ",
    )

    settings = Settings(_env_file=None)

    assert settings.apple_sign_in_client_ids == [
        "com.kkqin.pickstarpet",
        "com.kkqin.pickstarpet.service",
    ]


def test_apple_sign_in_client_ids_empty_string_means_unconfigured(
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    monkeypatch.setenv("APPLE_SIGN_IN_CLIENT_IDS", "  ,  ")

    settings = Settings(_env_file=None)

    assert settings.apple_sign_in_client_ids == []


@pytest.mark.parametrize("secret", ["", "   ", "change-me", "dev-secret-key-change-in-production"])
def test_production_configuration_rejects_example_signing_keys(secret: str) -> None:
    with pytest.raises(ValidationError, match="SECRET_KEY"):
        Settings(_env_file=None, DEBUG=False, SECRET_KEY=secret)
    assert Settings(_env_file=None, DEBUG=True, SECRET_KEY=secret).DEBUG


def test_release_check_uses_real_service_settings_without_exposing_values() -> None:
    from app.core.release_check import release_issues

    configured = Settings(
        _env_file=None,
        DEBUG=False,
        SECRET_KEY="private-session-value",
        SMS_VERIFICATION_MOCK_ENABLED=False,
        ALIBABA_CLOUD_ACCESS_KEY_ID="private-id",
        ALIBABA_CLOUD_ACCESS_KEY_SECRET="private-sms",
        ALIYUN_SMS_SIGN_NAME="test",
        ALIYUN_SMS_TEMPLATE_CODE="test",
        APPLE_SIGN_IN_CLIENT_IDS="service.id, com.kkqin.pickstarpet",
        APPLE_SIGN_IN_CLIENT_SECRET="private-apple",
        REVENUECAT_SECRET_API_KEY="sk_private-store",
        REVENUECAT_WEBHOOK_AUTH="private-webhook",
        REVENUECAT_ENTITLEMENT_ID="premium",
    )
    assert not release_issues(configured)
    # Check independently so that one error cannot hide a missing second provider.
    for field, bad_value in {
        "DEBUG": True,
        "SECRET_KEY": "dev-secret-key-change-in-production",
        "ACCESS_TOKEN_EXPIRE_MINUTES": 0,
        "SMS_VERIFICATION_MOCK_ENABLED": True,
        "ALIYUN_SMS_TEMPLATE_CODE": "",
        "ALIYUN_SMS_ENDPOINT": "  ",
        "ALIYUN_SMS_TIMEOUT_SECONDS": -1.0,
        "ALIYUN_SMS_CODE_VALID_SECONDS": 0,
        "SMS_VERIFY_FAILURE_WINDOW_SECONDS": -1,
        "APPLE_SIGN_IN_CLIENT_IDS": "private-other-app",
        "APPLE_SIGN_IN_KEYS_URL": "http://apple.example.test/key",
        "APPLE_SIGN_IN_TIMEOUT_SECONDS": float("nan"),
        "APPLE_SIGN_IN_CLIENT_SECRET": "  ",
        "REVENUECAT_SECRET_API_KEY": "test_private-sdk",
        "REVENUECAT_WEBHOOK_AUTH": "  ",
        "REVENUECAT_ENTITLEMENT_ID": "",
    }.items():
        issues = release_issues(configured.model_copy(update={field: bad_value}))
        assert field in " ".join(issues)
        assert "private" not in str(issues)
    for address in (
        "https://",
        "https:///private-key",
        "https://@apple.example.test",
        "https://apple.example.test:",
        "https://private-key@apple.example.test",
        "https://apple.example.test:70000",
        "https://apple.example.test:0",
        "https://apple.example.test/ bad",
        "https://apple.example.test/#private-key",
    ):
        report = release_issues(configured.model_copy(update={"APPLE_SIGN_IN_KEYS_URL": address}))
        assert "APPLE_SIGN_IN_KEYS_URL" in str(report)
        assert "private" not in str(report)


def test_release_check_reports_debug_setup_without_revealing_credentials(
    monkeypatch: pytest.MonkeyPatch, capsys: pytest.CaptureFixture[str]
) -> None:
    from app.core.config import settings
    from app.core.release_check import main

    monkeypatch.setattr(settings, "DEBUG", True)
    monkeypatch.setattr(settings, "SECRET_KEY", "change-me")
    monkeypatch.setattr(settings, "REVENUECAT_SECRET_API_KEY", "test_do-not-display-this")
    assert main() == 1
    report = capsys.readouterr().out
    assert all(name in report for name in ["DEBUG", "SECRET_KEY", "REVENUECAT_SECRET_API_KEY"])
    assert "do-not-display-this" not in report
    assert "change-me" not in report
