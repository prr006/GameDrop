"""Command-line interface for the GameDrop giveaway engine.

    python -m gamedrop_engine run [--dry-run] [--stores epic,steam] [--json-report path]
"""

from __future__ import annotations

import argparse
import sys

import httpx

from . import __version__
from .adapters import ADAPTERS
from .adapters.isthereanydeal import IsThereAnyDealAdapter
from .adapters.rss_hints import StoreNewsRssAdapter
from .config import Settings
from .engine import GiveawayEngine
from .logging_utils import get_logger, setup_logging
from .notify.fcm import FcmNotifier, NullNotifier
from .state_store import FileStateStore
from .storage.supabase import NullStore, SupabaseStore
from .verify import Verifier

log = get_logger("cli")


def build_parser() -> argparse.ArgumentParser:
    parser = argparse.ArgumentParser(
        prog="gamedrop_engine",
        description="GameDrop cloud giveaway engine",
    )
    parser.add_argument("--version", action="version", version=f"gamedrop_engine {__version__}")
    sub = parser.add_subparsers(dest="command", required=True)

    run = sub.add_parser("run", help="Run one discovery/ingest cycle")
    run.add_argument(
        "--dry-run",
        action="store_true",
        help="Fetch, qualify and verify only; never touch the database or FCM",
    )
    run.add_argument(
        "--stores",
        default="",
        help="Comma-separated subset of sources: epic,steam,gog,ggdeals",
    )
    run.add_argument(
        "--json-report",
        default="",
        help="Write a JSON run report to this path",
    )
    run.add_argument(
        "--state-path",
        default="",
        help="Persistent notification-state JSON (default: $GAMEDROP_STATE_PATH "
        "or backend/state/notification_state.json)",
    )
    return parser


def build_engine(
    settings: Settings, *, dry_run: bool, state_path: str = ""
) -> tuple[GiveawayEngine, httpx.Client]:
    client = httpx.Client(timeout=settings.http_timeout)
    adapters = []
    for name in settings.stores:
        if name == "isthereanydeal":
            adapters.append(
                IsThereAnyDealAdapter(
                    client,
                    api_key=settings.itad_api_key,
                    timeout=settings.http_timeout,
                    retries=settings.http_retries,
                )
            )
        elif name == "store-news-rss":
            adapters.append(
                StoreNewsRssAdapter(
                    client,
                    timeout=settings.http_timeout,
                    retries=settings.http_retries,
                )
            )
        else:
            adapters.append(
                ADAPTERS[name](
                    client,
                    timeout=settings.http_timeout,
                    retries=settings.http_retries,
                )
            )
    verifier = Verifier(
        client, timeout=settings.http_timeout, retries=settings.http_retries
    )

    if dry_run or not settings.has_supabase:
        if not dry_run:
            log.warning(
                "Supabase is not configured - running in dry-run mode, nothing is persisted",
                extra={"status": "no_credentials"},
            )
        store = NullStore()
    else:
        store = SupabaseStore(
            settings.supabase_url,
            settings.supabase_service_role_key,
            client=client,
            timeout=settings.http_timeout,
            retries=settings.http_retries,
        )

    if dry_run or not settings.enable_notify or not settings.has_fcm:
        reason = "dry-run" if dry_run else (
            "notifications disabled" if not settings.enable_notify
            else "fcm credentials not configured"
        )
        notifier = NullNotifier(reason=reason)
    else:
        notifier = FcmNotifier(
            settings.fcm_project_id,
            service_account_path=settings.fcm_service_account_json or None,
            client=client,
            timeout=settings.http_timeout,
            retries=settings.http_retries,
        )

    state = FileStateStore(state_path or settings.state_path)
    return GiveawayEngine(adapters, verifier, store, notifier, state=state), client


def main(argv: list[str] | None = None) -> int:
    args = build_parser().parse_args(argv)
    settings = Settings.from_env()
    setup_logging(settings.log_level)
    log.info("configuration loaded", extra={"status": str(settings.redacted())})

    if args.command == "run":
        selected = [s.strip() for s in args.stores.split(",") if s.strip()]
        if selected:
            unknown = [s for s in selected if s not in ADAPTERS]
            if unknown:
                print(f"unknown stores: {', '.join(unknown)}", file=sys.stderr)
                return 2
            object.__setattr__(settings, "stores", tuple(selected))

        engine, client = build_engine(
            settings, dry_run=args.dry_run, state_path=args.state_path or ""
        )
        try:
            report = engine.run(dry_run=args.dry_run, report_path=args.json_report or None)
        finally:
            client.close()

        summary = report.to_dict()
        print(
            f"run {summary['run_id']}: status={summary['status']} "
            f"offers={summary['offer_count']} dry_run={summary['dry_run']}"
        )
        for source in summary["sources"]:
            print(
                f"  {source['source']}: fetched={source['fetched']} "
                f"qualified={source['qualified']} verified={source['verified']} "
                f"new={source['new']} notified={source['notified']} "
                f"errors={len(source['errors'])}"
            )
            for err in source["errors"]:
                print(f"    - {err}")
        for event in summary.get("events", []):
            print(f"  event[{event['kind']}]: {event['title']} ({event['store']})")
        for note in summary.get("notifications", []):
            print(f"  notify: {note['status']} {note['detail']}")
        return 0 if summary["status"] in {"success", "partial"} else 1

    return 2


if __name__ == "__main__":  # pragma: no cover
    raise SystemExit(main())
