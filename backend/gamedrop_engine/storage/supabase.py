"""Supabase (PostgREST) persistence.

A thin REST client — no SDK required. Uses the service-role key on the
server only. All methods degrade gracefully: persistence errors are
recorded, never fatal for the discovery pipeline.
"""

from __future__ import annotations

import json
from datetime import datetime
from typing import Any, Protocol

import httpx

from ..http_utils import SourceUnavailableError, request_with_retries
from ..logging_utils import get_logger
from ..models import Offer, RunReport

log = get_logger("storage")


class Storage(Protocol):
    """Interface used by the engine (real Supabase or in-memory)."""

    def upsert_offers(self, offers: list[Offer]) -> int: ...
    def mark_expired(self, fingerprints: list[str]) -> int: ...
    def find_existing(self, fingerprints: list[str]) -> set[str]: ...
    def insert_notifications(self, entries: list[dict[str, Any]]) -> int: ...
    def record_run(self, report: RunReport) -> None: ...


class NullStore:
    """Dry-run storage: keeps everything in memory, persists nothing."""

    def __init__(self) -> None:
        self.offers: dict[str, Offer] = {}
        self.notifications: list[dict[str, Any]] = []
        self.runs: list[RunReport] = []

    def upsert_offers(self, offers: list[Offer]) -> int:
        for offer in offers:
            self.offers[offer.fingerprint] = offer
        return len(offers)

    def mark_expired(self, fingerprints: list[str]) -> int:
        count = 0
        for fp in fingerprints:
            if fp in self.offers:
                self.offers[fp].status = self.offers[fp].status  # no-op state kept in memory
                count += 1
        return count

    def find_existing(self, fingerprints: list[str]) -> set[str]:
        return {fp for fp in fingerprints if fp in self.offers}

    def insert_notifications(self, entries: list[dict[str, Any]]) -> int:
        self.notifications.extend(entries)
        return len(entries)

    def record_run(self, report: RunReport) -> None:
        self.runs.append(report)


class SupabaseStore:
    """PostgREST-backed storage. Tables: offers, notifications_log, engine_runs."""

    def __init__(
        self,
        base_url: str,
        service_role_key: str,
        *,
        client: httpx.Client | None = None,
        timeout: float = 20.0,
        retries: int = 3,
    ) -> None:
        self.base_url = base_url.rstrip("/")
        self.service_role_key = service_role_key
        self.client = client or httpx.Client(timeout=timeout)
        self.timeout = timeout
        self.retries = retries

    @property
    def _headers(self) -> dict[str, str]:
        return {
            "apikey": self.service_role_key,
            "Authorization": f"Bearer {self.service_role_key}",
            "Content-Type": "application/json",
        }

    def _rest(self, path: str) -> str:
        return f"{self.base_url}/rest/v1/{path}"

    # -- offers ------------------------------------------------------

    def upsert_offers(self, offers: list[Offer]) -> int:
        if not offers:
            return 0
        rows = [self._offer_row(o) for o in offers]
        self._post(
            "offers?on_conflict=fingerprint",
            rows,
            extra_headers={"Prefer": "resolution=merge-duplicates,return=minimal"},
        )
        return len(rows)

    @staticmethod
    def _offer_row(offer: Offer) -> dict[str, Any]:
        row = offer.to_record()
        # Postgres boolean columns come from verification status.
        row["verified"] = offer.verification.status.value == "verified"
        return row

    def mark_expired(self, fingerprints: list[str]) -> int:
        if not fingerprints:
            return 0
        encoded = ",".join(f'"{fp}"' for fp in fingerprints)
        response = request_with_retries(
            self.client,
            "PATCH",
            self._rest("offers"),
            attempts=self.retries,
            headers={
                **self._headers,
                "Prefer": "return=minimal",
            },
            params={"fingerprint": f"in.({encoded})"},
            json={"status": "expired"},
            timeout=self.timeout,
        )
        return 0 if response.status_code >= 400 else len(fingerprints)

    def find_existing(self, fingerprints: list[str]) -> set[str]:
        if not fingerprints:
            return set()
        encoded = ",".join(f'"{fp}"' for fp in fingerprints)
        response = request_with_retries(
            self.client,
            "GET",
            self._rest("offers"),
            attempts=self.retries,
            headers=self._headers,
            params={"select": "fingerprint", "fingerprint": f"in.({encoded})"},
            timeout=self.timeout,
        )
        try:
            rows = response.json()
        except ValueError:
            return set()
        return {row["fingerprint"] for row in rows if isinstance(row, dict)}

    # -- notifications ----------------------------------------------

    def insert_notifications(self, entries: list[dict[str, Any]]) -> int:
        if not entries:
            return 0
        self._post(
            "notifications_log?on_conflict=dedupe_key",
            entries,
            extra_headers={"Prefer": "resolution=ignore-duplicates,return=minimal"},
        )
        return len(entries)

    # -- runs --------------------------------------------------------

    def record_run(self, report: RunReport) -> None:
        row = {
            "run_id": report.run_id,
            "started_at": report.started_at.isoformat(),
            "finished_at": report.finished_at.isoformat() if report.finished_at else None,
            "status": report.status,
            "dry_run": report.dry_run,
            "stats": json.dumps([s.to_dict() for s in report.sources]),
            "errors": json.dumps(report.errors),
        }
        try:
            self._post("engine_runs", [row])
        except SourceUnavailableError as exc:
            log.error("failed to record engine run", extra={"status": str(exc)})

    # -- plumbing ----------------------------------------------------

    def _post(
        self,
        path: str,
        rows: list[dict[str, Any]],
        *,
        extra_headers: dict[str, str] | None = None,
    ) -> httpx.Response:
        headers = {**self._headers, **(extra_headers or {})}
        response = request_with_retries(
            self.client,
            "POST",
            self._rest(path),
            attempts=self.retries,
            headers=headers,
            content=json.dumps(rows),
            timeout=self.timeout,
        )
        if response.status_code >= 400:
            raise SourceUnavailableError(
                self._rest(path), f"HTTP {response.status_code}: {response.text[:300]}"
            )
        return response
