"""Opt-in friend routes. Social verification is deliberately absent from the client API."""

from dataclasses import dataclass
from datetime import date
from typing import Annotated, Any, Literal

from fastapi import APIRouter, Depends, Header, HTTPException, Response
from pydantic import BaseModel, Field

from app.api.personal import (
    ActionDay,
    CompanionId,
    Database,
    Offset,
    Owner,
    SpaceKey,
    check_companion,
)
from app.schemas.common import DatabaseId, NonBlankText
from app.services import personal_social as social
from app.services.subscription_service import require_subscription_access

router = APIRouter(prefix="/api/personal/social", tags=["personal"])


@dataclass(frozen=True)
class Identity:
    uid: int
    expected: str


class Invite(BaseModel, extra="forbid"):
    code: str = Field(pattern="^[0-9a-f]{12}$")


class Visits(BaseModel, extra="forbid"):
    allow_visits: bool


class Greeting(BaseModel, extra="forbid"):
    kind: Literal["hug", "highfive", "night"]
    submission_id: SpaceKey


class Gift(BaseModel, extra="forbid"):
    item: NonBlankText = Field(max_length=32)
    price: int = Field(ge=1, le=1000)
    submission_id: SpaceKey


class Proposal(BaseModel, extra="forbid"):
    goal_id: DatabaseId
    title: NonBlankText = Field(max_length=100)
    submission_id: SpaceKey
    mode: Literal["share", "together"]


class Acceptance(BaseModel, extra="forbid"):
    goal_id: DatabaseId | None = None
    title: NonBlankText | None = Field(default=None, max_length=100)


def access(
    db: Database,
    user: Owner,
    response: Response,
    day: ActionDay,
    companion_id: CompanionId = None,
    expected_day: Annotated[date | None, Header(alias="X-Personal-Day")] = None,
) -> Identity:
    """Reject access before processing invitation codes, projected data or request payloads."""
    response.headers["Cache-Control"] = "no-store"
    if not social.approval(db, user.account_id):
        raise HTTPException(403, social.UNAVAILABLE)
    if not companion_id or expected_day is None:
        raise HTTPException(422, "请带上当前伙伴和日期")
    require_subscription_access(db, user)
    return Identity(user.account_id, companion_id)


Actor = Annotated[Identity, Depends(access)]


@router.get("")
def board(
    db: Database, user: Owner, response: Response, day: ActionDay, companion_id: CompanionId = None
) -> dict[str, Any]:
    response.headers["Cache-Control"] = "no-store"
    if not social.approval(db, user.account_id):
        return {"enabled": False}
    check_companion(db, user.account_id, companion_id)
    require_subscription_access(db, user)
    if not companion_id:
        raise HTTPException(422, "请带上当前伙伴")
    own = social.lock_members(db, user.account_id, companion_id)
    return social.board(db, user.account_id, own)


@router.put("/settings")
def settings(body: Visits, db: Database, actor: Actor) -> dict[str, bool]:
    own = social.lock_members(db, actor.uid, actor.expected)
    own.allow_visits = body.allow_visits
    db.commit()
    return {"ok": True}


@router.post("/invite")
def invite(db: Database, actor: Actor) -> dict[str, Any]:
    social.lock_members(db, actor.uid, actor.expected)
    result = social.issue_invite(db, actor.uid)
    db.commit()
    return result


@router.post("/preview")
def preview(body: Invite, db: Database, actor: Actor) -> dict[str, Any]:
    return social.use_invite(db, actor.uid, actor.expected, body.code, request=False)


@router.post("/request")
def request_friend(body: Invite, db: Database, actor: Actor) -> dict[str, Any]:
    result = social.use_invite(db, actor.uid, actor.expected, body.code, request=True)
    db.commit()
    return result


@router.post("/friends/{key}/greetings")
def greet(
    key: SpaceKey, body: Greeting, db: Database, actor: Actor, day: ActionDay
) -> dict[str, bool]:
    link = social.relationship(db, actor.uid, actor.expected, key)
    social.greet(db, actor.uid, link, day, body.kind, body.submission_id)
    db.commit()
    return {"ok": True}


@router.post("/friends/{key}/gifts")
def gift(key: SpaceKey, body: Gift, db: Database, actor: Actor) -> dict[str, bool]:
    link = social.relationship(db, actor.uid, actor.expected, key)
    social.gift(db, actor.uid, link, body.item, body.price, body.submission_id)
    db.commit()
    return {"ok": True}


@router.post("/friends/{key}/shares")
def propose(
    key: SpaceKey, body: Proposal, db: Database, actor: Actor, offset: Offset = 480
) -> dict[str, bool]:
    link = social.relationship(db, actor.uid, actor.expected, key)
    social.propose(db, actor.uid, link, body.goal_id, body.mode, body.title, body.submission_id)
    social.update_clock(db, actor.uid, offset, joining=True)
    db.commit()
    return {"ok": True}


@router.post("/friends/{key}/{action}")
def change_friend(
    key: SpaceKey,
    action: Literal["accept", "remove", "mute", "unmute", "block", "report"],
    db: Database,
    actor: Actor,
) -> dict[str, bool]:
    link = social.relationship(
        db, actor.uid, actor.expected, key, accepted=action in ("mute", "unmute")
    )
    social.change_friend(db, actor.uid, link, action)
    db.commit()
    return {"ok": True}


@router.post("/shares/{key}/accept")
def accept_share(
    key: SpaceKey, body: Acceptance, db: Database, actor: Actor, offset: Offset = 480
) -> dict[str, bool]:
    social.accept_share(db, actor.uid, actor.expected, key, goal_id=body.goal_id, title=body.title)
    if body.goal_id is not None:
        social.update_clock(db, actor.uid, offset, joining=True)
    db.commit()
    return {"ok": True}


@router.post("/shares/{key}/revoke")
def revoke(key: SpaceKey, db: Database, actor: Actor) -> dict[str, bool]:
    social.withdraw(db, actor.uid, actor.expected, key)
    db.commit()
    return {"ok": True}


@router.post("/stop-sharing")
def stop_sharing(db: Database, actor: Actor) -> dict[str, bool]:
    social.withdraw(db, actor.uid, actor.expected)
    db.commit()
    return {"ok": True}
