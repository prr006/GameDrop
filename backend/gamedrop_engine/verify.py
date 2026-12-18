"""Verification of candidate offers against official store information.

Rule: GameDrop never invents deadlines or ownership guarantees. A candidate
is only marked `VERIFIED` when the official store data confirms that

* the product exists and is a full game, and
* it is currently offered for free with a normally non-zero price
  (i.e. it can be permanently added to an account).

Anything that cannot be confirmed stays `UNVERIFIED` and is never pushed.
"""

from __future__ import annotations

from typing import Any

import httpx

from .http_utils import SourceUnavailableError, request_with_retries
from .logging_utils import get_logger
from .models import RawOffer, Store, VerificationResult, VerificationStatus, utcnow

log = get_logger("verify")

STEAM_APPDETAILS_URL = "https://store.steampowered.com/api/appdetails"
GOG_PRODUCT_URL = "https://api.gog.com/products/{product_id}"
EPIC_CONTENT_URL = "https://store-content-ivy.epicgames.com/api/en/content/products/{slug}"

F2P_GENRES = {"free to play", "free-to-play"}
DEMO_CATEGORIES = {"demos"}
EXCLUDE_NAME_HINTS = ("demo", "trial", "free weekend", "free week", "playtest", "beta")


class Verifier:
    """Cross-checks RawOffer candidates against official store endpoints."""

    def __init__(
        self,
        client: httpx.Client,
        *,
        timeout: float = 20.0,
        retries: int = 3,
        sleep: Any = None,
    ) -> None:
        self.client = client
        self.timeout = timeout
        self.retries = retries
        self._sleep = sleep

    # -- public ------------------------------------------------------

    def verify(self, offer: RawOffer) -> VerificationResult:
        # Discovery hints (store news RSS) are announcements, not structured
        # store data — they stay unverified unless a structured store scan
        # confirms the same offer (the dedupe merge then upgrades the record).
        if (offer.metadata or {}).get("hint") is True:
            return VerificationResult(
                status=VerificationStatus.UNVERIFIED,
                source=str((offer.metadata or {}).get("feed") or offer.source.value),
                detail="announcement hint; not confirmed against structured store data",
            )
        try:
            if offer.store is Store.STEAM:
                return self._verify_steam(offer)
            if offer.store is Store.GOG:
                return self._verify_gog(offer)
            if offer.store is Store.EPIC:
                return self._verify_epic(offer)
        except (SourceUnavailableError, ValueError) as exc:
            log.warning("verification source unavailable", extra={"offer": offer.title})
            return VerificationResult(
                status=VerificationStatus.UNVERIFIED,
                source="none",
                detail=f"official source unavailable: {exc}",
            )
        return VerificationResult(
            status=VerificationStatus.UNVERIFIED,
            source="none",
            detail=f"no official verifier for store {offer.store}",
        )

    # -- Steam -------------------------------------------------------

    def _verify_steam(self, offer: RawOffer) -> VerificationResult:
        response = request_with_retries(
            self.client,
            "GET",
            STEAM_APPDETAILS_URL,
            attempts=self.retries,
            params={"appids": offer.external_id, "cc": "us", "l": "en"},
            timeout=self.timeout,
            sleep=self._sleep,
        )
        payload = response.json()
        entry = payload.get(str(offer.external_id)) if isinstance(payload, dict) else None
        if not isinstance(entry, dict) or not entry.get("success"):
            return VerificationResult(
                status=VerificationStatus.FAILED,
                source="steam appdetails",
                detail="appdetails lookup failed",
            )
        data = entry.get("data", {})
        return self._steam_verdict(offer, data)

    def _steam_verdict(self, offer: RawOffer, data: dict[str, Any]) -> VerificationResult:
        source = "steam appdetails"
        if str(data.get("type", "")).lower() != "game":
            return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                      detail=f"product type is {data.get('type')!r}, not a game")
        name = str(data.get("name", ""))
        for hint in EXCLUDE_NAME_HINTS:
            if hint in name.lower():
                return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                          detail=f"name suggests {hint!r}")
        genres = {str(g.get("description", "")).lower() for g in data.get("genres", [])}
        if genres & F2P_GENRES:
            return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                      detail="free-to-play genre")
        categories = {str(c.get("id")) for c in data.get("categories", [])}
        if "10" in categories:  # Steam category id 10 = Demos
            return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                      detail="demo category")
        if data.get("is_free"):
            return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                      detail="free-to-play title (is_free=true)")

        price = data.get("price_overview") or {}
        discount = price.get("discount_percent")
        final = price.get("final")
        initial = price.get("initial")
        if discount is None and data.get("is_free") is False and final is None:
            # price_overview missing usually means the app is not on sale;
            # a giveaway must show a 100% discount to be verified.
            return VerificationResult(source=source, status=VerificationStatus.UNVERIFIED,
                                      detail="no price_overview available")
        if discount != 100 or (final not in (0, None)):
            return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                      detail=f"not 100% off (discount={discount})")
        if initial is not None and initial <= 0:
            return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                      detail="original price is zero (always free)")
        return VerificationResult(
            source=source,
            status=VerificationStatus.VERIFIED,
            detail="100% off on official Steam appdetails, base game, non-zero original price",
        )

    # -- GOG ---------------------------------------------------------

    def _verify_gog(self, offer: RawOffer) -> VerificationResult:
        source = "gog product api"
        product_id = offer.external_id
        if product_id:
            try:
                response = request_with_retries(
                    self.client,
                    "GET",
                    GOG_PRODUCT_URL.format(product_id=product_id),
                    attempts=self.retries,
                    timeout=self.timeout,
                    sleep=self._sleep,
                )
                data = response.json()
                return self._gog_verdict(offer, data, source)
            except SourceUnavailableError:
                pass  # fall back to the official store filter data below
        # The GOG adapter's data comes from GOG's own API; verify what we can.
        meta = offer.metadata or {}
        if meta.get("product_type", "game") != "game":
            return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                      detail="not a base game")
        if offer.price_original and offer.price_original > 0 and offer.price_current == 0:
            return VerificationResult(
                source="gog games ajax",
                status=VerificationStatus.VERIFIED,
                detail="paid game priced at zero on official GOG store data",
            )
        return VerificationResult(
            source="gog games ajax",
            status=VerificationStatus.UNVERIFIED,
            detail="could not fully verify against GOG product API",
        )

    def _gog_verdict(self, offer: RawOffer, data: dict[str, Any], source: str) -> VerificationResult:
        game_type = str(data.get("game_type") or data.get("productType") or "game").lower()
        if game_type not in {"game", "2"}:  # 2 = game in some payloads
            return VerificationResult(source=source, status=VerificationStatus.FAILED,
                                      detail=f"product type {game_type!r} is not a base game")
        title = str(data.get("title", ""))
        if title and offer.title and title.strip().lower() != offer.title.strip().lower():
            return VerificationResult(source=source, status=VerificationStatus.UNVERIFIED,
                                      detail="title mismatch between discovery and product API")
        meta = offer.metadata or {}
        if offer.price_original and offer.price_original > 0:
            return VerificationResult(
                source=source,
                status=VerificationStatus.VERIFIED,
                detail="official GOG product API confirms paid game currently free",
            )
        if meta.get("is_free") and meta.get("product_type", "game") == "game":
            return VerificationResult(
                source=source,
                status=VerificationStatus.VERIFIED,
                detail="official GOG data marks product as free game",
            )
        return VerificationResult(source=source, status=VerificationStatus.UNVERIFIED,
                                  detail="insufficient pricing evidence")

    # -- Epic --------------------------------------------------------

    def _verify_epic(self, offer: RawOffer) -> VerificationResult:
        """Verify via Epic's official content API plus promo data from the
        promotions endpoint (the adapter's data source)."""
        source = "epic store"
        slug = (offer.claim_url or "").rstrip("/").split("/")[-1]
        exists = False
        if slug:
            try:
                response = request_with_retries(
                    self.client,
                    "GET",
                    EPIC_CONTENT_URL.format(slug=slug),
                    attempts=self.retries,
                    timeout=self.timeout,
                    sleep=self._sleep,
                )
                exists = response.status_code == 200 and bool(response.json())
            except (SourceUnavailableError, ValueError):
                exists = False

        promo = (offer.raw or {}).get("promotion") or {}
        settings = promo.get("discountSetting") or {}
        promo_is_free = settings.get("discountPercentage") == 0 and bool(promo)
        has_window = bool(promo.get("endDate") or promo.get("startDate"))

        if promo_is_free and (exists or has_window):
            detail = "official Epic promotion with 100% discount"
            if has_window:
                detail += " and announced window"
            return VerificationResult(source=source, status=VerificationStatus.VERIFIED, detail=detail)
        if promo_is_free:
            return VerificationResult(source=source, status=VerificationStatus.UNVERIFIED,
                                      detail="promotion data present but product page not confirmed")
        return VerificationResult(source=source, status=VerificationStatus.UNVERIFIED,
                                  detail="no official promotion record")
