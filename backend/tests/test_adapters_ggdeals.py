"""Adapter tests: GG.deals is intentionally NOT integrated.

The official GG.deals API (https://gg.deals/api/) has no giveaway endpoint
— only Game Prices (by Steam App ID) and Game Bundles — and its terms
require links to lead to gg.deals pages rather than official store pages.
Page scraping is not permitted. The adapter therefore reports the
limitation and fetches nothing, and runs requested with the source fail
loudly instead of silently returning empty results.
"""

from __future__ import annotations

import respx

from gamedrop_engine.adapters.ggdeals import DOCUMENTED_LIMITATION, GgDealsAdapter


def test_ggdeals_adapter_reports_limitation_and_fetches_nothing(client):
    adapter = GgDealsAdapter(client, retries=1, sleep=lambda _s: None)
    result = adapter.fetch()
    assert result.offers == []
    assert not result.ok
    assert "no giveaway endpoint" in result.errors[0]
    assert result.errors[0] == DOCUMENTED_LIMITATION


@respx.mock
def test_ggdeals_adapter_makes_no_http_requests(client):
    # No routes are registered: any real request would raise.
    adapter = GgDealsAdapter(client, retries=1, sleep=lambda _s: None)
    result = adapter.fetch()
    assert result.offers == []
    assert respx.calls.call_count == 0
