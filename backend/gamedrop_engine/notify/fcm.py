"""Firebase Cloud Messaging dispatch (HTTP v1).

Credentials: a Firebase/GCP service-account JSON key (never in git),
provided via FCM_SERVICE_ACCOUNT_JSON or GOOGLE_APPLICATION_CREDENTIALS.
Without credentials the NullNotifier is used and every dispatch is
recorded as `skipped` — the engine never pretends notifications were sent.

Messages are sent to store topics (`offers-epic`, `offers-steam`,
`offers-gog` and `offers-all`) so devices can honour per-store
notification preferences by subscribing/unsubscribing.
"""

from __future__ import annotations

import json
from pathlib import Path
from typing import Any, Protocol

import httpx

from ..http_utils import SourceUnavailableError, request_with_retries
from ..logging_utils import get_logger
from ..models import NotifyResult, Offer

log = get_logger("notify")

FCM_URL = "https://fcm.googleapis.com/v1/projects/{project_id}/messages:send"
SCOPES = ["https://www.googleapis.com/auth/firebase.messaging"]


class Notifier(Protocol):
    def notify_new_offer(self, offer: Offer) -> NotifyResult: ...


class NullNotifier:
    """Used when FCM credentials are not configured."""

    def __init__(self, reason: str = "fcm credentials not configured") -> None:
        self.reason = reason
        self.results: list[NotifyResult] = []

    def notify_new_offer(self, offer: Offer) -> NotifyResult:
        result = NotifyResult(status="skipped", detail=self.reason)
        self.results.append(result)
        log.info("notification skipped", extra={"offer": offer.title, "status": result.status})
        return result


class FcmNotifier:
    def __init__(
        self,
        project_id: str,
        *,
        service_account_path: str | None = None,
        client: httpx.Client | None = None,
        timeout: float = 20.0,
        retries: int = 3,
    ) -> None:
        self.project_id = project_id
        self.service_account_path = service_account_path
        self.client = client or httpx.Client(timeout=timeout)
        self.timeout = timeout
        self.retries = retries
        self._token: str | None = None

    # -- auth --------------------------------------------------------

    def _access_token(self) -> str:
        if self._token:
            return self._token
        from google.auth.transport.requests import Request
        from google.oauth2 import service_account

        path = self.service_account_path
        if not path:
            import os

            path = os.environ.get("GOOGLE_APPLICATION_CREDENTIALS", "")
        if not path or not Path(path).exists():
            raise RuntimeError("no service-account credentials available")
        credentials = service_account.Credentials.from_service_account_file(
            path, scopes=SCOPES
        )
        credentials.refresh(Request())
        self._token = credentials.token
        return self._token  # type: ignore[return-value]

    # -- dispatch ----------------------------------------------------

    def notify_new_offer(self, offer: Offer) -> NotifyResult:
        # One FCM message per topic (HTTP v1 targets a single topic per send).
        topics = ["offers-all", f"offers-{offer.store.value}"]
        message_ids: list[str] = []
        try:
            token = self._access_token()
        except RuntimeError as exc:
            result = NotifyResult(status="failed", detail=str(exc))
            log.info("notification dispatch", extra={"offer": offer.title, "status": result.status})
            return result

        for topic in topics:
            message = self._message(offer, topic)
            try:
                response = request_with_retries(
                    self.client,
                    "POST",
                    FCM_URL.format(project_id=self.project_id),
                    attempts=self.retries,
                    headers={
                        "Authorization": f"Bearer {token}",
                        "Content-Type": "application/json; charset=UTF-8",
                    },
                    content=json.dumps(message),
                    timeout=self.timeout,
                )
                if response.status_code >= 400:
                    result = NotifyResult(
                        status="failed", detail=f"FCM HTTP {response.status_code}"
                    )
                    log.info(
                        "notification dispatch",
                        extra={"offer": offer.title, "status": result.status},
                    )
                    return result
                body = response.json() if response.content else {}
                message_ids.append(str(body.get("name", "")))
            except (SourceUnavailableError, ValueError) as exc:
                result = NotifyResult(status="failed", detail=str(exc))
                log.info(
                    "notification dispatch",
                    extra={"offer": offer.title, "status": result.status},
                )
                return result

        result = NotifyResult(status="sent", message_id=",".join(message_ids))
        log.info("notification dispatch", extra={"offer": offer.title, "status": result.status})
        return result

    def _message(self, offer: Offer, topic: str) -> dict[str, Any]:
        return {
            "message": {
                "topic": topic,
                "android": {
                    "priority": "high",
                    "notification": {
                        "title": f"Free to keep: {offer.title}",
                        "body": self._body(offer),
                        "click_action": offer.claim_url,
                        "channel_id": "gamedrop-offers",
                    },
                },
                "data": {
                    "type": "new_offer",
                    "fingerprint": offer.fingerprint,
                    "title": offer.title,
                    "store": offer.store.value,
                    "claim_url": offer.claim_url,
                    "ends_at": offer.ends_at.isoformat() if offer.ends_at else "",
                    "cover_url": offer.cover_url or "",
                },
                "webpush": {
                    "fcm_options": {"link": offer.claim_url},
                },
            }
        }

    @staticmethod
    def _body(offer: Offer) -> str:
        store_name = offer.store.value.title()
        if offer.ends_at:
            return (
                f"{offer.title} is free to keep on {store_name} "
                f"until {offer.ends_at.date().isoformat()} UTC. Tap to claim."
            )
        return (
            f"{offer.title} is free to keep on {store_name} "
            f"for a limited time. Tap to claim."
        )
