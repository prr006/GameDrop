"""Epic Games Store adapter.

Uses Epic's public `freeGamesPromotions` endpoint (the same data the Epic
Games Store front page renders). This is official store information: the
promotion windows and discount percentages come straight from Epic.

Endpoint (public, no auth):
    https://store-site-backend-static-ipv4.ak.epicgames.com/freeGamesPromotions
"""

from __future__ import annotations

from datetime import datetime, timezone
from typing import Any

from ..http_utils import SourceUnavailableError, request_with_retries
from ..logging_utils import get_logger
from ..models import RawOffer, SourceKind, Store
from .base import FetchResult, StoreAdapter

log = get_logger("adapters.epic")

PROMOTIONS_URL = (
    "https://store-site-backend-static-ipv4.ak.epicgames.com/freeGamesPromotions"
)

# Epic offer/category paths that are never base games.
NON_GAME_CATEGORY_PATHS = {"addons", "dlc", "editors", "extras", "addons/seasonpass"}
NON_GAME_OFFER_TYPES = {"DLC", "ADD_ON", "EXECUTABLE", "OTHERS", "UNLOCKABLE", "MONEY"}


def _parse_dt(value: str | None) -> datetime | None:
    if not value:
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return parsed if parsed.tzinfo else parsed.replace(tzinfo=timezone.utc)


def _claim_url(element: dict[str, Any]) -> str | None:
    slug = element.get("productSlug") or element.get("urlSlug") or ""
    slug = slug.rstrip("/")
    if not slug:
        return None
    if "/home" in slug:  # some slugs look like "game/home"
        slug = slug.split("/home")[0]
    return f"https://store.epicgames.com/p/{slug}"


def _cover(element: dict[str, Any]) -> str | None:
    for image in element.get("keyImages", []):
        if image.get("type") in ("OfferImageWide", "Thumbnail", "DieselStoreFrontWide"):
            return image.get("url")
    return None


def _is_base_game(element: dict[str, Any]) -> bool:
    categories = {str(c.get("path", "")).lower() for c in element.get("categories", [])}
    if categories & NON_GAME_CATEGORY_PATHS:
        return False
    offer_type = str(element.get("offerType", "")).upper()
    if offer_type in NON_GAME_OFFER_TYPES:
        return False
    # "games" category or a BASE_GAME/EDITION offer type => base game.
    return bool(categories & {"games", "applications", "bundles"} or offer_type in {"BASE_GAME", "EDITION", "BASE_GAME_EDITION"})


def _promotions(element: dict[str, Any]) -> tuple[list[dict[str, Any]], list[dict[str, Any]]]:
    promos = element.get("promotions") or {}
    active: list[dict[str, Any]] = []
    upcoming: list[dict[str, Any]] = []
    for bucket, target in (
        (promos.get("promotionalOffers") or [], active),
        (promos.get("upcomingPromotionalOffers") or [], upcoming),
    ):
        for group in bucket:
            for offer in group.get("promotionalOffers", []):
                target.append(offer)
    return active, upcoming


def _is_free_to_keep(promo: dict[str, Any]) -> bool:
    """A 100% discount (discountPercentage == 0) means free to keep."""
    settings = promo.get("discountSetting") or {}
    return settings.get("discountPercentage") == 0


class EpicAdapter(StoreAdapter):
    name = "epic"

    def fetch(self) -> FetchResult:
        result = FetchResult()
        try:
            response = request_with_retries(
                self.client,
                "GET",
                PROMOTIONS_URL,
                attempts=self.retries,
                params={"locale": "en-US", "country": "US"},
                timeout=self.timeout,
                sleep=self._sleep,
            )
            payload = response.json()
        except (SourceUnavailableError, ValueError) as exc:
            result.errors.append(f"epic: fetch failed: {exc}")
            return result

        try:
            elements = payload["data"]["Catalog"]["searchStore"]["elements"]
        except (KeyError, TypeError):
            result.errors.append("epic: unexpected response shape")
            return result

        for element in elements:
            try:
                offer = self._map(element, result)
            except Exception as exc:  # noqa: BLE001 - isolate per-element failures
                result.errors.append(f"epic: failed to map element: {exc}")
                continue
            if offer is not None:
                result.offers.append(offer)
        log.info(
            "epic fetch complete",
            extra={"status": "ok", "offer": len(result.offers)},
        )
        return result

    def _map(self, element: dict[str, Any], result: FetchResult) -> RawOffer | None:
        title = str(element.get("title", "")).strip()
        if not title:
            return None
        if not _is_base_game(element):
            return None

        active, upcoming = _promotions(element)
        keep_active = [p for p in active if _is_free_to_keep(p)]
        keep_upcoming = [p for p in upcoming if _is_free_to_keep(p)]
        if not keep_active and not keep_upcoming:
            return None  # current promos are ordinary discounts, not giveaways

        promo = (keep_active or keep_upcoming)[0]
        price = element.get("price") or {}
        total = price.get("totalPrice") or {}
        original = total.get("originalPrice")
        current = total.get("discountPrice")

        # An original price of zero means an always-free (free-to-play) title
        # — not a giveaway. Qualification re-checks this; drop it early.
        if original is not None and original <= 0:
            return None

        starts = _parse_dt(promo.get("startDate"))
        ends = _parse_dt(promo.get("endDate"))

        metadata: dict[str, Any] = {
            "is_base_game": True,
            "offer_type": element.get("offerType"),
            "categories": [c.get("path") for c in element.get("categories", [])],
            "promotion_state": "active" if keep_active else "upcoming",
        }
        if original is not None:
            # Epic prices are in the minor unit (cents) of the store currency.
            metadata["price_original_minor"] = original
        return RawOffer(
            source=SourceKind.EPIC,
            store=Store.EPIC,
            external_id=str(element.get("id", "")),
            title=title,
            claim_url=_claim_url(element),
            cover_url=_cover(element),
            description=(element.get("description") or None),
            starts_at=starts,
            ends_at=ends,
            price_original=(original / 100.0) if isinstance(original, (int, float)) else None,
            price_current=(current / 100.0) if isinstance(current, (int, float)) else None,
            metadata=metadata,
            raw={
                "namespace": element.get("namespace"),
                "offerType": element.get("offerType"),
                "promotion": promo,
            },
        )
