from fastapi.testclient import TestClient

from app.tests.test_personal import login


def test_explicit_coat_conflict_does_not_report_success_for_the_wrong_pet(
    client: TestClient,
) -> None:
    headers = login(client)
    url = "/api/personal/adopt"
    for data in ({"coat": "cream"}, {"coat": "cream"}, {}):
        client.post(url, headers=headers, json={"name": "团团", **data}).raise_for_status()
    mismatch = client.post(url, headers=headers, json={"name": "团团", "coat": "peach"})
    assert mismatch.status_code == 409
    assert client.get("/api/personal", headers=headers).json()["coat"] == "cream"


def test_retrying_goal_creation_keeps_one_occurrence_and_stays_in_its_space(
    client: TestClient,
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": "圆圆"}).raise_for_status()
    space = client.get(base, headers=headers).json()["companion_id"]
    request = {"title": "站起来", "submission_id": "1" * 32}
    target = {**headers, "X-Companion-Id": space}
    assert client.post(base + "/goals", headers=headers, json=request).status_code == 422

    def save() -> int:
        response = client.post(base + "/goals", headers=target, json=request)
        response.raise_for_status()
        return int(response.json()["id"])

    first = save()
    assert save() == first
    for conflict in ({"title": "喝水"}, {"weekdays": "135"}):
        response = client.post(base + "/goals", headers=target, json={**request, **conflict})
        assert response.status_code == 409
    done = f"{base}/goals/{first}/complete"
    assert client.post(done, headers=headers).json() == {
        "ok": True,
        "credited": True,
        "experience": 1,
    }
    assert client.post(done, headers=headers).json() == {
        "ok": True,
        "credited": False,
        "experience": 1,
    }
    assert save() == first
    home = client.get(base, headers=headers).json()
    assert len(home["goals"]) == home["energy"] == home["experience"] == 1
    proof = client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    client.delete(base, headers={**headers, "X-Journal-Proof": proof}).raise_for_status()
    client.post(base + "/adopt", headers=headers, json={"name": "小花"}).raise_for_status()
    assert client.post(base + "/goals", headers=target, json=request).status_code == 409
    assert client.get(base, headers=headers).json()["goals"] == []


def test_adoption_creates_only_the_chosen_starter_and_retry_preserves_it(
    client: TestClient,
) -> None:
    headers = login(client)
    base = "/api/personal"
    before = client.get(base, headers=headers).json()
    title = before["starter_goals"][1]
    request = {"name": "团团", "first_goal": {"title": title, "weekdays": "1234567"}}
    for _ in range(2):
        client.post(base + "/adopt", headers=headers, json=request).raise_for_status()
    normalized = {"name": "团团", "first_goal": {"title": title, "weekdays": "7654321"}}
    client.post(base + "/adopt", headers=headers, json=normalized).raise_for_status()
    conflict = client.post(base + "/adopt", headers=headers, json={"name": "另一只伙伴"})
    assert conflict.status_code == 409
    other_goal = {"name": "团团", "first_goal": {"title": title, "weekdays": "1"}}
    assert client.post(base + "/adopt", headers=headers, json=other_goal).status_code == 409
    home = client.get(base, headers=headers).json()
    assert (home["experience"], home["energy"], home["needed"]) == (0, 0, 1)
    assert [(g["title"], g["weekdays"], g["visible"], g["done"]) for g in home["goals"]] == [
        (title, "1234567", True, False)
    ]
    gid = home["goals"][0]["id"]
    client.post(f"{base}/goals/{gid}/complete", headers=headers).raise_for_status()
    assert client.post(base + "/journeys", headers=headers, json={"place": 0}).json()["ready"]


def test_starter_is_optional_and_an_invalid_choice_cannot_partially_adopt(
    client: TestClient,
) -> None:
    headers = login(client)
    base = "/api/personal"
    invalid = {"name": "团团", "first_goal": {"title": " "}}
    assert client.post(base + "/adopt", headers=headers, json=invalid).status_code == 422
    assert client.get(base, headers=headers).json()["adopted"] is False
    client.post(base + "/adopt", headers=headers, json={"name": "团团"}).raise_for_status()
    assert client.get(base, headers=headers).json()["goals"] == []


def test_personal_write_rejects_invalid_database_values(client: TestClient) -> None:
    headers = login(client)
    base = "/api/personal"
    assert client.post(base + "/adopt", headers=headers, json={"name": "星\0芽"}).status_code == 422
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    assert (
        client.post(base + "/goals", headers=headers, json={"title": "喝\0水"}).status_code == 422
    )
    huge = 2**70
    assert client.post(f"{base}/goals/{huge}/complete", headers=headers).status_code == 422
    assert client.post(f"{base}/journeys/{huge}/read", headers=headers).status_code == 422
    assert client.get(f"{base}/journeys?before={huge}", headers=headers).status_code == 422
    assert client.get(base, headers=headers).json()["goals"] == []


def test_companion_name_is_editable_without_losing_progress_or_overwriting_another_pet(
    client: TestClient,
) -> None:
    headers = login(client)
    base = "/api/personal"
    client.post(base + "/adopt", headers=headers, json={"name": " 星芽 "}).raise_for_status()
    goal = client.post(base + "/goals", headers=headers, json={"title": "喝水"}).json()
    client.post(f"{base}/goals/{goal['id']}/complete", headers=headers).raise_for_status()
    home = client.get(base, headers=headers).json()
    assert home["adopted_on"] == home["day"]
    request = {"companion_id": home["companion_id"], "previous_name": "星芽", "name": " 小栗 "}
    url = base + "/companion/name"
    for _ in range(2):
        client.put(url, headers=headers, json=request).raise_for_status()
    assert client.put(url, headers=headers, json={**request, "name": "小叶"}).status_code == 409
    assert client.put(url, headers=headers, json={**request, "name": " "}).status_code == 422
    renamed = client.get(base, headers=headers).json()
    assert (renamed["name"], renamed["experience"], renamed["goals"][0]["done"]) == (
        "小栗",
        1,
        True,
    )
    other = login(client, "13800000002")
    client.post(base + "/adopt", headers=other, json={"name": "星芽"}).raise_for_status()
    assert client.put(url, headers=other, json=request).status_code == 409
    proof = client.post(
        "/api/auth/login?journal=true", json={"phone": "13800000001", "code": "123456"}
    ).json()["access_token"]
    client.delete(base, headers={**headers, "X-Journal-Proof": proof}).raise_for_status()
    client.post(base + "/adopt", headers=headers, json={"name": "星芽"}).raise_for_status()
    assert client.put(url, headers=headers, json=request).status_code == 409
    fresh = client.get(base, headers=headers).json()
    assert fresh["companion_id"] != home["companion_id"] and fresh["name"] == "星芽"
    stale_headers = {**headers, "X-Companion-Id": home["companion_id"]}
    assert client.post(base + "/gentle", headers=stale_headers).status_code == 409
    assert (
        client.delete(base, headers={**stale_headers, "X-Journal-Proof": proof}).status_code == 409
    )
    assert client.get(base, headers=headers).json()["gentle"] is False
