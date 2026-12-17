"""Adapter tests: Epic Games Store."""

from __future__ import annotations

import httpx
import pytest
import respx

from gamedrop_engine.adapters.epic import EpicAdapter
from gamedrop_engine.adapters.epic import PROMOTIONS_URL, _is_base_game, _is_free_to_keep
from gamedrop_engine.models import SourceKind, Store

from conftest import load_fixture


@pytest.fixture
def adapter(client):
    return EpicAdapter(client, retries=1, sleep=lambda _s: None)


@respx.mock
def test_epic_maps_free_to_keep_games(adapter):
    respx.get(PROMOTIONS_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("epic_promotions.json"))
    )
    result = adapter.fetch()
    assert result.ok
    titles = {o.title for o in result.offers}
    # Active giveaway + upcoming giveaway; DLC and 50%-off and F2P excluded.
    assert titles == {"Celestia: Void Runners", "Starfall Tactics"}

    celestia = next(o for o in result.offers if o.title.startswith("Celestia"))
    assert celestia.store is Store.EPIC
    assert celestia.source is SourceKind.EPIC
    assert celestia.external_id == "epic-offer-1001"
    assert celestia.claim_url == "https://store.epicgames.com/p/celestia-void-runners"
    assert celestia.cover_url.endswith("wide.jpg")
    assert celestia.starts_at is not None and celestia.ends_at is not None
    assert celestia.price_original == 24.99
    assert celestia.price_current == 0.0
    assert celestia.metadata["promotion_state"] == "active"

    starfall = next(o for o in result.offers if o.title == "Starfall Tactics")
    assert starfall.metadata["promotion_state"] == "upcoming"


@respx.mock
def test_epic_empty_response(adapter):
    respx.get(PROMOTIONS_URL).mock(
        return_value=httpx.Response(
            200, json={"data": {"Catalog": {"searchStore": {"elements": []}}}}
        )
    )
    result = adapter.fetch()
    assert result.ok
    assert result.offers == []


@respx.mock
def test_epic_unavailable_is_reported_not_raised(adapter):
    respx.get(PROMOTIONS_URL).mock(return_value=httpx.Response(503))
    result = adapter.fetch()
    assert not result.ok
    assert result.offers == []
    assert any("fetch failed" in e for e in result.errors)


@respx.mock
def test_epic_bad_shape_is_reported(adapter):
    respx.get(PROMOTIONS_URL).mock(return_value=httpx.Response(200, json={"nope": 1}))
    result = adapter.fetch()
    assert any("unexpected response shape" in e for e in result.errors)


def test_is_base_game_rules():
    assert _is_base_game({"categories": [{"path": "games"}], "offerType": "BASE_GAME"})
    assert not _is_base_game({"categories": [{"path": "addons"}], "offerType": "DLC"})
    assert not _is_base_game({"categories": [{"path": "games"}], "offerType": "ADD_ON"})


def test_is_free_to_keep_rules():
    assert _is_free_to_keep({"discountSetting": {"discountPercentage": 0}})
    assert not _is_free_to_keep({"discountSetting": {"discountPercentage": 50}})
    assert not _is_free_to_keep({})
