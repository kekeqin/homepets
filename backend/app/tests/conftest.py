import secrets
from collections.abc import Generator

import pytest
from fastapi.testclient import TestClient
from sqlalchemy import Engine
from sqlmodel import Session, SQLModel, create_engine
from sqlmodel.pool import StaticPool

from app.api.auth import sms_rate_limiter
from app.core import database
from app.core.config import settings
from app.core.database import get_session
from app.main import app

# Import all models so SQLModel.metadata knows about all tables
from app.models.family import Family  # noqa: F401
from app.models.pet import Pet  # noqa: F401
from app.models.subscription import Subscription  # noqa: F401
from app.models.task import Task, TaskCompletion  # noqa: F401
from app.models.user import User  # noqa: F401
from app.services.sms_verification import get_sms_verification_client
from app.tests import postgres

# Use in-memory SQLite for tests
test_engine = create_engine(
    "sqlite://",
    connect_args={"check_same_thread": False},
    poolclass=StaticPool,
)


def override_get_session() -> Generator[Session, None, None]:
    with Session(test_engine) as session:
        yield session


app.dependency_overrides[get_session] = override_get_session


class FakeSmsVerificationClient:
    def __init__(self) -> None:
        self.sent_phones: list[str] = []

    def send_code(self, phone: str) -> str:
        self.sent_phones.append(phone)
        return "123456"

    def check_code(self, phone: str, code: str) -> bool:
        return code == "123456"


def pytest_addoption(parser: pytest.Parser) -> None:
    parser.addoption(
        "--postgres", action="store_true", help="Run API tests in disposable PostgreSQL 18 (Docker)"
    )


@pytest.fixture(scope="session")
def postgres_server(request: pytest.FixtureRequest) -> Generator[Engine | None, None, None]:
    if not request.config.getoption("--postgres"):
        yield None
        return
    with postgres.postgres_server() as server:
        yield server


@pytest.fixture
def isolated_engine(
    postgres_server: Engine | None, monkeypatch: pytest.MonkeyPatch
) -> Generator[Engine, None, None]:
    if postgres_server is None:
        engine = test_engine
        try:
            yield engine
        finally:
            # Closing the sole StaticPool connection discards the in-memory DB.
            engine.dispose()
        return
    with postgres.isolated_schema(postgres_server) as engine:
        monkeypatch.setattr("app.tests.conftest.test_engine", engine)
        yield engine


@pytest.fixture(autouse=True)
def setup_db(monkeypatch: pytest.MonkeyPatch, isolated_engine: Engine) -> None:
    # TestClient also runs application startup, including schema migrations.
    monkeypatch.setattr(database, "engine", isolated_engine)
    monkeypatch.setattr(settings, "SECRET_KEY", secrets.token_urlsafe(32))
    monkeypatch.setattr(settings, "PERSONAL_TESTFLIGHT", False)
    monkeypatch.setattr(settings, "REVENUECAT_SECRET_API_KEY", None)
    monkeypatch.setattr(settings, "REVENUECAT_WEBHOOK_AUTH", None)
    sms_rate_limiter.reset()
    SQLModel.metadata.create_all(isolated_engine)


@pytest.fixture(autouse=True)
def fake_sms_client() -> Generator[FakeSmsVerificationClient, None, None]:
    client = FakeSmsVerificationClient()
    app.dependency_overrides[get_sms_verification_client] = lambda: client
    yield client
    app.dependency_overrides.pop(get_sms_verification_client, None)


@pytest.fixture
def db() -> Generator[Session, None, None]:
    with Session(test_engine) as session:
        yield session


@pytest.fixture
def client() -> Generator[TestClient, None, None]:
    with TestClient(app) as c:
        yield c
