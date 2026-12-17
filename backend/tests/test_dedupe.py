"""Unit tests for offer deduplication."""

from __future__ import annotations

from datetime import timedelta

from gamedrop_engine.dedupe import dedupe, merge_offer
from gamedrop_engine.models import (
    Offer,
    SourceKind,
    Store,
    VerificationResult,
    VerificationStatus,
    utcnow,
)


def make_offer(*, fingerprint="steam:123", source=SourceKind.STEAM, **overrides) -> Offer:
    base = dict(
        fingerprint=fingerprint,
        store=Store.STEAM,
        title="Driftland",
        claim_url="https://store.steampowered.com/app/123/",
        source=source,
        external_id="123",
    )
    base.update(overrides)
    return Offer(**base)


class TestMerge:
    def test_verified_wins_over_unverified(self):
        a = make_offer(verification=VerificationResult(status=VerificationStatus.UNVERIFIED, source="none"))
        b = make_offer(verification=VerificationResult(status=VerificationStatus.VERIFIED, source="steam appdetails"))
        merged = merge_offer(a, b)
        assert merged.verification.status is VerificationStatus.VERIFIED

    def test_known_end_date_wins(self):
        now = utcnow()
        a = make_offer(ends_at=None)
        b = make_offer(ends_at=now + timedelta(days=3))
        merged = merge_offer(a, b)
        assert merged.ends_at is not None

    def test_missing_fields_filled_from_loser(self):
        a = make_offer(cover_url=None, description=None, ends_at=None)
        b = make_offer(
            cover_url="https://img/cover.jpg",
            description="desc",
            ends_at=utcnow() + timedelta(days=1),
        )
        merged = merge_offer(a, b)
        assert merged.cover_url == "https://img/cover.jpg"
        assert merged.description == "desc"
        assert merged.ends_at is not None


class TestDedupe:
    def test_identical_fingerprints_collapse(self):
        offers = [make_offer(), make_offer(title="Driftland (EN)")]
        merged = dedupe(offers)
        assert len(merged) == 1

    def test_different_fingerprints_kept(self):
        offers = [
            make_offer(fingerprint="steam:1", external_id="1", title="First Game"),
            make_offer(fingerprint="steam:2", external_id="2", title="Second Game"),
        ]
        assert len(dedupe(offers)) == 2

    def test_cross_source_duplicates_collapse(self):
        official = make_offer(
            source=SourceKind.STEAM,
            verification=VerificationResult(status=VerificationStatus.VERIFIED, source="steam appdetails"),
        )
        aggregator = make_offer(
            source=SourceKind.GGDEALS,
            verification=VerificationResult(status=VerificationStatus.UNVERIFIED, source="none"),
        )
        merged = dedupe([official, aggregator])
        assert len(merged) == 1
        assert merged[0].verification.status is VerificationStatus.VERIFIED
        assert merged[0].source is SourceKind.STEAM

    def test_order_preserved(self):
        offers = [
            make_offer(fingerprint="a:1", external_id="1", title="Alpha"),
            make_offer(fingerprint="b:2", external_id="2", title="Beta"),
            make_offer(fingerprint="c:3", external_id="3", title="Gamma"),
        ]
        assert [o.fingerprint for o in dedupe(offers)] == ["a:1", "b:2", "c:3"]

    def test_cross_source_title_merge(self):
        # GG.deals reports the game without a native id; the official Steam
        # adapter reports it with appid 123. Same store + same title -> merge.
        official = make_offer(
            fingerprint="steam:123",
            source=SourceKind.STEAM,
            external_id="123",
            title="Driftland: The Magic Revival",
            verification=VerificationResult(status=VerificationStatus.VERIFIED, source="steam appdetails"),
        )
        aggregator = make_offer(
            fingerprint="steam:driftland-the-magic-revival",
            source=SourceKind.GGDEALS,
            external_id="",
            title="Driftland: The Magic Revival",
        )
        merged = dedupe([aggregator, official])
        assert len(merged) == 1
        assert merged[0].fingerprint == "steam:123"
        assert merged[0].verification.status is VerificationStatus.VERIFIED

    def test_same_title_different_stores_kept(self):
        offers = [
            make_offer(fingerprint="steam:1", external_id="1", title="Same Game"),
            make_offer(
                fingerprint="gog:2",
                external_id="2",
                title="Same Game",
                store=Store.GOG,
                source=SourceKind.GOG,
            ),
        ]
        assert len(dedupe(offers)) == 2

    def test_title_merge_fills_missing_fields(self):
        a = make_offer(
            fingerprint="gog:echoes",
            external_id="",
            title="Echoes of the Deep",
            source=SourceKind.GGDEALS,
            store=Store.GOG,
            ends_at=None,
        )
        b = make_offer(
            fingerprint="gog:1207658691",
            external_id="1207658691",
            title="Echoes of the Deep",
            source=SourceKind.GOG,
            store=Store.GOG,
            ends_at=utcnow(),
        )
        merged = dedupe([a, b])
        assert len(merged) == 1
        assert merged[0].fingerprint == "gog:1207658691"
        assert merged[0].ends_at is not None
