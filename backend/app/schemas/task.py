from pydantic import BaseModel, Field

from app.schemas.common import DatabaseId, NonBlankText, SubmissionId, UtcTimestamp


class TaskCreate(BaseModel):
    title: NonBlankText = Field(max_length=200)
    points: int = Field(default=10, ge=-1000, le=1000)
    submission_id: SubmissionId | None = None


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


class RecentCompletion(BaseModel):
    member_id: int
    count: int
    latest_id: int
    expires_at: UtcTimestamp


class TaskListItemResponse(TaskResponse):
    completed_today: bool = False
    completed_this_week: bool = False
    status: str = "pending"
    recent_completions: list[RecentCompletion] = Field(default_factory=list)


class CompletionSubmit(BaseModel):
    member_id: DatabaseId | None = None
    submission_id: SubmissionId | None = None
    # Zero means the user saw no recent check-in. Older clients omit this field.
    expected_recent_id: int | None = Field(default=None, ge=0, le=2_147_483_647)
    expected_title: str | None = Field(default=None, max_length=200)
    expected_points: int | None = None


class CompletionLookup(BaseModel):
    member_id: DatabaseId
    submission_id: SubmissionId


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


class CompletionLookupResult(BaseModel):
    receipt: CompletionResponse | None
