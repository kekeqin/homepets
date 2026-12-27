import hashlib
import json
import logging
from collections.abc import Sequence
from dataclasses import dataclass
from datetime import UTC, datetime
from functools import lru_cache
from http.client import HTTPException
from threading import Lock
from time import monotonic
from typing import Any, Protocol
from urllib.parse import urlencode
from urllib.request import Request, urlopen

from jose import JWTError, jwk, jwt
from jose.backends.base import Key
from jose.exceptions import JWKError

from app.core.config import Settings, settings

APPLE_ISSUER = "https://appleid.apple.com"
APPLE_ID_TOKEN_ALGORITHMS = ["RS256"]
_UNKNOWN_KEY_REFRESH_SECONDS = 30
_KEY_FETCH_RETRY_SECONDS = 1
_factory_lock = Lock()


class AppleIdentityVerifierProtocol(Protocol):
    def verify(self, identity_token: str, nonce: str | None = None) -> "AppleIdentity": ...


@dataclass(frozen=True)
class AppleIdentity:
    subject: str
    email: str | None = None
    email_verified: bool = False
    audience: str = ""
    issued_at: int = 0

    @property
    def recent(self) -> bool:
        """Require a fresh Apple credential for sensitive account operations."""
        return -30 <= datetime.now(UTC).timestamp() - self.issued_at <= 300


class AppleIdentityVerificationError(Exception):
    pass


class AppleIdentityConfigurationError(AppleIdentityVerificationError):
    pass


class AppleIdentityProviderError(AppleIdentityVerificationError):
    """The identity service could not be reached or supplied unusable keys."""


class AppleIdentityVerifier:
    def __init__(
        self,
        *,
        client_ids: Sequence[str],
        keys_url: str,
        timeout_seconds: float,
        keys_cache_seconds: int,
    ) -> None:
        self._client_ids = tuple(client_ids)
        self._keys_url = keys_url
        self._timeout_seconds = timeout_seconds
        self._keys_cache_seconds = keys_cache_seconds
        self._keys: dict[str, Key] = {}
        self._keys_expires_at = 0.0
        self._refresh_after = 0.0
        self._retry_after = 0.0
        self._lock = Lock()

    @classmethod
    def from_settings(cls, app_settings: Settings) -> "AppleIdentityVerifier":
        """Share one verifier per process, replacing it when its settings change."""
        with _factory_lock:
            return cls._configured(
                tuple(app_settings.apple_sign_in_client_ids),
                app_settings.APPLE_SIGN_IN_KEYS_URL,
                app_settings.APPLE_SIGN_IN_TIMEOUT_SECONDS,
                app_settings.APPLE_SIGN_IN_KEYS_CACHE_SECONDS,
            )

    @classmethod
    @lru_cache(maxsize=1)
    def _configured(
        cls, ids: tuple[str, ...], url: str, timeout: float, ttl: int
    ) -> "AppleIdentityVerifier":
        return cls(client_ids=ids, keys_url=url, timeout_seconds=timeout, keys_cache_seconds=ttl)

    def verify(self, identity_token: str, nonce: str | None = None) -> AppleIdentity:
        if not self._client_ids:
            raise AppleIdentityConfigurationError("Apple Sign in client ids are not configured")
        if not identity_token.strip():
            raise AppleIdentityVerificationError("Missing identity token")

        try:
            header = jwt.get_unverified_header(identity_token)
        except JWTError as exc:
            raise AppleIdentityVerificationError("Invalid Apple identity token header") from exc

        key = self._key_for_header(header)
        try:
            claims = jwt.decode(
                identity_token,
                key,
                algorithms=APPLE_ID_TOKEN_ALGORITHMS,
                options={"verify_aud": False},
            )
        except JWTError as exc:
            raise AppleIdentityVerificationError("Invalid Apple identity token") from exc

        return self._identity_from_claims(claims, nonce)

    def _key_for_header(self, header: dict[str, Any]) -> Key:
        token_algorithm = header.get("alg")
        if token_algorithm not in APPLE_ID_TOKEN_ALGORITHMS:
            raise AppleIdentityVerificationError("Unsupported Apple identity token algorithm")

        key_id = header.get("kid")
        if not isinstance(key_id, str) or not key_id:
            raise AppleIdentityVerificationError("Missing Apple identity token key id")

        key = self._public_keys(key_id).get(key_id)
        if key is None:
            raise AppleIdentityVerificationError("Unknown Apple identity token key id")
        return key

    def _public_keys(self, key_id: str) -> dict[str, Key]:
        """Coalesce refreshes. Never cache tokens, claims or unknown key IDs."""
        if self._keys_cache_seconds <= 0:
            return self._fetch_public_keys()
        with self._lock:
            now = monotonic()
            fresh = now < self._keys_expires_at
            if fresh and key_id in self._keys:
                return self._keys
            if now < self._retry_after:
                raise AppleIdentityProviderError("Apple public keys temporarily unavailable")
            if fresh and now < self._refresh_after:
                return self._keys
            try:
                self._keys = self._fetch_public_keys()
            except AppleIdentityProviderError:
                self._retry_after = monotonic() + _KEY_FETCH_RETRY_SECONDS
                raise
            now = monotonic()
            self._keys_expires_at = now + self._keys_cache_seconds
            # Allow a newly rotated ID to trigger one early refresh, not one per request.
            self._refresh_after = (
                now + _UNKNOWN_KEY_REFRESH_SECONDS if fresh or key_id not in self._keys else 0.0
            )
            return self._keys

    def _fetch_public_keys(self) -> dict[str, Key]:
        try:
            request = Request(self._keys_url, headers={"User-Agent": "PickStarPet/1.0"})
            with urlopen(request, timeout=self._timeout_seconds) as response:
                payload = json.loads(response.read().decode("utf-8"))
        except (OSError, HTTPException, ValueError) as exc:
            raise AppleIdentityProviderError("Failed to fetch Apple public keys") from exc
        keys = payload.get("keys") if isinstance(payload, dict) else None
        if not isinstance(keys, list):
            raise AppleIdentityProviderError("Apple public keys response is invalid")
        parsed: dict[str, Key] = {}
        for key in keys:
            if not isinstance(key, dict) or key.get("kty") != "RSA":
                continue
            if key.get("use", "sig") != "sig" or key.get("alg", "RS256") != "RS256":
                continue
            if not all(isinstance(key.get(k), str) and key[k] for k in ("kid", "n", "e")):
                continue
            public = {field: key[field] for field in ("kty", "n", "e")}
            try:
                parsed[key["kid"]] = jwk.construct(public, algorithm="RS256")
            except (ValueError, JWKError) as exc:
                logging.getLogger(__name__).warning(
                    "Skipping invalid Apple public key (%s)", type(exc).__name__
                )
        if not parsed:
            raise AppleIdentityProviderError("Apple public keys response is invalid")
        return parsed

    def _identity_from_claims(
        self,
        claims: dict[str, Any],
        nonce: str | None,
    ) -> AppleIdentity:
        if claims.get("iss") != APPLE_ISSUER:
            raise AppleIdentityVerificationError("Apple identity token issuer is invalid")

        audience = claims.get("aud")
        if audience not in self._client_ids:
            raise AppleIdentityVerificationError("Apple identity token audience is invalid")

        subject = claims.get("sub")
        if not isinstance(subject, str) or not subject:
            raise AppleIdentityVerificationError("Apple identity token subject is missing")

        if nonce:
            token_nonce = claims.get("nonce")
            allowed_nonces = {nonce, hashlib.sha256(nonce.encode("utf-8")).hexdigest()}
            if not isinstance(token_nonce, str) or token_nonce not in allowed_nonces:
                raise AppleIdentityVerificationError("Apple identity token nonce is invalid")

        email = claims.get("email")
        return AppleIdentity(
            subject=subject,
            audience=audience,
            issued_at=claims["iat"] if isinstance(claims.get("iat"), int) else 0,
            email=email if isinstance(email, str) and email else None,
            email_verified=_truthy_claim(claims.get("email_verified")),
        )


def _truthy_claim(value: Any) -> bool:
    if isinstance(value, bool):
        return value
    if isinstance(value, str):
        return value.lower() == "true"
    return False


def get_apple_identity_verifier() -> AppleIdentityVerifierProtocol:
    return AppleIdentityVerifier.from_settings(settings)


def _apple_token_request(path: str, fields: dict[str, str]) -> bytes:
    request = Request(f"{APPLE_ISSUER}/auth/{path}", data=urlencode(fields).encode("ascii"))
    with urlopen(request, timeout=settings.APPLE_SIGN_IN_TIMEOUT_SECONDS) as response:
        return bytes(response.read())


def revoke_apple_authorization(
    code: str | None, identity: AppleIdentity, verifier: AppleIdentityVerifierProtocol
) -> bool:
    """Exchange the fresh code, bind the returned token to this account, then revoke."""
    secret = settings.APPLE_SIGN_IN_CLIENT_SECRET
    if not code or not secret:
        return False
    credentials = {"client_id": identity.audience, "client_secret": secret}
    try:
        tokens = json.loads(
            _apple_token_request(
                "token",
                {
                    **credentials,
                    "code": code,
                    "grant_type": "authorization_code",
                },
            )
        )
        if not isinstance(tokens, dict) or not isinstance(tokens.get("id_token"), str):
            return False
        redeemed = verifier.verify(tokens["id_token"])
        if redeemed.subject != identity.subject or redeemed.audience != identity.audience:
            return False
        for kind in ("refresh_token", "access_token"):
            token = tokens.get(kind)
            if isinstance(token, str) and token:
                _apple_token_request(
                    "revoke", {**credentials, "token": token, "token_type_hint": kind}
                )
                return True
    except (OSError, HTTPException, ValueError, AppleIdentityVerificationError) as exc:
        logging.getLogger(__name__).warning(
            "Apple token revocation unavailable (%s)", type(exc).__name__
        )
    return False
