from datetime import UTC, datetime


def as_utc(value: datetime) -> datetime:
    """Normalize SQLite-naive datetimes and provider datetimes to UTC."""
    if value.tzinfo is None:
        return value.replace(tzinfo=UTC)
    return value.astimezone(UTC)
