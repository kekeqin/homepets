"""Reproduce the household history stress case without accessing application data."""

import argparse
import secrets
from contextlib import AbstractContextManager, nullcontext
from math import ceil
from statistics import median
from time import perf_counter
from typing import Any
from unittest.mock import patch

from fastapi.testclient import TestClient
from sqlalchemy import Engine, event
from sqlmodel import Session, SQLModel, create_engine
from sqlmodel.pool import StaticPool

from app.api.task import update_task
from app.core import database
from app.core.config import settings
from app.core.security import create_access_token
from app.main import app
from app.models import Family, Task, User
from app.schemas.task import TaskUpdate
from app.services.task_service import recent_completions
from app.tests.postgres import postgres_server


def test_database(postgres: bool, api: bool) -> AbstractContextManager[Engine]:
    """Share one temporary SQLite connection across TestClient worker threads."""
    if postgres:
        return postgres_server()
    if api:
        return nullcontext(
            create_engine(
                "sqlite://", poolclass=StaticPool, connect_args={"check_same_thread": False}
            )
        )
    return nullcontext(create_engine("sqlite://"))


def seed(db: Session, count: int, postgres: bool) -> User:
    """Use identical timestamps so the secondary sort by ID matters."""
    owner = User(id=1, nickname="owner", role="admin")
    db.add(owner)
    db.flush()
    db.add(Family(id=1, owner_id=1, name="family"))
    db.flush()
    owner.family_id = 1
    db.add_all(User(id=i, family_id=1, nickname=f"child{i}") for i in range(2, 9))
    db.add(Task(id=1, family_id=1, title="original"))
    db.flush()
    rows = (
        f"SELECT generate_series(1, {count}) AS i"
        if postgres
        else f"WITH RECURSIVE seq(i) AS (VALUES(1) UNION ALL SELECT i+1 FROM seq WHERE i<{count}) SELECT i FROM seq"
    )
    db.connection().exec_driver_sql(
        "INSERT INTO task_completions (id, task_id, member_id, status, created_at, title_snapshot, points_snapshot) "
        f"SELECT i,1,1+(i-8*(i/8)),'approved',CURRENT_TIMESTAMP,'original',10 FROM ({rows}) AS data"
    )
    db.connection().exec_driver_sql("ANALYZE task_completions")
    db.commit()
    return owner


def measure_api(engine: Engine, count: int, rounds: int) -> None:
    """Exercise the real auth, query, serialization and compression without a network."""
    elapsed = []
    with (
        patch.object(database, "engine", engine),
        patch.object(settings, "SECRET_KEY", secrets.token_urlsafe(32)),
        TestClient(app) as client,
    ):
        token = create_access_token({"sub": "1"})
        headers = {"Authorization": f"Bearer {token}", "Accept-Encoding": "gzip"}
        for _ in range(rounds + 3):
            start = perf_counter()
            response = client.get("/api/families/1/completions", headers=headers)
            elapsed.append((perf_counter() - start) * 1000)
            response.raise_for_status()
            assert response.headers.get("content-encoding") == "gzip"
            history = response.json()
            assert [row["id"] for row in history] == list(range(count, count - 20, -1))
            assert all(
                row["task_points"] == 10 and row["task_title"] == "original" for row in history
            )
    samples = sorted(elapsed[3:])
    print("api ms", {"p50": median(samples), "p95": samples[ceil(rounds * 0.95) - 1]})


def measure(db: Session, owner: User, count: int, rounds: int, postgres: bool) -> None:
    """Time the actual read and edit calls. Measure the server plan separately."""
    timings: dict[str, list[float]] = {"read": [], "edit": []}
    queries: list[tuple[str, Any]] = []

    def capture(conn: object, cursor: object, sql: str, params: Any, *args: object) -> None:
        queries.append((sql, params))

    engine = db.get_bind()
    event.listen(engine, "before_cursor_execute", capture)
    try:
        recent_completions(db, 1, member_id=None)
    finally:
        event.remove(engine, "before_cursor_execute", capture)
    [(sql, params)] = queries
    for i in range(rounds + 3):
        db.refresh(owner)
        start = perf_counter()
        history = recent_completions(db, 1, member_id=None)
        split = perf_counter()
        task = update_task(1, TaskUpdate(title=f"edit-{i}"), db, owner)
        end = perf_counter()
        assert [row["id"] for row in history] == list(range(count, count - 20, -1))
        assert all(row["task_title"] == "original" for row in history)
        assert task.title == f"edit-{i}"
        timings["read"].append((split - start) * 1000)
        timings["edit"].append((end - split) * 1000)
        if postgres:
            plan = (
                db.connection()
                .exec_driver_sql("EXPLAIN (ANALYZE, FORMAT JSON) " + sql, params)
                .scalar_one()
            )
            timings.setdefault("read_sql", []).append(plan[0]["Execution Time"])
    print("median ms", {k: round(median(v[3:]), 4) for k, v in timings.items()}, flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser()
    parser.add_argument("--postgres", action="store_true", help="Use a disposable Docker database")
    parser.add_argument(
        "--api", action="store_true", help="Time authenticated GET with full statistics"
    )
    parser.add_argument("--rows", type=int, default=120000)
    parser.add_argument("--rounds", type=int, default=20)
    args = parser.parse_args()
    if args.rows < 20 or args.rounds < 1:
        parser.error("Need at least 20 rows and one measured round")
    with test_database(args.postgres, args.api) as engine, Session(engine) as session:
        SQLModel.metadata.create_all(engine)
        owner = seed(session, args.rows, args.postgres)
        statistics_modes = (True,) if args.api else (False, True)
        for full in statistics_modes:
            if full:
                for table in ("users", "tasks"):
                    session.connection().exec_driver_sql(f"ANALYZE {table}")
                session.commit()
            print(
                engine.dialect.name,
                args.rows,
                args.rounds,
                "full" if full else "partial",
                flush=True,
            )
            if args.api:
                measure_api(engine, args.rows, args.rounds)
            else:
                measure(session, owner, args.rows, args.rounds, args.postgres)
