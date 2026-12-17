"""GG.deals adapter (discovery only — never authoritative).

GG.deals aggregates free-game announcements across stores. We scrape the
public "Free games" deals page as a *discovery* source. Every candidate
found here must pass verification against the official store (see
gamedrop_engine.verify) before it can ever be shown as active or pushed.

The parser is intentionally tolerant: it first looks for an embedded JSON
state blob and falls back to lightweight HTML extraction. Parser failures
are reported, never fatal.
"""

from __future__ import annotations

import html as html_lib
import json
import re
from typing import Any

from ..http_utils import SourceUnavailableError, request_with_retries
from ..logging_utils import get_logger
from ..models import RawOffer, SourceKind, Store
from .base import FetchResult, StoreAdapter

log = get_logger("adapters.ggdeals")

FREE_GAMES_URL = "https://gg.deals/deals/free-games/"

TITLE_RE = re.compile(
    r'<a[^>]+class="[^"]*game-info-title[^"]*"[^>]*href="([^"]+)"[^>]*>\s*([^<]{2,200}?)\s*</a>'
)
STORE_RE = re.compile(r'(?:alt|title)="(Steam|Epic Games Store|Epic|GOG|GOG\.com|Humble|Fanatical)"', re.I)
STATE_RE = re.compile(r"window\.__INITIAL_STATE__\s*=\s*(\{.*?\});?\s*</script>", re.S)
NEXT_DATA_RE = re.compile(r'<script id="__NEXT_DATA__" type="application/json">(.*?)</script>', re.S)

STORE_MAP = {
    "steam": Store.STEAM,
    "epic": Store.EPIC,
    "epic games": Store.EPIC,
    "epic games store": Store.EPIC,
    "gog": Store.GOG,
    "gog.com": Store.GOG,
}

EXCLUDE_TITLE_RE = re.compile(
    r"\b(demo|trial|weekend|week|dlc|pack|bundle|skin|pack)\b", re.IGNORECASE
)


class GgDealsAdapter(StoreAdapter):
    name = "ggdeals"

    def fetch(self) -> FetchResult:
        result = FetchResult()
        try:
            response = request_with_retries(
                self.client,
                "GET",
                FREE_GAMES_URL,
                attempts=self.retries,
                timeout=self.timeout,
                sleep=self._sleep,
            )
            page = response.text
        except SourceUnavailableError as exc:
            result.errors.append(f"ggdeals: fetch failed: {exc}")
            return result

        try:
            entries = self._parse(page)
        except Exception as exc:  # noqa: BLE001 - parser problems are source errors
            result.errors.append(f"ggdeals: parse failed: {exc}")
            return result

        for entry in entries:
            result.offers.append(entry)
        log.info(
            "ggdeals fetch complete",
            extra={"status": "ok", "offer": len(result.offers)},
        )
        return result

    # -- parsing -----------------------------------------------------

    def _parse(self, page: str) -> list[RawOffer]:
        blob = self._extract_state(page)
        if blob is not None:
            offers = self._parse_state(blob)
            if offers:
                return offers
        return self._parse_html(page)

    @staticmethod
    def _extract_state(page: str) -> dict[str, Any] | None:
        for pattern in (STATE_RE, NEXT_DATA_RE):
            match = pattern.search(page)
            if match:
                try:
                    return json.loads(match.group(1))
                except ValueError:
                    continue
        return None

    def _parse_state(self, blob: dict[str, Any]) -> list[RawOffer]:
        offers: list[RawOffer] = []
        for node in self._walk(blob):
            title = node.get("title") or node.get("name")
            if not isinstance(title, str) or not title.strip():
                continue
            store = Store.parse(str(node.get("store", "")))
            if store is None:
                continue
            slug = node.get("slug") or ""
            game_url = f"https://gg.deals/game/{slug}" if slug else node.get("url")
            offers.append(
                self._make_candidate(
                    title=title.strip(),
                    store=store,
                    url=game_url,
                    extra={"parsed_from": "json_state"},
                )
            )
        return offers

    @staticmethod
    def _walk(blob: Any) -> list[dict[str, Any]]:
        found: list[dict[str, Any]] = []
        stack: list[Any] = [blob]
        while stack:
            node = stack.pop()
            if isinstance(node, dict):
                if ("title" in node or "name" in node) and "store" in node:
                    found.append(node)
                stack.extend(node.values())
            elif isinstance(node, list):
                stack.extend(node)
        return found

    def _parse_html(self, page: str) -> list[RawOffer]:
        offers: list[RawOffer] = []
        for match in TITLE_RE.finditer(page):
            href, title = match.group(1), html_lib.unescape(match.group(2)).strip()
            if not title or EXCLUDE_TITLE_RE.search(title):
                continue
            # The store badge usually sits right AFTER the title within the
            # same deal row. Prefer the forward window so neighbouring rows
            # cannot leak their store label into this one; fall back to a
            # short look-behind taking the closest (last) label.
            forward = page[match.end() : match.end() + 400]
            backward = page[max(0, match.start() - 400) : match.start()]
            store = self._find_store(forward, first=True) or self._find_store(
                backward, first=False
            )
            url = href if href.startswith("http") else f"https://gg.deals{href}"
            offers.append(
                self._make_candidate(
                    title=title,
                    store=store,
                    url=url,
                    extra={"parsed_from": "html"},
                )
            )
        return offers

    @staticmethod
    def _find_store(window: str, *, first: bool) -> Store | None:
        matches = [Store.parse(m.group(1)) for m in STORE_RE.finditer(window)]
        matches = [m for m in matches if m is not None]
        if not matches:
            return None
        return matches[0] if first else matches[-1]

    def _make_candidate(
        self,
        *,
        title: str,
        store: Store | None,
        url: str | None,
        extra: dict[str, Any],
    ) -> RawOffer:
        return RawOffer(
            source=SourceKind.GGDEALS,
            store=store,
            external_id="",
            title=title,
            claim_url=None,  # claim URLs only come from official stores
            cover_url=None,
            description=None,
            starts_at=None,
            ends_at=None,
            metadata={
                **extra,
                "discovery_url": url,
                "needs_official_verification": True,
            },
            raw={"title": title, "store": store.value if store else None},
        )
