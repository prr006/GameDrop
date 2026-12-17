"""Adapter tests: Steam."""

from __future__ import annotations

import httpx
import pytest
import respx

from gamedrop_engine.adapters.steam import (
    APPDETAILS_URL,
    FEATURED_URL,
    SEARCH_URL,
    SteamAdapter,
)
from gamedrop_engine.models import SourceKind, Store

from conftest import load_fixture


@pytest.fixture
def adapter(client):
    return SteamAdapter(client, retries=1, sleep=lambda _s: None)


@respx.mock
def test_steam_collects_candidates_from_search_and_specials(adapter):
    respx.get(SEARCH_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_search.json"))
    )
    respx.get(FEATURED_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_featured.json"))
    )
    result = adapter.fetch()
    assert result.ok
    ids = {o.external_id for o in result.offers}
    # search: 777001, 777002. specials@100%: 777001 (dup), 777003.
    assert ids == {"777001", "777002", "777003"}
    for offer in result.offers:
        assert offer.store is Store.STEAM
        assert offer.source is SourceKind.STEAM
        assert offer.claim_url.startswith("https://store.steampowered.com/app/")
        # Steam exposes no giveaway end dates — never invent them.
        assert offer.ends_at is None
        assert offer.starts_at is None


@respx.mock
def test_steam_titles_extracted_from_search(adapter):
    respx.get(SEARCH_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_search.json"))
    )
    respx.get(FEATURED_URL).mock(return_value=httpx.Response(200, json={"specials": {"items": []}}))
    result = adapter.fetch()
    by_id = {o.external_id: o.title for o in result.offers}
    assert by_id["777001"] == "Driftland: The Magic Revival"
    assert by_id["777002"] == "Hexforge Tactics"


@respx.mock
def test_steam_partial_outage_is_reported(adapter):
    respx.get(SEARCH_URL).mock(return_value=httpx.Response(500))
    respx.get(FEATURED_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_featured.json"))
    )
    result = adapter.fetch()
    # Featured data still yields candidates; the search failure is reported.
    assert any("search fetch failed" in e for e in result.errors)
    assert any(o.external_id == "777003" for o in result.offers)


@respx.mock
def test_steam_ignores_non_100_percent_specials(adapter):
    respx.get(SEARCH_URL).mock(return_value=httpx.Response(200, json={"results_html": ""}))
    respx.get(FEATURED_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_featured.json"))
    )
    result = adapter.fetch()
    ids = {o.external_id for o in result.offers}
    assert "888500" not in ids  # 50% off is an ordinary discount
