from collections.abc import Iterator
from concurrent.futures import ThreadPoolExecutor
from pathlib import Path
from threading import Barrier

import pytest
from sqlalchemy import Engine, inspect, text
from sqlalchemy.exc import IntegrityError
from sqlmodel import create_engine

from app.core.database import create_db_and_tables, migrate_sqlite_legacy_tables
from app.tests import postgres


@pytest.fixture
def migration_engine(
    tmp_path: Path, monkeypatch: pytest.MonkeyPatch, postgres_server: Engine | None
) -> Iterator[Engine]:
    """Exercise startup on an empty database, before SQLModel creates any tables."""
    if postgres_server is not None:
        with postgres.isolated_schema(postgres_server) as engine:
            monkeypatch.setattr("app.core.database.engine", engine)
            yield engine
        return
    engine = create_engine(f"sqlite:///{tmp_path / 'upgrade.db'}")
    monkeypatch.setattr("app.core.database.engine", engine)
    try:
        yield engine
    finally:
        engine.dispose()


def test_startup_upgrades_existing_completion_table_and_keeps_old_rows(
    migration_engine: Engine,
) -> None:
    engine = migration_engine
    with engine.begin() as conn:
        conn.execute(
            text("""
            CREATE TABLE task_completions (
                id INTEGER PRIMARY KEY, task_id INTEGER NOT NULL, member_id INTEGER NOT NULL,
                status VARCHAR NOT NULL, created_at TIMESTAMP NOT NULL, reviewed_at TIMESTAMP
            )""")
        )
        conn.execute(
            text("""
            INSERT INTO task_completions (id, task_id, member_id, status, created_at)
            VALUES (1, 7, 9, 'approved', CURRENT_TIMESTAMP), (2, 7, 9, 'approved', CURRENT_TIMESTAMP)
        """)
        )
    create_db_and_tables()
    create_db_and_tables()
    with engine.begin() as conn:
        historical = conn.execute(
            text("""
            SELECT task_id, member_id, submission_id, title_snapshot, points_snapshot
            FROM task_completions ORDER BY id
        """)
        ).all()
        assert [tuple(row) for row in historical] == [(7, 9, None, None, None)] * 2
        indexes = inspect(conn).get_indexes("task_completions")
        assert any(
            i["unique"] and i["column_names"] == ["member_id", "task_id", "submission_id"]
            for i in indexes
        )
        conn.execute(text("UPDATE task_completions SET submission_id='one' WHERE id=1"))
        with pytest.raises(IntegrityError), conn.begin_nested():
            conn.execute(text("UPDATE task_completions SET submission_id='one' WHERE id=2"))


def test_startup_preserves_family_receipts_without_assuming_original_content(
    migration_engine: Engine,
) -> None:
    with migration_engine.begin() as conn:
        conn.execute(
            text("""
            CREATE TABLE family_creations (
                family_id INTEGER NOT NULL, resource VARCHAR(7) NOT NULL,
                submission_id VARCHAR(64) NOT NULL, created_id INTEGER,
                PRIMARY KEY (family_id, resource, submission_id)
            )""")
        )
        conn.execute(text("INSERT INTO family_creations VALUES (1, 'task', 'old', 3)"))
    create_db_and_tables()
    with migration_engine.begin() as conn:
        assert conn.execute(
            text("SELECT created_id, original_digest FROM family_creations")
        ).one() == (3, None)
        conn.execute(text("INSERT INTO family_creations VALUES (1, 'member', 'new', 5, 'stored')"))
    create_db_and_tables()
    with migration_engine.connect() as conn:
        rows = conn.execute(
            text("SELECT created_id, original_digest FROM family_creations ORDER BY created_id")
        ).all()
        assert [tuple(row) for row in rows] == [(3, None), (5, "stored")]


def test_startup_restores_query_indexes_on_existing_tables(
    migration_engine: Engine,
) -> None:
    engine = migration_engine
    create_db_and_tables()
    expected = {
        "tasks": {"ix_tasks_family_active_time": ["family_id", "is_active", "created_at", "id"]},
        "task_completions": {
            "ix_completion_task_status_time": ["task_id", "status", "created_at", "member_id"],
            "ix_completion_member_time": ["member_id", "created_at", "id"],
            "ix_completion_missing_snapshot": ["task_id"],
        },
        "pets": {"ix_pets_family_owner_time": ["family_id", "owner_id", "created_at", "id"]},
        "journey": {
            "ix_journey_user_page": ["user_id", "id"],
            "ix_journey_user_story": ["user_id", "story"],
            "ix_journey_discoveries": ["user_id", "story", "id"],
        },
    }
    with engine.begin() as conn:
        for indexes in expected.values():
            for name in indexes:
                conn.exec_driver_sql(f"DROP INDEX {name}")
    create_db_and_tables()
    create_db_and_tables()
    with engine.connect() as conn:
        for table, indexes in expected.items():
            actual = {i["name"]: i["column_names"] for i in inspect(conn).get_indexes(table)}
            for name, columns in indexes.items():
                assert actual[name] == columns
        partial = next(
            i
            for i in inspect(conn).get_indexes("task_completions")
            if i["name"] == "ix_completion_missing_snapshot"
        )
        condition = str(partial["dialect_options"][f"{engine.dialect.name}_where"]).lower()
        assert "title_snapshot is null" in condition and "points_snapshot is null" in condition


def test_migrate_sqlite_legacy_tables_drops_removed_task_columns(tmp_path: Path) -> None:
    db_path = tmp_path / "legacy_tasks.db"
    engine = create_engine(f"sqlite:///{db_path}")

    with engine.begin() as connection:
        connection.execute(text("CREATE TABLE families (id INTEGER PRIMARY KEY)"))
        connection.execute(text("INSERT INTO families (id) VALUES (7)"))
        connection.execute(
            text(
                """
                CREATE TABLE tasks (
                    id INTEGER NOT NULL,
                    title VARCHAR(200) NOT NULL,
                    description VARCHAR(1000),
                    points INTEGER NOT NULL,
                    task_type VARCHAR NOT NULL,
                    time_limit_minutes INTEGER,
                    family_id INTEGER NOT NULL,
                    is_active BOOLEAN NOT NULL,
                    created_at DATETIME NOT NULL,
                    icon VARCHAR(64) NOT NULL DEFAULT 'sparkles',
                    PRIMARY KEY (id)
                )
                """
            )
        )
        connection.execute(
            text(
                """
                INSERT INTO tasks (
                    id,
                    title,
                    description,
                    points,
                    task_type,
                    time_limit_minutes,
                    family_id,
                    is_active,
                    created_at,
                    icon
                )
                VALUES (
                    1,
                    'Water plants',
                    'Legacy note',
                    10,
                    'daily',
                    NULL,
                    7,
                    1,
                    '2026-05-18 10:00:00',
                    'sparkles'
                )
                """
            )
        )

    migrate_sqlite_legacy_tables(engine)

    with engine.begin() as connection:
        columns = {row[1] for row in connection.execute(text("PRAGMA table_info(tasks)")).all()}
        assert columns == {"id", "title", "points", "family_id", "is_active", "created_at"}
        row = connection.execute(text("SELECT * FROM tasks WHERE id = 1")).mappings().one()
        assert row["title"] == "Water plants"
        assert row["points"] == 10
        assert row["family_id"] == 7
        assert row["is_active"] == 1

        connection.execute(
            text(
                """
                INSERT INTO tasks (title, points, family_id, is_active, created_at)
                VALUES ('Read book', 20, 7, 1, '2026-05-18 11:00:00')
                """
            )
        )
        created = (
            connection.execute(text("SELECT title, points FROM tasks WHERE title = 'Read book'"))
            .mappings()
            .one()
        )
        assert created["points"] == 20


def test_migrate_sqlite_legacy_tables_drops_removed_pet_columns(tmp_path: Path) -> None:
    db_path = tmp_path / "legacy_pets.db"
    engine = create_engine(f"sqlite:///{db_path}")

    with engine.begin() as connection:
        connection.execute(text("CREATE TABLE families (id INTEGER PRIMARY KEY)"))
        connection.execute(
            text(
                """
                CREATE TABLE users (
                    id INTEGER NOT NULL,
                    nickname VARCHAR(50) NOT NULL,
                    PRIMARY KEY (id)
                )
                """
            )
        )
        connection.execute(text("INSERT INTO families (id) VALUES (7)"))
        connection.execute(text("INSERT INTO users (id, nickname) VALUES (3, 'Ming')"))
        connection.execute(
            text(
                """
                CREATE TABLE pets (
                    id INTEGER NOT NULL,
                    name VARCHAR(50) NOT NULL,
                    pet_type VARCHAR(50) NOT NULL,
                    pet_form VARCHAR NOT NULL,
                    level INTEGER NOT NULL,
                    experience INTEGER NOT NULL,
                    image_url VARCHAR,
                    owner_id INTEGER NOT NULL,
                    family_id INTEGER NOT NULL,
                    created_at DATETIME NOT NULL,
                    PRIMARY KEY (id)
                )
                """
            )
        )
        connection.execute(
            text(
                """
                INSERT INTO pets (
                    id,
                    name,
                    pet_type,
                    pet_form,
                    level,
                    experience,
                    image_url,
                    owner_id,
                    family_id,
                    created_at
                )
                VALUES (
                    1,
                    'Mimi',
                    'cat',
                    'baby',
                    2,
                    30,
                    NULL,
                    3,
                    7,
                    '2026-05-18 10:00:00'
                )
                """
            )
        )

    migrate_sqlite_legacy_tables(engine)

    with engine.begin() as connection:
        columns = {row[1] for row in connection.execute(text("PRAGMA table_info(pets)")).all()}
        assert columns == {
            "id",
            "name",
            "pet_type",
            "level",
            "experience",
            "owner_id",
            "family_id",
            "created_at",
        }
        row = connection.execute(text("SELECT * FROM pets WHERE id = 1")).mappings().one()
        assert row["name"] == "Mimi"
        assert row["pet_type"] == "cat"
        assert row["level"] == 2
        assert row["experience"] == 30
        assert row["owner_id"] == 3
        assert row["family_id"] == 7

        connection.execute(
            text(
                """
                INSERT INTO pets (
                    name,
                    pet_type,
                    level,
                    experience,
                    owner_id,
                    family_id,
                    created_at
                )
                VALUES ('Bunny', 'rabbit', 1, 0, 3, 7, '2026-05-18 11:00:00')
                """
            )
        )
        created = (
            connection.execute(text("SELECT name, pet_type FROM pets WHERE name = 'Bunny'"))
            .mappings()
            .one()
        )
        assert created["pet_type"] == "rabbit"


def test_migrate_sqlite_legacy_tables_drops_removed_user_password_hash(tmp_path: Path) -> None:
    db_path = tmp_path / "legacy_users.db"
    engine = create_engine(f"sqlite:///{db_path}")

    with engine.begin() as connection:
        connection.execute(text("CREATE TABLE families (id INTEGER PRIMARY KEY)"))
        connection.execute(text("INSERT INTO families (id) VALUES (7)"))
        connection.execute(
            text(
                """
                CREATE TABLE users (
                    id INTEGER NOT NULL,
                    phone VARCHAR,
                    password_hash VARCHAR,
                    nickname VARCHAR(50) NOT NULL,
                    role VARCHAR NOT NULL,
                    avatar_url VARCHAR,
                    points INTEGER NOT NULL,
                    family_id INTEGER,
                    created_at DATETIME NOT NULL,
                    PRIMARY KEY (id)
                )
                """
            )
        )
        connection.execute(
            text(
                """
                INSERT INTO users (
                    id,
                    phone,
                    password_hash,
                    nickname,
                    role,
                    avatar_url,
                    points,
                    family_id,
                    created_at
                )
                VALUES (
                    1,
                    '13800000001',
                    'legacy-hash',
                    'Admin',
                    'admin',
                    NULL,
                    8,
                    7,
                    '2026-05-18 10:00:00'
                )
                """
            )
        )

    migrate_sqlite_legacy_tables(engine)

    with engine.begin() as connection:
        columns = {row[1] for row in connection.execute(text("PRAGMA table_info(users)")).all()}
        assert columns == {
            "id",
            "public_id",
            "phone",
            "apple_sub",
            "email",
            "nickname",
            "role",
            "avatar_url",
            "points",
            "family_id",
            "created_at",
        }
        row = connection.execute(text("SELECT * FROM users WHERE id = 1")).mappings().one()
        assert row["phone"] == "13800000001"
        assert row["apple_sub"] is None
        assert row["email"] is None
        assert row["nickname"] == "Admin"
        assert row["role"] == "admin"
        assert row["points"] == 8
        assert row["family_id"] == 7
        assert row["public_id"] is not None
        assert len(str(row["public_id"])) == 6

        connection.execute(
            text(
                """
                INSERT INTO users (public_id, phone, nickname, role, points, created_at)
                VALUES ('ABC234', '13800000002', 'Parent', 'admin', 0, '2026-05-18 11:00:00')
                """
            )
        )
        created = (
            connection.execute(
                text("SELECT phone, nickname, public_id FROM users WHERE phone = '13800000002'")
            )
            .mappings()
            .one()
        )
        assert created["nickname"] == "Parent"
        assert created["public_id"] == "ABC234"


def test_startup_backfills_partial_legacy_public_ids_and_keeps_existing_ids(
    migration_engine: Engine, monkeypatch: pytest.MonkeyPatch
) -> None:
    engine = migration_engine
    with engine.begin() as conn:
        conn.exec_driver_sql(
            "CREATE TABLE users (id INTEGER PRIMARY KEY, public_id TEXT, nickname TEXT)"
        )
        conn.exec_driver_sql(
            "INSERT INTO users VALUES (1, 'ABCD23', '甲'), (2, NULL, '乙'), (3, '', '丙')"
        )
    candidates = iter(["ABCD23", "NEW234", "NEW234", "NEW345"])
    monkeypatch.setattr("app.core.database.generate_public_id", lambda: next(candidates))
    create_db_and_tables()
    create_db_and_tables()
    with engine.connect() as conn:
        ids = conn.exec_driver_sql("SELECT public_id FROM users ORDER BY id").scalars().all()
    assert ids[0] == "ABCD23"
    assert len(set(ids)) == 3 and all(len(value) == 6 for value in ids)


def test_concurrent_startup_creates_one_schema(migration_engine: Engine) -> None:
    engine = migration_engine
    start = Barrier(4)

    def boot() -> None:
        start.wait(timeout=10)
        create_db_and_tables()

    with ThreadPoolExecutor(max_workers=4) as workers:
        jobs = [workers.submit(boot) for _ in range(4)]
        for job in jobs:
            job.result(timeout=30)
    assert "task_completions" in inspect(engine).get_table_names()


def test_legacy_companion_identity_survives_restart_and_is_new_for_each_adoption(
    migration_engine: Engine,
) -> None:
    engine = migration_engine
    with engine.begin() as conn:
        conn.exec_driver_sql("CREATE TABLE companion (user_id INTEGER PRIMARY KEY)")
        conn.exec_driver_sql("INSERT INTO companion VALUES (1), (2)")
    create_db_and_tables()
    with engine.begin() as conn:
        ids = (
            conn.exec_driver_sql("SELECT companion_id FROM companion ORDER BY user_id")
            .scalars()
            .all()
        )
        conn.exec_driver_sql("INSERT INTO companion (user_id) VALUES (3)")
    create_db_and_tables()
    with engine.connect() as conn:
        current = (
            conn.exec_driver_sql("SELECT companion_id FROM companion ORDER BY user_id")
            .scalars()
            .all()
        )
    assert current[:2] == ids
    assert len(set(current)) == 3 and all(len(value) == 32 for value in current)


def test_old_personal_trips_and_completed_one_time_goals_survive_upgrade(
    migration_engine: Engine,
) -> None:
    engine = migration_engine
    with engine.begin() as conn:
        conn.exec_driver_sql(
            "CREATE TABLE dailygoal (id INTEGER PRIMARY KEY, user_id INTEGER, weekdays TEXT)"
        )
        conn.exec_driver_sql("CREATE TABLE checkin (goal_id INTEGER, day DATE)")
        conn.exec_driver_sql(
            "CREATE TABLE journey (id INTEGER PRIMARY KEY, user_id INTEGER, story INTEGER, answer INTEGER)"
        )
        conn.exec_driver_sql("CREATE TABLE companion (user_id INTEGER PRIMARY KEY)")
        conn.exec_driver_sql("INSERT INTO companion VALUES (1)")
        conn.exec_driver_sql("INSERT INTO dailygoal VALUES (1,1,''),(2,1,'1234567'),(3,1,'')")
        conn.exec_driver_sql("INSERT INTO checkin VALUES (1,'2026-11-25'),(2,'2026-11-25')")
        conn.exec_driver_sql(
            "INSERT INTO journey VALUES (4,1,3,1),(5,1,3,0),(6,2,3,0),(7,1,2,NULL)"
        )
    create_db_and_tables()
    create_db_and_tables()
    with engine.connect() as conn:
        assert conn.exec_driver_sql(
            "SELECT finished FROM dailygoal ORDER BY id"
        ).scalars().all() == [1, 0, 0]
        assert (
            conn.exec_driver_sql("SELECT journal_key FROM companion WHERE user_id=1").scalar_one()
            is None
        )
        journeys = conn.exec_driver_sql(
            "SELECT answer,read_on,new_keepsake FROM journey ORDER BY id"
        )
        assert [tuple(row) for row in journeys] == [
            (1, None, 1),
            (0, None, 0),
            (0, None, 1),
            (None, None, None),
        ]


def test_failed_legacy_rebuild_keeps_original_rows_and_foreign_keys(tmp_path: Path) -> None:
    engine = create_engine(f"sqlite:///{tmp_path / 'rollback.db'}")
    with engine.begin() as conn:
        conn.exec_driver_sql("PRAGMA foreign_keys=ON")
        conn.exec_driver_sql(
            "CREATE TABLE users(id INTEGER PRIMARY KEY, phone TEXT, password_hash TEXT)"
        )
        conn.exec_driver_sql(
            "INSERT INTO users VALUES (1,'duplicate','old'),(2,'duplicate','older')"
        )
    with pytest.raises(IntegrityError):
        migrate_sqlite_legacy_tables(engine)
    with engine.connect() as conn:
        assert conn.exec_driver_sql("PRAGMA foreign_keys").scalar_one() == 1
        assert inspect(conn).get_table_names() == ["users"]
        assert conn.exec_driver_sql(
            "SELECT password_hash FROM users ORDER BY id"
        ).scalars().all() == ["old", "older"]
    engine.dispose()
