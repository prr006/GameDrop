"""Persistent state for notification de-duplication across scheduled runs.

Two backends with the same interface:

* :class:`FileStateStore` — a small JSON file. In GitHub Actions the
  workflow commits it back to the repository (durable, transparent, no
  extra services required) or restores it from the Actions cache.
* :class:`SupabaseStateStore` — optional, used when a Supabase project is
  configured.

The state is only ever *best-effort* server memory: the mobile app keeps
its own seen-tracking and suppresses duplicate notifications on-device.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any, Protocol

from .logging_utils import get_logger

log = get_logger("state")

STATE_VERSION = 1
MAX_ENTRIES = 500


class StateStore(Protocol):
    def load(self) -> dict[str, Any]: ...
    def save(self, state: dict[str, Any]) -> None: ...


def _prune(state: dict[str, Any]) -> dict[str, Any]:
    offers = state.get("offers") or {}
    if len(offers) <= MAX_ENTRIES:
        return state
    # Keep the most recently seen entries.
    ordered = sorted(
        offers.items(),
        key=lambda kv: (kv[1] or {}).get("last_seen", ""),
        reverse=True,
    )
    state["offers"] = dict(ordered[:MAX_ENTRIES])
    return state


class FileStateStore:
    """JSON-file state (the default no-Supabase persistent backend)."""

    def __init__(self, path: str | Path) -> None:
        self.path = Path(path)

    def load(self) -> dict[str, Any]:
        if not self.path.exists():
            return {"version": STATE_VERSION, "offers": {}}
        try:
            data = json.loads(self.path.read_text(encoding="utf-8"))
        except (OSError, ValueError):
            log.warning("state file unreadable; starting fresh", extra={"path": str(self.path)})
            return {"version": STATE_VERSION, "offers": {}}
        if not isinstance(data, dict):
            return {"version": STATE_VERSION, "offers": {}}
        data.setdefault("offers", {})
        return data

    def save(self, state: dict[str, Any]) -> None:
        state = _prune(dict(state))
        state["version"] = STATE_VERSION
        self.path.parent.mkdir(parents=True, exist_ok=True)
        tmp = self.path.with_suffix(".tmp")
        tmp.write_text(json.dumps(state, indent=2, sort_keys=True), encoding="utf-8")
        tmp.replace(self.path)


class SupabaseStateStore:
    """State kept in a Supabase table (optional; requires the project)."""

    def __init__(self, client: Any, table: str = "engine_state") -> None:
        self.client = client
        self.table = table

    def load(self) -> dict[str, Any]:
        try:
            rows = self.client.select(self.table, {"key": "eq.notification-state"})
        except Exception as exc:  # noqa: BLE001 - storage must never crash runs
            log.warning("supabase state load failed", extra={"error": str(exc)})
            return {"version": STATE_VERSION, "offers": {}}
        if rows and isinstance(rows, list):
            value = rows[0].get("value")
            if isinstance(value, dict):
                value.setdefault("offers", {})
                return value
        return {"version": STATE_VERSION, "offers": {}}

    def save(self, state: dict[str, Any]) -> None:
        state = _prune(dict(state))
        state["version"] = STATE_VERSION
        try:
            self.client.upsert(
                self.table,
                [{"key": "notification-state", "value": state}],
            )
        except Exception as exc:  # noqa: BLE001
            log.warning("supabase state save failed", extra={"error": str(exc)})
