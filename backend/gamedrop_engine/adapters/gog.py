"""GOG adapter.

GOG giveaways surface through the public store filter endpoint as paid
games temporarily priced at zero:

    https://www.gog.com/games/ajax/filtered?mediaType=game&price=free

A giveaway candidate is `productType == "game"` whose price is currently
free (`isFree` / `finalAmount == 0`) but whose base price is non-zero —
always-free titles (baseAmount == 0) are free-to-play and excluded.

GOG does not expose giveaway end dates through this endpoint, so no
deadline is ever invented; when unknown, `ends_at` stays null.
"""

from __future__ import annotations

from typing import Any

from ..http_utils import SourceUnavailableError, request_with_retries
from ..logging_utils import get_logger
from ..models import RawOffer, SourceKind, Store
from .base import FetchResult, StoreAdapter

log = get_logger("adapters.gog")

FILTERED_URL = "https://www.gog.com/games/ajax/filtered"


class GogAdapter(StoreAdapter):
    name = "gog"

    def fetch(self) -> FetchResult:
        result = FetchResult()
        try:
            response = request_with_retries(
                self.client,
                "GET",
                FILTERED_URL,
                attempts=self.retries,
                params={
                    "mediaType": "game",
                    "sort": "popularity",
                    "page": 1,
                    "price": "free",
                },
                timeout=self.timeout,
                sleep=self._sleep,
            )
            payload = response.json()
        except (SourceUnavailableError, ValueError) as exc:
            result.errors.append(f"gog: fetch failed: {exc}")
            return result

        products = payload.get("products") if isinstance(payload, dict) else None
        if not isinstance(products, list):
            result.errors.append("gog: unexpected response shape")
            return result

        for product in products:
            try:
                offer = self._map(product)
            except Exception as exc:  # noqa: BLE001 - isolate per-product failures
                result.errors.append(f"gog: failed to map product: {exc}")
                continue
            if offer is not None:
                result.offers.append(offer)
        log.info("gog fetch complete", extra={"status": "ok", "offer": len(result.offers)})
        return result

    def _map(self, product: dict[str, Any]) -> RawOffer | None:
        title = str(product.get("title", "")).strip()
        product_type = str(product.get("productType", "game")).lower()
        if not title or product_type != "game":
            return None

        price = product.get("price") or {}
        is_free = bool(price.get("isFree"))
        try:
            base_amount = float(price.get("baseAmount") or 0.0)
            final_amount = float(price.get("finalAmount") or 0.0)
            amount = float(price.get("amount") or 0.0)
        except (TypeError, ValueError):
            base_amount = final_amount = amount = 0.0

        currently_free = is_free or final_amount == 0.0
        if not currently_free:
            return None
        if base_amount <= 0.0 and amount <= 0.0:
            return None  # always-free title (free-to-play)

        slug = str(product.get("slug", "")).strip()
        url = str(product.get("url", "")).strip()
        claim_url = None
        if url:
            claim_url = f"https://www.gog.com{url}" if url.startswith("/") else url
        elif slug:
            claim_url = f"https://www.gog.com/game/{slug}"

        return RawOffer(
            source=SourceKind.GOG,
            store=Store.GOG,
            external_id=str(product.get("id", "")),
            title=title,
            claim_url=claim_url,
            cover_url=self._cover(product),
            description=None,
            starts_at=None,
            ends_at=None,
            price_original=base_amount or amount or None,
            price_current=final_amount,
            metadata={
                "product_type": productType if (productType := product.get("productType")) else "game",
                "is_free": currently_free,
                "discount_percentage": price.get("discountPercentage"),
            },
            raw={"price": price, "slug": slug},
        )

    @staticmethod
    def _cover(product: dict[str, Any]) -> str | None:
        image = product.get("image")
        if isinstance(image, str) and image.startswith("//"):
            return f"https:{image}"
        return image if isinstance(image, str) else None
