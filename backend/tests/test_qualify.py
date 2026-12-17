"""Unit tests for the free-to-keep qualification rules."""

from __future__ import annotations

from datetime import timedelta

import pytest

from gamedrop_engine.models import OfferStatus, RawOffer, SourceKind, Store
from gamedrop_engine.qualify import looks_like_full_game, looks_paid_now, qualifies


def make_offer(**overrides) -> RawOffer:
    base = dict(
        source=SourceKind.EPIC,
        store=Store.EPIC,
        external_id="x1",
        title="Some Great Game",
        claim_url="https://store.epicgames.com/p/some-great-game",
        price_original=19.99,
        price_current=0.0,
    )
    base.update(overrides)
    return RawOffer(**base)


class TestFullGameDetection:
    def test_plain_title_is_full_game(self):
        ok, reason = looks_like_full_game(make_offer())
        assert ok and reason == "full_game"

    @pytest.mark.parametrize(
        "title",
        [
            "Super Game Demo",
            "Super Game Trial",
            "Super Game Free Weekend",
            "Super Game Free Week",
            "Warzone Online (Free-to-Play)",
            "Super Game DLC",
            "Super Game Add-on",
            "Super Game Soundtrack",
            "Super Game 50% Off",
        ],
    )
    def test_excluded_titles(self, title):
        ok, reason = looks_like_full_game(make_offer(title=title))
        assert not ok
        assert reason.startswith("excluded_pattern:")

    def test_dlc_product_type_excluded(self):
        ok, reason = looks_like_full_game(
            make_offer(metadata={"product_type": "dlc"})
        )
        assert not ok and reason == "non_game_product_type:dlc"

    def test_epic_not_base_game_excluded(self):
        ok, reason = looks_like_full_game(make_offer(metadata={"is_base_game": False}))
        assert not ok and reason == "not_base_game"


class TestAlwaysFreeDetection:
    def test_paid_now_free_passes(self):
        ok, reason = looks_paid_now(make_offer())
        assert ok and reason == "paid_now_free"

    def test_free_to_play_flag_excluded(self):
        ok, reason = looks_paid_now(make_offer(metadata={"is_free_to_play": True}))
        assert not ok and reason == "free_to_play_flag"

    def test_zero_original_price_excluded(self):
        ok, reason = looks_paid_now(make_offer(price_original=0.0))
        assert not ok and reason == "always_free_price"

    def test_still_paid_excluded(self):
        ok, reason = looks_paid_now(make_offer(price_original=24.99, price_current=9.99))
        assert not ok and reason == "not_free_now"

    def test_upcoming_giveaway_still_full_price_is_kept(self):
        ok, reason = looks_paid_now(
            make_offer(price_original=19.99, price_current=19.99,
                       metadata={"promotion_state": "upcoming"})
        )
        assert ok

    def test_unknown_price_kept_for_verification(self):
        ok, reason = looks_paid_now(make_offer(price_original=None, price_current=None))
        assert ok


class TestWindow:
    def test_expired_offer_is_rejected(self, frozen_now):
        offer = make_offer(starts_at=frozen_now - timedelta(days=7), ends_at=frozen_now - timedelta(hours=1))
        result, status = qualifies(offer, now=frozen_now)
        assert not result.eligible
        assert status is OfferStatus.EXPIRED
        assert "expired" in result.excluded

    def test_upcoming_offer_is_kept(self, frozen_now):
        offer = make_offer(starts_at=frozen_now + timedelta(days=2), ends_at=frozen_now + timedelta(days=9))
        result, status = qualifies(offer, now=frozen_now)
        assert result.eligible
        assert status is OfferStatus.UPCOMING

    def test_active_offer(self, frozen_now):
        offer = make_offer(starts_at=frozen_now - timedelta(days=1), ends_at=frozen_now + timedelta(days=6))
        result, status = qualifies(offer, now=frozen_now)
        assert result.eligible
        assert status is OfferStatus.ACTIVE

    def test_unknown_end_stays_active_without_inventing_deadline(self, frozen_now):
        offer = make_offer(starts_at=None, ends_at=None)
        result, status = qualifies(offer, now=frozen_now)
        assert result.eligible
        assert status is OfferStatus.ACTIVE
        assert offer.ends_at is None


class TestQualifies:
    def test_good_offer_eligible(self, frozen_now):
        offer = make_offer(starts_at=frozen_now - timedelta(days=1), ends_at=frozen_now + timedelta(days=6))
        result, status = qualifies(offer, now=frozen_now)
        assert result.eligible
        assert "full_game" in result.included
        assert "paid_now_free" in result.included

    def test_multiple_exclusions_accumulate(self, frozen_now):
        offer = make_offer(
            title="Demo",
            metadata={"product_type": "game"},
            price_original=19.99,
            price_current=9.99,
            ends_at=frozen_now - timedelta(days=1),
        )
        result, _ = qualifies(offer, now=frozen_now)
        assert not result.eligible
        assert len(result.excluded) == 3  # demo + not_free_now + expired

    def test_summary_text(self, frozen_now):
        result, _ = qualifies(make_offer(), now=frozen_now)
        assert result.summary == "full_game; paid_now_free; active_end_unknown"
