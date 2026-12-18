"""Tests for the Supabase storage layer (HTTP mocked with respx)."""

from __future__ import annotations

import json

import httpx
import pytest
import respx

from gamedrop_engine.models import (
    Offer,
    RunReport,
    SourceKind,
    SourceReport,
    Store,
    VerificationResult,
    VerificationStatus,
    utcnow,
)
from gamedrop_engine.storage.supabase import NullStore, SupabaseStore

BASE = "https://demo-project.supabase.co"


@pytest.fixture
def store(client):
    return SupabaseStore(BASE, "service-role-key", client=client, retries=1)


def sample_offer(fingerprint="steam:777001") -> Offer:
    return Offer(
        fingerprint=fingerprint,
        store=Store.STEAM,
        title="Driftland: The Magic Revival",
        claim_url="https://store.steampowered.com/app/777001/",
        source=SourceKind.STEAM,
        external_id="777001",
        verification=VerificationResult(
            status=VerificationStatus.VERIFIED, source="steam appdetails", detail="ok"
        ),
    )


@respx.mock
def test_upsert_offers_posts_merged_rows(store):
    route = respx.post(f"{BASE}/rest/v1/offers").mock(
        return_value=httpx.Response(201, json=[])
    )
    count = store.upsert_offers([sample_offer()])
    assert count == 1
    assert route.called
    request = route.calls.last.request
    assert "on_conflict=fingerprint" in str(request.url)
    assert request.headers["prefer"] == "resolution=merge-duplicates,return=minimal"
    body = json.loads(request.content)
    assert body[0]["fingerprint"] == "steam:777001"
    assert body[0]["verified"] is True
    assert body[0]["verification_status"] == "verified"


@respx.mock
def test_find_existing_queries_fingerprints(store):
    route = respx.get(f"{BASE}/rest/v1/offers").mock(
        return_value=httpx.Response(200, json=[{"fingerprint": "steam:777001"}])
    )
    found = store.find_existing(["steam:777001", "gog:1"])
    assert found == {"steam:777001"}
    assert route.called
    assert "select=fingerprint" in str(route.calls.last.request.url)


@respx.mock
def test_mark_expired_patches_status(store):
    route = respx.patch(f"{BASE}/rest/v1/offers").mock(
        return_value=httpx.Response(204)
    )
    count = store.mark_expired(["steam:777001"])
    assert count == 1
    request = route.calls.last.request
    assert json.loads(request.content) == {"status": "expired"}


@respx.mock
def test_insert_notifications_uses_dedupe_key(store):
    route = respx.post(f"{BASE}/rest/v1/notifications_log").mock(
        return_value=httpx.Response(201, json=[])
    )
    entries = [
        {
            "dedupe_key": "steam:777001",
            "fingerprint": "steam:777001",
            "title": "Driftland",
            "store": "steam",
            "claim_url": "https://store.steampowered.com/app/777001/",
            "status": "sent",
            "detail": "",
            "message_id": "m1",
            "sent_at": utcnow().isoformat(),
        }
    ]
    assert store.insert_notifications(entries) == 1
    request = route.calls.last.request
    assert "resolution=ignore-duplicates" in request.headers["prefer"]


@respx.mock
def test_record_run_never_raises(store):
    respx.post(f"{BASE}/rest/v1/engine_runs").mock(return_value=httpx.Response(500))
    report = RunReport(run_id="abc", started_at=utcnow())
    store.record_run(report)  # must not raise


@respx.mock
def test_upsert_error_raises_source_unavailable(store):
    respx.post(f"{BASE}/rest/v1/offers").mock(return_value=httpx.Response(500))
    with pytest.raises(Exception):
        store.upsert_offers([sample_offer()])


class TestNullStore:
    def test_memory_behaviour(self):
        store = NullStore()
        offer = sample_offer()
        assert store.upsert_offers([offer]) == 1
        assert store.find_existing(["steam:777001"]) == {"steam:777001"}
        assert store.find_existing(["gog:1"]) == set()
        assert store.insert_notifications([{"dedupe_key": "k"}]) == 1
        report = RunReport(run_id="r1", started_at=utcnow())
        store.record_run(report)
        assert store.runs == [report]

    def test_offers_roundtrip_records(self):
        store = NullStore()
        offer = sample_offer()
        store.upsert_offers([offer])
        assert store.offers[offer.fingerprint].title == "Driftland: The Magic Revival"
