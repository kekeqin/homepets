from collections.abc import AsyncIterator
from contextlib import asynccontextmanager
from pathlib import Path

from fastapi import FastAPI, HTTPException
from fastapi.middleware.cors import CORSMiddleware
from fastapi.middleware.gzip import GZipMiddleware
from fastapi.responses import FileResponse
from fastapi.staticfiles import StaticFiles
from starlette.datastructures import Headers
from starlette.types import Receive, Scope, Send

from app.api.auth import router as auth_router
from app.api.family import router as family_router
from app.api.personal import router as personal_router
from app.api.personal_social import router as social_router
from app.api.pet import router as pet_router
from app.api.subscription import router as subscription_router
from app.api.task import router as task_router
from app.api.user import router as user_router
from app.core.config import settings
from app.core.database import create_db_and_tables


def resolve_website_dir() -> Path | None:
    """Locate the static marketing/legal site directory.

    Resolution order:
    1. ``app/static/website`` (bundled next to the Python package)
    2. ``<package-parent>/website`` (Docker: ``/app/website`` next to ``/app/app``)
    3. monorepo ``website/`` when running from a local checkout
    """
    # main.py lives at <...>/app/main.py
    app_dir = Path(__file__).resolve().parent
    candidates = (
        app_dir / "static" / "website",
        app_dir.parent / "website",  # Docker: /app/website beside /app/app
        app_dir.parents[1] / "website",  # monorepo: <repo>/website beside backend/
    )
    for path in candidates:
        if path.is_dir() and (path / "privacy.html").is_file():
            return path
    return None


WEBSITE_DIR = resolve_website_dir()


def _accepts_gzip(value: str) -> bool:
    """Honor an explicit gzip preference before falling back to a wildcard."""
    wildcard = False
    for item in value.lower().split(","):
        name, _, params = item.partition(";")
        if name.strip() not in {"gzip", "*"}:
            continue
        weight = 1.0
        if params:
            key, _, number = params.partition("=")
            try:
                weight = float(number) if key.strip() == "q" else 0
            except ValueError:
                weight = 0
        allowed = 0 < weight <= 1
        if name.strip() == "gzip":
            return allowed
        wildcard = allowed
    return wildcard


class ApiGZipMiddleware(GZipMiddleware):
    """Compress large API reads without recompressing the site's image files."""

    async def __call__(self, scope: Scope, receive: Receive, send: Send) -> None:
        if (
            scope["type"] == "http"
            and scope["method"] == "GET"
            and scope["path"].startswith("/api/")
        ):
            # Starlette uses a case-sensitive substring match. Normalize only
            # when that would choose the wrong encoding; keep Vary on both paths.
            headers = Headers(scope=scope)
            accepted = headers.get("accept-encoding", "")
            gzip = _accepts_gzip(accepted)
            if gzip != ("gzip" in accepted):
                normalized = headers.mutablecopy()
                normalized["accept-encoding"] = "gzip" if gzip else "identity"
                scope = {**scope, "headers": normalized.raw}
            await super().__call__(scope, receive, send)
            return
        await self.app(scope, receive, send)


@asynccontextmanager
async def lifespan(_app: FastAPI) -> AsyncIterator[None]:
    create_db_and_tables()
    yield


app = FastAPI(
    title=settings.APP_NAME,
    description="拾星小宠个人陪伴与家庭宠物养成 API",
    version="0.1.0",
    lifespan=lifespan,
)

app.add_middleware(ApiGZipMiddleware, minimum_size=2048, compresslevel=3)
app.add_middleware(
    CORSMiddleware,
    allow_origins=["*"],
    allow_credentials=True,
    allow_methods=["*"],
    allow_headers=["*"],
    expose_headers=[
        "X-Practice-Conflict",
        "X-Companion-Id",
        "X-Journal-Space",
        "X-Journal-Conflict",
    ],
)

app.include_router(personal_router)
app.include_router(social_router)
app.include_router(auth_router)
app.include_router(subscription_router)
app.include_router(family_router)
app.include_router(pet_router)
app.include_router(task_router)
app.include_router(user_router)


@app.get("/health")
def health_check() -> dict[str, str]:
    return {"status": "ok"}


def _website_file(name: str) -> FileResponse:
    if WEBSITE_DIR is None:
        raise HTTPException(status_code=404, detail="Not Found")
    path = (WEBSITE_DIR / name).resolve()
    try:
        path.relative_to(WEBSITE_DIR.resolve())
    except ValueError as exc:
        raise HTTPException(status_code=404, detail="Not Found") from exc
    if not path.is_file():
        raise HTTPException(status_code=404, detail="Not Found")
    media_type = "text/html; charset=utf-8"
    if name.endswith(".css"):
        media_type = "text/css; charset=utf-8"
    return FileResponse(path, media_type=media_type)


@app.get("/")
def site_index() -> FileResponse:
    return _website_file("index.html")


@app.get("/privacy.html")
def privacy_policy() -> FileResponse:
    return _website_file("privacy.html")


@app.get("/terms.html")
def terms_of_service() -> FileResponse:
    return _website_file("terms.html")


@app.get("/support.html")
def support_page() -> FileResponse:
    return _website_file("support.html")


@app.get("/styles.css")
def site_styles() -> FileResponse:
    return _website_file("styles.css")


if WEBSITE_DIR is not None and (WEBSITE_DIR / "assets").is_dir():
    app.mount(
        "/assets",
        StaticFiles(directory=str(WEBSITE_DIR / "assets")),
        name="website-assets",
    )
