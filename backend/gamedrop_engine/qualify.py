"""Free-to-keep qualification rules.

Include only full games that can be permanently added to an account for
free. Exclude free-to-play games, demos, trials, free weekends, ordinary
discounts, subscription-only games, DLC/add-ons and expired giveaways.

These rules are pure functions so they can be unit tested exhaustively and
mirrored by the Flutter app's local qualification layer.
"""

from __future__ import annotations

import re
from datetime import datetime

from .models import OfferStatus, QualificationResult, RawOffer, utcnow

# Titles/descriptions matching these are never free-to-keep full games.
EXCLUSION_PATTERNS: tuple[tuple[str, re.Pattern[str]], ...] = (
    ("demo", re.compile(r"\bdemo\b", re.IGNORECASE)),
    ("trial", re.compile(r"\btrial\b", re.IGNORECASE)),
    ("free_weekend", re.compile(r"\bfree\s+weekend\b", re.IGNORECASE)),
    ("free_week", re.compile(r"\bfree\s+week\b", re.IGNORECASE)),
    ("free_to_play", re.compile(r"\bfree[-\s]?to[-\s]?play\b|\bf2p\b", re.IGNORECASE)),
    ("subscription_only", re.compile(r"\b(subscription|game\s*pass|ps\s*plus|ea\s*play)\b", re.IGNORECASE)),
    ("dlc_addon", re.compile(r"\b(dlc|add[-\s]?on|expansion|soundtrack|ost|pack|bundle|skin|cosmetic)\b", re.IGNORECASE)),
    ("discount_only", re.compile(r"\b(\d{1,2}%\s*off|sale|deal\s+of\s+the\s+week|weekend\s+deal)\b", re.IGNORECASE)),
    ("playtest_beta", re.compile(r"\b(playtest|play\s+test|closed\s+beta|open\s+beta|beta\s+key|beta\s+access)\b", re.IGNORECASE)),
    ("sweepstakes", re.compile(r"\b(sweepstake|raffle|lottery|win\s+a\s+(copy|key|prize)|key\s+drop|giveaway\s+key|instant\s+win)\b", re.IGNORECASE)),
    ("loot_items", re.compile(r"\b(in-?game\s+(item|loot|content)|skin\s+pack|currency\s+pack|weapon\s+pack)\b", re.IGNORECASE)),
)

# Metadata hints that the item is not a base game.
NON_GAME_PRODUCT_TYPES = {"dlc", "addon", "add_on", "pack", "bundle", "music", "extras", "demo", "mod"}


def _text_blob(offer: RawOffer) -> str:
    parts = [offer.title or "", offer.description or ""]
    meta = offer.metadata or {}
    for key in ("offer_type", "product_type", "type", "tags", "genres", "subtitle"):
        value = meta.get(key)
        if isinstance(value, str):
            parts.append(value)
        elif isinstance(value, (list, tuple)):
            parts.extend(str(v) for v in value)
    return " ".join(parts)


def looks_like_full_game(offer: RawOffer) -> tuple[bool, str]:
    """Reject DLC/add-ons/demos using store metadata first, text second."""
    meta = offer.metadata or {}
    product_type = str(meta.get("product_type") or meta.get("offer_type") or "").strip().lower()
    if product_type in NON_GAME_PRODUCT_TYPES:
        return False, f"non_game_product_type:{product_type}"
    # Epic marks base games as offerType BASE_GAME / category "games".
    if meta.get("is_base_game") is False:
        return False, "not_base_game"
    # Sweepstakes, key draws and subscription bundles are never free-to-keep.
    if meta.get("requires_draw") is True:
        return False, "requires_draw"
    if meta.get("requires_subscription") is True:
        return False, "requires_subscription"
    if meta.get("is_loot") is True:
        return False, "in_game_loot"
    for code, pattern in EXCLUSION_PATTERNS:
        if pattern.search(_text_blob(offer)):
            return False, f"excluded_pattern:{code}"
    return True, "full_game"


def looks_paid_now(offer: RawOffer) -> tuple[bool, str]:
    """Reject always-free (free-to-play) titles and ordinary discounts.

    A free-to-keep giveaway is a normally *paid* game temporarily priced at
    zero. When pricing information is unknown we cannot prove the game is
    free-to-play, so we keep the candidate and rely on verification.
    Upcoming giveaways are still sold at their normal price until the
    promotion starts — that is not grounds for rejection.
    """
    meta = offer.metadata or {}
    if meta.get("is_free_to_play") is True:
        return False, "free_to_play_flag"
    original = offer.price_original
    current = offer.price_current
    if original is not None and original <= 0:
        return False, "always_free_price"
    if meta.get("base_price_known") is True and original is None:
        return False, "base_price_unknown"
    if (
        original is not None
        and current is not None
        and current > 0
        and current < original
    ):
        return False, "not_free_now"  # ordinary partial discount
    return True, "paid_now_free"


def window_is_relevant(
    offer: RawOffer, *, now: datetime | None = None
) -> tuple[bool, str, OfferStatus]:
    """Check offer window; never invent deadlines when dates are unknown."""
    now = now or utcnow()
    starts, ends = offer.starts_at, offer.ends_at
    if ends is not None and ends <= now:
        return False, "expired", OfferStatus.EXPIRED
    if starts is not None and starts > now:
        return True, "upcoming", OfferStatus.UPCOMING
    if ends is None:
        return True, "active_end_unknown", OfferStatus.ACTIVE
    return True, "active", OfferStatus.ACTIVE


def qualifies(offer: RawOffer, *, now: datetime | None = None) -> tuple[QualificationResult, OfferStatus]:
    """Apply all qualification rules. Returns (result, computed status)."""
    now = now or utcnow()
    included: list[str] = []
    excluded: list[str] = []

    ok, reason = looks_like_full_game(offer)
    (included if ok else excluded).append(reason)

    ok_paid, reason_paid = looks_paid_now(offer)
    (included if ok_paid else excluded).append(reason_paid)

    relevant, reason_window, status = window_is_relevant(offer, now=now)
    (included if relevant else excluded).append(reason_window)

    eligible = not excluded
    return QualificationResult(eligible=eligible, included=included, excluded=excluded), status
