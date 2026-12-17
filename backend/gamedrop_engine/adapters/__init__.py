"""Adapter registry."""

from .base import FetchResult, StoreAdapter
from .epic import EpicAdapter
from .gog import GogAdapter
from .ggdeals import GgDealsAdapter
from .steam import SteamAdapter

ADAPTERS: dict[str, type[StoreAdapter]] = {
    "epic": EpicAdapter,
    "steam": SteamAdapter,
    "gog": GogAdapter,
    "ggdeals": GgDealsAdapter,
}

__all__ = [
    "ADAPTERS",
    "FetchResult",
    "StoreAdapter",
    "EpicAdapter",
    "SteamAdapter",
    "GogAdapter",
    "GgDealsAdapter",
]
