import json
from datetime import UTC, datetime, timedelta
from io import BytesIO
from unittest.mock import patch

import pytest
from fastapi.testclient import TestClient

from app.core.config import settings
from app.main import app
from app.services import sms_verification
from app.services.sms_verification import (
    AliyunSmsVerificationClient,
    MockSmsVerificationClient,
    SmsVerificationConfigurationError,
)


def test_mock_sms_verification_prints_and_accepts_generated_code(
    capsys: pytest.CaptureFixture[str],
) -> None:
    client = MockSmsVerificationClient(
        valid_seconds=300,
        now=lambda: datetime(2026, 6, 4, tzinfo=UTC),
        code_factory=lambda: "246810",
    )

    client.send_code("13800000001")

    output = capsys.readouterr().out
    assert "13800000001" in output
    assert "246810" in output
    assert client.check_code("13800000001", "246810") is True
    assert client.check_code("13800000001", "246810") is False


def test_mock_sms_verification_rejects_expired_code() -> None:
    current_time = datetime(2026, 6, 4, tzinfo=UTC)

    def now() -> datetime:
        return current_time

    client = MockSmsVerificationClient(
        valid_seconds=300,
        now=now,
        code_factory=lambda: "135790",
    )
    client.send_code("13800000001")

    current_time += timedelta(seconds=301)

    assert client.check_code("13800000001", "135790") is False


def test_sms_client_factory_uses_mock_when_enabled(monkeypatch: pytest.MonkeyPatch) -> None:
    monkeypatch.setattr(settings, "SMS_VERIFICATION_MOCK_ENABLED", True)

    client = sms_verification.get_sms_verification_client()

    assert isinstance(client, MockSmsVerificationClient)


@pytest.fixture
def aliyun(monkeypatch: pytest.MonkeyPatch) -> None:
    """Exercise the provider adapter without relying on the developer's credentials."""
    app.dependency_overrides.pop(sms_verification.get_sms_verification_client)
    monkeypatch.setattr(settings, "DEBUG", False)
    monkeypatch.setattr(settings, "SMS_VERIFICATION_MOCK_ENABLED", False)
    monkeypatch.setattr(settings, "ALIBABA_CLOUD_ACCESS_KEY_ID", "test-id")
    monkeypatch.setattr(settings, "ALIBABA_CLOUD_ACCESS_KEY_SECRET", "test-secret")
    monkeypatch.setattr(settings, "ALIYUN_SMS_SIGN_NAME", "test")
    monkeypatch.setattr(settings, "ALIYUN_SMS_TEMPLATE_CODE", "test-template")
    monkeypatch.setattr(settings, "ALIYUN_SMS_ENDPOINT", "https://example.test/")


@pytest.mark.usefixtures("aliyun")
@pytest.mark.parametrize("missing", [None, "   "])
def test_sms_unconfigured_returns_503_without_sending(
    client: TestClient, monkeypatch: pytest.MonkeyPatch, missing: str | None
) -> None:
    monkeypatch.setattr(settings, "ALIBABA_CLOUD_ACCESS_KEY_ID", missing)
    with patch.object(sms_verification, "urlopen") as send:
        with pytest.raises(SmsVerificationConfigurationError):
            AliyunSmsVerificationClient.from_settings(settings)
        for route in ("sms-code", "login"):
            response = client.post(
                f"/api/auth/{route}", json={"phone": "13800000001", "code": "123456"}
            )
            assert response.status_code == 503
            assert response.json() == {"detail": "短信服务尚未配置"}
        send.assert_not_called()


@pytest.mark.usefixtures("aliyun")
def test_sms_provider_errors_do_not_consume_customer_retries(client: TestClient) -> None:
    phone = {"phone": "13800000001"}
    body = {**phone, "code": "123456"}
    replies = [
        TimeoutError(),
        BytesIO(b'{"Code": "OK"}'),
        BytesIO(b"not json"),
        BytesIO(b"\xff"),
        BytesIO(b"[]"),
        BytesIO(b'{"Code": "OK"}'),
        BytesIO(b'{"Code":"OK", "Model":{"VerifyResult":"FAIL"}}'),
        BytesIO(b'{"Code":"OK", "Model":{"VerifyResult":"PASS"}}'),
    ]
    with patch.object(sms_verification, "urlopen", side_effect=replies) as provider:
        assert client.post("/api/auth/sms-code", json=phone).status_code == 502
        sent = client.post("/api/auth/sms-code", json=phone)
        assert sent.status_code == 200 and "dev_code" not in sent.json()
        assert client.post("/api/auth/sms-code", json=phone).status_code == 429
        for _ in range(4):
            assert client.post("/api/auth/login", json=body).status_code == 502
        assert client.post("/api/auth/login", json=body).status_code == 401
        assert client.post("/api/auth/login", json=body).status_code == 200
        assert provider.call_count == len(replies)


def test_aliyun_template_param_matches_supported_minute_variables() -> None:
    client = AliyunSmsVerificationClient(
        access_key_id="access-key-id",
        access_key_secret="access-key-secret",
        sign_name="拾星小宠",
        template_code="100001",
        scheme_name="拾星小宠",
        region_id="cn-hangzhou",
        endpoint="https://example.com/",
        valid_seconds=300,
        timeout_seconds=5,
    )

    params = json.loads(client._template_param())

    assert params == {"code": "##code##", "min": "5", "minute": "5"}


def test_aliyun_send_code_uses_verify_code_parameter_names() -> None:
    client = _CapturingAliyunSmsVerificationClient(
        access_key_id="access-key-id",
        access_key_secret="access-key-secret",
        sign_name="拾星小宠",
        template_code="100001",
        scheme_name="拾星小宠",
        region_id="cn-hangzhou",
        endpoint="https://example.com/",
        valid_seconds=300,
        timeout_seconds=5,
    )

    client.send_code("13800000001")

    assert client.action == "SendSmsVerifyCode"
    assert client.business_params is not None
    assert client.business_params["TemplateCode"] == "100001"
    assert "TemplateParam" in client.business_params
    assert "SmsTemplateCode" not in client.business_params
    assert "SmsTemplateParam" not in client.business_params


class _CapturingAliyunSmsVerificationClient(AliyunSmsVerificationClient):
    action: str | None = None
    business_params: dict[str, str] | None = None

    def _request(self, action: str, business_params: dict[str, str]) -> dict[str, str]:
        self.action = action
        self.business_params = business_params
        return {"Code": "OK"}
