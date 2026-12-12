from collections.abc import Generator
from contextlib import contextmanager

from sqlalchemy import Connection, Engine, inspect, text
from sqlalchemy.schema import CreateIndex
from sqlmodel import Session, SQLModel, create_engine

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
        _upgrade_personal_progress(conn)
        _ensure_query_indexes(conn)


def _ensure_query_indexes(conn: Connection) -> None:
    """Backfill compound lookup indexes on existing tables after legacy column upgrades."""
    for table_name in ("tasks", "task_completions", "pets", "journey"):
        table = SQLModel.metadata.tables[table_name]
        for index in table.indexes:
            if not index.unique and len(index.columns) > 1:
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
    conn.exec_driver_sql(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_completion_submission "
        "ON task_completions (member_id, task_id, submission_id)"
    )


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
    conn.exec_driver_sql(
        "CREATE UNIQUE INDEX IF NOT EXISTS uq_dailygoal_submission ON dailygoal (user_id, submission_id)"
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
    _migrate_sqlite_legacy_user_table(conn)
    _migrate_sqlite_legacy_task_table(conn)
    _migrate_sqlite_legacy_pet_table(conn)


def _migrate_sqlite_legacy_user_table(connection: Connection) -> None:
    expected_columns = set(SQLModel.metadata.tables["users"].columns.keys())
    rows = connection.execute(text("PRAGMA table_info(users)")).mappings().all()
    if not rows:
        return

    actual_columns = {str(row["name"]) for row in rows}
    if actual_columns == expected_columns:
        return

    removed_columns = actual_columns - expected_columns
    missing_columns = expected_columns - actual_columns
    legacy_columns = {"password_hash"}
    if not (removed_columns & legacy_columns or missing_columns):
        return

    if "public_id" not in actual_columns:
        connection.exec_driver_sql("ALTER TABLE users ADD COLUMN public_id VARCHAR(6)")
    _fill_public_ids(connection)

    connection.exec_driver_sql("DROP TABLE IF EXISTS users_schema_migration_new")
    connection.exec_driver_sql(
        """
        CREATE TABLE users_schema_migration_new (
            id INTEGER NOT NULL,
            public_id VARCHAR(6) NOT NULL,
            phone VARCHAR,
            apple_sub VARCHAR,
            email VARCHAR,
            nickname VARCHAR(50) NOT NULL,
            role VARCHAR NOT NULL,
            avatar_url VARCHAR,
            points INTEGER NOT NULL,
            family_id INTEGER,
            created_at DATETIME NOT NULL,
            PRIMARY KEY (id),
            FOREIGN KEY(family_id) REFERENCES families (id)
        )
        """
    )

    id_expr = "id" if "id" in actual_columns else "NULL"
    phone_expr = "phone" if "phone" in actual_columns else "NULL"
    apple_sub_expr = "apple_sub" if "apple_sub" in actual_columns else "NULL"
    email_expr = "email" if "email" in actual_columns else "NULL"
    nickname_expr = _sqlite_column_or_default(actual_columns, "nickname", "'我'")
    role_expr = _sqlite_column_or_default(actual_columns, "role", "'admin'")
    avatar_url_expr = "avatar_url" if "avatar_url" in actual_columns else "NULL"
    points_expr = _sqlite_column_or_default(actual_columns, "points", "0")
    family_id_expr = "family_id" if "family_id" in actual_columns else "NULL"
    created_at_expr = _sqlite_column_or_default(
        actual_columns,
        "created_at",
        "CURRENT_TIMESTAMP",
    )

    connection.exec_driver_sql(
        f"""
        INSERT INTO users_schema_migration_new (
            id,
            public_id,
            phone,
            apple_sub,
            email,
            nickname,
            role,
            avatar_url,
            points,
            family_id,
            created_at
        )
        SELECT
            {id_expr},
            public_id,
            {phone_expr},
            {apple_sub_expr},
            {email_expr},
            {nickname_expr},
            {role_expr},
            {avatar_url_expr},
            {points_expr},
            {family_id_expr},
            {created_at_expr}
        FROM users
        """
    )
    connection.exec_driver_sql("DROP TABLE users")
    connection.exec_driver_sql("ALTER TABLE users_schema_migration_new RENAME TO users")
    connection.exec_driver_sql(
        "CREATE UNIQUE INDEX IF NOT EXISTS ix_users_public_id ON users (public_id)"
    )
    connection.exec_driver_sql("CREATE UNIQUE INDEX IF NOT EXISTS ix_users_phone ON users (phone)")
    connection.exec_driver_sql(
        "CREATE UNIQUE INDEX IF NOT EXISTS ix_users_apple_sub ON users (apple_sub)"
    )
    connection.exec_driver_sql("CREATE INDEX IF NOT EXISTS ix_users_email ON users (email)")
    connection.exec_driver_sql("CREATE INDEX IF NOT EXISTS ix_users_family_id ON users (family_id)")


def _migrate_sqlite_legacy_task_table(connection: Connection) -> None:
    expected_columns = set(SQLModel.metadata.tables["tasks"].columns.keys())
    rows = connection.execute(text("PRAGMA table_info(tasks)")).mappings().all()
    if not rows:
        return

    actual_columns = {str(row["name"]) for row in rows}
    if actual_columns == expected_columns:
        return

    removed_columns = actual_columns - expected_columns
    missing_columns = expected_columns - actual_columns
    legacy_columns = {"description", "task_type", "time_limit_minutes", "icon"}
    if not (removed_columns & legacy_columns or missing_columns):
        return

    connection.exec_driver_sql("DROP TABLE IF EXISTS tasks_schema_migration_new")
    connection.exec_driver_sql(
        """
        CREATE TABLE tasks_schema_migration_new (
            id INTEGER NOT NULL,
            title VARCHAR(200) NOT NULL,
            points INTEGER NOT NULL,
            family_id INTEGER NOT NULL,
            is_active BOOLEAN NOT NULL,
            created_at DATETIME NOT NULL,
            PRIMARY KEY (id),
            FOREIGN KEY(family_id) REFERENCES families (id)
        )
        """
    )

    title_expr = _sqlite_column_or_default(actual_columns, "title", "''")
    points_expr = _sqlite_column_or_default(actual_columns, "points", "10")
    family_id_expr = _sqlite_column_or_default(actual_columns, "family_id", "0")
    is_active_expr = _sqlite_column_or_default(actual_columns, "is_active", "1")
    created_at_expr = _sqlite_column_or_default(
        actual_columns,
        "created_at",
        "CURRENT_TIMESTAMP",
    )
    id_expr = "id" if "id" in actual_columns else "NULL"

    connection.exec_driver_sql(
        f"""
        INSERT INTO tasks_schema_migration_new (
            id,
            title,
            points,
            family_id,
            is_active,
            created_at
        )
        SELECT
            {id_expr},
            {title_expr},
            {points_expr},
            {family_id_expr},
            {is_active_expr},
            {created_at_expr}
        FROM tasks
        """
    )
    connection.exec_driver_sql("DROP TABLE tasks")
    connection.exec_driver_sql("ALTER TABLE tasks_schema_migration_new RENAME TO tasks")
    connection.exec_driver_sql("CREATE INDEX IF NOT EXISTS ix_tasks_family_id ON tasks (family_id)")


def _sqlite_column_or_default(
    actual_columns: set[str],
    column_name: str,
    default_sql: str,
) -> str:
    if column_name not in actual_columns:
        return default_sql
    return f"COALESCE({column_name}, {default_sql})"


def _migrate_sqlite_legacy_pet_table(connection: Connection) -> None:
    expected_columns = set(SQLModel.metadata.tables["pets"].columns.keys())
    rows = connection.execute(text("PRAGMA table_info(pets)")).mappings().all()
    if not rows:
        return

    actual_columns = {str(row["name"]) for row in rows}
    if actual_columns == expected_columns:
        return

    removed_columns = actual_columns - expected_columns
    missing_columns = expected_columns - actual_columns
    legacy_columns = {"pet_form", "image_url"}
    if not (removed_columns & legacy_columns or missing_columns):
        return

    connection.exec_driver_sql("DROP TABLE IF EXISTS pets_schema_migration_new")
    connection.exec_driver_sql(
        """
        CREATE TABLE pets_schema_migration_new (
            id INTEGER NOT NULL,
            name VARCHAR(50) NOT NULL,
            pet_type VARCHAR(50) NOT NULL,
            level INTEGER NOT NULL,
            experience INTEGER NOT NULL,
            owner_id INTEGER NOT NULL,
            family_id INTEGER NOT NULL,
            created_at DATETIME NOT NULL,
            PRIMARY KEY (id),
            FOREIGN KEY(owner_id) REFERENCES users (id),
            FOREIGN KEY(family_id) REFERENCES families (id)
        )
        """
    )

    id_expr = "id" if "id" in actual_columns else "NULL"
    name_expr = _sqlite_column_or_default(actual_columns, "name", "'Pet'")
    pet_type_expr = _sqlite_column_or_default(actual_columns, "pet_type", "'cat'")
    level_expr = _sqlite_column_or_default(actual_columns, "level", "1")
    experience_expr = _sqlite_column_or_default(actual_columns, "experience", "0")
    owner_id_expr = _sqlite_column_or_default(actual_columns, "owner_id", "0")
    family_id_expr = _sqlite_column_or_default(actual_columns, "family_id", "0")
    created_at_expr = _sqlite_column_or_default(
        actual_columns,
        "created_at",
        "CURRENT_TIMESTAMP",
    )

    connection.exec_driver_sql(
        f"""
        INSERT INTO pets_schema_migration_new (
            id,
            name,
            pet_type,
            level,
            experience,
            owner_id,
            family_id,
            created_at
        )
        SELECT
            {id_expr},
            {name_expr},
            {pet_type_expr},
            {level_expr},
            {experience_expr},
            {owner_id_expr},
            {family_id_expr},
            {created_at_expr}
        FROM pets
        """
    )
    connection.exec_driver_sql("DROP TABLE pets")
    connection.exec_driver_sql("ALTER TABLE pets_schema_migration_new RENAME TO pets")
    connection.exec_driver_sql("CREATE INDEX IF NOT EXISTS ix_pets_family_id ON pets (family_id)")
    connection.exec_driver_sql("CREATE INDEX IF NOT EXISTS ix_pets_owner_id ON pets (owner_id)")


def get_session() -> Generator[Session, None, None]:
    with Session(engine) as session:
        yield session
