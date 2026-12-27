"""Consent checks and private, in-app-only friend interactions."""

import re
import secrets
from datetime import UTC, date, datetime, timedelta
from typing import Any

from fastapi import HTTPException
from sqlalchemy import ColumnElement, delete, or_
from sqlmodel import Session, col, select

from app.core.config import settings
from app.core.time import as_utc
from app.models.personal import (
    CheckIn,
    DailyGoal,
    PersonalProgress,
    Possession,
    StarEntry,
)
from app.models.personal_social import (
    SharingClock,
    SocialApproval,
    SocialFriend,
    SocialGreeting,
    SocialInvite,
    SocialReport,
    SocialShare,
    SocialShareReceipt,
)
from app.services import personal_catalog as catalog
from app.services import personal_service as service
from app.services.user_lock import lock_user

UNAVAILABLE = "好友功能暂未开放"
MISSING = "邀请或好友关系已失效"


def approval(db: Session, uid: int, *, lock: bool = False) -> SocialApproval | None:
    """Fail closed independently of family role, purchase history and client claims."""
    if not settings.PERSONAL_SOCIAL_OPEN:
        return None
    query = (
        select(SocialApproval)
        .where(SocialApproval.user_id == uid)
        .execution_options(populate_existing=True)
    )
    if lock:
        query = query.with_for_update()
    row = db.exec(query).first()
    now = datetime.now(UTC)
    if not row or row.revoked or not (as_utc(row.verified_at) <= now < as_utc(row.expires_at)):
        return None
    return row


def lock_members(db: Session, uid: int, expected: str, peer: int | None = None) -> SocialApproval:
    """Lock in account order and recheck both approvals after waiting, before any changes."""
    ids = sorted({uid, peer if peer is not None else uid})
    for member in ids:
        lock_user(db, member)
    approvals = {member: approval(db, member, lock=True) for member in ids}
    own = approvals[uid]
    if not own:
        raise HTTPException(403, UNAVAILABLE)
    if peer is not None and (peer == uid or not approvals[peer]):
        raise HTTPException(404, MISSING)
    if service.companion(db, uid).companion_id != expected:
        raise HTTPException(409, "个人空间已更换，请回到首页刷新")
    return own


def public_profile(db: Session, uid: int) -> dict[str, str]:
    """The public projection contains just a pet nickname and its color."""
    pet = service.companion(db, uid)
    row = db.get(PersonalProgress, uid)
    name = "小猪" if re.search(r"\d{6}|@|https?://", pet.name) else pet.name
    return {"nickname": name, "coat": row.coat if row else "rose"}


def _links(uid: int) -> ColumnElement[bool]:
    return or_(col(SocialFriend.low_id) == uid, col(SocialFriend.high_id) == uid)


def update_clock(db: Session, uid: int, offset: int, *, joining: bool = False) -> None:
    """Only sharing participants supply their own day boundary, under the account lock."""
    if not settings.PERSONAL_SOCIAL_OPEN:
        return
    clock = db.get(SharingClock, uid)
    if not joining:
        # A re-approved participant may still have a valid agreement but no
        # clock. Never create one for an account that only receives updates.
        owned = select(DailyGoal.id).where(DailyGoal.user_id == uid)
        sharing = db.exec(
            select(SocialShare.id)
            .where(or_(col(SocialShare.owner) == uid, col(SocialShare.peer_goal).in_(owned)))
            .limit(1)
        ).first()
        if not sharing or not approval(db, uid):
            if clock is not None:
                db.delete(clock)
            return
    if clock is None:
        db.add(SharingClock(user_id=uid, offset=offset))
    else:
        clock.offset = offset


def _has_shares(db: Session, uid: int) -> bool:
    links = select(SocialFriend.id).where(_links(uid))
    shares = select(SocialShare.id).where(col(SocialShare.friend_id).in_(links)).limit(1)
    return db.exec(shares).first() is not None


def withdraw(db: Session, uid: int, expected: str, key: str | None = None) -> None:
    """Withdraw one or all agreements, including when a peer's access has expired."""
    lock_members(db, uid, expected)
    links = select(SocialFriend.id).where(_links(uid))
    query = delete(SocialShare).where(col(SocialShare.friend_id).in_(links))
    if key is not None:
        query = query.where(col(SocialShare.id) == key)
    removed = db.execute(query.returning(col(SocialShare.id))).scalars().all()
    if key is not None and not removed:
        raise HTTPException(404, MISSING)
    if not _has_shares(db, uid):
        clock = db.get(SharingClock, uid)
        if clock:
            db.delete(clock)


def board(db: Session, uid: int, own: SocialApproval) -> dict[str, Any]:
    """Explicit projection. No history, goal details, account IDs or other profile fields."""
    days: dict[int, date] = {}

    def done(participant: int, goal: int) -> bool:
        if participant not in days:
            clock = db.get(SharingClock, participant)
            if clock is None:
                return False
            days[participant] = service.local_day(clock.offset)
        return db.get(CheckIn, (goal, days[participant])) is not None

    friends = []
    active: dict[str, SocialFriend] = {}
    links = db.exec(select(SocialFriend).where(_links(uid), col(SocialFriend.blocked_by).is_(None)))
    for link in links:
        peer = link.peer(uid)
        other = approval(db, peer)
        if not other:
            continue
        state = "outgoing" if link.requester == uid else "incoming"
        if link.accepted:
            state = "accepted"
            active[link.id] = link
        friends.append(
            {
                "id": link.id,
                **public_profile(db, peer),
                "state": state,
                "muted": link.muted(uid),
                "can_visit": link.accepted and other.allow_visits,
            }
        )
    greetings = []
    shares = []
    if active:
        messages = db.exec(
            select(SocialGreeting)
            .where(col(SocialGreeting.friend_id).in_(active.keys()))
            .order_by(col(SocialGreeting.day).desc(), col(SocialGreeting.id))
            .limit(100)
        )
        for event in messages:
            outgoing = event.sender == uid
            if not outgoing and (not own.allow_visits or active[event.friend_id].muted(uid)):
                continue
            greetings.append(
                {
                    "id": event.id,
                    "friend_id": event.friend_id,
                    "kind": event.kind,
                    "day": event.day,
                    "outgoing": outgoing,
                }
            )
        records = db.exec(select(SocialShare).where(col(SocialShare.friend_id).in_(active.keys())))
        for share in records:
            owner_done = peer_done = None
            if share.active:
                owner_done = done(share.owner, share.owner_goal)
                if share.peer_goal:
                    peer_done = done(active[share.friend_id].peer(share.owner), share.peer_goal)
            shares.append(
                {
                    "id": share.id,
                    "friend_id": share.friend_id,
                    "title": share.title,
                    "mode": share.mode,
                    "outgoing": share.owner == uid,
                    "state": "active" if share.active else "pending",
                    "owner_done": owner_done,
                    "peer_done": peer_done,
                }
            )
    return {
        "enabled": True,
        **public_profile(db, uid),
        "allow_visits": own.allow_visits,
        "friends": friends,
        "greetings": greetings,
        "shares": shares,
        "can_stop_sharing": bool(shares) or _has_shares(db, uid),
    }


def issue_invite(db: Session, uid: int) -> dict[str, Any]:
    """Rotate one short-lived single-use invitation without exposing an account identifier."""
    code = secrets.token_hex(6)
    expires = datetime.now(UTC) + timedelta(hours=24)
    db.merge(SocialInvite(user_id=uid, code=code, expires_at=expires))
    return {"code": code, "expires_at": expires}


def use_invite(db: Session, uid: int, expected: str, code: str, *, request: bool) -> dict[str, Any]:
    """A preview discloses just the inviter's appearance. A request still requires approval."""
    peer = db.exec(select(SocialInvite.user_id).where(SocialInvite.code == code)).first()
    if peer is None:
        raise HTTPException(404, MISSING)
    lock_members(db, uid, expected, peer)
    invite = db.get(SocialInvite, peer)
    if not invite or invite.code != code or as_utc(invite.expires_at) <= datetime.now(UTC):
        raise HTTPException(404, MISSING)
    low, high = sorted((uid, peer))
    link = db.exec(
        select(SocialFriend).where(SocialFriend.low_id == low, SocialFriend.high_id == high)
    ).first()
    if link:
        raise HTTPException(404, MISSING)
    if not request:
        return public_profile(db, peer)
    db.add(SocialFriend(low_id=low, high_id=high, requester=uid))
    db.delete(invite)
    return {"ok": True}


def relationship(
    db: Session, uid: int, expected: str, key: str, *, accepted: bool = True
) -> SocialFriend:
    """Resolve only relations involving this account, then recheck after locking both members."""
    query = (
        select(SocialFriend)
        .where(SocialFriend.id == key, _links(uid), col(SocialFriend.blocked_by).is_(None))
        .execution_options(populate_existing=True)
    )
    link = db.exec(query).first()
    if not link:
        raise HTTPException(404, MISSING)
    lock_members(db, uid, expected, link.peer(uid))
    link = db.exec(query).first()
    if not link:
        raise HTTPException(404, MISSING)
    if accepted and not link.accepted:
        raise HTTPException(409, "请等待双方确认好友关系")
    return link


def change_friend(db: Session, uid: int, link: SocialFriend, action: str) -> None:
    """Handle invitations and safety actions without preserving revoked sharing payloads."""
    if action == "accept":
        if link.requester == uid:
            raise HTTPException(409, "请等待对方确认邀请")
        link.accepted = True
    elif action in ("mute", "unmute"):
        if uid == link.low_id:
            link.low_muted = action == "mute"
        else:
            link.high_muted = action == "mute"
    else:
        db.execute(delete(SocialShare).where(col(SocialShare.friend_id) == link.id))
        db.execute(delete(SocialShareReceipt).where(col(SocialShareReceipt.friend_id) == link.id))
        db.execute(delete(SocialGreeting).where(col(SocialGreeting.friend_id) == link.id))
        if action == "remove":
            db.delete(link)
        else:
            link.blocked_by = uid
            if action == "report":
                db.add(SocialReport(friend_id=link.id, reporter=uid, created_at=datetime.now(UTC)))


def _check_visits(db: Session, peer: int) -> None:
    row = approval(db, peer)
    if not row or not row.allow_visits:
        raise HTTPException(409, "对方暂时关闭了来访")


def greet(db: Session, uid: int, link: SocialFriend, day: date, kind: str, event_id: str) -> None:
    """Store only a preset. No push or external delivery occurs."""
    prior = db.exec(
        select(SocialGreeting).where(
            SocialGreeting.sender == uid, SocialGreeting.submission_id == event_id
        )
    ).first()
    if prior:
        if (prior.friend_id, prior.kind, prior.day) != (link.id, kind, day):
            raise HTTPException(409, "这次问候已经记录")
        return
    _check_visits(db, link.peer(uid))
    previous = db.exec(
        select(SocialGreeting.id).where(
            SocialGreeting.friend_id == link.id,
            SocialGreeting.sender == uid,
            SocialGreeting.day == day,
            SocialGreeting.kind == kind,
        )
    ).first()
    if previous:
        raise HTTPException(409, "今天已经送过这份问候")
    db.add(
        SocialGreeting(friend_id=link.id, sender=uid, submission_id=event_id, kind=kind, day=day)
    )


def _daily_goal(db: Session, uid: int, key: int) -> DailyGoal:
    goal = db.get(DailyGoal, key)
    if not goal or goal.user_id != uid:
        raise HTTPException(404, "没有找到这个目标")
    if goal.weekdays != "1234567" or goal.finished or goal.paused:
        raise HTTPException(409, "请选择正在进行的每日重复目标")
    return goal


def propose(
    db: Session, uid: int, link: SocialFriend, goal_id: int, mode: str, title: str, event_id: str
) -> None:
    """Freeze the exact title shown and keep a text-free receipt after withdrawal."""
    goal = _daily_goal(db, uid, goal_id)
    if goal.title != title:
        raise HTTPException(409, "目标名称已更改，请重新确认")
    if re.search(r"(?:\d[\s-]*){6}|@|https?://", title):
        raise HTTPException(422, "分享的小事中请勿填写联系方式")
    receipt = db.get(SocialShareReceipt, (uid, event_id))
    if receipt:
        prior = db.get(SocialShare, receipt.share_id)
        if not prior:
            raise HTTPException(410, "这次分享已撤销")
        if (prior.friend_id, prior.owner_goal, prior.mode) != (link.id, goal_id, mode):
            raise HTTPException(409, "这次分享已处理")
        return
    prior = db.exec(
        select(SocialShare).where(
            SocialShare.friend_id == link.id, SocialShare.owner_goal == goal_id
        )
    ).first()
    if prior:
        raise HTTPException(409, "这项目标已发出邀请，请先停止原有分享")
    share = SocialShare(
        friend_id=link.id, owner=uid, owner_goal=goal_id, title=goal.title, mode=mode
    )
    db.add(share)
    db.add(
        SocialShareReceipt(owner=uid, submission_id=event_id, friend_id=link.id, share_id=share.id)
    )


def accept_share(
    db: Session,
    uid: int,
    expected: str,
    key: str,
    *,
    goal_id: int | None = None,
    title: str | None = None,
) -> None:
    """Only the receiver can accept or bind their own daily goal."""
    relation = db.exec(select(SocialShare.friend_id).where(SocialShare.id == key)).first()
    if not relation:
        raise HTTPException(404, MISSING)
    relationship(db, uid, expected, relation)
    share = db.get(SocialShare, key)
    if not share:
        raise HTTPException(404, MISSING)
    if share.owner == uid or (share.active and share.peer_goal != goal_id):
        raise HTTPException(409, "请等待对方确认分享")
    _daily_goal(db, share.owner, share.owner_goal)
    if (share.mode == "together") != (goal_id is not None) or (goal_id is None) != (title is None):
        raise HTTPException(409, "一起做需要双方各选一项每日目标")
    if goal_id is not None and _daily_goal(db, uid, goal_id).title != title:
        raise HTTPException(409, "目标名称已更改，请重新确认")
    share.peer_goal = goal_id
    share.active = True


def revoke_for_goal(db: Session, goal_id: int) -> None:
    """Editing the shared text or stopping a goal withdraws the original consent."""
    db.execute(
        delete(SocialShare).where(
            or_(col(SocialShare.owner_goal) == goal_id, col(SocialShare.peer_goal) == goal_id)
        )
    )


def gift(db: Session, uid: int, link: SocialFriend, item: str, price: int, event_id: str) -> None:
    """Purchase one permanent catalog item for the peer, never transfer an owned item."""
    listing = catalog.SHOP.get(item)
    if not listing or not listing[2] or listing[3]:
        raise HTTPException(404, "这件物品不能赠送")
    if price != listing[2]:
        raise HTTPException(409, "价格已变化，请重新确认")
    prefix = f"gift/{event_id}/"
    reference = f"{prefix}{link.id}/{item}"
    prior = db.exec(
        select(StarEntry.reference).where(
            StarEntry.user_id == uid, col(StarEntry.reference).startswith(prefix)
        )
    ).first()
    if prior:
        if prior != reference:
            raise HTTPException(409, "这次赠送已处理")
        return
    peer = link.peer(uid)
    _check_visits(db, peer)
    if service.balance(db, uid) < price or db.get(Possession, (peer, item)) is not None:
        raise HTTPException(409, "请检查余额或选择另一件礼物")
    db.add(StarEntry(user_id=uid, reference=reference, amount=-price))
    db.add(Possession(user_id=peer, item=item))


def erase_social(db: Session, uid: int) -> None:
    """Remove both sides of links, pending invites, reports, consent and every private event."""
    links = select(SocialFriend.id).where(_links(uid))
    for model in (SocialShare, SocialShareReceipt, SocialReport, SocialGreeting):
        db.execute(delete(model).where(col(model.friend_id).in_(links)))
    db.execute(delete(SocialFriend).where(_links(uid)))
    db.execute(delete(SocialInvite).where(col(SocialInvite.user_id) == uid))
    db.execute(delete(SharingClock).where(col(SharingClock.user_id) == uid))
    db.execute(delete(SocialApproval).where(col(SocialApproval.user_id) == uid))
