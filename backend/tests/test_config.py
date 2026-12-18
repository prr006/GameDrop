"""Tests for configuration loading and secret redaction."""

from __future__ import annotations

from gamedrop_engine.config import VALID_STORES, Settings


def test_defaults():
    settings = Settings.from_env({})
    assert settings.stores == VALID_STORES
    assert settings.http_timeout == 20.0
    assert settings.http_retries == 3
    assert settings.enable_notify is True
    assert not settings.has_supabase
    assert not settings.has_fcm


def test_env_parsing():
    env = {
        "SUPABASE_URL": "https://demo.supabase.co/",
        "SUPABASE_SERVICE_ROLE_KEY": "secret-key",
        "SUPABASE_ANON_KEY": "anon-key",
        "FCM_PROJECT_ID": "demo",
        "GAMEDROP_STORES": "epic,gog,notastore",
        "GAMEDROP_HTTP_TIMEOUT": "5",
        "GAMEDROP_HTTP_RETRIES": "7",
        "GAMEDROP_ENABLE_NOTIFY": "0",
        "GAMEDROP_LOG_LEVEL": "debug",
    }
    settings = Settings.from_env(env)
    assert settings.supabase_url == "https://demo.supabase.co"
    assert settings.stores == ("epic", "gog")  # unknown store dropped
    assert settings.http_timeout == 5.0
    assert settings.http_retries == 7
    assert settings.enable_notify is False
    assert settings.log_level == "DEBUG"
    assert settings.has_supabase


def test_no_stores_configured_falls_back_to_all():
    settings = Settings.from_env({"GAMEDROP_STORES": ""})
    assert settings.stores == VALID_STORES


def test_redaction_never_leaks_secrets():
    env = {
        "SUPABASE_URL": "https://demo.supabase.co",
        "SUPABASE_SERVICE_ROLE_KEY": "super-secret",
        "SUPABASE_ANON_KEY": "anon-secret",
        "FCM_PROJECT_ID": "demo",
    }
    settings = Settings.from_env(env)
    redacted = settings.redacted()
    assert "super-secret" not in str(redacted)
    assert "anon-secret" not in str(redacted)
    assert redacted["supabase_service_role_key"] == "<set>"
    assert redacted["supabase_anon_key"] == "<set>"


def test_redaction_reports_unset_values():
    redacted = Settings.from_env({}).redacted()
    assert redacted["supabase_url"] == "<unset>"
    assert redacted["fcm_project_id"] == "<unset>"
