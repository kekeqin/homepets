from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from threading import Barrier
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import Engine, event
from sqlmodel import Session, SQLModel, create_engine, select

from app.models.family import Family
from app.models.pet import Pet
from app.models.user import User
from app.tests import conftest


def _create_admin(db: Session, phone: str = "13800000001") -> User:
    user = User(
        phone=phone,
        nickname="Admin",
        role="admin",
    )
    db.add(user)
    db.commit()
    db.refresh(user)
    return user


def _login(client: TestClient, phone: str = "13800000001") -> str:
    response = client.post(
        "/api/auth/login",
        json={"phone": phone, "code": "123456"},
    )
    return str(response.json()["access_token"])


def _auth_header(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _get_me(client: TestClient, token: str) -> dict[str, Any]:
    return dict(client.get("/api/auth/me", headers=_auth_header(token)).json())


def _list_pets(client: TestClient, token: str, family_id: int) -> list[dict[str, Any]]:
    response = client.get(f"/api/families/{family_id}/pets", headers=_auth_header(token))
    return list(response.json())


def test_login_auto_creates_family(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    me = _get_me(client, token)
    assert me["family_id"] is not None


def test_get_family_success(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = _get_me(client, token)["family_id"]
    response = client.get(f"/api/families/{family_id}", headers=_auth_header(token))
    assert response.status_code == 200
    assert "Admin" in [member["nickname"] for member in response.json()["members"]]
    assert response.json()["supports_creation_replay"] is True


def test_family_includes_only_current_pets_in_one_member_query(
    client: TestClient, db: Session
) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = _get_me(client, token)["family_id"]
    member = User(nickname="小宝", family_id=family_id)
    db.add(member)
    db.flush()
    first = Pet(owner_id=member.account_id, family_id=family_id, name="之前")
    latest = Pet(
        owner_id=member.account_id, family_id=family_id, name="现在", created_at=first.created_at
    )
    db.add_all([first, latest])
    db.commit()
    url = f"/api/families/{family_id}"
    headers = _auth_header(token)
    statements: list[str] = []

    def record_sql(conn: Any, cursor: Any, sql: str, params: Any, context: Any, many: bool) -> None:
        if sql.lstrip().upper().startswith("SELECT"):
            statements.append(sql)

    event.listen(conftest.test_engine, "before_cursor_execute", record_sql)
    try:
        response = client.get(url, headers=headers)
    finally:
        event.remove(conftest.test_engine, "before_cursor_execute", record_sql)

    assert response.status_code == 200
    # Authentication, family, then members with their current pets.
    assert len(statements) == 3
    body = response.json()
    assert body["members"] == client.get(f"{url}/members", headers=headers).json()
    assert [m["pet_id"] for m in body["members"]] == [None, latest.id]
    pets = _list_pets(client, token, family_id)
    assert len(pets) == 2
    assert body["pets"] == [p for p in pets if p["id"] == latest.id]
    assert body["pets"][0]["owner_nickname"] == "小宝"


def test_get_family_normalizes_legacy_default_family_name(client: TestClient, db: Session) -> None:
    admin = _create_admin(db)
    family = Family(name="Admin的家庭", owner_id=admin.id)
    db.add(family)
    db.commit()
    db.refresh(family)
    admin.family_id = family.id
    db.add(admin)
    db.commit()

    token = _login(client)
    response = client.get(f"/api/families/{family.id}", headers=_auth_header(token))

    assert response.status_code == 200
    assert response.json()["name"] == "Admin的家"


def test_family_rejects_blank_names_before_writing(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    me = _get_me(client, token)
    headers = _auth_header(token)
    family = f"/api/families/{me['family_id']}"
    for field in ("name", "pet_title"):
        assert client.put(family, json={field: "\u3000"}, headers=headers).status_code == 422
    for body in ({"nickname": "  "}, {"nickname": "小星", "pet_type": "cat", "pet_name": "\t"}):
        assert client.post(f"{family}/members", json=body, headers=headers).status_code == 422
    for body in ({"nickname": "  "}, {"avatar_url": "a\x00b"}):
        assert client.put(f"/api/users/{me['id']}", headers=headers, json=body).status_code == 422
    assert len(client.get(family, headers=headers).json()["members"]) == 1


def test_add_member_success_requires_pet_selection(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = _get_me(client, token)["family_id"]

    response = client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming"},
        headers=_auth_header(token),
    )

    assert response.status_code == 201
    data = response.json()
    assert data["nickname"] == "Ming"
    assert data["role"] == "child"
    assert data["needs_pet_selection"] is True
    assert data["pet_type"] is None


def test_add_member_can_create_selected_pet_in_one_request(
    client: TestClient,
    db: Session,
) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = _get_me(client, token)["family_id"]

    response = client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming", "pet_type": "dog", "pet_name": "Tuantuan"},
        headers=_auth_header(token),
    )

    assert response.status_code == 201
    data = response.json()
    assert data["nickname"] == "Ming"
    assert data["pet_type"] == "dog"
    assert data["pet_id"] is not None
    assert data["needs_pet_selection"] is False

    pets = _list_pets(client, token, family_id)
    member_pet = next(pet for pet in pets if pet["owner_id"] == data["id"])
    assert member_pet["name"] == "Tuantuan"
    assert member_pet["pet_type"] == "dog"


def test_set_member_pet_success_with_name(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = _get_me(client, token)["family_id"]
    member_id = client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming"},
        headers=_auth_header(token),
    ).json()["id"]

    response = client.put(
        f"/api/families/{family_id}/members/{member_id}/pet",
        json={"pet_type": "rabbit", "name": "Tuantuan"},
        headers=_auth_header(token),
    )
    assert response.status_code == 200
    assert response.json()["pet_type"] == "rabbit"
    assert response.json()["needs_pet_selection"] is False

    pets = _list_pets(client, token, family_id)
    member_pet = next(pet for pet in pets if pet["owner_id"] == member_id)
    assert member_pet["name"] == "Tuantuan"
    assert "pet_form" not in member_pet
    assert "image_url" not in member_pet


def test_list_members_success(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = _get_me(client, token)["family_id"]

    client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming"},
        headers=_auth_header(token),
    )
    client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Hong"},
        headers=_auth_header(token),
    )

    response = client.get(f"/api/families/{family_id}/members", headers=_auth_header(token))
    assert response.status_code == 200
    assert len(response.json()) == 3


def test_delete_member_success(client: TestClient, db: Session) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = _get_me(client, token)["family_id"]
    member_id = client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming"},
        headers=_auth_header(token),
    ).json()["id"]

    response = client.delete(
        f"/api/families/{family_id}/members/{member_id}",
        headers=_auth_header(token),
    )
    assert response.status_code == 204


def test_delete_member_removes_bound_pet_from_family_pets(
    client: TestClient,
    db: Session,
) -> None:
    _create_admin(db)
    token = _login(client)
    family_id = _get_me(client, token)["family_id"]
    member_id = client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming"},
        headers=_auth_header(token),
    ).json()["id"]

    pet_response = client.put(
        f"/api/families/{family_id}/members/{member_id}/pet",
        json={"pet_type": "rabbit", "name": "Tuantuan"},
        headers=_auth_header(token),
    )
    assert pet_response.status_code == 200
    assert any(pet["owner_id"] == member_id for pet in _list_pets(client, token, family_id))

    response = client.delete(
        f"/api/families/{family_id}/members/{member_id}",
        headers=_auth_header(token),
    )

    assert response.status_code == 204
    assert all(pet["owner_id"] != member_id for pet in _list_pets(client, token, family_id))


def test_member_with_previous_family_pet_can_adopt_and_keep_histories_separate(
    client: TestClient, db: Session
) -> None:
    _create_admin(db)
    token = _login(client)
    family = _get_me(client, token)["family_id"]
    member = _create_admin(db, "13800000002")
    old_family = Family(name="原来的家庭", owner_id=member.account_id)
    db.add(old_family)
    db.flush()
    assert old_family.id is not None
    old_pet = Pet(name="小橘", owner_id=member.account_id, family_id=old_family.id)
    member.family_id = family
    member.points = 15
    db.add_all([old_pet, member])
    db.commit()
    headers = _auth_header(token)
    members_url = f"/api/families/{family}/members"
    for records in (
        client.get(members_url, headers=headers).json(),
        client.get(f"/api/families/{family}", headers=headers).json()["members"],
    ):
        row = next(row for row in records if row["id"] == member.id)
        assert row["pet_id"] is None
        assert row["needs_pet_selection"]
    chosen = client.put(
        f"{members_url}/{member.id}/pet",
        headers=headers,
        json={"pet_type": "rabbit", "name": "新伙伴"},
    )
    assert chosen.status_code == 200
    assert chosen.json()["pet_type"] == "rabbit"
    assert client.delete(f"{members_url}/{member.id}", headers=headers).status_code == 204
    mid, pid = member.account_id, old_pet.id
    db.expire_all()
    assert db.get(Pet, pid) is not None
    remaining = db.exec(select(Pet).where(Pet.owner_id == mid)).all()
    assert [pet.name for pet in remaining] == ["小橘"]
    db.refresh(member)
    assert member.family_id is None
    assert member.points == 0


@pytest.fixture
def concurrent_family_engine(tmp_path: Path, monkeypatch: pytest.MonkeyPatch) -> Iterator[Engine]:
    original_engine = conftest.test_engine
    engine = original_engine
    if engine.url.database in (None, ":memory:"):
        engine = create_engine(f"sqlite:///{tmp_path / 'choose_pet.db'}")
        SQLModel.metadata.create_all(engine)
        monkeypatch.setattr(conftest, "test_engine", engine)
    try:
        yield engine
    finally:
        if engine is not original_engine:
            engine.dispose()


def test_parallel_pet_selections_create_one_pet(
    client: TestClient, concurrent_family_engine: Engine
) -> None:
    with Session(concurrent_family_engine) as db:
        _create_admin(db)
    token = _login(client)
    family = _get_me(client, token)["family_id"]
    headers = _auth_header(token)
    members_url = f"/api/families/{family}/members"
    member = client.post(members_url, headers=headers, json={"nickname": "小禾"}).json()["id"]

    def choose(i: int) -> int:
        return client.put(
            f"{members_url}/{member}/pet",
            headers=headers,
            json={"pet_type": "rabbit", "name": f"兔子{i}"},
        ).status_code

    with ThreadPoolExecutor(max_workers=6) as pool:
        results = list(pool.map(choose, range(6)))
    assert sorted(results) == [200] + [409] * 5
    assert len(_list_pets(client, token, family)) == 1


@pytest.mark.parametrize(("resource", "cap"), [("members", 8), ("tasks", 12)])
def test_parallel_additions_share_final_slot(
    client: TestClient, concurrent_family_engine: Engine, resource: str, cap: int
) -> None:
    with Session(concurrent_family_engine) as db:
        _create_admin(db)
    token = _login(client)
    family = _get_me(client, token)["family_id"]
    headers = _auth_header(token)
    url = f"/api/families/{family}/{resource}"
    body = {"nickname": "儿童档案"} if resource == "members" else {"title": "打扫房间"}
    used = len(client.get(url, headers=headers).json())
    for _ in range(cap - 1 - used):
        client.post(url, headers=headers, json=body).raise_for_status()
    barrier = Barrier(3)

    def add(_: int) -> int:
        barrier.wait(timeout=5)
        return client.post(url, headers=headers, json=body).status_code

    with ThreadPoolExecutor(max_workers=3) as pool:
        assert sorted(pool.map(add, range(3))) == [201, 409, 409]
    rows = client.get(url, headers=headers).json()
    assert len(rows) == cap
    removable = next(row for row in rows if row.get("role") != "admin")
    delete_url = url if resource == "members" else "/api/tasks"
    client.delete(f"{delete_url}/{removable['id']}", headers=headers).raise_for_status()
    assert client.post(url, headers=headers, json=body).status_code == 201


@pytest.mark.parametrize(("resource", "cap"), [("members", 8), ("tasks", 12)])
def test_retry_creation_uses_one_slot_even_at_capacity(
    client: TestClient, concurrent_family_engine: Engine, resource: str, cap: int
) -> None:
    with Session(concurrent_family_engine) as db:
        _create_admin(db)
    token = _login(client)
    family = _get_me(client, token)["family_id"]
    headers = _auth_header(token)
    url = f"/api/families/{family}/{resource}"
    body: dict[str, str | int] = (
        {"nickname": "小羽", "pet_type": "cat", "pet_name": "尾巴"}
        if resource == "members"
        else {"title": "叠衣服", "points": 8}
    )
    used = len(client.get(url, headers=headers).json())
    for _ in range(cap - 1 - used):
        client.post(url, headers=headers, json=body).raise_for_status()
    draft = {**body, "submission_id": "draft-32"}
    barrier = Barrier(3)

    def retry(_: int) -> tuple[int, dict[str, Any]]:
        barrier.wait(timeout=5)
        result = client.post(url, headers=headers, json=draft)
        return result.status_code, result.json()

    with ThreadPoolExecutor(max_workers=3) as pool:
        results = list(pool.map(retry, range(3)))
    assert sorted(code for code, _ in results) == [200, 200, 201]
    saved = results[0][1]
    assert all(row == saved for _, row in results)
    assert "submission_id" not in saved
    assert len(client.get(url, headers=headers).json()) == cap
    if resource == "members":
        pets = _list_pets(client, token, family)
        assert len(pets) == cap - used
        assert sum(pet["id"] == saved["pet_id"] for pet in pets) == 1

    new_draft = {**draft, "submission_id": "another"}
    assert client.post(url, headers=headers, json=new_draft).status_code == 409
    delete_url = url if resource == "members" else "/api/tasks"
    client.delete(f"{delete_url}/{saved['id']}", headers=headers).raise_for_status()
    # A delayed retry cannot recreate a deleted profile, pet or task.
    assert client.post(url, headers=headers, json=draft).status_code == 409
    assert client.post(url, headers=headers, json=new_draft).status_code == 201
    assert client.post(url, headers=headers, json=draft).status_code == 409


@pytest.mark.parametrize("resource", ["tasks", "members"])
def test_creation_retries_are_scoped_to_the_family_and_original_draft(
    client: TestClient, db: Session, resource: str
) -> None:
    body: dict[str, str | int] = (
        {"nickname": "小羽", "pet_type": "rabbit", "pet_name": "毛毛"}
        if resource == "members"
        else {"title": "浇花", "points": 5}
    )
    changes: list[dict[str, str | int]] = (
        [{"nickname": "小宇"}, {"pet_name": "小白"}, {"pet_type": "cat"}]
        if resource == "members"
        else [{"title": "洗碗"}, {"points": 7}]
    )
    draft = {**body, "submission_id": "same-draft"}
    for phone in ("13800000001", "13800000002"):
        _create_admin(db, phone)
        token = _login(client, phone)
        family = _get_me(client, token)["family_id"]
        headers = _auth_header(token)
        url = f"/api/families/{family}/{resource}"
        for invalid in (" ", "a" * 65, "bad\x00id"):
            bad = {**draft, "submission_id": invalid}
            assert client.post(url, headers=headers, json=bad).status_code == 422
        first = client.post(url, headers=headers, json=draft)
        assert first.status_code == 201
        replay = client.post(url, headers=headers, json=draft)
        assert replay.status_code == 200
        assert replay.json() == first.json()
        for change in changes:
            response = client.post(url, headers=headers, json={**draft, **change})
            assert response.status_code == 409
        separate = {**draft, "submission_id": "different-draft"}
        second = client.post(url, headers=headers, json=separate)
        assert second.status_code == 201
        assert second.json()["id"] != first.json()["id"]
        if resource == "members":
            assert len(_list_pets(client, token, family)) == 2
        else:
            assert len(client.get(url, headers=headers).json()) == 2
            client.put(
                f"/api/tasks/{first.json()['id']}", headers=headers, json={"points": 20}
            ).raise_for_status()
            assert client.post(url, headers=headers, json=draft).status_code == 409
            changed = {**draft, "points": 20}
            assert client.post(url, headers=headers, json=changed).status_code == 409


def test_retry_cannot_attach_a_later_pet_to_the_original_draft(
    client: TestClient, db: Session
) -> None:
    _create_admin(db)
    token = _login(client)
    headers = _auth_header(token)
    family = _get_me(client, token)["family_id"]
    url = f"/api/families/{family}/members"
    original = {"nickname": "小明", "submission_id": "member-before-pet"}
    saved = client.post(url, headers=headers, json=original)
    assert saved.status_code == 201
    pet = {"name": "雪球", "pet_type": "cat"}
    client.put(f"{url}/{saved.json()['id']}/pet", headers=headers, json=pet).raise_for_status()
    assert client.post(url, headers=headers, json={**original, **pet}).status_code == 409
    assert client.post(url, headers=headers, json=original).status_code == 409
    assert len(_list_pets(client, token, family)) == 1
