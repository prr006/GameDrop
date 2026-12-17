"""Shared pytest fixtures for the GameDrop engine tests."""

from __future__ import annotations

import json
from pathlib import Path

import httpx
import pytest

FIXTURES = Path(__file__).parent / "fixtures"


def load_fixture(name: str) -> str:
    return (FIXTURES / name).read_text()


def load_json(name: str):
    return json.loads(load_fixture(name))


@pytest.fixture
def fixtures_dir() -> Path:
    return FIXTURES


@pytest.fixture
def client() -> httpx.Client:
    return httpx.Client(timeout=10.0)


@pytest.fixture
def frozen_now():
    """2026-12-17T12:00:00Z — inside the Epic fixture's promo window."""
    from datetime import datetime, timezone

    return datetime(2026, 12, 17, 12, 0, 0, tzinfo=timezone.utc)
