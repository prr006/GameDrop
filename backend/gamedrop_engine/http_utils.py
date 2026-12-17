"""HTTP helpers: timeouts, retries with exponential backoff, error types."""

from __future__ import annotations

import random
import time
from typing import Any, Callable

import httpx

from .logging_utils import get_logger

log = get_logger("http")

DEFAULT_HEADERS = {
    "User-Agent": "GameDropEngine/1.0 (+https://github.com/prr006/GameDrop)",
    "Accept": "application/json, text/html;q=0.9,*/*;q=0.8",
}


class SourceUnavailableError(RuntimeError):
    """A source could not be fetched after all retry attempts."""

    def __init__(self, url: str, detail: str) -> None:
        super().__init__(f"{url}: {detail}")
        self.url = url
        self.detail = detail


def request_with_retries(
    client: httpx.Client,
    method: str,
    url: str,
    *,
    attempts: int = 3,
    backoff_base: float = 1.0,
    sleep: Callable[[float], None] = time.sleep,
    **kwargs: Any,
) -> httpx.Response:
    """Perform an HTTP request, retrying transient failures with backoff.

    Retries on connection errors, timeouts and 5xx/429 responses.
    Raises SourceUnavailableError when all attempts fail.
    """
    headers = {**DEFAULT_HEADERS, **kwargs.pop("headers", {})}
    sleep_fn = sleep or time.sleep
    last_error = "unknown error"
    for attempt in range(1, max(1, attempts) + 1):
        try:
            response = client.request(method, url, headers=headers, **kwargs)
            if response.status_code == 429 or response.status_code >= 500:
                last_error = f"HTTP {response.status_code}"
                raise httpx.HTTPStatusError(
                    last_error, request=response.request, response=response
                )
            return response
        except (httpx.TimeoutException, httpx.TransportError, httpx.HTTPStatusError) as exc:
            last_error = str(exc) or type(exc).__name__
            if attempt >= attempts:
                break
            delay = backoff_base * (2 ** (attempt - 1)) + random.uniform(0, 0.25)
            log.warning(
                "request failed, retrying",
                extra={"url": url, "status": last_error, "duration_ms": int(delay * 1000)},
            )
            sleep_fn(delay)
    raise SourceUnavailableError(url, f"{last_error} (after {attempts} attempts)")
