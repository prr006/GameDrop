"""Verification tests: cross-checking candidates against official stores."""

from __future__ import annotations

import httpx
import pytest
import respx

from gamedrop_engine.adapters.epic import PROMOTIONS_URL
from gamedrop_engine.models import RawOffer, SourceKind, Store, VerificationStatus
from gamedrop_engine.verify import (
    EPIC_CONTENT_URL,
    GOG_PRODUCT_URL,
    STEAM_APPDETAILS_URL,
    Verifier,
)

from conftest import load_fixture


@pytest.fixture
def verifier(client):
    return Verifier(client, retries=1, sleep=lambda _s: None)


def steam_offer(**overrides) -> RawOffer:
    base = dict(
        source=SourceKind.STEAM,
        store=Store.STEAM,
        external_id="777001",
        title="Driftland: The Magic Revival",
        claim_url="https://store.steampowered.com/app/777001/",
    )
    base.update(overrides)
    return RawOffer(**base)


class TestSteamVerification:
    @respx.mock
    def test_verified_when_100_percent_off_paid_game(self, verifier):
        respx.get(STEAM_APPDETAILS_URL).mock(
            return_value=httpx.Response(200, text=load_fixture("steam_appdetails_verified.json"))
        )
        result = verifier.verify(steam_offer())
        assert result.status is VerificationStatus.VERIFIED
        assert result.source == "steam appdetails"

    @respx.mock
    def test_free_to_play_fails(self, verifier):
        respx.get(STEAM_APPDETAILS_URL).mock(
            return_value=httpx.Response(200, text=load_fixture("steam_appdetails_f2p.json"))
        )
        result = verifier.verify(steam_offer(external_id="777002", title="Hexforge Tactics"))
        assert result.status is VerificationStatus.FAILED
        assert "free-to-play" in result.detail

    @respx.mock
    def test_free_weekend_name_fails(self, verifier):
        respx.get(STEAM_APPDETAILS_URL).mock(
            return_value=httpx.Response(200, text=load_fixture("steam_appdetails_weekend.json"))
        )
        result = verifier.verify(steam_offer(external_id="777003", title="Free Weekend Brawler"))
        assert result.status is VerificationStatus.FAILED

    @respx.mock
    def test_ordinary_discount_fails(self, verifier):
        payload = {
            "777004": {
                "success": True,
                "data": {
                    "type": "game",
                    "name": "Half Price Game",
                    "is_free": False,
                    "price_overview": {"initial": 1999, "final": 999, "discount_percent": 50},
                },
            }
        }
        respx.get(STEAM_APPDETAILS_URL).mock(return_value=httpx.Response(200, json=payload))
        result = verifier.verify(steam_offer(external_id="777004", title="Half Price Game"))
        assert result.status is VerificationStatus.FAILED

    @respx.mock
    def test_unavailable_becomes_unverified(self, verifier):
        respx.get(STEAM_APPDETAILS_URL).mock(return_value=httpx.Response(503))
        result = verifier.verify(steam_offer())
        assert result.status is VerificationStatus.UNVERIFIED
        assert "unavailable" in result.detail


class TestGogVerification:
    @respx.mock
    def test_product_api_confirms_game(self, verifier):
        respx.get(GOG_PRODUCT_URL.format(product_id="1207658691")).mock(
            return_value=httpx.Response(200, text=load_fixture("gog_product.json"))
        )
        offer = RawOffer(
            source=SourceKind.GOG,
            store=Store.GOG,
            external_id="1207658691",
            title="Echoes of the Deep",
            claim_url="https://www.gog.com/game/echoes_of_the_deep",
            price_original=19.99,
            price_current=0.0,
            metadata={"product_type": "game", "is_free": True},
        )
        result = verifier.verify(offer)
        assert result.status is VerificationStatus.VERIFIED

    @respx.mock
    def test_title_mismatch_is_unverified(self, verifier):
        respx.get(GOG_PRODUCT_URL.format(product_id="1207658691")).mock(
            return_value=httpx.Response(200, json={"title": "Other Game", "game_type": "game"})
        )
        offer = RawOffer(
            source=SourceKind.GOG,
            store=Store.GOG,
            external_id="1207658691",
            title="Echoes of the Deep",
            claim_url="https://www.gog.com/game/echoes_of_the_deep",
            price_original=19.99,
            price_current=0.0,
        )
        result = verifier.verify(offer)
        assert result.status is VerificationStatus.UNVERIFIED

    @respx.mock
    def test_fallback_to_gog_ajax_data(self, verifier):
        respx.get(GOG_PRODUCT_URL.format(product_id="1207658691")).mock(
            return_value=httpx.Response(503)
        )
        offer = RawOffer(
            source=SourceKind.GOG,
            store=Store.GOG,
            external_id="1207658691",
            title="Echoes of the Deep",
            claim_url="https://www.gog.com/game/echoes_of_the_deep",
            price_original=19.99,
            price_current=0.0,
            metadata={"product_type": "game", "is_free": True},
        )
        result = verifier.verify(offer)
        assert result.status is VerificationStatus.VERIFIED
        assert result.source == "gog games ajax"


class TestEpicVerification:
    def _epic_offer(self) -> RawOffer:
        return RawOffer(
            source=SourceKind.EPIC,
            store=Store.EPIC,
            external_id="epic-offer-1001",
            title="Celestia: Void Runners",
            claim_url="https://store.epicgames.com/p/celestia-void-runners",
            raw={
                "promotion": {
                    "startDate": "2026-12-15T16:00:00.000Z",
                    "endDate": "2026-12-22T16:00:00.000Z",
                    "discountSetting": {"discountType": "PERCENTAGE", "discountPercentage": 0},
                }
            },
        )

    @respx.mock
    def test_verified_with_content_api_confirmation(self, verifier):
        respx.get(EPIC_CONTENT_URL.format(slug="celestia-void-runners")).mock(
            return_value=httpx.Response(200, json={"data": {"namespace": "celestia-void"}})
        )
        result = verifier.verify(self._epic_offer())
        assert result.status is VerificationStatus.VERIFIED

    @respx.mock
    def test_verified_via_promotion_window_when_content_api_down(self, verifier):
        respx.get(EPIC_CONTENT_URL.format(slug="celestia-void-runners")).mock(
            return_value=httpx.Response(503)
        )
        result = verifier.verify(self._epic_offer())
        assert result.status is VerificationStatus.VERIFIED
        assert "announced window" in result.detail

    @respx.mock
    def test_unverified_without_promotion_record(self, verifier):
        offer = self._epic_offer()
        offer.raw = {}
        respx.get(EPIC_CONTENT_URL.format(slug="celestia-void-runners")).mock(
            return_value=httpx.Response(404)
        )
        result = verifier.verify(offer)
        assert result.status is VerificationStatus.UNVERIFIED


@respx.mock
def test_unknown_store_is_unverified(verifier):
    offer = RawOffer(
        source=SourceKind.GGDEALS,
        store=None,
        external_id="",
        title="Mystery Game",
    )
    result = verifier.verify(offer)
    assert result.status is VerificationStatus.UNVERIFIED
