"""Sanity tests for the SQL migration files.

A live database is not available in CI without credentials; these tests
verify the migration set is complete, ordered and contains the expected
schema objects. Applying them against a real Supabase instance is a
documented manual step (README).
"""

from __future__ import annotations

import re
from pathlib import Path

import pytest

MIGRATIONS = Path(__file__).resolve().parents[1] / "migrations"


@pytest.fixture
def migration_files() -> list[Path]:
    files = sorted(MIGRATIONS.glob("*.sql"))
    assert files, "no migration files found"
    return files


def test_migrations_are_numbered_sequentially(migration_files):
    numbers = [int(re.match(r"(\d+)_", f.name).group(1)) for f in migration_files]
    assert numbers == sorted(numbers)
    assert len(set(numbers)) == len(numbers)


def test_migrations_create_core_tables(migration_files):
    sql = "\n".join(f.read_text() for f in migration_files)
    for table in (
        "offers",
        "devices",
        "notification_preferences",
        "notifications_log",
        "engine_runs",
    ):
        assert re.search(rf"create table if not exists public\.{table}\b", sql), table


def test_offers_schema_matches_engine_record(migration_files):
    sql = "\n".join(f.read_text() for f in migration_files)
    from gamedrop_engine.models import (
        Offer,
        SourceKind,
        Store,
        VerificationResult,
        VerificationStatus,
    )

    offer = Offer(
        fingerprint="steam:1",
        store=Store.STEAM,
        title="T",
        claim_url="https://x",
        source=SourceKind.STEAM,
        verification=VerificationResult(status=VerificationStatus.VERIFIED, source="s"),
    )
    record = offer.to_record()
    for column in record:
        assert re.search(rf"\b{column}\b", sql), f"missing column {column}"


def test_rls_enabled(migration_files):
    sql = "\n".join(f.read_text() for f in migration_files)
    assert sql.count("enable row level security") >= 5


def test_notification_dedupe_key_unique(migration_files):
    sql = "\n".join(f.read_text() for f in migration_files)
    assert re.search(r"dedupe_key\s+text\s+not\s+null\s+unique", sql)


def test_no_secrets_in_migrations(migration_files):
    for f in migration_files:
        text = f.read_text()
        # JWTs (supabase keys start with eyJ) and Google API keys (AIza...).
        assert "eyJ" not in text
        assert "AIza" not in text
        assert not re.search(r"(?i)(password|secret|api[_-]?key)\s*=\s*['\"][^'\"]+['\"]", text)
