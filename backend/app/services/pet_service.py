"""Pet level configuration and growth helpers."""

from app.models.pet import Pet
from app.schemas.pet import PetResponse

LEVEL_THRESHOLDS = {
    1: 0,
    2: 100,
    3: 250,
    4: 500,
    5: 1000,
}

MAX_LEVEL = 5

PET_EMOJIS = {
    "cat": "\U0001f431",
    "dog": "\U0001f436",
    "rabbit": "\U0001f430",
    "turtle": "\U0001f422",
    "hamster": "\U0001f439",
}

VALID_SELECTABLE_PET_TYPES = frozenset(PET_EMOJIS)


def create_member_pet(family_id: int, owner_id: int, pet_type: str, pet_name: str) -> Pet:
    """Create a new member's pet using the model's starting level and experience."""
    return Pet(family_id=family_id, owner_id=owner_id, pet_type=pet_type, name=pet_name)


def calculate_level(experience: int) -> int:
    for candidate_level in range(MAX_LEVEL, 1, -1):
        if experience >= LEVEL_THRESHOLDS[candidate_level]:
            return candidate_level
    return 1


def get_next_level_threshold(current_level: int) -> int | None:
    if current_level >= MAX_LEVEL:
        return None
    return LEVEL_THRESHOLDS.get(current_level + 1)


def _next_level_image(pet: Pet) -> str | None:
    if pet.pet_type not in VALID_SELECTABLE_PET_TYPES or not 1 <= pet.level < MAX_LEVEL:
        return None
    if pet.level + 1 <= 3:
        pose = "growing/sitting"
    elif pet.pet_type == "turtle":
        pose = "companion/waving"
    else:
        pose = "companion/stage"
    return f"assets/images/pets/grow/{pet.pet_type}/{pose}.webp"


def build_pet_response(pet: Pet, nickname: str) -> PetResponse:
    """Share the same level and display fields across family and pet endpoints."""
    if pet.id is None:
        raise ValueError("Pet must be persisted before serialization")
    next_threshold = get_next_level_threshold(pet.level)
    return PetResponse(
        id=pet.id,
        name=pet.name,
        pet_type=pet.pet_type,
        level=pet.level,
        experience=pet.experience,
        owner_id=pet.owner_id,
        owner_nickname=nickname,
        family_id=pet.family_id,
        created_at=pet.created_at,
        level_threshold=next_threshold or 0,
        next_level_image=_next_level_image(pet),
        emoji=PET_EMOJIS.get(pet.pet_type, "🐾"),
    )
