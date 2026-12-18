"""Adapter tests: official store news RSS hint feeds."""

from __future__ import annotations

from datetime import datetime, timezone

import httpx
import pytest
import respx

from gamedrop_engine.adapters.rss_hints import StoreNewsRssAdapter
from gamedrop_engine.models import SourceKind, Store

EPIC_FEED = "https://store.epicgames.com/news/rss?lang=en-US"
GOG_FEED = "https://www.gog.com/frontpage/rss"

NOW = datetime(2026, 12, 17, 12, 0, tzinfo=timezone.utc)


def _rss(items: str) -> str:
    return f'<?xml version="1.0"?><rss version="2.0"><channel>{items}</channel></rss>'


def _item(title: str, link: str, description: str = "", pub: str = "Wed, 16 Dec 2026 12:00:00 GMT") -> str:
    return (
        f"<item><title>{title}</title><link>{link}</link>"
        f"<description>{description}</description><pubDate>{pub}</pubDate></item>"
    )


@pytest.fixture
def adapter(client):
    return StoreNewsRssAdapter(
        client, retries=1, sleep=lambda _s: None, clock=lambda: NOW
    )


@respx.mock
def test_free_to_keep_post_becomes_hint_with_official_url(adapter):
    respx.get(EPIC_FEED).mock(return_value=httpx.Response(200, text=_rss("")))
    respx.get(GOG_FEED).mock(
        return_value=httpx.Response(200, text=_rss(_item(
            "Neon Drift City is free to keep this week",
            "https://www.gog.com/en/news/neon_drift_city_free",
            "Claim <a href='https://www.gog.com/game/neon_drift_city'>Neon Drift City</a> for free",
        )))
    )
    result = adapter.fetch()
    assert result.ok
    assert len(result.offers) == 1
    hint = result.offers[0]
    assert hint.store is Store.GOG
    assert hint.source is SourceKind.RSS
    assert hint.title == "Neon Drift City"          # derived from the product URL slug
    assert hint.claim_url == "https://www.gog.com/game/neon_drift_city"
    assert hint.source_url == "https://www.gog.com/en/news/neon_drift_city_free"
    assert hint.metadata["hint"] is True


@respx.mock
def test_non_giveaway_posts_and_old_posts_are_ignored(adapter):
    respx.get(EPIC_FEED).mock(return_value=httpx.Response(200, text=_rss(_item(
        "Our winter sale is live",
        "https://www.epicgames.com/news/sale",
        "Big discounts all week",
    ))))
    respx.get(GOG_FEED).mock(
        return_value=httpx.Response(200, text=_rss(_item(
            "Old freebie announcement",
            "https://www.gog.com/game/old_game",
            "This game was free to keep",
            pub="Mon, 01 Dec 2025 12:00:00 GMT",
        )))
    )
    result = adapter.fetch()
    assert result.ok
    assert result.offers == []


@respx.mock
def test_mobile_only_freebies_are_ignored(adapter):
    respx.get(EPIC_FEED).mock(return_value=httpx.Response(200, text=_rss(_item(
        "Arranger is free this week on the Epic Games Store for mobile",
        "https://www.epicgames.com/news/arranger-free",
        "Free now on mobile",
    ))))
    respx.get(GOG_FEED).mock(return_value=httpx.Response(200, text=_rss("")))
    result = adapter.fetch()
    assert result.offers == []


@respx.mock
def test_post_without_official_product_url_is_dropped(adapter):
    respx.get(EPIC_FEED).mock(return_value=httpx.Response(200, text=_rss(_item(
        "Something is free to keep somewhere",
        "https://www.epicgames.com/news/other",
        "No product link here",
    ))))
    respx.get(GOG_FEED).mock(return_value=httpx.Response(200, text=_rss("")))
    result = adapter.fetch()
    assert result.offers == []


@respx.mock
def test_feed_failures_are_labelled_per_feed(adapter):
    respx.get(EPIC_FEED).mock(return_value=httpx.Response(500))
    respx.get(GOG_FEED).mock(return_value=httpx.Response(200, text="not xml"))
    result = adapter.fetch()
    assert result.offers == []
    assert any("epic-news-rss: store unavailable (HTTP 500)" in e for e in result.errors)
    assert any("gog-news-rss: response could not be parsed" in e for e in result.errors)
