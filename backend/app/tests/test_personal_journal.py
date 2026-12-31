import pytest
from fastapi.testclient import TestClient

from app.core.security import create_access_token
from app.tests.test_personal import login

BASE = "/api/personal"
MOODS = BASE + "/moods"


def _verify(client: TestClient, auth: dict[str, str]) -> dict[str, str]:
    response = client.post(
        "/api/auth/login?personal=true&journal=true",
        json={"phone": "13800000001", "code": "123456"},
    )
    response.raise_for_status()
    return {**auth, "X-Journal-Proof": response.json()["access_token"]}


def _adopt(client: TestClient, auth: dict[str, str]) -> str:
    client.post(BASE + "/adopt", headers=auth, json={"name": "小满"}).raise_for_status()
    return str(client.get(BASE, headers=auth).json()["companion_id"])


@pytest.mark.parametrize("when", ["before_deletion", "while_empty", "after_readoption"])
def test_old_journal_cannot_open_or_change_replacement(client: TestClient, when: str) -> None:
    auth = login(client)
    previous = _adopt(client, auth)
    before = _verify(client, auth)
    previous_key = client.get(MOODS, headers=before).headers["X-Journal-Space"]
    client.delete(BASE, headers=before).raise_for_status()
    empty = _verify(client, auth)
    missing = client.get(MOODS, headers={**empty, "X-Companion-Id": previous})
    assert missing.json() == [] and "X-Journal-Space" not in missing.headers

    current = _adopt(client, auth)
    fresh = _verify(client, auth)
    opened = client.get(MOODS, headers={**fresh, "X-Companion-Id": current})
    space = opened.headers["X-Journal-Space"]
    assert opened.headers["X-Companion-Id"] == current
    assert space != previous_key and opened.json() == []
    client.post(
        MOODS,
        headers={**fresh, "X-Companion-Id": current},
        json={"mood": "开心", "note": "新记录", "journal_key": space, "submission_id": "a" * 32},
    ).raise_for_status()
    (entry,) = client.get(MOODS, headers=fresh).json()

    # Legacy clients do not send a key for the first two cases. A fresh proof
    # obtained from a stale home page must also honor the page's companion.
    stale = {
        "before_deletion": before,
        "while_empty": empty,
        "after_readoption": {**fresh, "X-Companion-Id": previous},
    }[when]
    hidden = client.get(MOODS, headers=stale)
    assert hidden.json() == [] and "X-Journal-Space" not in hidden.headers
    for headers in (stale, {**stale, "X-Journal-Space": space}):
        assert client.post(MOODS, headers=headers, json={"mood": "旧心情"}).status_code == 403
        assert client.delete(f"{MOODS}/{entry['id']}", headers=headers).status_code == 403
        conflict = client.delete(MOODS, headers=headers)
        assert conflict.status_code == 403
        assert conflict.headers["X-Journal-Conflict"] == "companion"
        assert client.get(MOODS, headers=fresh).json() == [entry]

    assert client.delete(BASE, headers=stale).status_code == 409
    assert client.get(MOODS, headers=fresh).json() == [entry]
    current_headers = {**fresh, "X-Companion-Id": current, "X-Journal-Space": space}
    client.delete(MOODS, headers=current_headers).raise_for_status()
    assert client.get(MOODS, headers=current_headers).json() == []


def test_unscoped_proof_must_be_renewed_before_using_journal(client: TestClient) -> None:
    auth = login(client)
    _adopt(client, auth)
    uid = client.get("/api/auth/me", headers=auth).json()["id"]
    proof = create_access_token({"journal_owner": str(uid)})
    stale = {**auth, "X-Journal-Proof": proof}
    assert client.post(MOODS, headers=stale, json={"mood": "旧心情"}).status_code == 403
    assert client.delete(MOODS, headers=stale).status_code == 403
    assert client.get(MOODS, headers=stale).status_code == 403


def test_empty_journal_exposes_its_key_to_the_browser(client: TestClient) -> None:
    auth = login(client)
    companion = _adopt(client, auth)
    headers = {**_verify(client, auth), "X-Companion-Id": companion, "Origin": "https://app.test"}
    response = client.get(MOODS, headers=headers)
    assert response.json() == [] and response.headers["X-Journal-Space"]
    exposed = response.headers["Access-Control-Expose-Headers"].lower()
    for name in ("x-journal-space", "x-companion-id", "x-journal-conflict"):
        assert name in exposed
    assert response.headers["Cache-Control"] == "no-store"
    assert client.delete(MOODS, headers=headers).status_code == 403
    assert client.post(MOODS, headers=headers, json={"mood": "开心"}).status_code == 403
