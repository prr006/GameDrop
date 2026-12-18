"""Adapter tests: IsThereAnyDeal Giveaways API (/giveaways/v1).

Fixtures mirror the documented response schema (docs.isthereanydeal.com,
tag Giveaways, operation giveaways-v1) captured 2026-12-17.
"""

from __future__ import annotations

import httpx
import pytest
import respx

from gamedrop_engine.adapters import isthereanydeal as itad_mod
from gamedrop_engine.adapters.isthereanydeal import (
    _store_for_shop,
    API_URL,
    IsThereAnyDealAdapter,
    host_matches,
    official_target,
)
from gamedrop_engine.models import SourceKind, Store


@pytest.fixture
def adapter(client):
    return IsThereAnyDealAdapter(client, api_key="k-test", retries=1, sleep=lambda _s: None)


def test_official_target_decodes_affiliate_wrapper():
    wrapped = "https://www.dpbolvw.net/click-6305441-15456889?url=https%3A%2F%2Fwww.gog.com%2Fen%2Fgame%2Fstate_of_mind"
    assert official_target(wrapped) == "https://www.gog.com/en/game/state_of_mind"
    assert official_target("https://store.steampowered.com/app/10") == (
        "https://store.steampowered.com/app/10"
    )
    assert official_target(None) is None


def test_host_matches_official_store_domains():
    assert host_matches("https://www.epicgames.com/p/foo", Store.EPIC)
    assert host_matches("https://store.steampowered.com/app/1", Store.STEAM)
    assert host_matches("https://www.gog.com/game/x", Store.GOG)
    assert not host_matches("https://keystores.example/win", Store.GOG)
    assert not host_matches("https://evil-gog.com/game/x", Store.GOG)


@respx.mock
def test_missing_api_key_is_reported_not_silently_empty(client):
    adapter = IsThereAnyDealAdapter(client, api_key="", retries=1)
    result = adapter.fetch()
    assert result.offers == []
    assert not result.ok
    assert "api key not configured" in result.errors[0]


@respx.mock
def test_parses_giveaways_into_offers_with_official_claim_urls(adapter):
    respx.get(API_URL).mock(return_value=httpx.Response(200, json=_PAYLOAD))
    result = adapter.fetch()
    assert result.ok
    by_title = {o.title: o for o in result.offers}

    # DLC entry and unknown-shop entry are dropped; 3 games remain.
    assert set(by_title) == {"State of Mind", "Void Runners", "Mystery Game"}
    state = by_title["State of Mind"]
    assert state.store is Store.GOG
    assert state.source is SourceKind.ITAD
    # The claim URL is the OFFICIAL store URL, never the affiliate wrapper.
    assert state.claim_url == "https://www.gog.com/en/game/state_of_mind"  # decoded from ITAD link
    assert "dpbolvw" not in state.claim_url
    # Attribution keeps the ITAD page as the original source URL.
    assert state.source_url == "https://isthereanydeal.com/giveaways/16541/"
    assert state.ends_at is not None

    mystery = by_title["Mystery Game"]
    assert mystery.metadata["mystery"] is True
    assert mystery.store is Store.EPIC


@respx.mock
def test_affiliate_target_outside_official_store_drops_the_entry(adapter):
    respx.get(API_URL).mock(return_value=httpx.Response(200, json=[{
        "id": 1, "title": "Shady - Free", "shop": {"id": 1, "name": "GOG"},
        "url": "https://www.dpbolvw.net/click-9?url=https%3A%2F%2Fkeystores.example%2Fwin",
        "details": "https://isthereanydeal.com/giveaways/1/",
        "publish": "2026-12-15T10:00:00+00:00", "expiry": None,
        "games": [{"id": "x", "title": "Shady", "type": "game",
                   "platforms": [{"name": "Windows"}]}],
    }]))
    result = adapter.fetch()
    assert result.offers == []  # never send users to unofficial redirects


@respx.mock
def test_pagination_follows_offset_until_short_page(monkeypatch, client):
    monkeypatch.setattr(itad_mod, "PAGE_SIZE", 2)
    adapter = IsThereAnyDealAdapter(client, api_key="k", retries=1)
    page1 = [_entry(10, "Alpha"), _entry(11, "Beta")]
    page2 = [_entry(12, "Gamma")]
    respx.get(API_URL).mock(
        side_effect=[
            httpx.Response(200, json=page1),
            httpx.Response(200, json=page2),
        ]
    )
    result = adapter.fetch()
    assert [o.title for o in result.offers] == ["Alpha", "Beta", "Gamma"]


@respx.mock
def test_http_and_parse_failures_are_labelled(adapter):
    respx.get(API_URL).mock(return_value=httpx.Response(401))
    result = adapter.fetch()
    assert "api key rejected (HTTP 401)" in result.errors

    respx.get(API_URL).mock(return_value=httpx.Response(200, text="<html>"))
    result = adapter.fetch()
    assert "response could not be parsed" in result.errors

    respx.get(API_URL).mock(return_value=httpx.Response(503))
    result = adapter.fetch()
    assert "store unavailable (HTTP 503)" in result.errors


def _entry(giveaway_id: int, title: str) -> dict:
    slug = title.lower().replace(" ", "-")
    gog_path = title.lower().replace(" ", "_")
    return {
        "id": giveaway_id,
        "title": f"{title} - Free",
        "shop": {"id": 35, "name": "GOG"},
        "url": f"https://www.dpbolvw.net/click-1?url=https%3A%2F%2Fwww.gog.com%2Fen%2Fgame%2F{gog_path}",
        "details": f"https://isthereanydeal.com/giveaways/{giveaway_id}/",
        "isMature": False,
        "publish": "2026-12-15T10:00:00+00:00",
        "expiry": "2026-12-20T10:00:00+00:00",
        "note": None,
        "games": [{
            "id": f"game-{giveaway_id}", "slug": slug, "title": title,
            "type": "game", "mature": False,
            "assets": {"banner300": "https://assets.isthereanydeal.com/x.jpg"},
            "drmFree": False, "keys": [{"id": 35, "name": "GOG"}],
            "platforms": [{"id": 1, "name": "Windows"}],
        }],
    }


_PAYLOAD = [
    _entry(16541, "State of Mind"),
    {
        "id": 16600,
        "title": "Void Runners - Free on GOG",
        "shop": {"id": 35, "name": "GOG"},
        "url": "https://www.dpbolvw.net/click-2?url=https%3A%2F%2Fwww.gog.com%2Fgame%2Fvoid_runners",
        "details": "https://isthereanydeal.com/giveaways/16600/",
        "isMature": False,
        "publish": "2026-12-16T10:00:00+00:00",
        "expiry": None,
        "note": None,
        "games": [{
            "id": "game-16600", "slug": "void-runners", "title": "Void Runners",
            "type": "game", "mature": False,
            "assets": {}, "drmFree": False,
            "keys": [{"id": 35, "name": "GOG"}],
            "platforms": [{"id": 1, "name": "Windows"}],
        }],
    },
    {
        "id": 16650,
        "title": "Soundtrack Pack Free",
        "shop": {"id": 61, "name": "Steam"},
        "url": "https://www.dpbolvw.net/click-3?url=https%3A%2F%2Fstore.steampowered.com%2Fapp%2F999001",
        "details": "https://isthereanydeal.com/giveaways/16650/",
        "isMature": False,
        "publish": "2026-12-16T10:00:00+00:00",
        "expiry": None,
        "games": [{
            "id": "game-16650", "slug": "soundtrack-pack", "title": "Soundtrack Pack",
            "type": "dlc", "mature": False,
            "assets": {}, "platforms": [{"id": 1, "name": "Windows"}],
        }],
    },
    {
        "id": 16700,
        "title": "Mystery Game - Free on Epic",
        "shop": {"id": 61, "name": "Epic Games Store"},
        "url": "https://www.dpbolvw.net/click-4?url=https%3A%2F%2Fstore.epicgames.com%2Fp%2Fmystery-four",
        "details": "https://isthereanydeal.com/giveaways/16700/",
        "isMature": False,
        "publish": "2026-12-17T16:00:00+00:00",
        "expiry": "2026-12-18T16:00:00+00:00",
        "games": [{
            "id": "game-16700", "slug": "mystery-game", "title": "Mystery Game",
            "type": "game", "mature": False,
            "assets": {}, "platforms": [{"id": 1, "name": "Windows"}],
        }],
    },
]
