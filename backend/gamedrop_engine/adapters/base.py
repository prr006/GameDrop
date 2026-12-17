"""Base class for store/source adapters."""

from __future__ import annotations

from abc import ABC, abstractmethod
from dataclasses import dataclass, field
from typing import Callable

import httpx

from ..models import RawOffer


@dataclass
class FetchResult:
    """Outcome of one adapter run. Errors never abort other sources."""

    offers: list[RawOffer] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)

    @property
    def ok(self) -> bool:
        return not self.errors


class StoreAdapter(ABC):
    """Fetches raw giveaway candidates from one discovery source."""

    #: Stable identifier used in logs, reports and configuration.
    name: str = "base"

    def __init__(
        self,
        client: httpx.Client,
        *,
        timeout: float = 20.0,
        retries: int = 3,
        sleep: Callable[[float], None] | None = None,
    ) -> None:
        self.client = client
        self.timeout = timeout
        self.retries = retries
        self._sleep = sleep

    @abstractmethod
    def fetch(self) -> FetchResult:
        """Return candidates. Must not raise for source-level failures."""

    def __repr__(self) -> str:  # pragma: no cover
        return f"<{type(self).__name__} name={self.name!r}>"
