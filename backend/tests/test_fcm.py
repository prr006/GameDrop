"""Tests for FCM notification dispatch (HTTP mocked)."""

from __future__ import annotations

import json

import httpx
import pytest
import respx

from gamedrop_engine.models import NotificationEvent, Offer, SourceKind, Store, utcnow
from gamedrop_engine.notify.fcm import FCM_URL, FcmNotifier, NullNotifier


def sample_offer() -> Offer:
    return Offer(
        fingerprint="epic:epic-offer-1001",
        store=Store.EPIC,
        title="Celestia: Void Runners",
        claim_url="https://store.epicgames.com/p/celestia-void-runners",
        source=SourceKind.EPIC,
        external_id="epic-offer-1001",
        ends_at=utcnow(),
    )


class FakeCredentials:
    token = "fake-token"

    def refresh(self, _request):  # pragma: no cover - trivial
        return None


def make_notifier(client, monkeypatch) -> FcmNotifier:
    notifier = FcmNotifier("demo-project", service_account_path="/tmp/creds.json", client=client, retries=1)
    monkeypatch.setattr(notifier, "_access_token", lambda: "fake-token")
    return notifier


@respx.mock
def test_notify_sends_to_all_and_store_topics(client, monkeypatch):
    notifier = make_notifier(client, monkeypatch)
    route = respx.post(FCM_URL.format(project_id="demo-project")).mock(
        return_value=httpx.Response(200, json={"name": "projects/demo-project/messages/1"})
    )
    result = notifier.notify_new_offer(sample_offer())
    assert result.status == "sent"
    assert route.call_count == 2  # offers-all + offers-epic

    topics = []
    for call in route.calls:
        body = json.loads(call.request.content)
        topics.append(body["message"]["topic"])
        assert body["message"]["data"]["claim_url"].startswith("https://store.epicgames.com/")
        assert body["message"]["android"]["notification"]["channel_id"] == "gamedrop-offers"
        # Tap opens the offer details inside the app (deep link), where the
        # Claim button then opens the official store page.
        assert body["message"]["android"]["notification"]["click_action"].startswith("gamedrop://offer/")
    assert set(topics) == {"offers-all", "offers-epic"}


@respx.mock
def test_notify_failure_reported(client, monkeypatch):
    notifier = make_notifier(client, monkeypatch)
    respx.post(FCM_URL.format(project_id="demo-project")).mock(
        return_value=httpx.Response(500)
    )
    result = notifier.notify_new_offer(sample_offer())
    assert result.status == "failed"


@respx.mock
def test_notify_unauthorized_reported(client, monkeypatch):
    notifier = make_notifier(client, monkeypatch)
    respx.post(FCM_URL.format(project_id="demo-project")).mock(
        return_value=httpx.Response(401, json={"error": "unauthenticated"})
    )
    result = notifier.notify_new_offer(sample_offer())
    assert result.status == "failed"


def test_missing_credentials_reports_failure(client, monkeypatch):
    monkeypatch.delenv("GOOGLE_APPLICATION_CREDENTIALS", raising=False)
    notifier = FcmNotifier("demo-project", service_account_path=None, client=client, retries=1)

    def _raise():
        raise RuntimeError("no service-account credentials available")

    monkeypatch.setattr(notifier, "_access_token", _raise)
    result = notifier.notify_new_offer(sample_offer())
    assert result.status == "failed"
    assert "credentials" in result.detail


def test_null_notifier_never_pretends():
    notifier = NullNotifier()
    result = notifier.notify_new_offer(sample_offer())
    assert result.status == "skipped"
    assert result.message_id is None


def test_message_body_mentions_deadline_when_known():
    body = FcmNotifier._body(NotificationEvent(kind="new", offer=sample_offer()))
    assert "until" in body and "UTC" in body


def test_message_body_without_deadline_does_not_invent_one():
    offer = sample_offer()
    offer.ends_at = None
    body = FcmNotifier._body(NotificationEvent(kind="new", offer=offer))
    assert "until" not in body
    assert "limited time" in body
