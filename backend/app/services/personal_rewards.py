"""Server-computed personal milestones. The existing star ledger is the claim receipt."""

from calendar import monthrange
from datetime import date, timedelta
from typing import Any
from uuid import NAMESPACE_URL, uuid5

from fastapi import HTTPException
from sqlalchemy import and_, or_
from sqlmodel import Session, col, select

from app.models.personal import CareEvent, CheckIn, DailyGoal, EnergyDay, GoalProgress, StarEntry
from app.models.user import User
from app.services import personal_progress as progress
from app.services import personal_service as service

THEMES = (
    "雪夜明信片",
    "暖灯小巷",
    "春日邮局",
    "雨滴花园",
    "青草野餐",
    "海风来信",
    "萤火晚会",
    "星光露营",
    "桂花小铺",
    "山林漫步",
    "枫叶书签",
    "冬日暖炉",
)
MILESTONES = (1, 7, 14, 21, 28)
WEEKLY_LIMIT = 3


def _reference(day: date, key: str) -> str:
    if key in {"pet", "practice", "goal"}:
        return f"reward/day/{day}/{key}"
    return f"reward/{key}"


def _week(db: Session, uid: int, monday: date, day: date) -> tuple[bool, dict[str, list[str]]]:
    """Use immutable completion snapshots. Renames cannot fund the same check-in twice."""
    rows = db.exec(
        select(col(CheckIn.day), DailyGoal.title, GoalProgress.area, GoalProgress.title)
        .join_from(CheckIn, DailyGoal)
        .outerjoin(
            GoalProgress,
            and_(
                col(GoalProgress.goal_id) == col(CheckIn.goal_id),
                col(GoalProgress.day) == col(CheckIn.day),
            ),
        )
        .where(DailyGoal.user_id == uid, col(CheckIn.day).between(monday, day))
        .order_by(col(CheckIn.day), col(CheckIn.goal_id))
    )
    completed = False
    areas: dict[str, list[str]] = {}
    for when, title, area, snapshot in rows:
        completed |= when == day
        areas.setdefault(area or "日常", []).append(snapshot or title)
    return completed, areas


def rewards(db: Session, user: User, day: date) -> dict[str, Any]:
    """Build the visible board and use exactly the same eligibility rules for claims."""
    board, _ = _board(db, user, day)
    return board


def _board(db: Session, user: User, day: date) -> tuple[dict[str, Any], dict[str, str]]:
    """Keep the mapping from weekly prize IDs to completion areas on the server."""
    uid = user.account_id
    premium = service.premium(db, user)
    row = progress.profile(db, uid, save=False)
    monday = day - timedelta(days=day.weekday())
    months = [day.replace(day=1)]
    if day.day <= 14:
        months.append((months[0] - timedelta(days=1)).replace(day=1))
    claims = set(
        db.exec(
            select(StarEntry.reference).where(
                StarEntry.user_id == uid,
                or_(
                    col(StarEntry.reference).startswith(f"reward/day/{day}/"),
                    col(StarEntry.reference).startswith(f"reward/week/{monday}/"),
                    *(
                        col(StarEntry.reference).startswith(f"reward/month/{start:%Y-%m}/")
                        for start in months
                    ),
                ),
            )
        )
    )

    def item(
        key: str,
        title: str,
        count: int,
        target: int = 1,
        stars: int = 1,
        *,
        plus: bool = False,
        closed: bool = False,
        goals: list[str] | None = None,
    ) -> dict[str, Any]:
        state = "ready"
        if _reference(day, key) in claims:
            state = "claimed"
        elif closed:
            state = "closed"
        elif count < target:
            state = "locked"
        elif plus and not premium:
            state = "premium"
        return {
            "id": key,
            "title": title,
            "count": count,
            "target": target,
            "stars": stars,
            "premium": plus,
            "state": state,
            "goals": goals or [],
        }

    completed, areas = _week(db, uid, monday, day)
    kinds = set(
        db.exec(
            select(CareEvent.kind).where(CareEvent.user_id == uid, CareEvent.day == day).distinct()
        )
    )
    daily = [
        item("pet", "摸摸小猪", int("pet" in kinds)),
        item("practice", "做一次照顾练习", int(bool(kinds - {"pet", "complete", "undo"}))),
        item("goal", "完成一件小事", int(completed)),
    ]
    # Free-form area names stay out of the ledger. Cap payouts even with many custom areas.
    awarded = sum(ref.startswith("reward/week/") for ref in claims)
    for goal in progress.goal_views(db, service.companion(db, uid), day)[0]:
        if not goal["finished"]:
            areas.setdefault(goal["area"], [])
    weekly_areas = {f"week/{monday}/{uuid5(NAMESPACE_URL, area).hex}": area for area in areas}
    weekly = [
        item(
            key,
            f"{area} · 完成三件小事",
            len(areas[area]),
            3,
            2,
            closed=awarded >= WEEKLY_LIMIT,
            goals=areas[area],
        )
        for key, area in weekly_areas.items()
    ]
    earned = db.exec(
        select(col(EnergyDay.day)).where(
            EnergyDay.user_id == uid, col(EnergyDay.day).between(months[-1], day)
        )
    ).all()
    monthly = []
    for start in months:
        month = start.strftime("%Y-%m")
        end = start.replace(day=monthrange(start.year, start.month)[1])
        count = sum(start <= when <= end for when in earned)
        prizes = [
            item(
                f"month/{month}/{target}/{tier}",
                f"{target}天 · {title}",
                count,
                target,
                stars,
                plus=tier == "plus",
                closed=not row.monthly_enabled,
            )
            for target in MILESTONES
            for tier, title, stars in (("free", "星星小礼", 1), ("plus", "会员加赠", 2))
        ]
        monthly.append(
            {
                "month": month,
                "title": THEMES[start.month - 1],
                "end": end,
                "claim_until": end + timedelta(days=14),
                "days": count,
                "rewards": prizes,
            }
        )
    return {
        "day": day,
        "enabled": row.monthly_enabled,
        "daily": daily,
        "weekly": weekly,
        "months": monthly,
        "egg": progress.egg(row),
    }, weekly_areas


def claim(db: Session, user: User, day: date, key: str) -> bool:
    """Credit a server-priced eligible item at most once while holding the account lock."""
    board, weekly_areas = _board(db, user, day)
    items = (
        board["daily"]
        + board["weekly"]
        + [item for month in board["months"] for item in month["rewards"]]
    )
    prize = next((item for item in items if item["id"] == key), None)
    if prize is None:
        raise HTTPException(404, "没有找到这项奖励")
    if prize["state"] == "claimed":
        return False
    if prize["state"] == "premium":
        raise HTTPException(403, "这项奖励需要主题会员")
    if prize["state"] != "ready":
        raise HTTPException(409, "这项奖励目前无法领取")
    uid = user.account_id
    if key == "goal":
        progress.settle(db, uid, day, day, needed=prize["target"])
    elif key.startswith("week/"):
        progress.settle(
            db,
            uid,
            day - timedelta(days=day.weekday()),
            day,
            needed=prize["target"],
            area=weekly_areas[key],
        )
    elif key.startswith("month/"):
        start = date.fromisoformat(key.split("/")[1] + "-01")
        progress.settle(
            db,
            uid,
            start,
            min(day, start.replace(day=monthrange(start.year, start.month)[1])),
            needed=prize["target"],
            monthly=True,
        )
    db.add(StarEntry(user_id=uid, reference=_reference(day, key), amount=prize["stars"]))
    return True
