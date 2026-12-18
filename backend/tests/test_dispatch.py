"""Notification dispatch tests: the four event kinds + duplicate prevention."""

from __future__ import annotations

from datetime import datetime, timedelta, timezone

from gamedrop_engine.models import (
    NotificationEvent,
    NotifyResult,
    Offer,
    OfferStatus,
    SourceKind,
    Store,
    VerificationResult,
    VerificationStatus,
)
from gamedrop_engine.notify.dispatch import (
    compute_events,
    dispatch_events,
    mark_state,
)
from gamedrop_engine.notify.fcm import NullNotifier

NOW = datetime(2026, 12, 17, 12, 0, tzinfo=timezone.utc)


def make_offer(
    fingerprint: str = "steam:1",
    *,
    title: str = "Void Runners",
    status: OfferStatus = OfferStatus.ACTIVE,
    ends_at: datetime | None = None,
    mystery: bool = False,
    verified: bool = True,
) -> Offer:
    return Offer(
        fingerprint=fingerprint,
        store=Store.STEAM,
        title=title,
        claim_url="https://store.steampowered.com/app/1",
        source=SourceKind.STEAM,
        status=status,
        ends_at=ends_at,
        mystery=mystery,
        verification=VerificationResult(
            status=VerificationStatus.VERIFIED if verified else VerificationStatus.UNVERIFIED,
            source="steam appdetails",
        ),
    )


def test_new_active_offer_notifies_exactly_once():
    offer = make_offer()
    events = compute_events([offer], {}, now=NOW)
    assert [(e.kind, e.offer.fingerprint) for e in events] == [("new", "steam:1")]

    state = mark_state(events, [offer], {}, now=NOW)
    again = compute_events([offer], state, now=NOW + timedelta(hours=6))
    assert again == []  # never repeated


def test_mystery_reveal_notifies_with_real_title():
    mystery = make_offer(title="Mystery Game 4", mystery=True)
    state = mark_state([], [mystery], {}, now=NOW)

    revealed = make_offer(title="Void Runners", mystery=False)
    events = compute_events([revealed], state, now=NOW + timedelta(days=1))
    kinds = [e.kind for e in events]
    assert "revealed" in kinds
    assert all(e.offer.title == "Void Runners" for e in events if e.kind == "revealed")


def test_expiring_event_only_with_confirmed_end_date():
    soon = make_offer(ends_at=NOW + timedelta(hours=12))
    far = make_offer(fingerprint="steam:2", ends_at=NOW + timedelta(days=5))
    unknown = make_offer(fingerprint="steam:3", ends_at=None)

    events = compute_events([soon, far, unknown], {}, now=NOW)
    expiring = [e for e in events if e.kind == "expiring"]
    assert [e.offer.fingerprint for e in expiring] == ["steam:1"]

    state = mark_state(events, [soon, far, unknown], {}, now=NOW)
    assert compute_events([soon], state, now=NOW + timedelta(hours=1)) == []


def test_upcoming_becoming_active_notifies_claimable():
    upcoming = make_offer(status=OfferStatus.UPCOMING)
    state = mark_state([], [upcoming], {}, now=NOW)
    assert compute_events([upcoming], state, now=NOW) == []  # not yet claimable

    active = make_offer(status=OfferStatus.ACTIVE)
    events = compute_events([active], state, now=NOW + timedelta(days=1))
    # One notification only: "now claimable" replaces the plain "new" event
    # for an offer the user already saw as upcoming.
    assert [e.kind for e in events] == ["claimable"]


def test_unverified_offers_never_generate_events():
    unverified = make_offer(verified=False)
    assert compute_events([unverified], {}, now=NOW) == []


def test_dispatch_dry_run_and_null_notifier_never_pretend():
    offer = make_offer()
    events = compute_events([offer], {}, now=NOW)

    dry = dispatch_events(events, NullNotifier(), dry_run=True)
    assert [r.status for r in dry] == ["dry_run"]

    skipped = dispatch_events(events, NullNotifier(reason="fcm not configured"), dry_run=False)
    assert [r.status for r in skipped] == ["skipped"]
    assert skipped[0].detail == "fcm not configured"


def test_event_payload_carries_claim_and_source_urls():
    offer = make_offer(ends_at=NOW + timedelta(hours=2))
    event = NotificationEvent(kind="expiring", offer=offer, detail="ends in about 2h")
    payload = event.to_dict()
    assert payload["claim_url"] == "https://store.steampowered.com/app/1"
    assert payload["ends_at"].startswith("2026-12-17T14:00")
    assert payload["title"] == "Void Runners"
