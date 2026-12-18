"""IsThereAnyDeal Giveaways API adapter.

Official documentation: https://docs.isthereanydeal.com/ (tag ``Giveaways``,
operation ``giveaways-v1``). The endpoint requires an API key obtained by
registering an app at https://isthereanydeal.com/apps/my/ — passed either
as the ``key`` query parameter or the ``ITAD-API-Key`` header.

Terms of Service notes (https://docs.isthereanydeal.com/#section/Terms-of-Service):

* We attribute IsThereAnyDeal with a link (``source_url`` -> the ITAD
  ``details`` page) everywhere the data is shown.
* We never present ITAD affiliate URLs as claim links. The official store
  URL embedded in the ``url`` field is extracted as separate data and kept
  only when its host matches the giveaway's official store domain — data
  is enriched from our own verification sources, never rewritten.
* We never imply affiliation with IsThereAnyDeal.

Claiming store and discovery source stay separate: an ITAD-discovered Epic
giveaway is claimed on the Epic Games Store and credited to IsThereAnyDeal.
"""

from __future__ import annotations

import re
from typing import Any
from urllib.parse import parse_qs, unquote, urlparse

import httpx

from ..models import RawOffer, SourceKind, Store
from .base import FetchResult, StoreAdapter

API_URL = "https://api.isthereanydeal.com/giveaways/v1"
MAX_PAGES = 5
PAGE_SIZE = 50

# Official claim hosts per store. Anything else is not a claim target.
STORE_HOSTS: dict[Store, tuple[str, ...]] = {
    Store.EPIC: ("epicgames.com",),
    Store.STEAM: ("steampowered.com", "steam.com"),
    Store.GOG: ("gog.com",),
    Store.HUMBLE: ("humblebundle.com",),
    Store.FANATICAL: ("fanatical.com",),
    Store.ITCH: ("itch.io",),
    Store.INDIEGALA: ("indiegala.com",),
    Store.UBISOFT: ("ubisoft.com",),
    Store.EA: ("ea.com", "origin.com"),
}

MYSTERY_HINTS = ("mystery", "undisclosed", "unknown game", "hidden game")


# ITAD reports shop *display names* ("Epic Games Store", "GOG.com",
# "Humble Bundle", ...) — normalise them to our store ids.
_SHOP_ALIASES = {
    "epic": Store.EPIC,
    "epicgames": Store.EPIC,
    "epicgamesstore": Store.EPIC,
    "steam": Store.STEAM,
    "steampowered": Store.STEAM,
    "gog": Store.GOG,
    "gogcom": Store.GOG,
    "humble": Store.HUMBLE,
    "humblebundle": Store.HUMBLE,
    "fanatical": Store.FANATICAL,
    "itch": Store.ITCH,
    "itchio": Store.ITCH,
    "indiegala": Store.INDIEGALA,
    "ubisoft": Store.UBISOFT,
    "ubisoftconnect": Store.UBISOFT,
    "uplay": Store.UBISOFT,
    "ea": Store.EA,
    "eaapp": Store.EA,
    "origin": Store.EA,
}


def _store_for_shop(name: str) -> Store | None:
    key = re.sub(r"[^a-z0-9]", "", (name or "").lower())
    if not key:
        return None
    return _SHOP_ALIASES.get(key) or Store.parse(key)


def official_target(url: str | None) -> str | None:
    """Return the official store URL embedded in an ITAD (affiliate) link.

    ITAD wraps retailer URLs in tracking redirects such as
    ``https://www.dpbolvw.net/click-…?url=https%3A%2F%2Fwww.gog.com%2F…``.
    The destination is data carried in the link; we read it out without
    altering anything and only use it when the host matches the store's
    official domain (see :func:`host_matches`).
    """
    if not url:
        return None
    parsed = urlparse(url)
    query = parse_qs(parsed.query)
    for key in ("url", "dest", "destination", "target"):
        values = query.get(key)
        if values:
            candidate = unquote(values[0]).strip()
            if candidate.startswith("http"):
                return candidate
    return url.strip() or None


def host_matches(target: str, store: Store) -> bool:
    try:
        host = (urlparse(target).hostname or "").lower()
    except ValueError:
        return False
    if not host:
        return False
    return any(host == allowed or host.endswith("." + allowed)
               for allowed in STORE_HOSTS.get(store, ()))


class IsThereAnyDealAdapter(StoreAdapter):
    """Giveaways List (``/giveaways/v1``) — the ITAD giveaway feed."""

    name = "isthereanydeal"

    def __init__(
        self,
        client: httpx.Client,
        *,
        api_key: str | None = None,
        timeout: float = 20.0,
        retries: int = 3,
        sleep=None,
    ) -> None:
        super().__init__(client, timeout=timeout, retries=retries, sleep=sleep)
        self.api_key = (api_key or "").strip()

    def fetch(self) -> FetchResult:
        result = FetchResult()
        if not self.api_key:
            result.errors.append(
                "api key not configured (set ITAD_API_KEY or the in-app key)"
            )
            return result

        entries: list[dict[str, Any]] = []
        for page in range(MAX_PAGES):
            try:
                response = self.client.get(
                    API_URL,
                    params={
                        "key": self.api_key,
                        "offset": page * PAGE_SIZE,
                        "limit": PAGE_SIZE,
                        "expired": "false",
                        "mature": "false",
                        "sort": "-publish",
                    },
                    headers={"User-Agent": "GameDrop/1.1 (+https://github.com/prr006/GameDrop)"},
                    timeout=self.timeout,
                )
            except httpx.HTTPError as exc:
                result.errors.append(f"giveaways request failed: {exc}")
                return result
            if response.status_code == 401:
                result.errors.append("api key rejected (HTTP 401)")
                return result
            if response.status_code == 429:
                result.errors.append("rate limited (HTTP 429)")
                return result
            if response.status_code != 200:
                result.errors.append(f"store unavailable (HTTP {response.status_code})")
                return result
            try:
                batch = response.json()
            except ValueError:
                result.errors.append("response could not be parsed")
                return result
            if not isinstance(batch, list):
                result.errors.append("response could not be parsed")
                return result
            entries.extend(batch)
            if len(batch) < PAGE_SIZE:
                break

        for entry in entries:
            result.offers.extend(self._entry_to_offers(entry, result))
        return result

    def _entry_to_offers(
        self, entry: dict[str, Any], result: FetchResult
    ) -> list[RawOffer]:
        shop = entry.get("shop") or {}
        store = _store_for_shop(str(shop.get("name") or ""))
        details = entry.get("details") or None
        target = official_target(entry.get("url"))
        publish = entry.get("publish")
        expiry = entry.get("expiry")

        offers: list[RawOffer] = []
        games = entry.get("games") or []
        for game in games:
            if not isinstance(game, dict):
                continue
            # Only full games qualify; DLC/loot never does.
            if str(game.get("type") or "").strip().lower() != "game":
                continue
            title = str(game.get("title") or "").strip()
            if not title:
                continue

            # PC platforms only (Windows/Mac/Linux desktop).
            platform_names = [
                str(p.get("name") or "")
                for p in (game.get("platforms") or [])
                if isinstance(p, dict)
            ]
            if platform_names and not any(
                name.lower() in ("windows", "mac", "linux") for name in platform_names
            ):
                continue

            claim_url: str | None = None
            if store is not None and target and host_matches(target, store):
                claim_url = target
            if claim_url is None:
                # Never invent a claim destination and never send users to
                # unofficial redirects — the entry is skipped and counted.
                continue

            mystery = any(h in title.lower() for h in MYSTERY_HINTS)
            assets = game.get("assets") or {}
            offers.append(
                RawOffer(
                    source=SourceKind.ITAD,
                    store=store,
                    external_id=str(game.get("id") or entry.get("id") or ""),
                    title=title,
                    claim_url=claim_url,
                    cover_url=assets.get("banner300") or assets.get("boxart"),
                    description=entry.get("note") or None,
                    starts_at=_parse_ts(publish),
                    ends_at=_parse_ts(expiry),
                    source_url=details,
                    metadata={
                        "itad_giveaway_id": entry.get("id"),
                        "itad_title": entry.get("title"),
                        "shop": shop.get("name"),
                        "product_type": "game",
                        "mystery": mystery,
                        "platforms": platform_names,
                    },
                    raw=entry,
                )
            )
        return offers


def _parse_ts(value: Any):
    from datetime import datetime

    if not value or not isinstance(value, str):
        return None
    try:
        parsed = datetime.fromisoformat(value.replace("Z", "+00:00"))
    except ValueError:
        return None
    return parsed
