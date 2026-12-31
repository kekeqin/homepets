from pathlib import Path
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event
from sqlmodel import Session, SQLModel, create_engine

from app.models.personal import StarEntry
from app.models.user import User
from app.services import personal_service
from app.tests import conftest
from app.tests.test_personal import login


def test_redeem_and_apply_replaces_only_its_slot_and_a_retry_preserves_later_choices(
    client: TestClient, db: Session
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(f"{base}/adopt", headers=headers, json={"name": "点点"}).raise_for_status()
    uid = client.get("/api/auth/me", headers=headers).json()["id"]
    db.add(StarEntry(user_id=uid, reference="journey/1", amount=30))
    db.commit()

    for item in ("cap", "cup", "book"):
        purchase = client.post(f"{base}/redeem/{item}?wear=true", headers=headers)
        purchase.raise_for_status()
        assert purchase.json()["changed"] is True
    client.post(f"{base}/redeem/clock", headers=headers).raise_for_status()
    home = client.get(base, headers=headers).json()
    assert set(home["equipped"]) == {"cap", "book"}
    assert set(home["owned"]) == {"cap", "cup", "book", "clock"}
    assert home["stars"] == 0

    retry = client.post(f"{base}/redeem/cup?wear=true", headers=headers)
    assert retry.status_code == 200
    assert retry.json()["equipped"] is False
    assert retry.json()["changed"] is False
    for expected in (True, False):
        response = client.post(f"{base}/equip/cap?wear=false", headers=headers)
        assert response.json()["changed"] is expected
    assert client.post(f"{base}/equip/cap", headers=headers).json()["changed"] is True
    assert client.post(f"{base}/redeem/plant?wear=true", headers=headers).status_code == 409
    again = client.get(base, headers=headers).json()
    assert again["stars"] == 0
    assert set(again["equipped"]) == {"cap", "book"}


def test_stale_shop_preview_cannot_spend_stars_after_readoption(
    client: TestClient, db: Session
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(f"{base}/adopt", headers=headers, json={"name": "圆圆"}).raise_for_status()
    old_id = client.get(base, headers=headers).json()["companion_id"]
    old_cart = {**headers, "X-Companion-Id": old_id}
    proof = client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    client.delete(base, headers={**old_cart, "X-Journal-Proof": proof}).raise_for_status()
    client.post(f"{base}/adopt", headers=headers, json={"name": "圆圆"}).raise_for_status()
    uid = client.get("/api/auth/me", headers=headers).json()["id"]
    db.add(StarEntry(user_id=uid, reference="journey/2", amount=6))
    db.commit()
    assert client.post(f"{base}/redeem/cup?wear=true", headers=old_cart).status_code == 409
    home = client.get(base, headers=headers).json()
    assert home["companion_id"] != old_id
    assert home["stars"] == 6
    assert home["owned"] == []


def test_home_pairs_experience_with_goals_and_balance_with_possessions(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    engine = conftest.test_engine
    local_engine = engine.url.database in (None, ":memory:")
    if local_engine:
        engine = create_engine(f"sqlite:///{tmp_path / 'wardrobe.db'}")
        with engine.begin() as conn:
            conn.exec_driver_sql("PRAGMA journal_mode=WAL")
        SQLModel.metadata.create_all(engine)
        monkeypatch.setattr(conftest, "test_engine", engine)

    try:
        headers = login(client)
        client.post(
            "/api/personal/adopt", headers=headers, json={"name": "点点"}
        ).raise_for_status()
        uid = client.get("/api/auth/me", headers=headers).json()["id"]
        goal = client.post("/api/personal/goals", headers=headers, json={"title": "喝水"}).json()
        with Session(engine) as db:
            db.add(StarEntry(user_id=uid, reference="journey/1", amount=8))
            db.commit()
            user = db.get(User, uid)
            assert user is not None
            checked = purchased = False

            def act_on_another_device(_conn: Any, _cursor: Any, sql: str, *_args: Any) -> None:
                nonlocal checked, purchased
                if not sql.lstrip().lower().startswith("select"):
                    return
                if not checked and "companion" in sql and "journey" in sql:
                    checked = True
                    client.post(
                        f"/api/personal/goals/{goal['id']}/complete", headers=headers
                    ).raise_for_status()
                if not purchased and "possession" in sql:
                    purchased = True
                    client.post("/api/personal/redeem/cap", headers=headers).raise_for_status()

            event.listen(engine, "after_cursor_execute", act_on_another_device)
            try:
                home = personal_service.home(db, user, personal_service.local_day(480))
            finally:
                event.remove(engine, "after_cursor_execute", act_on_another_device)
            assert checked and purchased
            assert home["energy"] == home["experience"] == int(home["goals"][0]["done"])
            assert (home["stars"], "cap" in home["owned"]) in {(8, False), (0, True)}
        refreshed = client.get("/api/personal", headers=headers).json()
        assert refreshed["experience"] == refreshed["energy"] == 1
        assert (refreshed["stars"], refreshed["owned"]) == (0, ["cap"])
    finally:
        if local_engine:
            engine.dispose()
