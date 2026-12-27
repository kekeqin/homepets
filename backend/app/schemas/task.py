from pydantic import BaseModel, Field

from app.schemas.common import DatabaseId, NonBlankText, UtcTimestamp


class TaskCreate(BaseModel):
    title: NonBlankText = Field(max_length=200)
    points: int = Field(default=10, ge=-1000, le=1000)


class TaskUpdate(BaseModel):
    title: NonBlankText | None = Field(default=None, max_length=200)
    points: int | None = Field(default=None, ge=-1000, le=1000)


class TaskResponse(BaseModel):
    id: int
    title: str
    points: int
    family_id: int
    is_active: bool
    created_at: UtcTimestamp


class TaskListItemResponse(TaskResponse):
    completed_today: bool = False
    completed_this_week: bool = False
    status: str = "pending"


class CompletionSubmit(BaseModel):
    member_id: DatabaseId | None = None
    submission_id: str | None = Field(
        default=None, max_length=64, pattern=r"^[^\x00]*[^\s\x00][^\x00]*$"
    )


class CompletionResponse(BaseModel):
    id: int
    task_id: int
    member_id: int
    status: str
    created_at: UtcTimestamp
    reviewed_at: UtcTimestamp | None
    task_title: str | None = None
    task_points: int = 0
    task_is_active: bool | None = None
    member_nickname: str | None = None
