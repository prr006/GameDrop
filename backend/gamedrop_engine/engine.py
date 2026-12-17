"""Engine orchestration: fetch -> normalize -> qualify -> verify -> dedupe
-> persist -> notify -> track.

Each source runs in isolation with retries/timeouts; one broken source
never aborts the run. Every run is tracked with structured stats.
"""

from __future__ import annotations

import json
import uuid
from datetime import datetime
from pathlib import Path
from typing import Callable

from .adapters.base import StoreAdapter
from .dedupe import dedupe
from .logging_utils import get_logger
from .models import (
    Offer,
    OfferStatus,
    RawOffer,
    RunReport,
    SourceReport,
    VerificationStatus,
    utcnow,
)
from .notify.fcm import Notifier
from .qualify import qualifies
from .storage.supabase import Storage
from .verify import Verifier

log = get_logger("engine")


class GiveawayEngine:
    def __init__(
        self,
        adapters: list[StoreAdapter],
        verifier: Verifier,
        store: Storage,
        notifier: Notifier,
        *,
        clock: Callable[[], datetime] = utcnow,
    ) -> None:
        self.adapters = adapters
        self.verifier = verifier
        self.store = store
        self.notifier = notifier
        self.clock = clock

    def run(self, *, dry_run: bool = False, report_path: str | None = None) -> RunReport:
        report = RunReport(
            run_id=uuid.uuid4().hex[:12],
            started_at=self.clock(),
            dry_run=dry_run,
        )
        log.info("engine run started", extra={"run_id": report.run_id, "status": "running"})

        all_offers: list[Offer] = []
        for adapter in self.adapters:
            source_report = SourceReport(source=adapter.name)
            report.sources.append(source_report)
            try:
                raw_result = adapter.fetch()
            except Exception as exc:  # noqa: BLE001 - adapters should not raise; belt & braces
                source_report.errors.append(f"adapter crashed: {exc}")
                report.errors.append(f"{adapter.name}: {exc}")
                continue
            source_report.errors.extend(raw_result.errors)
            source_report.fetched = len(raw_result.offers)

            offers = self._process(raw_result.offers, source_report, dry_run=dry_run)
            all_offers.extend(offers)

        merged = dedupe(all_offers)
        report.offers = merged

        self._finalize(merged, report, dry_run=dry_run)

        report.finished_at = self.clock()
        report.status = self._status(report)
        log.info(
            "engine run finished",
            extra={
                "run_id": report.run_id,
                "status": report.status,
                "offer": len(report.offers),
            },
        )
        if not dry_run:
            try:
                self.store.record_run(report)
            except Exception as exc:  # noqa: BLE001 - run tracking must not kill the run
                report.errors.append(f"record_run failed: {exc}")
        if report_path:
            Path(report_path).write_text(json.dumps(report.to_dict(), indent=2))
        return report

    # -- pipeline steps ---------------------------------------------

    def _process(
        self, raw_offers: list[RawOffer], source_report: SourceReport, *, dry_run: bool
    ) -> list[Offer]:
        offers: list[Offer] = []
        for raw in raw_offers:
            qualification, status = qualifies(raw, now=self.clock())
            if not qualification.eligible:
                log.debug(
                    "offer rejected by qualification rules",
                    extra={"offer": raw.title, "status": qualification.summary},
                )
                continue
            source_report.qualified += 1

            verification = self.verifier.verify(raw)
            if verification.status is VerificationStatus.FAILED:
                log.info(
                    "offer failed verification",
                    extra={"offer": raw.title, "status": verification.detail},
                )
                continue
            if verification.status is VerificationStatus.VERIFIED:
                source_report.verified += 1

            offer = Offer(
                fingerprint=raw.fingerprint,
                store=raw.store or _store_from_source(raw),
                title=raw.title,
                claim_url=raw.claim_url or "",
                source=raw.source,
                external_id=raw.external_id,
                cover_url=raw.cover_url,
                description=raw.description,
                starts_at=raw.starts_at,
                ends_at=raw.ends_at,
                status=status,
                qualification=qualification,
                verification=verification,
            )
            offers.append(offer)
        return offers

    def _finalize(self, offers: list[Offer], report: RunReport, *, dry_run: bool) -> None:
        if dry_run:
            for source_report in report.sources:
                source_report.new = sum(
                    1 for o in offers if o.source.value == source_report.source
                )
            return

        existing = self.store.find_existing([o.fingerprint for o in offers]) or set()
        now = self.clock()

        # Persist everything we know about (upsert updates verification).
        try:
            self.store.upsert_offers(offers)
        except Exception as exc:  # noqa: BLE001
            report.errors.append(f"upsert_offers failed: {exc}")

        # Mark offers whose window has closed as expired.
        expired = [
            o.fingerprint
            for o in offers
            if o.ends_at is not None and o.ends_at <= now
        ]
        if offers:
            try:
                self.store.mark_expired(expired)
            except Exception as exc:  # noqa: BLE001
                report.errors.append(f"mark_expired failed: {exc}")

        # Notify only for NEW, verified, active/upcoming offers.
        entries: list[dict] = []
        for offer in offers:
            source_report = self._source_report(report, offer.source.value)
            if offer.fingerprint in existing:
                continue
            if source_report is not None:
                source_report.new += 1
            if not offer.is_pushable:
                continue
            result = self.notifier.notify_new_offer(offer)
            if source_report is not None and result.status in {"sent", "dry_run"}:
                source_report.notified += 1
            entries.append(
                {
                    "dedupe_key": offer.fingerprint,
                    "fingerprint": offer.fingerprint,
                    "title": offer.title,
                    "store": offer.store.value,
                    "claim_url": offer.claim_url,
                    "status": result.status,
                    "detail": result.detail,
                    "message_id": result.message_id,
                    "sent_at": now.isoformat(),
                }
            )
        if entries:
            try:
                self.store.insert_notifications(entries)
            except Exception as exc:  # noqa: BLE001
                report.errors.append(f"insert_notifications failed: {exc}")

    @staticmethod
    def _source_report(report: RunReport, name: str) -> SourceReport | None:
        for source_report in report.sources:
            if source_report.source == name:
                return source_report
        return None

    @staticmethod
    def _status(report: RunReport) -> str:
        if report.errors:
            return "failed"
        source_errors = any(s.errors for s in report.sources)
        if source_errors:
            return "partial"
        return "success"


def _store_from_source(raw: RawOffer):
    from .models import Store

    mapping = {"epic": Store.EPIC, "steam": Store.STEAM, "gog": Store.GOG}
    return mapping.get(raw.source.value, Store.EPIC)
