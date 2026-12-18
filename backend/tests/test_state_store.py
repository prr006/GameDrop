"""Persistent notification-state store tests."""

from __future__ import annotations

import json

from gamedrop_engine.state_store import FileStateStore, MAX_ENTRIES


def test_file_state_roundtrip(tmp_path):
    store = FileStateStore(tmp_path / "state.json")
    assert store.load() == {"version": 1, "offers": {}}

    store.save({"offers": {"steam:1": {"title": "X", "notified": {"new": "t"}}}})
    loaded = store.load()
    assert loaded["offers"]["steam:1"]["title"] == "X"
    assert loaded["offers"]["steam:1"]["notified"]["new"] == "t"


def test_corrupt_state_file_starts_fresh(tmp_path):
    path = tmp_path / "state.json"
    path.write_text("{not json", encoding="utf-8")
    store = FileStateStore(path)
    assert store.load() == {"version": 1, "offers": {}}


def test_state_is_pruned_to_most_recent_entries(tmp_path):
    store = FileStateStore(tmp_path / "state.json")
    offers = {
        f"steam:{i}": {"last_seen": f"2026-12-{i:02d}T00:00:00+00:00"}
        for i in range(1, MAX_ENTRIES + 11)
    }
    store.save({"offers": offers})
    loaded = store.load()
    assert len(loaded["offers"]) == MAX_ENTRIES
    assert "steam:60" in loaded["offers"]   # most recent kept
    assert "steam:1" not in loaded["offers"]


def test_atomic_write_leaves_no_tmp_behind(tmp_path):
    store = FileStateStore(tmp_path / "state.json")
    store.save({"offers": {"a": {"last_seen": "t"}}})
    assert (tmp_path / "state.json").exists()
    assert not list(tmp_path.glob("*.tmp"))
    json.loads((tmp_path / "state.json").read_text())
