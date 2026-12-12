"""Disposable PostgreSQL for opt-in tests, independent of any configured database."""

import os
import secrets
import subprocess
import time
from collections.abc import Iterator
from contextlib import contextmanager
from uuid import uuid4

from sqlalchemy import URL, Engine
from sqlalchemy.exc import OperationalError
from sqlalchemy.schema import CreateSchema, DropSchema
from sqlmodel import create_engine


@contextmanager
def postgres_server() -> Iterator[Engine]:
    """Run one temporary PostgreSQL 18 server on a random loopback port."""
    password = secrets.token_urlsafe(32)
    container = subprocess.check_output(
        [
            "docker",
            "run",
            "--detach",
            "--rm",
            "--tmpfs",
            "/var/lib/postgresql",
            "--publish",
            "127.0.0.1::5432",
            "--env",
            "POSTGRES_PASSWORD",
            "postgres:18-alpine",
        ],
        env={**os.environ, "POSTGRES_PASSWORD": password},
        text=True,
    ).strip()
    try:
        address = subprocess.check_output(
            ["docker", "port", container, "5432/tcp"], text=True
        ).strip()
        host, port = address.split(":")
        if host != "127.0.0.1":
            raise RuntimeError("Expected a loopback-only PostgreSQL test server")
        url = URL.create("postgresql", "postgres", password, host, int(port), "postgres")
        engine = create_engine(url, connect_args={"connect_timeout": 2})
        try:
            deadline = time.monotonic() + 30
            while True:
                try:
                    with engine.connect() as conn:
                        conn.exec_driver_sql("SELECT 1")
                    break
                except OperationalError:
                    if time.monotonic() >= deadline:
                        raise
                    time.sleep(0.25)
            yield engine
        finally:
            engine.dispose()
    finally:
        subprocess.run(["docker", "stop", "--timeout", "5", container], check=True)


@contextmanager
def isolated_schema(server: Engine) -> Iterator[Engine]:
    """Isolate commits and parallel connections from every other test."""
    name = f"hp_{uuid4().hex}"
    with server.begin() as conn:
        conn.execute(CreateSchema(name))
    engine = create_engine(server.url, connect_args={"options": f"-c search_path={name}"})
    try:
        yield engine
    finally:
        engine.dispose()
        with server.begin() as conn:
            conn.execute(DropSchema(name, cascade=True))
