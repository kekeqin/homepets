from collections.abc import Generator
from contextlib import contextmanager
from typing import Any
from uuid import uuid4

from sqlalchemy import ColumnElement, Connection, Engine, MetaData, inspect, text, update
from sqlalchemy.orm import Mapped
from sqlalchemy.schema import CreateIndex, CreateTable
from sqlmodel import Session, SQLModel, create_engine, select

import app.models  # noqa: F401
from app.core.config import settings
from app.services.user_public_id import generate_public_id

engine_options: dict[str, object] = {}
if settings.database_url.startswith("sqlite"):
    engine_options["connect_args"] = {"check_same_thread": False}

engine = create_engine(
    settings.database_url, echo=settings.DEBUG, hide_parameters=True, **engine_options
)


@contextmanager
def _schema_transaction(db_engine: Engine) -> Generator[Connection, None, None]:
    """Serialize schema discovery and DDL before workers start serving requests."""
    if db_engine.dialect.name != "sqlite":
        with db_engine.begin() as conn:
            if db_engine.dialect.name == "postgresql":
                conn.execute(text("SELECT pg_advisory_xact_lock(58927315)"))
            yield conn
        return

    with db_engine.connect() as conn:
        foreign_keys = conn.exec_driver_sql("PRAGMA foreign_keys").scalar_one()
        conn.exec_driver_sql("PRAGMA foreign_keys=OFF")
        try:
            conn.exec_driver_sql("BEGIN IMMEDIATE")
            yield conn
            conn.commit()
        finally:
            conn.rollback()
            conn.exec_driver_sql(f"PRAGMA foreign_keys={int(foreign_keys)}")


def create_db_and_tables() -> None:
    with _schema_transaction(engine) as conn:
        SQLModel.metadata.create_all(conn)
        if conn.dialect.name == "sqlite":
            _upgrade_sqlite(conn)
        elif conn.dialect.name == "postgresql":
            _upgrade_postgres_family(conn)
        _ensure_public_ids(conn)
        _ensure_completion_snapshots(conn)
        _ensure_family_receipt_digests(conn)
        _upgrade_personal_progress(conn)
        _ensure_query_indexes(conn)


def _ensure_query_indexes(conn: Connection) -> None:
    """Restore query and idempotency indexes after adding their legacy columns."""
    for table in SQLModel.metadata.tables.values():
        for index in table.indexes:
            if len(index.columns) > 1 or index.name == "ix_completion_missing_snapshot":
                conn.execute(CreateIndex(index, if_not_exists=True))


def _fill_public_ids(conn: Connection) -> None:
    missing = (
        conn.exec_driver_sql("SELECT id FROM users WHERE public_id IS NULL OR public_id = ''")
        .scalars()
        .all()
    )
    if not missing:
        return
    occupied = set(
        conn.exec_driver_sql(
            "SELECT public_id FROM users WHERE public_id IS NOT NULL AND public_id <> ''"
        ).scalars()
    )
    replacements = []
    for uid in missing:
        public = generate_public_id()
        while public in occupied:
            public = generate_public_id()
        occupied.add(public)
        replacements.append({"id": uid, "public": public})
    conn.execute(text("UPDATE users SET public_id=:public WHERE id=:id"), replacements)


def _ensure_public_ids(conn: Connection) -> None:
    cols = {c["name"]: c for c in inspect(conn).get_columns("users")}
    if "public_id" not in cols:
        conn.exec_driver_sql("ALTER TABLE users ADD COLUMN public_id VARCHAR(6)")
    _fill_public_ids(conn)
    if conn.dialect.name == "postgresql" and (
        "public_id" not in cols or cols["public_id"]["nullable"]
    ):
        conn.exec_driver_sql("ALTER TABLE users ALTER COLUMN public_id SET NOT NULL")
    conn.exec_driver_sql(
        "CREATE UNIQUE INDEX IF NOT EXISTS ix_users_public_id ON users (public_id)"
    )


def _upgrade_postgres_family(conn: Connection) -> None:
    """Keep legacy records and let current writers omit retired required fields."""
    cols = {c["name"] for c in inspect(conn).get_columns("users")}
    for name in ("apple_sub", "email"):
        if name not in cols:
            conn.exec_driver_sql(f"ALTER TABLE users ADD COLUMN {name} VARCHAR")
    conn.exec_driver_sql(
        "CREATE UNIQUE INDEX IF NOT EXISTS ix_users_apple_sub ON users (apple_sub)"
    )
    conn.exec_driver_sql("CREATE INDEX IF NOT EXISTS ix_users_email ON users (email)")
    for table, defaults in (
        ("tasks", {"task_type": "daily", "icon": "sparkles"}),
        ("pets", {"pet_form": "pet"}),
    ):
        for col in inspect(conn).get_columns(table):
            name = col["name"]
            if name in defaults and not col["nullable"] and col["default"] is None:
                conn.exec_driver_sql(
                    f"ALTER TABLE {table} ALTER COLUMN {name} SET DEFAULT '{defaults[name]}'"
                )


def _ensure_completion_snapshots(conn: Connection) -> None:
    columns = {c["name"] for c in inspect(conn).get_columns("task_completions")}
    for name, kind in (
        ("submission_id", "VARCHAR(64)"),
        ("title_snapshot", "VARCHAR(200)"),
        ("points_snapshot", "INTEGER"),
    ):
        if name not in columns:
            conn.exec_driver_sql(f"ALTER TABLE task_completions ADD COLUMN {name} {kind}")


def _ensure_family_receipt_digests(conn: Connection) -> None:
    """Keep old submission IDs reserved. Edits make original request data unknowable."""
    columns = {c["name"] for c in inspect(conn).get_columns("family_creations")}
    if "original_digest" not in columns:
        conn.exec_driver_sql("ALTER TABLE family_creations ADD COLUMN original_digest VARCHAR(64)")


def _upgrade_personal_progress(conn: Connection) -> None:
    """Preserve existing goals and stories when adding later scheduling and reading states."""
    columns = {c["name"] for c in inspect(conn).get_columns("dailygoal")}
    for name, kind in (
        ("skipped_day", "DATE"),
        ("deferred_until", "DATE"),
        ("paused", "BOOLEAN NOT NULL DEFAULT FALSE"),
        ("finished", "BOOLEAN NOT NULL DEFAULT FALSE"),
        ("submission_id", "VARCHAR(32)"),
    ):
        if name not in columns:
            conn.exec_driver_sql(f"ALTER TABLE dailygoal ADD COLUMN {name} {kind}")
    if "finished" not in columns:
        conn.exec_driver_sql(
            "UPDATE dailygoal SET finished=TRUE WHERE weekdays='' "
            "AND EXISTS (SELECT 1 FROM checkin WHERE checkin.goal_id=dailygoal.id)"
        )
    companion_cols = {c["name"]: c for c in inspect(conn).get_columns("companion")}
    if "companion_id" not in companion_cols:
        if conn.dialect.name == "postgresql":
            conn.exec_driver_sql(
                "ALTER TABLE companion ADD COLUMN companion_id VARCHAR(32) NOT NULL "
                "DEFAULT replace(gen_random_uuid()::text, '-', '')"
            )
        else:
            conn.exec_driver_sql(
                "ALTER TABLE companion ADD COLUMN companion_id VARCHAR(32) NOT NULL DEFAULT ''"
            )
            conn.exec_driver_sql("UPDATE companion SET companion_id=lower(hex(randomblob(16)))")
    # Older application instances can still create pets during rollout or rollback.
    if conn.dialect.name == "sqlite":
        conn.exec_driver_sql(
            "CREATE TRIGGER IF NOT EXISTS companion_fill_identity AFTER INSERT ON companion "
            "WHEN NEW.companion_id = '' BEGIN "
            "UPDATE companion SET companion_id=lower(hex(randomblob(16))) "
            "WHERE user_id=NEW.user_id; END"
        )
    elif (
        conn.dialect.name == "postgresql"
        and "companion_id" in companion_cols
        and "gen_random_uuid" not in str(companion_cols["companion_id"]["default"])
    ):
        conn.exec_driver_sql(
            "ALTER TABLE companion ALTER COLUMN companion_id SET DEFAULT "
            "replace(gen_random_uuid()::text, '-', '')"
        )
    if "journal_key" not in companion_cols:
        conn.exec_driver_sql("ALTER TABLE companion ADD COLUMN journal_key VARCHAR(32)")
    trip_columns = {c["name"] for c in inspect(conn).get_columns("journey")}
    if "read_on" not in trip_columns:
        conn.exec_driver_sql("ALTER TABLE journey ADD COLUMN read_on DATE")
    if "new_keepsake" not in trip_columns:
        conn.exec_driver_sql("ALTER TABLE journey ADD COLUMN new_keepsake BOOLEAN")
        # Older releases linked each keepsake to the earliest already answered trip.
        conn.exec_driver_sql(
            "UPDATE journey SET new_keepsake = id IN (SELECT MIN(id) FROM journey "
            "WHERE answer IS NOT NULL GROUP BY user_id, story) WHERE answer IS NOT NULL"
        )


def migrate_sqlite_legacy_tables(db_engine: Engine) -> None:
    """Upgrade family tables in an older local database."""
    if db_engine.dialect.name == "sqlite":
        with _schema_transaction(db_engine) as conn:
            _upgrade_sqlite(conn)


def _upgrade_sqlite(conn: Connection) -> None:
    """Rebuild only legacy shapes. Keep schema, constraints and indexes in the ORM."""
    _rebuild_legacy(
        conn,
        "users",
        {"password_hash"},
        {"nickname": "'我'", "role": "'admin'", "points": "0"},
    )
    _rebuild_legacy(
        conn,
        "tasks",
        {"description", "task_type", "time_limit_minutes", "icon"},
        {"title": "''", "points": "10", "family_id": "0", "is_active": "1"},
    )
    _rebuild_legacy(
        conn,
        "pets",
        {"pet_form", "image_url"},
        {
            "name": "'Pet'",
            "pet_type": "'cat'",
            "level": "1",
            "experience": "0",
            "owner_id": "0",
            "family_id": "0",
        },
    )


def _rebuild_legacy(
    conn: Connection, name: str, retired: set[str], defaults: dict[str, str]
) -> None:
    table = SQLModel.metadata.tables[name]
    columns = {row[1] for row in conn.exec_driver_sql(f"PRAGMA table_info({name})")}
    if not columns or (not retired & columns and columns.issuperset(table.columns.keys())):
        return
    if name == "users":
        if "public_id" not in columns:
            conn.exec_driver_sql("ALTER TABLE users ADD COLUMN public_id VARCHAR(6)")
            columns.add("public_id")
        _fill_public_ids(conn)

    # Use a separate metadata object to resolve references without mutating
    # the application's live table definitions. Build indexes after the rename.
    metadata = MetaData()
    for fk in table.foreign_keys:
        fk.column.table.to_metadata(metadata)
    temporary = f"{name}_migration_{uuid4().hex}"
    conn.execute(CreateTable(table.to_metadata(metadata, name=temporary)))

    defaults["created_at"] = "CURRENT_TIMESTAMP"
    expressions = []
    for column in table.columns:
        key = column.name
        if key not in columns:
            expressions.append(defaults.get(key, "NULL"))
        elif key in defaults:
            expressions.append(f"COALESCE({key}, {defaults[key]})")
        else:
            expressions.append(key)
    conn.exec_driver_sql(
        f"INSERT INTO {temporary} ({', '.join(table.columns.keys())}) "
        f"SELECT {', '.join(expressions)} FROM {name}"
    )
    conn.exec_driver_sql(f"DROP TABLE {name}")
    conn.exec_driver_sql(f"ALTER TABLE {temporary} RENAME TO {name}")
    for index in table.indexes:
        index.create(conn)


def get_session() -> Generator[Session, None, None]:
    with Session(engine) as session:
        yield session


def commit_snapshot[T: SQLModel](db: Session, row: T) -> T:
    """Keep the assigned ID and result intact if another device edits it after commit."""
    db.add(row)
    db.flush()
    db.expunge(row)
    db.commit()
    return row


def lock_row[T: SQLModel](
    db: Session, model: type[T], *conditions: ColumnElement[bool], sqlite_column: Mapped[Any]
) -> T | None:
    """Reload one row after waiting for its lock, including objects already in the session."""
    if db.get_bind().dialect.name == "sqlite":
        # SQLite ignores FOR UPDATE. Acquire the writer lock before reading.
        row: T | None = db.execute(
            update(model)
            .where(*conditions)
            .values({sqlite_column: sqlite_column})
            .returning(model)
            .execution_options(populate_existing=True)
        ).scalar_one_or_none()
        return row
    return db.exec(
        select(model).where(*conditions).with_for_update().execution_options(populate_existing=True)
    ).one_or_none()
