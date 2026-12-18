"""Notification event computation and dispatch.

Four event kinds (all de-duplicated through persistent state):

* ``new``       — a new qualifying giveaway appeared (active now)
* ``revealed``  — a mystery giveaway's real title was revealed
* ``expiring``  — a giveaway with a *confirmed* end date is within 24 h of
  closing (never scheduled from invented deadlines)
* ``claimable`` — a previously upcoming/unavailable offer became claimable

Duplicate prevention: every (fingerprint, kind) pair notifies at most once
until the underlying condition resets (e.g. a new promotion cycle). The
state lives in :mod:`..state_store` and survives across scheduled runs;
the mobile app mirrors the same rules locally so a re-sent push is
suppressed on-device as well.

Without FCM credentials the dispatcher records ``skipped`` results — it
never pretends a notification was delivered.
"""

from __future__ import annotations

from datetime import datetime, timedelta

from ..models import NotificationEvent, NotifyResult, Offer, OfferStatus
from ..notify.fcm import Notifier

EVENT_KINDS = ("new", "revealed", "expiring", "claimable")


def compute_events(
    offers: list[Offer],
    state: dict,
    *,
    now: datetime,
    expiring_within: timedelta = timedelta(hours=24),
) -> list[NotificationEvent]:
    """Diff the current offers against persisted state -> notification events."""
    events: list[NotificationEvent] = []
    for offer in offers:
        entry = state.get(offer.fingerprint) or {}
        notified = entry.get("notified") or {}
        was_mystery = bool(entry.get("mystery", False))
        was_status = entry.get("status")

        if not offer.is_pushable:
            continue

        # 1. New qualifying giveaway (active right now).
        if offer.status is OfferStatus.ACTIVE and "new" not in notified:
            kind = "new"
            if was_status == "upcoming" and "claimable" not in notified:
                kind = "claimable"
            events.append(NotificationEvent(kind=kind, offer=offer))

        # 2. Mystery reveal: the store now shows the real title.
        if was_mystery and not offer.mystery and "revealed" not in notified:
            events.append(
                NotificationEvent(
                    kind="revealed",
                    offer=offer,
                    detail=f"title revealed: {offer.title}",
                )
            )

        # 3. Claimable: upcoming (or otherwise not active) -> active.
        if (
            offer.status is OfferStatus.ACTIVE
            and was_status in ("upcoming", "expired")
            and "claimable" not in notified
        ):
            events.append(
                NotificationEvent(
                    kind="claimable",
                    offer=offer,
                    detail="offer window is open",
                )
            )

        # 4. Expiring soon — only with a confirmed end date.
        end = offer.ends_at
        if (
            end is not None
            and "expiring" not in notified
            and offer.status is OfferStatus.ACTIVE
        ):
            remaining = end - now
            if timedelta(0) <= remaining <= expiring_within:
                hours = max(1, int(remaining.total_seconds() // 3600))
                events.append(
                    NotificationEvent(
                        kind="expiring",
                        offer=offer,
                        detail=f"ends in about {hours}h",
                    )
                )

    # De-duplicate (fingerprint, kind) within the run.
    seen: set[tuple[str, str]] = set()
    unique: list[NotificationEvent] = []
    for event in events:
        key = (event.offer.fingerprint, event.kind)
        if key in seen:
            continue
        seen.add(key)
        unique.append(event)
    return unique


def mark_state(
    events: list[NotificationEvent],
    offers: list[Offer],
    state: dict,
    *,
    now: datetime,
) -> dict:
    """Update persisted state after a run (events marked as notified)."""
    for offer in offers:
        entry = state.setdefault(offer.fingerprint, {})
        entry["title"] = offer.title
        entry["store"] = offer.store.value
        entry["mystery"] = offer.mystery
        entry["status"] = offer.status.value
        entry["first_seen"] = entry.get("first_seen") or now.isoformat()
        entry["last_seen"] = now.isoformat()
        entry.setdefault("notified", {})
    for event in events:
        entry = state.setdefault(event.offer.fingerprint, {})
        notified = entry.setdefault("notified", {})
        notified.setdefault(event.kind, now.isoformat())
    return state


def dispatch_events(
    events: list[NotificationEvent],
    notifier: Notifier,
    *,
    dry_run: bool = False,
) -> list[NotifyResult]:
    """Send each event through the notifier (or record a dry-run result)."""
    results: list[NotifyResult] = []
    for event in events:
        if dry_run:
            results.append(
                NotifyResult(status="dry_run", detail=f"{event.kind}: {event.offer.display_title}")
            )
            continue
        results.append(notifier.notify_event(event))
    return results
