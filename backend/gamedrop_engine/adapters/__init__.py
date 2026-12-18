"""Adapter registry."""

from .base import FetchResult, StoreAdapter
from .epic import EpicAdapter
from .gog import GogAdapter
from .ggdeals import GgDealsAdapter
from .isthereanydeal import IsThereAnyDealAdapter
from .rss_hints import StoreNewsRssAdapter
from .steam import SteamAdapter

ADAPTERS: dict[str, type[StoreAdapter]] = {
    "epic": EpicAdapter,
    "steam": SteamAdapter,
    "gog": GogAdapter,
    "ggdeals": GgDealsAdapter,
    "isthereanydeal": IsThereAnyDealAdapter,
    "store-news-rss": StoreNewsRssAdapter,
}

__all__ = [
    "ADAPTERS",
    "FetchResult",
    "StoreAdapter",
    "EpicAdapter",
    "SteamAdapter",
    "GogAdapter",
    "GgDealsAdapter",
    "IsThereAnyDealAdapter",
    "StoreNewsRssAdapter",
]
