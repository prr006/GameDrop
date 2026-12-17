"""Adapter tests: GG.deals (discovery-only source)."""

from __future__ import annotations

import httpx
import pytest
import respx

from gamedrop_engine.adapters.ggdeals import FREE_GAMES_URL, GgDealsAdapter
from gamedrop_engine.models import SourceKind, Store

from conftest import load_fixture


@pytest.fixture
def adapter(client):
    return GgDealsAdapter(client, retries=1, sleep=lambda _s: None)


@respx.mock
def test_ggdeals_parses_html_deals(adapter):
    respx.get(FREE_GAMES_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("ggdeals_free.html"))
    )
    result = adapter.fetch()
    assert result.ok
    by_title = {o.title: o for o in result.offers}
    # "Some DLC Pack" is filtered at discovery time (obvious add-on title).
    assert set(by_title) == {
        "Echoes of the Deep",
        "Celestia: Void Runners",
        "Driftland: The Magic Revival",
    }

    echoes = by_title["Echoes of the Deep"]
    assert echoes.store is Store.GOG
    assert echoes.source is SourceKind.GGDEALS
    # Claim URLs are NEVER taken from the aggregator — only official stores.
    assert echoes.claim_url is None
    assert echoes.metadata["needs_official_verification"] is True

    celestia = by_title["Celestia: Void Runners"]
    assert celestia.store is Store.EPIC
    drifland = by_title["Driftland: The Magic Revival"]
    assert drifland.store is Store.STEAM


@respx.mock
def test_ggdeals_json_state_parsing(adapter):
    page = (
        '<html><script>window.__INITIAL_STATE__ = {"deals": ['
        '{"title": "Echoes of the Deep", "store": "GOG", "slug": "echoes-of-the-deep"},'
        '{"title": "Not A Store Game", "store": "itch.io"}'
        "]};</script></html>"
    )
    respx.get(FREE_GAMES_URL).mock(return_value=httpx.Response(200, text=page))
    result = adapter.fetch()
    assert [o.title for o in result.offers] == ["Echoes of the Deep"]
    assert result.offers[0].store is Store.GOG


@respx.mock
def test_ggdeals_outage_reported(adapter):
    respx.get(FREE_GAMES_URL).mock(return_value=httpx.Response(503))
    result = adapter.fetch()
    assert not result.ok
    assert result.offers == []


@respx.mock
def test_ggdeals_unparseable_page_is_empty_not_fatal(adapter):
    respx.get(FREE_GAMES_URL).mock(return_value=httpx.Response(200, text="<html>no deals</html>"))
    result = adapter.fetch()
    assert result.ok
    assert result.offers == []
