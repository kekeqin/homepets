from pydantic import BaseModel, Field

from app.schemas.common import NonBlankText, SubmissionId, UtcTimestamp
from app.schemas.pet import PetResponse


class MemberCreate(BaseModel):
    nickname: NonBlankText = Field(max_length=50)
    pet_type: NonBlankText | None = Field(default=None, max_length=50)
    pet_name: NonBlankText | None = Field(default=None, max_length=50)
    name: NonBlankText | None = Field(default=None, max_length=50)
    submission_id: SubmissionId | None = None


class MemberPetSelection(BaseModel):
    pet_type: NonBlankText = Field(max_length=50)
    name: NonBlankText = Field(max_length=50)


class MemberResponse(BaseModel):
    id: int
    nickname: str
    role: str
    family_profile: bool
    avatar_url: str | None
    points: int = 0
    pet_id: int | None = None
    pet_type: str | None = None
    needs_pet_selection: bool = False


class FamilyResponse(BaseModel):
    id: int
    name: str
    pet_title: str
    owner_id: int
    created_at: UtcTimestamp
    members: list[MemberResponse] = Field(default_factory=list)
    pets: list[PetResponse] = Field(default_factory=list)
    # Earlier servers silently ignored submission_id on both create endpoints.
    supports_creation_replay: bool = True


class FamilyUpdate(BaseModel):
    name: NonBlankText | None = Field(default=None, max_length=100)
    pet_title: NonBlankText | None = Field(default=None, max_length=50)
