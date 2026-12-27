from datetime import datetime
from typing import Any

from fastapi.testclient import TestClient
from sqlmodel import Session

from app.models.pet import Pet
from app.models.user import User
from app.services.pet_service import VALID_SELECTABLE_PET_TYPES, build_pet_response


def _setup_family(client: TestClient, db: Session) -> tuple[str, int, int]:
    admin = User(
        phone="13800000001",
        nickname="Admin",
        role="admin",
    )
    db.add(admin)
    db.commit()
    db.refresh(admin)

    token = client.post(
        "/api/auth/login",
        json={"phone": "13800000001", "code": "123456"},
    ).json()["access_token"]
    headers = {"Authorization": f"Bearer {token}"}

    family_id = client.get("/api/auth/me", headers=headers).json()["family_id"]
    child_id = client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming"},
        headers=headers,
    ).json()["id"]
    return token, family_id, child_id


def _auth_header(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _get_pets(client: TestClient, token: str, family_id: int) -> list[dict[str, Any]]:
    response = client.get(f"/api/families/{family_id}/pets", headers=_auth_header(token))
    return list(response.json())


def _assign_pet(
    client: TestClient,
    token: str,
    family_id: int,
    member_id: int,
    pet_type: str = "cat",
    name: str = "Mimi",
) -> dict[str, Any]:
    response = client.put(
        f"/api/families/{family_id}/members/{member_id}/pet",
        json={"pet_type": pet_type, "name": name},
        headers=_auth_header(token),
    )
    assert response.status_code == 200
    return dict(response.json())


def test_add_member_no_longer_auto_creates_pet(client: TestClient, db: Session) -> None:
    token, family_id, child_id = _setup_family(client, db)
    pets = _get_pets(client, token, family_id)
    assert [pet for pet in pets if pet["owner_id"] == child_id] == []


def test_set_member_pet_creates_selected_pet_with_name(client: TestClient, db: Session) -> None:
    token, family_id, child_id = _setup_family(client, db)
    _assign_pet(client, token, family_id, child_id, pet_type="hamster", name="Doudou")

    pets = _get_pets(client, token, family_id)
    child_pet = next(pet for pet in pets if pet["owner_id"] == child_id)
    assert child_pet["pet_type"] == "hamster"
    assert child_pet["name"] == "Doudou"
    assert "pet_form" not in child_pet
    assert "image_url" not in child_pet


def test_list_pets_shows_owner(client: TestClient, db: Session) -> None:
    token, family_id, child_id = _setup_family(client, db)
    _assign_pet(client, token, family_id, child_id)

    pets = _get_pets(client, token, family_id)
    assert len(pets) == 1
    assert pets[0]["owner_nickname"] == "Ming"
    assert pets[0]["next_level_image"] == "assets/images/pets/grow/cat/growing/sitting.webp"


def test_level_preview_matches_next_growth_stage_and_stops_at_max_level() -> None:
    for species in VALID_SELECTABLE_PET_TYPES:
        pet = Pet(id=1, owner_id=1, family_id=1, name="团团", pet_type=species)
        for level in range(1, 6):
            pet.level = level
            preview = build_pet_response(pet, "小星").next_level_image
            if level == 5:
                assert preview is None
            else:
                stage = "growing" if level < 3 else "companion"
                assert preview and preview.startswith(f"assets/images/pets/grow/{species}/{stage}/")
                assert preview.endswith(".webp")
    legacy = Pet(id=1, owner_id=1, family_id=1, name="团团", pet_type="legacy")
    assert build_pet_response(legacy, "小星").next_level_image is None


def test_list_pets_excludes_pet_when_owner_left_family(
    client: TestClient,
    db: Session,
) -> None:
    token, family_id, child_id = _setup_family(client, db)
    _assign_pet(client, token, family_id, child_id, pet_type="rabbit", name="Tuantuan")

    child = db.get(User, child_id)
    assert child is not None
    child.family_id = None
    db.add(child)
    orphaned_pet = Pet(
        name="Legacy Tuantuan",
        pet_type="rabbit",
        owner_id=child_id,
        family_id=family_id,
    )
    db.add(orphaned_pet)
    db.commit()

    pets = _get_pets(client, token, family_id)

    assert all(pet["owner_id"] != child_id for pet in pets)


def test_pet_history_returns_owner_task_completions(client: TestClient, db: Session) -> None:
    token, family_id, child_id = _setup_family(client, db)
    _assign_pet(client, token, family_id, child_id)
    pet = _get_pets(client, token, family_id)[0]
    headers = _auth_header(token)

    child_task = client.post(
        f"/api/families/{family_id}/tasks",
        json={"title": "Read picture book", "points": 12},
        headers=headers,
    ).json()
    admin_task = client.post(
        f"/api/families/{family_id}/tasks",
        json={"title": "Parent only task", "points": 99},
        headers=headers,
    ).json()

    client.post(
        f"/api/tasks/{admin_task['id']}/completions",
        headers=headers,
    )
    client.post(
        f"/api/tasks/{child_task['id']}/completions",
        json={"member_id": child_id},
        headers=headers,
    )

    response = client.get(
        f"/api/pets/{pet['id']}/history",
        headers=headers,
    )
    assert response.status_code == 200

    history = response.json()
    assert len(history) == 1
    assert datetime.fromisoformat(history[0]["created_at"]).tzinfo is not None
    assert history[0]["event_type"] == "task"
    assert history[0]["task_title"] == "Read picture book"
    assert history[0]["title"] == "Read picture book"
    assert history[0]["points"] == 12
    assert history[0]["task_points"] == 12
