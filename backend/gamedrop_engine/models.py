"""Data models shared across the GameDrop engine."""

from __future__ import annotations

import re
import unicodedata
from dataclasses import dataclass, field
from datetime import datetime, timezone
from enum import Enum
from typing import Any


class Store(str, Enum):
    """Authoritative game stores supported by GameDrop."""

    EPIC = "epic"
    STEAM = "steam"
    GOG = "gog"

    @classmethod
    def parse(cls, value: str | None) -> "Store | None":
        if not value:
            return None
        normalized = value.strip().lower()
        aliases = {
            "epic": cls.EPIC,
            "epic games": cls.EPIC,
            "epic games store": cls.EPIC,
            "steam": cls.STEAM,
            "gog": cls.GOG,
            "gog.com": cls.GOG,
            "gog galaxy": cls.GOG,
        }
        return aliases.get(normalized)


class SourceKind(str, Enum):
    """Where a candidate offer was discovered."""

    EPIC = "epic"
    STEAM = "steam"
    GOG = "gog"
    GGDEALS = "ggdeals"


class VerificationStatus(str, Enum):
    """Outcome of cross-checking a candidate against official store data."""

    VERIFIED = "verified"          # confirmed against the official store
    UNVERIFIED = "unverified"      # could not be confirmed; never pushed
    FAILED = "failed"              # contradicted by official store data


class OfferStatus(str, Enum):
    ACTIVE = "active"
    UPCOMING = "upcoming"
    EXPIRED = "expired"


def utcnow() -> datetime:
    return datetime.now(timezone.utc)


def slugify(value: str) -> str:
    """Normalize a title into a stable slug used for fingerprints."""
    normalized = unicodedata.normalize("NFKD", value)
    normalized = normalized.encode("ascii", "ignore").decode("ascii")
    normalized = re.sub(r"[^a-zA-Z0-9]+", "-", normalized).strip("-").lower()
    return normalized or "untitled"


@dataclass
class RawOffer:
    """A candidate offer as discovered by a single source adapter."""

    source: SourceKind
    store: Store | None
    external_id: str
    title: str
    claim_url: str | None = None
    cover_url: str | None = None
    description: str | None = None
    starts_at: datetime | None = None
    ends_at: datetime | None = None
    price_original: float | None = None   # in store currency units, if known
    price_current: float | None = None
    metadata: dict[str, Any] = field(default_factory=dict)
    raw: dict[str, Any] = field(default_factory=dict)

    @property
    def fingerprint(self) -> str:
        store_key = self.store.value if self.store else self.source.value
        identity = self.external_id or slugify(self.title)
        return f"{store_key}:{identity}"


@dataclass
class QualificationResult:
    """Result of applying the free-to-keep qualification rules."""

    eligible: bool
    included: list[str] = field(default_factory=list)
    excluded: list[str] = field(default_factory=list)

    @property
    def summary(self) -> str:
        if self.eligible:
            return "; ".join(self.included) or "eligible"
        return "; ".join(self.excluded) or "not eligible"


@dataclass
class VerificationResult:
    status: VerificationStatus
    source: str
    detail: str = ""
    verified_at: datetime = field(default_factory=utcnow)


@dataclass
class Offer:
    """A normalized, qualified and (possibly) verified offer."""

    fingerprint: str
    store: Store
    title: str
    claim_url: str
    source: SourceKind
    external_id: str = ""
    cover_url: str | None = None
    description: str | None = None
    starts_at: datetime | None = None
    ends_at: datetime | None = None
    status: OfferStatus = OfferStatus.ACTIVE
    qualification: QualificationResult = field(
        default_factory=lambda: QualificationResult(eligible=True)
    )
    verification: VerificationResult = field(
        default_factory=lambda: VerificationResult(
            status=VerificationStatus.UNVERIFIED, source="none"
        )
    )
    discovered_at: datetime = field(default_factory=utcnow)

    @property
    def is_pushable(self) -> bool:
        """Only verified, eligible offers ever generate notifications."""
        return (
            self.qualification.eligible
            and self.verification.status is VerificationStatus.VERIFIED
        )

    def to_record(self) -> dict[str, Any]:
        """Row shape for the Supabase `offers` table."""
        return {
            "fingerprint": self.fingerprint,
            "store": self.store.value,
            "external_id": self.external_id,
            "title": self.title,
            "claim_url": self.claim_url,
            "cover_url": self.cover_url,
            "description": self.description,
            "starts_at": self.starts_at.isoformat() if self.starts_at else None,
            "ends_at": self.ends_at.isoformat() if self.ends_at else None,
            "status": self.status.value,
            "qualification_summary": self.qualification.summary,
            "verification_status": self.verification.status.value,
            "verification_source": self.verification.source,
            "verification_detail": self.verification.detail,
            "verified_at": self.verification.verified_at.isoformat(),
            "discovered_at": self.discovered_at.isoformat(),
            "source": self.source.value,
        }


@dataclass
class NotifyResult:
    status: str            # sent | skipped | failed | dry_run
    detail: str = ""
    message_id: str | None = None


@dataclass
class SourceReport:
    source: str
    fetched: int = 0
    qualified: int = 0
    verified: int = 0
    new: int = 0
    notified: int = 0
    errors: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "source": self.source,
            "fetched": self.fetched,
            "qualified": self.qualified,
            "verified": self.verified,
            "new": self.new,
            "notified": self.notified,
            "errors": self.errors,
        }


@dataclass
class RunReport:
    run_id: str
    started_at: datetime
    finished_at: datetime | None = None
    status: str = "running"    # running | success | partial | failed
    dry_run: bool = False
    sources: list[SourceReport] = field(default_factory=list)
    offers: list[Offer] = field(default_factory=list)
    errors: list[str] = field(default_factory=list)

    def to_dict(self) -> dict[str, Any]:
        return {
            "run_id": self.run_id,
            "started_at": self.started_at.isoformat(),
            "finished_at": self.finished_at.isoformat() if self.finished_at else None,
            "status": self.status,
            "dry_run": self.dry_run,
            "sources": [s.to_dict() for s in self.sources],
            "offer_count": len(self.offers),
            "offers": [o.to_record() for o in self.offers],
            "errors": self.errors,
        }
