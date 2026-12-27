from pydantic import BaseModel, Field

from app.schemas.common import DatabaseText, NonBlankText


class UserUpdate(BaseModel):
    nickname: NonBlankText | None = Field(default=None, max_length=50)
    avatar_url: DatabaseText | None = None
