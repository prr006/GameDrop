"""GG.deals — documented, intentionally NOT integrated.

Researched against the official API page (https://gg.deals/api/) on
2026-12-17. Findings:

* The public GG.deals API offers exactly two endpoints — **Game Prices**
  (lowest prices by Steam App ID) and **Game Bundles** (historical bundle
  data). There is **no giveaway endpoint** and no free-to-keep discovery
  feed, so the API cannot power giveaway discovery at all.
* The API terms require that links associated with API data lead to the
  corresponding **GG.deals pages** — direct links to retailers and
  automatic onward redirects to stores are not permitted without a
  separate written agreement. GameDrop's claim buttons must always lead to
  the **official store page**, so the two requirements cannot both be met.

Earlier GameDrop builds scraped the public "Free games" page; scraping is
explicitly not permitted going forward and has been removed. This adapter
now reports the limitation instead of fetching anything, so runs that
request the source fail loudly and honestly rather than silently.
"""

from __future__ import annotations

from ..models import RawOffer
from .base import FetchResult, StoreAdapter

DOCUMENTED_LIMITATION = (
    "gg.deals api has no giveaway endpoint (only Game Prices by Steam App "
    "ID and Game Bundles — https://gg.deals/api/) and its terms require "
    "links to lead to gg.deals pages instead of official store pages; "
    "page scraping is not permitted, so gg.deals cannot be used as a "
    "giveaway discovery source"
)


class GgDealsAdapter(StoreAdapter):
    """Honest placeholder: the GG.deals API cannot provide giveaway discovery."""

    name = "ggdeals"

    def fetch(self) -> FetchResult:
        result = FetchResult()
        result.errors.append(DOCUMENTED_LIMITATION)
        return result
