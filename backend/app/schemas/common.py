"""Shared constraints for API values persisted in PostgreSQL and SQLite."""

from datetime import datetime
from typing import Annotated

from pydantic import AfterValidator, Field, StringConstraints

from app.core.time import as_utc

UtcTimestamp = Annotated[datetime, AfterValidator(as_utc)]
DatabaseId = Annotated[int, Field(ge=1, le=2_147_483_647)]
SubmissionId = Annotated[str, Field(max_length=64, pattern=r"^[^\x00]*[^\s\x00][^\x00]*$")]
DatabaseText = Annotated[str, StringConstraints(pattern=r"^[^\x00]*$")]
NonBlankText = Annotated[
    str, StringConstraints(strip_whitespace=True, min_length=1, pattern=r"^[^\x00]+$")
]
