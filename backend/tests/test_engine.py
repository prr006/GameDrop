"""Tests for the engine orchestration pipeline."""

from __future__ import annotations

import tempfile
from datetime import datetime, timezone

import json

import httpx
import pytest
import respx

from gamedrop_engine.adapters.epic import PROMOTIONS_URL, EpicAdapter
from gamedrop_engine.adapters.gog import FILTERED_URL, GogAdapter
from gamedrop_engine.adapters.rss_hints import StoreNewsRssAdapter
from gamedrop_engine.state_store import FileStateStore
from gamedrop_engine.adapters.steam import (
    APPDETAILS_URL,
    FEATURED_URL,
    SEARCH_URL,
    SteamAdapter,
)
from gamedrop_engine.engine import GiveawayEngine
from gamedrop_engine.models import NotifyResult
from gamedrop_engine.notify.fcm import NullNotifier
from gamedrop_engine.storage.supabase import NullStore
from gamedrop_engine.verify import EPIC_CONTENT_URL, GOG_PRODUCT_URL, Verifier

from conftest import load_fixture, load_json


class RecordingNotifier:
    def __init__(self) -> None:
        self.offers = []

    def notify_new_offer(self, offer):
        self.offers.append(offer)
        return NotifyResult(status="sent", message_id="m1")

    def notify_event(self, event):
        self.offers.append(event.offer)
        return NotifyResult(status="sent", message_id="m1")


def build_engine(client, notifier=None, store=None, clock=None, state=None):
    adapters = [
        EpicAdapter(client, retries=1, sleep=lambda _s: None),
        SteamAdapter(client, retries=1, sleep=lambda _s: None),
        GogAdapter(client, retries=1, sleep=lambda _s: None),
        StoreNewsRssAdapter(
            client,
            retries=1,
            sleep=lambda _s: None,
            clock=(clock or (lambda: datetime.now(timezone.utc))),
        ),
    ]
    verifier = Verifier(client, retries=1, sleep=lambda _s: None)
    kwargs = {}
    if clock is not None:
        kwargs["clock"] = clock
    if state is None:
        state = FileStateStore(tempfile.mkdtemp() + "/state.json")
    return GiveawayEngine(
        adapters,
        verifier,
        store or NullStore(),
        notifier or RecordingNotifier(),
        state=state,
        **kwargs,
    )


def mock_empty_sources(*, skip: tuple[str, ...] = ()):
    """Mock every discovery endpoint with empty results (respx matches the
    first registered route, so each URL is registered exactly once)."""
    if "epic" not in skip:
        respx.get(PROMOTIONS_URL).mock(
            return_value=httpx.Response(
                200, json={"data": {"Catalog": {"searchStore": {"elements": []}}}}
            )
        )
    if "steam" not in skip:
        respx.get(SEARCH_URL).mock(return_value=httpx.Response(200, json={"results_html": ""}))
        respx.get(FEATURED_URL).mock(
            return_value=httpx.Response(200, json={"specials": {"items": []}})
        )
    if "gog" not in skip:
        respx.get(FILTERED_URL).mock(return_value=httpx.Response(200, json={"products": []}))
    if "rss" not in skip:
        for feed in ("https://store.epicgames.com/news/rss?lang=en-US",
                     "https://www.gog.com/frontpage/rss"):
            respx.get(feed).mock(return_value=httpx.Response(200, text="<rss></rss>"))


def mock_all_sources(*, promotions_json=None):
    """Mock every endpoint the full pipeline touches."""
    respx.get(PROMOTIONS_URL).mock(
        return_value=httpx.Response(
            200,
            json=promotions_json if promotions_json is not None else load_json("epic_promotions.json"),
        )
    )
    respx.get(SEARCH_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_search.json"))
    )
    respx.get(FEATURED_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_featured.json"))
    )
    respx.get(FILTERED_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("gog_filtered.json"))
    )
    for feed in ("https://store.epicgames.com/news/rss?lang=en-US",
                 "https://www.gog.com/frontpage/rss"):
        respx.get(feed).mock(return_value=httpx.Response(200, text="<rss></rss>"))
    respx.get(APPDETAILS_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_appdetails_verified.json"))
    )
    respx.get(GOG_PRODUCT_URL.format(product_id="1207658691")).mock(
        return_value=httpx.Response(200, text=load_fixture("gog_product.json"))
    )
    for slug in ("celestia-void-runners", "starfall-tactics"):
        respx.get(EPIC_CONTENT_URL.format(slug=slug)).mock(
            return_value=httpx.Response(200, json={"data": {"namespace": slug}})
        )


@respx.mock
def test_full_pipeline_dry_run(client, frozen_now):
    mock_all_sources()
    engine = build_engine(client, clock=lambda: frozen_now)
    report = engine.run(dry_run=True)

    assert report.status in {"success", "partial"}
    assert report.dry_run is True
    titles = {o.title for o in report.offers}
    # Celestia (epic, active) + Starfall (epic, upcoming) + Echoes (gog)
    # + Driftland (steam, verified).
    assert titles == {
        "Celestia: Void Runners",
        "Starfall Tactics",
        "Echoes of the Deep",
        "Driftland: The Magic Revival",
    }
    # No duplicates across sources.
    assert len(titles) == len(report.offers)
    # Dry run must not notify.
    assert all(s.notified == 0 for s in report.sources)


@respx.mock
def test_pipeline_notifies_only_verified_new_offers(client, frozen_now):
    mock_all_sources()
    store = NullStore()
    notifier = RecordingNotifier()
    engine = build_engine(client, notifier=notifier, store=store, clock=lambda: frozen_now)
    report = engine.run(dry_run=False)

    notified_titles = {o.title for o in notifier.offers}
    for offer in notifier.offers:
        assert offer.is_pushable
    assert "Driftland: The Magic Revival" in notified_titles
    assert "Celestia: Void Runners" in notified_titles

    # Duplicate notification prevention: a second run finds the same
    # fingerprints already in storage and notifies nobody.
    notifier.offers.clear()
    engine.run(dry_run=False)
    assert notifier.offers == []


@respx.mock
def test_unverified_offers_never_notify(client, frozen_now):
    # Store-news RSS hint with no official confirmation -> never pushed.
    mock_empty_sources(skip=("rss",))
    rss_item = (
        "<rss><channel><item>"
        "<title>Neon Drift City is free to keep this week</title>"
        "<link>https://www.gog.com/game/neon_drift_city</link>"
        "<description>Claim Neon Drift City for free on GOG</description>"
        "<pubDate>Wed, 16 Dec 2026 12:00:00 GMT</pubDate>"
        "</item></channel></rss>"
    )
    respx.get("https://store.epicgames.com/news/rss?lang=en-US").mock(
        return_value=httpx.Response(200, text="<rss></rss>")
    )
    respx.get("https://www.gog.com/frontpage/rss").mock(
        return_value=httpx.Response(200, text=rss_item)
    )

    notifier = RecordingNotifier()
    engine = build_engine(client, notifier=notifier, clock=lambda: frozen_now)
    report = engine.run(dry_run=False)
    assert notifier.offers == []
    assert all(s.notified == 0 for s in report.sources)
    # The hint was discovered (kept as unverified), just never pushed.
    assert any("Neon Drift City" in o.title for o in report.offers)
    assert all(not o.is_pushable for o in report.offers)


@respx.mock
def test_one_broken_source_does_not_abort_run(client, frozen_now):
    # Epic is down; everything else works.
    respx.get(PROMOTIONS_URL).mock(return_value=httpx.Response(500))
    respx.get(SEARCH_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_search.json"))
    )
    respx.get(FEATURED_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_featured.json"))
    )
    respx.get(FILTERED_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("gog_filtered.json"))
    )
    respx.get(APPDETAILS_URL).mock(
        return_value=httpx.Response(200, text=load_fixture("steam_appdetails_verified.json"))
    )
    respx.get(GOG_PRODUCT_URL.format(product_id="1207658691")).mock(
        return_value=httpx.Response(200, text=load_fixture("gog_product.json"))
    )
    for feed in ("https://store.epicgames.com/news/rss?lang=en-US",
                 "https://www.gog.com/frontpage/rss"):
        respx.get(feed).mock(return_value=httpx.Response(200, text="<rss></rss>"))

    engine = build_engine(client, clock=lambda: frozen_now)
    report = engine.run(dry_run=True)
    assert report.status == "partial"
    epic_report = next(s for s in report.sources if s.source == "epic")
    assert epic_report.errors
    # Other sources still delivered offers.
    assert any(o.title == "Echoes of the Deep" for o in report.offers)


@respx.mock
def test_run_report_json_serializable(client, frozen_now, tmp_path):
    mock_all_sources()
    engine = build_engine(client, clock=lambda: frozen_now)
    path = tmp_path / "report.json"
    report = engine.run(dry_run=True, report_path=str(path))
    payload = json.loads(path.read_text())
    assert payload["run_id"] == report.run_id
    assert payload["offer_count"] == len(report.offers)
    assert {"run_id", "started_at", "status", "sources", "offers"} <= set(payload)


@respx.mock
def test_expired_offers_are_excluded(client, frozen_now):
    # Epic promo window entirely in the past -> excluded from results.
    payload = load_json("epic_promotions.json")
    promo = payload["data"]["Catalog"]["searchStore"]["elements"][0]["promotions"]
    promo["promotionalOffers"][0]["promotionalOffers"][0]["startDate"] = (
        "2026-11-01T16:00:00.000Z"
    )
    promo["promotionalOffers"][0]["promotionalOffers"][0]["endDate"] = (
        "2026-11-08T16:00:00.000Z"
    )
    mock_all_sources(promotions_json=payload)

    engine = build_engine(client, clock=lambda: frozen_now)
    report = engine.run(dry_run=True)
    assert "Celestia: Void Runners" not in {o.title for o in report.offers}


def test_null_notifier_records_skips():
    from gamedrop_engine.models import Offer, SourceKind, Store

    notifier = NullNotifier(reason="no creds")
    offer = Offer(
        fingerprint="steam:1",
        store=Store.STEAM,
        title="T",
        claim_url="https://x",
        source=SourceKind.STEAM,
    )
    result = notifier.notify_new_offer(offer)
    assert result.status == "skipped"
    assert result.detail == "no creds"
