import base64
import hashlib
import json
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from io import BytesIO
from time import monotonic
from typing import Any
from unittest.mock import patch

import pytest
from cryptography.hazmat.primitives import serialization
from cryptography.hazmat.primitives.asymmetric import rsa
from fastapi.testclient import TestClient
from jose import jwt

from app.core.config import settings
from app.services.apple_identity import (
    APPLE_ISSUER,
    AppleIdentityConfigurationError,
    AppleIdentityProviderError,
    AppleIdentityVerificationError,
    AppleIdentityVerifier,
    get_apple_identity_verifier,
)


@pytest.fixture
def rsa_key_pair() -> tuple[rsa.RSAPrivateKey, dict[str, Any]]:
    private_key = rsa.generate_private_key(public_exponent=65537, key_size=2048)
    public_numbers = private_key.public_key().public_numbers()
    jwk = {
        "kty": "RSA",
        "kid": "test-key-1",
        "use": "sig",
        "alg": "RS256",
        "n": _int_to_base64url(public_numbers.n),
        "e": _int_to_base64url(public_numbers.e),
    }
    return private_key, jwk


def test_verify_rejects_missing_client_ids() -> None:
    verifier = AppleIdentityVerifier(
        client_ids=[],
        keys_url="https://example.test/keys",
        timeout_seconds=1,
        keys_cache_seconds=60,
    )

    with pytest.raises(AppleIdentityConfigurationError):
        verifier.verify("token")


def test_verify_accepts_valid_identity_token(rsa_key_pair: tuple[Any, dict[str, Any]]) -> None:
    private_key, jwk = rsa_key_pair
    raw_nonce = "client-nonce-123"
    token = _mint_apple_token(
        private_key,
        kid=jwk["kid"],
        subject="apple-user-1",
        audience="com.kkqin.pickstarpet",
        email="parent@example.com",
        nonce=hashlib.sha256(raw_nonce.encode("utf-8")).hexdigest(),
    )
    verifier = AppleIdentityVerifier(
        client_ids=["com.kkqin.pickstarpet"],
        keys_url="https://example.test/keys",
        timeout_seconds=1,
        keys_cache_seconds=60,
    )

    with patch(
        "app.services.apple_identity.urlopen",
        return_value=_FakeResponse({"keys": [jwk]}),
    ):
        identity = verifier.verify(token, raw_nonce)

    assert identity.subject == "apple-user-1"
    assert identity.email == "parent@example.com"
    assert identity.email_verified is True
    malformed = _mint_apple_token(
        private_key,
        kid=jwk["kid"],
        subject="apple-user-1",
        audience="com.kkqin.pickstarpet",
        nonce=[raw_nonce],
    )
    with pytest.raises(AppleIdentityVerificationError, match="nonce"):
        verifier.verify(malformed, raw_nonce)


def test_verify_rejects_wrong_audience(rsa_key_pair: tuple[Any, dict[str, Any]]) -> None:
    private_key, jwk = rsa_key_pair
    token = _mint_apple_token(
        private_key,
        kid=jwk["kid"],
        subject="apple-user-1",
        audience="com.wrong.bundle",
    )
    verifier = AppleIdentityVerifier(
        client_ids=["com.kkqin.pickstarpet"],
        keys_url="https://example.test/keys",
        timeout_seconds=1,
        keys_cache_seconds=60,
    )

    with (
        patch(
            "app.services.apple_identity.urlopen",
            return_value=_FakeResponse({"keys": [jwk]}),
        ),
        pytest.raises(AppleIdentityVerificationError, match="audience"),
    ):
        verifier.verify(token)


def test_verify_rejects_invalid_nonce(rsa_key_pair: tuple[Any, dict[str, Any]]) -> None:
    private_key, jwk = rsa_key_pair
    token = _mint_apple_token(
        private_key,
        kid=jwk["kid"],
        subject="apple-user-1",
        audience="com.kkqin.pickstarpet",
        nonce=hashlib.sha256(b"expected-nonce").hexdigest(),
    )
    verifier = AppleIdentityVerifier(
        client_ids=["com.kkqin.pickstarpet"],
        keys_url="https://example.test/keys",
        timeout_seconds=1,
        keys_cache_seconds=60,
    )

    with (
        patch(
            "app.services.apple_identity.urlopen",
            return_value=_FakeResponse({"keys": [jwk]}),
        ),
        pytest.raises(AppleIdentityVerificationError, match="nonce"),
    ):
        verifier.verify(token, "different-nonce")


def test_apple_sign_in_distinguishes_service_outages_from_bad_credentials(
    client: TestClient,
    rsa_key_pair: tuple[Any, dict[str, Any]],
    monkeypatch: pytest.MonkeyPatch,
    caplog: pytest.LogCaptureFixture,
) -> None:
    private_key, jwk = rsa_key_pair
    audience = "app.example.test"
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_CLIENT_IDS", audience)
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_KEYS_URL", "https://example.test/keys")
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_KEYS_CACHE_SECONDS", 0)
    token = _mint_apple_token(
        private_key, kid=jwk["kid"], subject="test-account", audience=audience
    )
    body = {"identity_token": token}
    path = "/api/auth/apple?personal=true"
    outages = [
        TimeoutError(),
        BytesIO(b"\xff"),
        BytesIO(b"null"),
        _FakeResponse({"keys": []}),
        _FakeResponse({"keys": [{"kid": jwk["kid"]}]}),
        _FakeResponse({"keys": [{"kid": jwk["kid"], "kty": "RSA"}]}),
        _FakeResponse({"keys": [dict(jwk, use="enc")]}),
        _FakeResponse({"keys": [dict(jwk, alg="unsupported")]}),
        _FakeResponse({"keys": [dict(jwk, n="A")]}),
    ]
    expired = _mint_apple_token(
        private_key,
        kid=jwk["kid"],
        subject="test-account",
        audience=audience,
        issued_at=datetime.now(UTC) - timedelta(hours=1),
    )
    # A malformed, unrelated key must not take a working sign-in key offline.
    mixed = _FakeResponse({"keys": [jwk, dict(jwk, kid="unused", n="A")]})
    with patch(
        "app.services.apple_identity.urlopen",
        side_effect=[*outages, _FakeResponse({"keys": [jwk]}), mixed],
    ) as fetch:
        for _ in outages:
            assert client.post(path, json=body).status_code == 502
        assert client.post(path, json={"identity_token": expired}).status_code == 401
        login = client.post(path, json=body)
        assert login.status_code == 200
        assert fetch.call_count == len(outages) + 2
        headers = {"Authorization": "Bearer " + login.json()["access_token"]}
        assert client.get("/api/auth/me", headers=headers).status_code == 200
    assert all(value not in caplog.text for value in (token, expired, jwk["n"], "test-account"))


def test_apple_sign_in_shares_only_public_keys_and_refreshes_on_rotation(
    client: TestClient,
    rsa_key_pair: tuple[Any, dict[str, Any]],
    monkeypatch: pytest.MonkeyPatch,
) -> None:
    private_key, jwk = rsa_key_pair
    audience = "app.example.rotation"
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_CLIENT_IDS", audience)
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_KEYS_URL", "https://example.test/rotate")
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_KEYS_CACHE_SECONDS", 60)

    def sign(kid: str, subject: str) -> str:
        return _mint_apple_token(private_key, kid=kid, subject=subject, audience=audience)

    def login(token: str) -> int:
        response = client.post("/api/auth/apple?personal=true", json={"identity_token": token})
        headers = {"Authorization": "Bearer " + response.json()["access_token"]}
        return int(client.get("/api/auth/me", headers=headers).json()["id"])

    first, second = sign(jwk["kid"], "first"), sign(jwk["kid"], "second")
    rotated = sign("new-key", "first")
    with patch("app.services.apple_identity.urlopen") as fetch:
        fetch.side_effect = lambda *a, **kw: _FakeResponse({"keys": [jwk]})
        uid = login(first)
        assert login(second) != uid
        assert fetch.call_count == 1
        fetch.side_effect = [_FakeResponse({"keys": [dict(jwk, kid="new-key")]})]
        assert login(rotated) == uid
        for kid in (jwk["kid"], "unknown", "another"):
            with pytest.raises(AppleIdentityVerificationError, match="Unknown"):
                get_apple_identity_verifier().verify(sign(kid, "first"))
        assert fetch.call_count == 2
        with patch("app.services.apple_identity.monotonic", return_value=monotonic() + 30):
            fetch.side_effect = [TimeoutError()]
            with pytest.raises(AppleIdentityProviderError):
                get_apple_identity_verifier().verify(first)
            assert login(rotated) == uid
            assert fetch.call_count == 3
        monkeypatch.setattr(settings, "APPLE_SIGN_IN_KEYS_URL", "https://example.test/changed")
        fetch.side_effect = [_FakeResponse({"keys": [jwk]})]
        assert login(first) == uid
        assert fetch.call_count == 4


def test_apple_key_expiry_and_recovery_are_shared_across_threads(
    rsa_key_pair: tuple[Any, dict[str, Any]], monkeypatch: pytest.MonkeyPatch
) -> None:
    private_key, jwk = rsa_key_pair
    audience = "app.example.expiry"
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_CLIENT_IDS", audience)
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_KEYS_URL", "https://example.test/expiry")
    monkeypatch.setattr(settings, "APPLE_SIGN_IN_KEYS_CACHE_SECONDS", 60)
    token = _mint_apple_token(private_key, kid=jwk["kid"], subject="test", audience=audience)

    def verify(_: int) -> str:
        return get_apple_identity_verifier().verify(token).subject

    with patch("app.services.apple_identity.urlopen") as fetch:
        fetch.side_effect = lambda *a, **kw: _FakeResponse({"keys": [jwk]})
        with ThreadPoolExecutor(max_workers=4) as pool:
            assert list(pool.map(verify, range(16))) == ["test"] * 16
        assert fetch.call_count == 1
        fetch.side_effect = [TimeoutError(), _FakeResponse({"keys": [jwk]})]
        with patch("app.services.apple_identity.monotonic", return_value=monotonic() + 60) as now:
            for _ in range(3):
                with pytest.raises(AppleIdentityProviderError):
                    verify(0)
            assert fetch.call_count == 2
            now.return_value += 5
            assert verify(0) == "test"
            assert fetch.call_count == 3


def _mint_apple_token(
    private_key: rsa.RSAPrivateKey,
    *,
    kid: str,
    subject: str,
    audience: str,
    email: str | None = None,
    nonce: str | list[str] | None = None,
    issued_at: datetime | None = None,
) -> str:
    now = issued_at or datetime.now(UTC)
    claims: dict[str, Any] = {
        "iss": APPLE_ISSUER,
        "sub": subject,
        "aud": audience,
        "iat": int(now.timestamp()),
        "exp": int((now + timedelta(minutes=5)).timestamp()),
        "email_verified": "true",
    }
    if email is not None:
        claims["email"] = email
    if nonce is not None:
        claims["nonce"] = nonce

    pem = private_key.private_bytes(
        encoding=serialization.Encoding.PEM,
        format=serialization.PrivateFormat.PKCS8,
        encryption_algorithm=serialization.NoEncryption(),
    )
    return jwt.encode(claims, pem, algorithm="RS256", headers={"kid": kid})


def _int_to_base64url(value: int) -> str:
    raw = value.to_bytes((value.bit_length() + 7) // 8, byteorder="big")
    return base64.urlsafe_b64encode(raw).rstrip(b"=").decode("ascii")


class _FakeResponse(BytesIO):
    def __init__(self, payload: dict[str, Any]) -> None:
        super().__init__(json.dumps(payload).encode("utf-8"))

    def __enter__(self) -> "_FakeResponse":
        return self

    def __exit__(self, *args: object) -> None:
        self.close()
