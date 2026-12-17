"""Offer deduplication.

Multiple sources (e.g. GG.deals and the official store) routinely report
the same promotion under different identifiers. Collapsing happens in two
passes:

1. By fingerprint (store + native id) — exact duplicates.
2. By (store, normalized title) — cross-source duplicates where the
   aggregator record has no native id.

When two records describe the same offer we keep the one with the most
complete information: official verification wins, then a known end date,
then cover art. The winner's fingerprint (normally the store-native id)
becomes the canonical key.
"""

from __future__ import annotations

from collections import OrderedDict

from .models import Offer, VerificationStatus, slugify

_RANK = {
    VerificationStatus.VERIFIED: 3,
    VerificationStatus.UNVERIFIED: 2,
    VerificationStatus.FAILED: 1,
}


def _completeness(offer: Offer) -> tuple[int, int, int, int]:
    return (
        _RANK.get(offer.verification.status, 0),
        1 if offer.ends_at is not None else 0,
        1 if offer.cover_url else 0,
        1 if offer.external_id else 0,
    )


def merge_offer(existing: Offer, candidate: Offer) -> Offer:
    """Merge two records for the same offer, keeping the best information."""
    if _completeness(candidate) > _completeness(existing):
        winner, loser = candidate, existing
    else:
        winner, loser = existing, candidate

    winner.starts_at = winner.starts_at or loser.starts_at
    winner.ends_at = winner.ends_at or loser.ends_at
    winner.cover_url = winner.cover_url or loser.cover_url
    winner.description = winner.description or loser.description
    winner.claim_url = winner.claim_url or loser.claim_url
    winner.external_id = winner.external_id or loser.external_id
    return winner


def _title_key(offer: Offer) -> str:
    return f"{offer.store.value}:{slugify(offer.title)}"


def dedupe(offers: list[Offer]) -> list[Offer]:
    """Collapse duplicate offers; input order is preserved."""
    merged: "OrderedDict[str, Offer]" = OrderedDict()
    for offer in offers:
        key = offer.fingerprint
        if key in merged:
            merged[key] = merge_offer(merged[key], offer)
        else:
            merged[key] = offer

    # Second pass: same store + same normalized title, different fingerprint.
    result: list[Offer] = []
    position: dict[str, int] = {}
    for offer in merged.values():
        tkey = _title_key(offer)
        if tkey in position:
            pos = position[tkey]
            result[pos] = merge_offer(result[pos], offer)
        else:
            position[tkey] = len(result)
            result.append(offer)
    return result
