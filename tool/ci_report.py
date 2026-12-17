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


# GitHub caps stored annotations per level per step (~10). We also emit the
# complete report as a few large digest annotations so the full text is
# queryable through the Checks API.
DIGEST_CHUNK = 7000
DIGEST_MAX_CHUNKS = 10


def emit_digest(all_findings: list[str]) -> None:
    if not all_findings:
        return
    text = "\n".join(all_findings)
    chunks = [text[i : i + DIGEST_CHUNK] for i in range(0, len(text), DIGEST_CHUNK)]
    if len(chunks) > DIGEST_MAX_CHUNKS:
        head = chunks[: DIGEST_MAX_CHUNKS - 1]
        tail = "\n...[truncated]...\n" + "\n".join(chunks[-3:])
        chunks = head + [tail[-DIGEST_CHUNK:]]
    for index, chunk in enumerate(chunks, start=1):
        emit("notice", f"FULLREPORT chunk {index}/{len(chunks)}:\n{chunk}")


def report_analyze(path: Path) -> tuple[int, str, list[str]]:
    if not path.exists():
        return 1, f"missing {path}", []
    lines = path.read_text(errors="replace").splitlines()
    counts = {"error": 0, "warning": 0, "info": 0}
    digest: list[str] = []
    for line in lines:
        m = ANALYZE_RE.match(line)
        if not m:
            continue
        severity, msg, rel, ln, col, rule = m.groups()
        counts[severity] += 1
        kind = {"error": "error", "warning": "warning", "info": "notice"}[severity]
        emit(kind, f"{rule}: {msg}", f"app/{rel}", ln, col)
        digest.append(f"{severity} {rel}:{ln}:{col} {rule}: {msg}")
    failed = counts["error"] + counts["warning"] + counts["info"] > 0
    summary = (
        f"flutter analyze: {counts['error']} errors, "
        f"{counts['warning']} warnings, {counts['info']} infos"
    )
    if any("issues found" in line for line in lines):
        failed = not any("No issues found" in line for line in lines)
    return (1 if failed else 0), summary, digest


def report_tests(paths: list[Path]) -> tuple[int, str, list[str]]:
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
                err = str(event.get("error", ""))[:600]
                trace = str(event.get("stackTrace", ""))[:1500]
                failures.append((f"test #{test_id}", f"{err}\n{trace}"))
            elif etype == "done" and event.get("success") is False:
                if failed == 0 and not failures:
                    failed += 1
    for name, err in failures[:40]:
        emit("error", f"{name}: {err}")
    summary = f"flutter tests: {passed}/{total} passed"
    digest = [f"TESTFAIL {name}: {err}" for name, err in failures]
    if failed or failures:
        summary += f", {failed + len(failures)} failure event(s)"
        return 1, summary, digest
    return 0, summary, digest


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--analyze", default="")
    parser.add_argument("--tests", action="append", default=[])
    parser.add_argument("--stderr-tail", action="append", default=[])
    args = parser.parse_args()

    exit_code = 0
    summaries: list[str] = []
    digest: list[str] = []

    if args.analyze:
        code, summary, part = report_analyze(Path(args.analyze))
        exit_code |= code
        summaries.append(summary)
        digest.extend(part)
        print(summary)

    if args.tests:
        code, summary, part = report_tests([Path(p) for p in args.tests])
        exit_code |= code
        summaries.append(summary)
        digest.extend(part)
        print(summary)

    for tail_path in args.stderr_tail:
        tp = Path(tail_path)
        if tp.exists():
            text = tp.read_text(errors="replace")
            digest.append(f"--- head of {tail_path} ---\n{text[:9000]}")
            blocks = re.findall(
                r"EXCEPTION CAUGHT[\s\S]{0,2200}?\u2550{5,}[\s\S]{0,2000}?\u2550{5,}",
                text,
            )
            for index, block in enumerate(blocks[:3], start=1):
                digest.append(f"--- exception block {index} from {tail_path} ---\n{block[:4000]}")

    emit_digest(digest)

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
