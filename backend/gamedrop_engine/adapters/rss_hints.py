"""Official store news RSS hint adapter.

Two official, publicly advertised feeds are watched:

* Epic Games Store News — https://store.epicgames.com/news/rss?lang=en-US
* GOG.com News — https://www.gog.com/frontpage/rss

These are editorial feeds, not structured giveaway APIs, so entries only
ever become *hints*: recent posts about free-to-keep promotions produce a
candidate anchored to the official store URL found in the post. Hints are
marked unverified and never generate push notifications unless the same
run's structured store scan confirms the same offer (the engine then merges
the records and the RSS feed is credited as an extra discovery source).

Nothing is scraped: both feeds are ordinary RSS documents published by the
stores themselves for syndication.
"""

from __future__ import annotations

import re
import xml.etree.ElementTree as ET
from datetime import datetime, timedelta, timezone
from email.utils import parsedate_to_datetime

import httpx

from ..models import RawOffer, SourceKind, Store
from .base import FetchResult, StoreAdapter

FEEDS: tuple[tuple[str, Store, str], ...] = (
    ("epic-news-rss", Store.EPIC,
     "https://store.epicgames.com/news/rss?lang=en-US"),
    ("gog-news-rss", Store.GOG,
     "https://www.gog.com/frontpage/rss"),
)

FREE_HINT = re.compile(
    r"\b(free\s+to\s+keep|free\s+now|free\s+this\s+week|is\s+free|"
    r"giveaway|giving\s+away|freebie|on\s+the\s+house|claim\s+for\s+free)\b",
    re.IGNORECASE,
)
MOBILE_ONLY = re.compile(r"\b(for|on)\s+(mobile|android|ios|iphone|ipad)\b", re.IGNORECASE)

PRODUCT_URL = {
    Store.EPIC: re.compile(r"https?://(?:www\.)?store\.epicgames\.com/[a-z-]+/p/([\w-]+)", re.I),
    Store.GOG: re.compile(r"https?://(?:www\.)?gog\.com/(?:[a-z]{2}/)?game/([\w-]+)", re.I),
}

MAX_AGE_DAYS = 7


def _slug_to_title(slug: str) -> str:
    import re as _re

    return " ".join(w.capitalize() for w in _re.split(r"[-_]+", slug) if w)


class StoreNewsRssAdapter(StoreAdapter):
    """Produces unverified hint candidates from official store news feeds."""

    name = "store-news-rss"

    def __init__(
        self,
        client: httpx.Client,
        *,
        feeds=FEEDS,
        timeout: float = 20.0,
        retries: int = 3,
        sleep=None,
        clock=None,
    ) -> None:
        super().__init__(client, timeout=timeout, retries=retries, sleep=sleep)
        self.feeds = feeds
        self._clock = clock or (lambda: datetime.now(timezone.utc))

    def fetch(self) -> FetchResult:
        result = FetchResult()
        for feed_name, store, url in self.feeds:
            try:
                response = self.client.get(
                    url,
                    headers={"User-Agent": "GameDrop/1.1 (+https://github.com/prr006/GameDrop)"},
                    timeout=self.timeout,
                )
            except httpx.HTTPError as exc:
                result.errors.append(f"{feed_name}: request failed: {exc}")
                continue
            if response.status_code != 200:
                result.errors.append(
                    f"{feed_name}: store unavailable (HTTP {response.status_code})"
                )
                continue
            try:
                items = self._parse_items(response.text)
            except ET.ParseError:
                result.errors.append(f"{feed_name}: response could not be parsed")
                continue
            for item in items:
                offer = self._item_to_offer(feed_name, store, item)
                if offer is not None:
                    result.offers.append(offer)
        return result

    # ------------------------------------------------------------- parsing

    def _parse_items(self, text: str) -> list[dict[str, str]]:
        root = ET.fromstring(text)
        items: list[dict[str, str]] = []
        for node in root.iter("item"):
            entry = {
                (child.tag.split("}")[-1]): "".join(child.itertext()).strip()
                for child in node
            }
            # Serialized XML keeps URLs that live in markup attributes
            # (e.g. <a href="https://www.gog.com/game/…"> inside a
            # description element) — real feeds use both raw markup and
            # CDATA, so search the serialized form as well.
            entry["_xml"] = ET.tostring(node, encoding="unicode")
            items.append(entry)
        return items

    def _item_to_offer(
        self, feed_name: str, store: Store, item: dict[str, str]
    ) -> RawOffer | None:
        title = item.get("title", "")
        description = item.get("description", "")
        link = item.get("link", "")
        blob = f"{title} {description} {item.get('_xml', '')}"
        if not FREE_HINT.search(blob):
            return None
        if MOBILE_ONLY.search(title):
            return None
        if self._older_than(item.get("pubDate")):
            return None

        # Anchor on the official product URL inside the post when present.
        pattern = PRODUCT_URL.get(store)
        claim_url = link
        offer_title = title
        if pattern is not None:
            match = pattern.search(blob) or (pattern.search(link) if link else None)
            if match:
                claim_url = match.group(0)
                offer_title = _slug_to_title(match.group(1))
            elif not pattern.search(link or ""):
                # No official product URL anywhere — not actionable.
                return None

        return RawOffer(
            source=SourceKind.RSS,
            store=store,
            external_id=claim_url,
            title=offer_title,
            claim_url=claim_url,
            source_url=link or claim_url,
            metadata={
                "feed": feed_name,
                "hint": True,
                "post_title": title,
                "published": item.get("pubDate"),
            },
            raw=item,
        )

    def _older_than(self, pub_date: str | None) -> bool:
        if not pub_date:
            return True
        try:
            published = parsedate_to_datetime(pub_date)
        except (TypeError, ValueError):
            return True
        if published.tzinfo is None:
            published = published.replace(tzinfo=timezone.utc)
        return published < self._clock() - timedelta(days=MAX_AGE_DAYS)
