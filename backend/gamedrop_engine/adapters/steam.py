"""Steam adapter.

Steam does not publish giveaway schedules, so discovery works in two steps:

1. Collect candidates: `search/results` with `maxprice=free&specials=1`
   (games currently 100% discounted) plus the `featuredcategories` specials
   list.
2. Each candidate is later verified against the official `appdetails` API
   (see gamedrop_engine.verify): a real free-to-keep promotion shows
   `price_overview.discount_percent == 100` with a non-zero original price
   and `type == "game"`. Free-to-play titles (`is_free == true`) and demos
   are excluded. Free weekends usually do not zero the base price; when
   they do, title/description markers filter them.

No promotion end dates are invented: when Steam does not expose an end
date, the offer is stored with `ends_at = null`.
"""

from __future__ import annotations

import re
from typing import Any

from ..http_utils import SourceUnavailableError, request_with_retries
from ..logging_utils import get_logger
from ..models import RawOffer, SourceKind, Store
from .base import FetchResult, StoreAdapter

log = get_logger("adapters.steam")

SEARCH_URL = "https://store.steampowered.com/search/results/"
FEATURED_URL = "https://store.steampowered.com/api/featuredcategories/"
APPDETAILS_URL = "https://store.steampowered.com/api/appdetails"

APPID_RE = re.compile(r'data-ds-appid="(\d+)"')
TITLE_RE = re.compile(r'<span class="title">([^<]+)</span>')


class SteamAdapter(StoreAdapter):
    name = "steam"

    def fetch(self) -> FetchResult:
        result = FetchResult()
        appids: dict[str, str] = {}
        self._collect_from_search(appids, result)
        self._collect_from_featured(appids, result)
        for appid, title in appids.items():
            result.offers.append(self._candidate(appid, title))
        log.info("steam fetch complete", extra={"status": "ok", "offer": len(result.offers)})
        return result

    # -- discovery ---------------------------------------------------

    def _collect_from_search(self, appids: dict[str, str], result: FetchResult) -> None:
        try:
            response = request_with_retries(
                self.client,
                "GET",
                SEARCH_URL,
                attempts=self.retries,
                params={
                    "query": "",
                    "start": 0,
                    "count": 50,
                    "maxprice": "free",
                    "specials": 1,
                    "cc": "us",
                    "l": "en",
                    "json": 1,
                },
                timeout=self.timeout,
                sleep=self._sleep,
            )
            payload = response.json()
            html = payload.get("results_html", "") if isinstance(payload, dict) else ""
        except (SourceUnavailableError, ValueError) as exc:
            result.errors.append(f"steam: search fetch failed: {exc}")
            return
        titles = TITLE_RE.findall(html)
        for index, appid in enumerate(APPID_RE.findall(html)):
            appids.setdefault(appid, titles[index] if index < len(titles) else "")

    def _collect_from_featured(self, appids: dict[str, str], result: FetchResult) -> None:
        try:
            response = request_with_retries(
                self.client,
                "GET",
                FEATURED_URL,
                attempts=self.retries,
                params={"cc": "us", "l": "en"},
                timeout=self.timeout,
                sleep=self._sleep,
            )
            payload = response.json()
        except (SourceUnavailableError, ValueError) as exc:
            result.errors.append(f"steam: featured fetch failed: {exc}")
            return
        specials = (payload.get("specials") or {}).get("items", [])
        for item in specials:
            if item.get("discount_percent") != 100:
                continue
            appid = str(item.get("id", "")).strip()
            if appid:
                appids.setdefault(appid, str(item.get("name", "")))

    # -- mapping -----------------------------------------------------

    def _candidate(self, appid: str, title: str) -> RawOffer:
        name = title or f"Steam app {appid}"
        return RawOffer(
            source=SourceKind.STEAM,
            store=Store.STEAM,
            external_id=appid,
            title=name,
            claim_url=f"https://store.steampowered.com/app/{appid}/",
            description=None,
            starts_at=None,
            ends_at=None,
            metadata={
                "is_free_to_play": False,  # unknown until verification
                "needs_appdetails_verification": True,
            },
            raw={"appid": appid},
        )
