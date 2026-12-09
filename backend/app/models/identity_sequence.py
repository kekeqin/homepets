"""Keep externally referenced SQLite record IDs from being recycled after erasure."""

from sqlalchemy import Connection, event
from sqlalchemy.orm import Mapper
from sqlmodel import Field, SQLModel

from app.models.family import Family
from app.models.personal import DailyGoal, Journey, MoodEntry
from app.models.user import User


class IdentitySequence(SQLModel, table=True):
    name: str = Field(primary_key=True)
    last_id: int


def reserve_existing_ids(connection: Connection, name: str) -> None:
    """Seed the SQLite counters from existing rows, including pre-upgrade databases."""
    if connection.dialect.name == "sqlite":
        if name not in {"users", "families", "dailygoal", "journey", "moodentry"}:
            raise ValueError("Unknown identity table")
        connection.exec_driver_sql(
            f"INSERT INTO identitysequence (name, last_id) "
            f"VALUES (?, (SELECT coalesce(max(id), 0) FROM {name})) "
            "ON CONFLICT(name) DO UPDATE SET last_id=max(last_id, excluded.last_id)",
            (name,),
        )


@event.listens_for(User, "before_insert")
@event.listens_for(Family, "before_insert")
@event.listens_for(DailyGoal, "before_insert")
@event.listens_for(Journey, "before_insert")
@event.listens_for(MoodEntry, "before_insert")
def allocate_identity(
    mapper: Mapper[User | Family | DailyGoal | Journey | MoodEntry],
    connection: Connection,
    target: User | Family | DailyGoal | Journey | MoodEntry,
) -> None:
    """PostgreSQL uses native sequences. SQLite serializes the counter before insertion."""
    if connection.dialect.name != "sqlite" or target.id is not None:
        return
    name = mapper.tables[0].name
    reserve_existing_ids(connection, name)
    target.id = connection.exec_driver_sql(
        "UPDATE identitysequence SET last_id=last_id+1 WHERE name=? RETURNING last_id", (name,)
    ).scalar_one()
