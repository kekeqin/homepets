from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from datetime import UTC, datetime, timedelta
from pathlib import Path
from threading import Barrier
from typing import Any

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import event, update
from sqlmodel import Session, SQLModel, col, create_engine, select

from app.models.family import Family
from app.models.pet import Pet
from app.models.task import Task, TaskCompletion
from app.models.user import User
from app.services.task_service import recent_completions
from app.tests import conftest


def _setup_family(client: TestClient, db: Session) -> tuple[str, int, int, int]:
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

    me = client.get("/api/auth/me", headers=headers).json()
    family_id = me["family_id"]
    member_id = client.post(
        f"/api/families/{family_id}/members",
        json={"nickname": "Ming"},
        headers=headers,
    ).json()["id"]
    client.put(
        f"/api/families/{family_id}/members/{member_id}/pet",
        json={"pet_type": "cat", "name": "Mimi"},
        headers=headers,
    )
    pet_id = next(
        pet["id"]
        for pet in client.get(f"/api/families/{family_id}/pets", headers=headers).json()
        if pet["owner_id"] == member_id
    )
    return token, family_id, member_id, pet_id


def _auth_header(token: str) -> dict[str, str]:
    return {"Authorization": f"Bearer {token}"}


def _create_task(
    client: TestClient,
    token: str,
    family_id: int,
    title: str = "Clean room",
    points: int = 20,
) -> Any:
    response = client.post(
        f"/api/families/{family_id}/tasks",
        json={"title": title, "points": points},
        headers=_auth_header(token),
    )
    return response.json()


def test_create_family_task_success(client: TestClient, db: Session) -> None:
    token, family_id, _, _ = _setup_family(client, db)

    response = client.post(
        f"/api/families/{family_id}/tasks",
        json={"title": "Clean room", "points": 20},
        headers=_auth_header(token),
    )

    assert response.status_code == 201
    data = response.json()
    assert data["title"] == "Clean room"
    assert data["points"] == 20
    assert data["family_id"] == family_id


def test_invalid_task_inputs_never_settle_rewards(client: TestClient, db: Session) -> None:
    token, family, child, _ = _setup_family(client, db)
    headers = _auth_header(token)
    path = f"/api/families/{family}/tasks"
    for title in ("\t \u3000", "abc\x00def"):
        assert client.post(path, headers=headers, json={"title": title}).status_code == 422
    task = _create_task(client, token, family, "  读书  ")
    assert task["title"] == "读书"
    url = f"/api/tasks/{task['id']}"
    assert client.put(url, headers=headers, json={"title": " "}).status_code == 422
    for body in ({"member_id": 2**80}, {"submission_id": " "}, {"submission_id": "a\x00"}):
        assert client.post(f"{url}/completions", headers=headers, json=body).status_code == 422
    assert client.get(f"/api/families/{2**80}/tasks", headers=headers).status_code == 422
    assert db.exec(select(User.points).where(User.id == child)).one() == 0
    assert not db.exec(select(TaskCompletion)).all()


def test_list_tasks_success_after_completion(client: TestClient, db: Session) -> None:
    token, family_id, _, _ = _setup_family(client, db)
    task = _create_task(client, token, family_id, title="Water plants", points=10)
    response = client.post(
        f"/api/tasks/{task['id']}/completions",
        headers=_auth_header(token),
    )
    assert response.status_code == 201

    tasks_response = client.get(
        f"/api/families/{family_id}/tasks",
        headers=_auth_header(token),
    )
    assert tasks_response.status_code == 200
    assert tasks_response.json()[0]["completed_today"] is True


def test_list_tasks_only_loads_visible_tasks_and_the_caller(
    client: TestClient, db: Session
) -> None:
    token, family, child, _ = _setup_family(client, db)
    done = _create_task(client, token, family, "已完成")
    pending = _create_task(client, token, family, "未完成")
    former = User(nickname="已离开")
    db.add(former)
    db.flush()
    db.add_all(Task(title="旧任务", family_id=family, is_active=False) for _ in range(100))
    db.add_all(
        TaskCompletion(task_id=done["id"], member_id=child, status="approved") for _ in range(300)
    )
    db.add_all(
        [
            TaskCompletion(task_id=pending["id"], member_id=child, status="rejected"),
            TaskCompletion(task_id=pending["id"], member_id=former.account_id, status="approved"),
        ]
    )
    db.commit()

    loaded: Counter[str] = Counter()

    def record_load(session: Session, instance: object) -> None:
        loaded[type(instance).__name__] += 1

    event.listen(Session, "loaded_as_persistent", record_load)
    try:
        response = client.get(f"/api/families/{family}/tasks", headers=_auth_header(token))
    finally:
        event.remove(Session, "loaded_as_persistent", record_load)
    response.raise_for_status()
    assert {row["title"]: row["status"] for row in response.json()} == {
        "已完成": "completed",
        "未完成": "pending",
    }
    assert loaded == {"Task": 2, "User": 1}


def test_list_tasks_resets_completed_status_after_four_hours(
    client: TestClient,
    db: Session,
) -> None:
    token, family_id, member_id, _ = _setup_family(client, db)
    task = _create_task(client, token, family_id, title="Morning task", points=10)

    completed_at = datetime.now(UTC) - timedelta(hours=4, minutes=1)
    completion = TaskCompletion(
        task_id=task["id"],
        member_id=member_id,
        status="approved",
        created_at=completed_at,
        reviewed_at=completed_at,
    )
    db.add(completion)
    db.commit()

    response = client.get(
        f"/api/families/{family_id}/tasks",
        headers=_auth_header(token),
    )
    assert response.status_code == 200
    assert response.json()[0]["completed_today"] is False
    assert response.json()[0]["status"] == "pending"


def test_completion_auto_feeds_member_pet(client: TestClient, db: Session) -> None:
    token, family_id, member_id, pet_id = _setup_family(client, db)
    task = _create_task(client, token, family_id, title="Read book", points=20)

    response = client.post(
        f"/api/tasks/{task['id']}/completions",
        json={"member_id": member_id},
        headers=_auth_header(token),
    )
    assert response.status_code == 201

    pets = client.get(f"/api/families/{family_id}/pets", headers=_auth_header(token)).json()
    member_pet = next(pet for pet in pets if pet["id"] == pet_id)
    assert member_pet["experience"] == 20


def test_completion_levels_member_pet(client: TestClient, db: Session) -> None:
    token, family_id, member_id, pet_id = _setup_family(client, db)
    task = _create_task(client, token, family_id, title="Read book", points=100)

    response = client.post(
        f"/api/tasks/{task['id']}/completions",
        json={"member_id": member_id},
        headers=_auth_header(token),
    )
    assert response.status_code == 201

    pets = client.get(f"/api/families/{family_id}/pets", headers=_auth_header(token)).json()
    member_pet = next(pet for pet in pets if pet["id"] == pet_id)
    assert member_pet["experience"] == 100
    assert member_pet["level"] == 2


def test_list_completions(client: TestClient, db: Session) -> None:
    token, family_id, _, _ = _setup_family(client, db)
    task = _create_task(client, token, family_id, title="Wash bowl", points=15)
    client.post(f"/api/tasks/{task['id']}/completions", headers=_auth_header(token))

    response = client.get(
        f"/api/families/{family_id}/completions",
        headers=_auth_header(token),
    )
    assert response.status_code == 200
    assert len(response.json()) == 1
    assert response.json()[0]["task_title"] == "Wash bowl"


def test_member_home_limits_history_after_filtering_and_reports_own_task_status(
    client: TestClient, db: Session
) -> None:
    token, family, child, _ = _setup_family(client, db)
    headers = _auth_header(token)
    owner = client.get("/api/auth/me", headers=headers).json()["id"]
    mine = _create_task(client, token, family, "给植物浇水")
    theirs = _create_task(client, token, family, "收好绘本")
    now = datetime.now(UTC)
    db.add(TaskCompletion(task_id=mine["id"], member_id=owner, status="approved", created_at=now))
    for i in range(21):
        db.add(
            TaskCompletion(
                task_id=theirs["id"],
                member_id=child,
                status="approved",
                created_at=now + timedelta(seconds=i + 1),
            )
        )
    db.commit()

    path = f"/api/families/{family}"
    household = client.get(f"{path}/completions", headers=headers).json()
    assert len(household) == 20 and all(row["member_id"] == child for row in household)
    history = client.get(f"{path}/completions?mine=true", headers=headers).json()
    assert [(row["member_id"], row["task_title"]) for row in history] == [(owner, "给植物浇水")]
    assert datetime.fromisoformat(history[0]["created_at"]).utcoffset() == timedelta(0)
    tasks = client.get(f"{path}/tasks?mine=true", headers=headers).json()
    assert {row["title"]: row["status"] for row in tasks} == {
        "给植物浇水": "completed",
        "收好绘本": "pending",
    }


def test_family_history_merges_members_by_time_then_id_after_filtering(
    client: TestClient, db: Session
) -> None:
    token, family, child, _ = _setup_family(client, db)
    headers = _auth_header(token)
    owner = client.get("/api/auth/me", headers=headers).json()["id"]
    task = _create_task(client, token, family, "读书")
    now = datetime.now(UTC)
    other = Family(name="之前的家", owner_id=child)
    db.add(other)
    db.flush()
    previous = Task(title="旧任务", family_id=other.id)
    db.add(previous)
    db.flush()

    members = [owner, child] * 25
    entries = [
        TaskCompletion(task_id=task["id"], member_id=uid, status="approved", created_at=now)
        for uid in members
    ]
    db.add_all(entries)
    db.flush()
    latest_ids = [entry.id for entry in reversed(entries[-20:])]
    db.add_all(
        TaskCompletion(
            task_id=previous.id,
            member_id=child,
            status="approved",
            created_at=now + timedelta(days=1),
        )
        for _ in range(25)
    )
    db.commit()
    path = f"/api/families/{family}/completions"
    rows = client.get(path, headers=headers).json()
    assert [row["id"] for row in rows] == latest_ids
    assert [row["member_id"] for row in rows] == members[-20:][::-1]
    assert all(row["task_title"] == "读书" for row in rows)
    for member, size in ((child, 1), (owner, 3), (None, 2)):
        filtered = recent_completions(db, family, member_id=member, limit=size)
        eligible = [row for row in rows if member is None or row["member_id"] == member]
        assert [row["id"] for row in filtered] == [row["id"] for row in eligible[:size]]
    assert recent_completions(db, family, member_id=None, limit=0) == []
    assert recent_completions(db, family, member_id=None, limit=-1) == []


def test_sqlite_recent_history_work_stays_bounded(client: TestClient, db: Session) -> None:
    if db.get_bind().dialect.name != "sqlite":
        pytest.skip("SQLite VM instruction counter")
    token, family, child, _ = _setup_family(client, db)
    task = _create_task(client, token, family)
    owner = client.get("/api/auth/me", headers=_auth_header(token)).json()["id"]

    def work_after_adding(count: int) -> int:
        db.connection().exec_driver_sql(
            "INSERT INTO task_completions (task_id, member_id, status, created_at) "
            "VALUES (?, ?, 'approved', CURRENT_TIMESTAMP)",
            [(task["id"], uid) for uid in [owner, child] * count],
        )
        ticks = 0

        def tick() -> int:
            nonlocal ticks
            ticks += 1
            return 0

        connection = db.connection().connection.driver_connection
        assert connection is not None
        connection.set_progress_handler(tick, 100)
        try:
            rows = recent_completions(db, family, member_id=None)
        finally:
            connection.set_progress_handler(None, 0)
        assert [row["member_id"] for row in rows] == [child, owner] * 10
        return ticks

    small = work_after_adding(50)
    assert work_after_adding(2000) < 2 * small


def test_retry_keeps_one_reward_and_history_keeps_original_task(
    client: TestClient, db: Session
) -> None:
    token, family, member, pet_id = _setup_family(client, db)
    h = _auth_header(token)
    task = _create_task(client, token, family, "整理书架", 25)
    url = f"/api/tasks/{task['id']}"
    data = {"member_id": member, "submission_id": "first-check-in"}
    first = client.post(url + "/completions", headers=h, json=data).json()
    assert (first["task_title"], first["task_points"], first["member_nickname"]) == (
        "整理书架",
        25,
        "Ming",
    )
    client.put(url, headers=h, json={"points": 45, "title": "整理书桌"}).raise_for_status()
    again = client.post(url + "/completions", headers=h, json=data).json()
    assert again == first
    assert db.get(User, member).points == 25  # type: ignore[union-attr]
    for path in (f"/api/families/{family}/completions", f"/api/pets/{pet_id}/history"):
        rows = client.get(path, headers=h).json()
        assert [(row["task_title"], row["task_points"]) for row in rows] == [("整理书架", 25)]
    client.post(
        url + "/completions", headers=h, json={**data, "submission_id": "second-check-in"}
    ).raise_for_status()
    db.expire_all()
    assert db.get(User, member).points == 70  # type: ignore[union-attr]
    client.delete(url, headers=h).raise_for_status()
    replay = client.post(url + "/completions", headers=h, json=data).json()
    assert replay == {**first, "task_is_active": False}
    assert (
        client.post(
            url + "/completions", headers=h, json={**data, "submission_id": "fresh"}
        ).status_code
        == 404
    )


def test_failed_reward_rolls_back_completion(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    token, family, member, pet_id = _setup_family(client, db)
    task = _create_task(client, token, family)

    def fail(_: int) -> int:
        raise RuntimeError("simulated interrupted settlement")

    url = f"/api/tasks/{task['id']}/completions"
    data = {"member_id": member, "submission_id": "retry-after-interruption"}
    with monkeypatch.context() as patch:
        patch.setattr("app.api.task.calculate_level", fail)
        with pytest.raises(RuntimeError, match="simulated interrupted settlement"):
            client.post(url, headers=_auth_header(token), json=data)
    assert not db.exec(select(TaskCompletion)).all()
    assert db.get(User, member).points == 0  # type: ignore[union-attr]
    assert db.get(Pet, pet_id).experience == 0  # type: ignore[union-attr]
    client.post(url, headers=_auth_header(token), json=data).raise_for_status()
    db.expire_all()
    assert len(db.exec(select(TaskCompletion)).all()) == 1
    assert db.get(User, member).points == db.get(Pet, pet_id).experience == 20  # type: ignore[union-attr]


def test_submission_returns_the_snapshot_at_settlement(client: TestClient, db: Session) -> None:
    token, family, member, _ = _setup_family(client, db)
    task = _create_task(client, token, family)
    path = f"/api/tasks/{task['id']}/completions"
    body = {"member_id": member, "submission_id": "concurrent-delete"}

    def archive_after_settlement(session: Session) -> None:
        # Simulate a second request archiving the task just after the first commit.
        if any(isinstance(row, TaskCompletion) for row in session.identity_map.values()):
            with conftest.test_engine.begin() as connection:
                connection.execute(
                    update(Task).where(col(Task.id) == task["id"]).values(is_active=False)
                )

    event.listen(Session, "after_commit", archive_after_settlement)
    try:
        result = client.post(path, headers=_auth_header(token), json=body)
    finally:
        event.remove(Session, "after_commit", archive_after_settlement)
    result.raise_for_status()
    assert result.json()["task_is_active"] is True
    retry = client.post(path, headers=_auth_header(token), json=body)
    assert retry.json() == {**result.json(), "task_is_active": False}


def test_history_and_rewards_stay_with_the_family_that_owns_the_task(
    client: TestClient, db: Session
) -> None:
    token, family, member, pet_id = _setup_family(client, db)
    local = _create_task(client, token, family, "本家庭任务", 15)
    old_family = Family(name="原家庭", owner_id=member)
    db.add(old_family)
    db.commit()
    assert old_family.id is not None
    old_task = Task(title="原家庭记录", points=99, family_id=old_family.id)
    old_pet = Pet(name="原来的猫", owner_id=member, family_id=old_family.id)
    db.add_all([old_task, old_pet])
    db.commit()
    assert old_task.id is not None
    client.post(
        f"/api/tasks/{local['id']}/completions",
        headers=_auth_header(token),
        json={"member_id": member},
    ).raise_for_status()
    db.expire_all()
    assert old_pet.experience == 0
    for _ in range(20):
        db.add(
            TaskCompletion(
                member_id=member,
                task_id=old_task.id,
                title_snapshot=old_task.title,
                status="approved",
            )
        )
    db.commit()
    for path in (f"/api/families/{family}/completions", f"/api/pets/{pet_id}/history"):
        rows = client.get(path, headers=_auth_header(token)).json()
        assert [(row["task_title"], row["task_points"]) for row in rows] == [("本家庭任务", 15)]


def test_old_history_retains_last_known_values_before_edits(
    client: TestClient, db: Session
) -> None:
    token, family, member, pet_id = _setup_family(client, db)
    task = _create_task(client, token, family, "旧任务", 12)
    other = _create_task(client, token, family, "另一个任务", 24)
    db.add_all(
        [
            TaskCompletion(member_id=member, task_id=task["id"], status="approved"),
            TaskCompletion(
                member_id=member, task_id=task["id"], title_snapshot="保留标题", status="approved"
            ),
            TaskCompletion(member_id=member, task_id=other["id"], status="approved"),
            TaskCompletion(
                member_id=member, task_id=other["id"], points_snapshot=0, status="approved"
            ),
            TaskCompletion(
                member_id=member,
                task_id=task["id"],
                title_snapshot="已记录的标题",
                points_snapshot=0,
                status="approved",
            ),
        ]
    )
    db.commit()
    for target in (task, other):
        client.put(
            f"/api/tasks/{target['id']}",
            headers=_auth_header(token),
            json={"title": "改名", "points": 7},
        ).raise_for_status()
    for path in (f"/api/families/{family}/completions", f"/api/pets/{pet_id}/history"):
        rows = client.get(path, headers=_auth_header(token)).json()
        assert {(row["task_title"], row["task_points"]) for row in rows} == {
            ("旧任务", 12),
            ("保留标题", 12),
            ("另一个任务", 0),
            ("另一个任务", 24),
            ("已记录的标题", 0),
        }


def test_concurrent_submissions_credit_each_distinct_check_in_once(
    client: TestClient, tmp_path: Path, monkeypatch: pytest.MonkeyPatch
) -> None:
    # Each concurrent request needs its own DB connection, including on SQLite.
    engine = conftest.test_engine
    if engine.url.database in (None, ":memory:"):
        engine = create_engine(f"sqlite:///{tmp_path / 'concurrent.db'}")
        SQLModel.metadata.create_all(engine)
        monkeypatch.setattr(conftest, "test_engine", engine)
    try:
        with Session(engine) as db:
            token, family, member, pet_id = _setup_family(client, db)
        first = _create_task(client, token, family, "洗碗", 20)["id"]
        second = _create_task(client, token, family, "整理", 15)["id"]
        requests = [(first, "same")] * 4 + [(first, "another"), (second, "same")]
        ready = Barrier(len(requests))

        def check_in(request: tuple[int, str]) -> int:
            task, key = request
            ready.wait(timeout=15)
            response = client.post(
                f"/api/tasks/{task}/completions",
                headers=_auth_header(token),
                json={"member_id": member, "submission_id": key},
            )
            response.raise_for_status()
            return int(response.json()["id"])

        with ThreadPoolExecutor(max_workers=len(requests)) as pool:
            ids = list(pool.map(check_in, requests))
        assert len(set(ids[:4])) == 1
        assert len(set(ids)) == 3
        with Session(engine) as db:
            assert len(db.exec(select(TaskCompletion)).all()) == 3
            assert db.get(User, member).points == db.get(Pet, pet_id).experience == 55  # type: ignore[union-attr]
    finally:
        engine.dispose()


def test_local_week_and_four_hour_status_are_independent(
    client: TestClient, db: Session, monkeypatch: pytest.MonkeyPatch
) -> None:
    token, family, member, _ = _setup_family(client, db)
    sunday = _create_task(client, token, family, "周日")
    monday = _create_task(client, token, family, "周一")

    class Clock:
        @staticmethod
        def now(tz: Any = None) -> datetime:
            return clock.astimezone(tz)

    clock = datetime(2026, 11, 22, 17, tzinfo=UTC)  # Monday 01:00 in Shanghai.
    monkeypatch.setattr("app.api.task.datetime", Clock)
    db.add(
        TaskCompletion(
            task_id=sunday["id"],
            member_id=member,
            status="approved",
            created_at=clock - timedelta(hours=2),
        )
    )
    db.add(
        TaskCompletion(task_id=monday["id"], member_id=member, status="approved", created_at=clock)
    )
    db.commit()

    def states() -> dict[str, tuple[bool, bool]]:
        return {
            t["title"]: (t["completed_this_week"], t["completed_today"])
            for t in client.get(f"/api/families/{family}/tasks", headers=_auth_header(token)).json()
        }

    assert states() == {"周日": (False, True), "周一": (True, True)}
    clock += timedelta(days=1)
    assert states() == {"周日": (False, False), "周一": (True, False)}


def test_edits_return_current_points_after_concurrent_changes(
    client: TestClient, db: Session
) -> None:
    from app.api.task import update_task
    from app.api.user import update_user
    from app.schemas.task import TaskUpdate
    from app.schemas.user import UserUpdate

    token, family, child, _ = _setup_family(client, db)
    task_id = _create_task(client, token, family)["id"]
    admin = db.exec(select(User).where(User.role == "admin")).one()
    old_task = db.get(Task, task_id)
    old_user = db.get(User, child)
    assert old_task and old_user
    with Session(db.get_bind()) as other:
        other.execute(update(Task).where(col(Task.id) == task_id).values(points=50))
        other.execute(update(User).where(col(User.id) == child).values(points=50))
        other.commit()
    assert old_user.points == 0 and old_task.points == 20
    member_result = update_user(child, UserUpdate(nickname="Mimi"), db, admin)
    assert member_result.points == 50
    db.refresh(old_task)
    with Session(db.get_bind()) as other:
        other.execute(update(Task).where(col(Task.id) == task_id).values(points=70))
        other.commit()
    result = update_task(task_id, TaskUpdate(title="read"), db, admin)
    assert result.title == "read" and result.points == 70
