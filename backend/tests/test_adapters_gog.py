"""Adapter tests: GOG."""

from __future__ import annotations

import httpx
import pytest
import respx

from gamedrop_engine.adapters.gog import FILTERED_URL, GogAdapter
from gamedrop_engine.models import SourceKind, Store

from conftest import load_fixture


@pytest.fixture
def adapter(client):
    return GogAdapter(client, retries=1, sleep=lambda _s: None)


@respx.mock
def test_gog_maps_giveaways_only(adapter):
    respx.get(FILTERED_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("gog_filtered.json"))
    )
    result = adapter.fetch()
    assert result.ok
    titles = [o.title for o in result.offers]
    # Only "Echoes of the Deep": paid game priced at zero. Artbook (dlc),
    # always-free title and full-price title are excluded.
    assert titles == ["Echoes of the Deep"]

    offer = result.offers[0]
    assert offer.store is Store.GOG
    assert offer.source is SourceKind.GOG
    assert offer.external_id == "1207658691"
    assert offer.claim_url == "https://www.gog.com/game/echoes_of_the_deep"
    assert offer.cover_url == "https://images.gog.com/echoes/cover_big.jpg"
    assert offer.price_original == 19.99
    assert offer.price_current == 0.0
    # No end dates on this endpoint — must stay unknown.
    assert offer.ends_at is None


@respx.mock
def test_gog_bad_shape_reported(adapter):
    respx.get(FILTERED_URL).mock(return_value=httpx.Response(200, json={"products": "nope"}))
    result = adapter.fetch()
    assert any("unexpected response shape" in e for e in result.errors)


@respx.mock
def test_gog_outage_reported(adapter):
    respx.get(FILTERED_URL).mock(return_value=httpx.Response(502))
    result = adapter.fetch()
    assert not result.ok
    assert result.offers == []
