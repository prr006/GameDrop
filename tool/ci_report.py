#!/usr/bin/env python3
"""CI report helper: turn flutter analyze / flutter test output into
GitHub Actions annotations (queryable via the Checks API) and a job
summary. Exits non-zero when any input failed.

Usage:
    python3 tool/ci_report.py --analyze analyze.txt --tests test_output.jsonl [--tests2 ...]
"""

from __future__ import annotations

import argparse
import json
import os
import re
import sys
from pathlib import Path

ANALYZE_RE = re.compile(
    r"^\s*(error|warning|info)\s+•\s+(.+?)\s+•\s+(\S+?):(\d+):(\d+)\s+•\s+(\S+)\s*$"
)


def emit(kind: str, message: str, path: str = "", line: str = "", col: str = "") -> None:
    message = message.replace("%", "%25").replace("\n", "%0A").replace("\r", "")
    location = ""
    if path:
        location = f"file={path}"
        if line:
            location += f",line={line}"
        if col:
            location += f",col={col}"
        location += " "
    print(f"::{kind} {location}::{message}")


def report_analyze(path: Path) -> tuple[int, str]:
    if not path.exists():
        return 1, f"missing {path}"
    lines = path.read_text(errors="replace").splitlines()
    counts = {"error": 0, "warning": 0, "info": 0}
    for line in lines:
        m = ANALYZE_RE.match(line)
        if not m:
            continue
        severity, msg, rel, ln, col, rule = m.groups()
        counts[severity] += 1
        kind = {"error": "error", "warning": "warning", "info": "notice"}[severity]
        emit(kind, f"{rule}: {msg}", f"app/{rel}", ln, col)
    failed = counts["error"] + counts["warning"] + counts["info"] > 0
    summary = (
        f"flutter analyze: {counts['error']} errors, "
        f"{counts['warning']} warnings, {counts['info']} infos"
    )
    if any("issues found" in line for line in lines):
        failed = not any("No issues found" in line for line in lines)
    return (1 if failed else 0), summary


def report_tests(paths: list[Path]) -> tuple[int, str]:
    total = passed = failed = 0
    failures: list[tuple[str, str]] = []
    for path in paths:
        if not path.exists():
            continue
        for line in path.read_text(errors="replace").splitlines():
            try:
                event = json.loads(line)
            except ValueError:
                continue
            etype = event.get("type")
            if etype == "testDone":
                if event.get("hidden") is True:
                    continue
                total += 1
                if event.get("result") == "success":
                    passed += 1
                else:
                    failed += 1
            elif etype == "error":
                test_id = event.get("testID")
                err = str(event.get("error", ""))[:1200]
                failures.append((f"test #{test_id}", err))
            elif etype == "done" and event.get("success") is False:
                if failed == 0 and not failures:
                    failed += 1
    for name, err in failures[:40]:
        emit("error", f"{name}: {err}")
    summary = f"flutter tests: {passed}/{total} passed"
    if failed or failures:
        summary += f", {failed + len(failures)} failure event(s)"
        return 1, summary
    return 0, summary


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--analyze", default="")
    parser.add_argument("--tests", action="append", default=[])
    args = parser.parse_args()

    exit_code = 0
    summaries: list[str] = []

    if args.analyze:
        code, summary = report_analyze(Path(args.analyze))
        exit_code |= code
        summaries.append(summary)
        print(summary)

    if args.tests:
        code, summary = report_tests([Path(p) for p in args.tests])
        exit_code |= code
        summaries.append(summary)
        print(summary)

    summary_path = os.environ.get("GITHUB_STEP_SUMMARY")
    if summary_path:
        with open(summary_path, "a", encoding="utf-8") as fh:
            fh.write("## GameDrop CI\n\n")
            for line in summaries:
                fh.write(f"- {line}\n")
            if exit_code:
                fh.write("\nFailed — findings are listed as annotations.\n")
    return exit_code


if __name__ == "__main__":
    sys.exit(main())
