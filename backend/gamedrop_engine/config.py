"""Environment-driven configuration. No secrets are ever hardcoded."""

from __future__ import annotations

import os
from dataclasses import dataclass, field
from pathlib import Path

try:
    from dotenv import load_dotenv
except ImportError:  # pragma: no cover - dotenv is a hard dep, this is a fallback
    load_dotenv = None  # type: ignore[assignment]


VALID_STORES = (
    "epic",
    "steam",
    "gog",
    "isthereanydeal",
    "store-news-rss",
    "ggdeals",
)


def _load_env_file() -> None:
    if load_dotenv is not None:
        load_dotenv()


@dataclass(frozen=True)
class Settings:
    supabase_url: str = ""
    supabase_service_role_key: str = ""
    supabase_anon_key: str = ""
    fcm_project_id: str = ""
    fcm_service_account_json: str = ""
    itad_api_key: str = ""
    state_path: str = "backend/state/notification_state.json"
    stores: tuple[str, ...] = VALID_STORES
    http_timeout: float = 20.0
    http_retries: int = 3
    log_level: str = "INFO"
    enable_notify: bool = True

    @classmethod
    def from_env(cls, environ: dict[str, str] | None = None) -> "Settings":
        if environ is None:
            _load_env_file()
            environ = dict(os.environ)
        stores_raw = environ.get("GAMEDROP_STORES", ",".join(VALID_STORES))
        stores = tuple(
            s.strip().lower()
            for s in stores_raw.split(",")
            if s.strip().lower() in VALID_STORES
        ) or VALID_STORES
        return cls(
            supabase_url=environ.get("SUPABASE_URL", "").rstrip("/"),
            supabase_service_role_key=environ.get("SUPABASE_SERVICE_ROLE_KEY", ""),
            supabase_anon_key=environ.get("SUPABASE_ANON_KEY", ""),
            fcm_project_id=environ.get("FCM_PROJECT_ID", ""),
            fcm_service_account_json=environ.get("FCM_SERVICE_ACCOUNT_JSON", ""),
            itad_api_key=environ.get("ITAD_API_KEY", ""),
            state_path=environ.get(
                "GAMEDROP_STATE_PATH", "backend/state/notification_state.json"
            ),
            stores=stores,
            http_timeout=float(environ.get("GAMEDROP_HTTP_TIMEOUT", "20")),
            http_retries=int(environ.get("GAMEDROP_HTTP_RETRIES", "3")),
            log_level=environ.get("GAMEDROP_LOG_LEVEL", "INFO").upper(),
            enable_notify=environ.get("GAMEDROP_ENABLE_NOTIFY", "1") == "1",
        )

    @property
    def has_supabase(self) -> bool:
        return bool(self.supabase_url and self.supabase_service_role_key)

    @property
    def has_fcm(self) -> bool:
        if not self.fcm_project_id:
            return False
        if self.fcm_service_account_json:
            return Path(self.fcm_service_account_json).exists()
        return bool(os.environ.get("GOOGLE_APPLICATION_CREDENTIALS", ""))

    def redacted(self) -> dict[str, object]:
        """Loggable view of the configuration (never includes secrets)."""
        return {
            "supabase_url": self.supabase_url or "<unset>",
            "supabase_service_role_key": "<set>" if self.supabase_service_role_key else "<unset>",
            "supabase_anon_key": "<set>" if self.supabase_anon_key else "<unset>",
            "fcm_project_id": self.fcm_project_id or "<unset>",
            "fcm_service_account_json": "<set>" if self.has_fcm else "<unset>",
            "itad_api_key": "<set>" if self.itad_api_key else "<unset>",
            "state_path": self.state_path,
            "stores": list(self.stores),
            "http_timeout": self.http_timeout,
            "http_retries": self.http_retries,
            "log_level": self.log_level,
            "enable_notify": self.enable_notify,
        }
