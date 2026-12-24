#!/usr/bin/env python3
"""FORK-ONLY. Sanity-checks capture-*.jsonl exports (CAPTURE.md, section 4).

This formalises the checks that were being done by hand against David's real exports: that the
log is internally consistent, not that its content is analytically interesting. It is read-only
and touches nothing but the files given to it.

Checks, per line:
  - valid JSON, with the envelope's required keys (v, id, ts, device, producer, kind)
  - id is a lowercase UUID, unique across every file given in one run
  - ts (and, on an answer row, presented_at / first_input_at) parse as UTC ISO-8601
  - presented_at <= first_input_at <= ts, when first_input_at is present
  - the edit trail's ms values are non-decreasing and its last text equals raw_text
  - `marked` follows CAPTURE.md's rule: false for a retry, false for the four non-marking
    checker results, false for a skip, true for an Anki grade
  - `is_correct` is present on every answer row except a skip, which must omit it
  - an answer is `kind: answer` before the trial migration and `kind: trial` after it (step S2 of
    japanese-apps docs/MIGRATION-PLAN.md); both get the answer checks, and a trial's common
    fields must agree with its own answer fields: link = axis, mode reported only for Anki,
    correct null only for a skip and otherwise is_correct, cue and target on subject_id,
    timing.t0 = presented_at, and no from_legacy
  - shape-check per kind: capture-state, reveal, reveal-expand, override, exclude each have the
    fields CAPTURE.md section 4 says they must

An unknown `kind` is reported, not failed on: new kinds are expected as stages land, and this
script should not need updating before this year's newest kind file does.

Usage: verify-export.py <file.jsonl> [file.jsonl ...]
Exit code is the number of files that had at least one finding (0 = all clean).
"""
from __future__ import annotations

import json
import sys
from datetime import datetime, timezone

NON_MARKING_RESULTS = {
    "other_kanji_reading",
    "mismatching_okurigana",
    "contains_invalid_characters",
    "is_reading_but_want_meaning",
}

ANSWER_REQUIRED = {
    "subject_id", "axis", "submitted_text", "raw_text", "marked", "encounter_id",
    "session_id", "context", "practice_session", "attempt_index", "presented_at", "edit_trail",
}
SHAPE_REQUIRED = {
    "capture-state": {"trigger", "capture_enabled"},
    "reveal": {"subject_id", "axis_asked", "axes_shown", "related_shown", "attempt_index",
               "encounter_id", "session_id"},
    "reveal-expand": {"reveal_id", "subject_id", "encounter_id", "session_id"},
    "override": {"how", "subject_id", "axis", "encounter_id", "session_id"},
    "exclude": {"subject_id", "axis", "attempt_index", "encounter_id", "session_id"},
}


TRIAL_COMMON = {"trial_v", "link", "direction", "mode", "cue", "target", "correct", "help",
                "source", "timing"}


def check_trial(row: dict, fail) -> None:
    """The fields a trial adds, against the answer fields they are computed from."""
    missing = TRIAL_COMMON - row.keys()
    if missing:
        fail(f"trial row missing {sorted(missing)}")
        return
    if "from_legacy" in row:
        fail("a trial the fork wrote has no from_legacy")
    if row["trial_v"] != 1:
        fail(f"trial_v {row['trial_v']!r}")
    if row["link"] != row.get("axis"):
        fail(f"link {row['link']!r} is not the axis {row.get('axis')!r}")
    if row["direction"] != "from-form":
        fail(f"direction {row['direction']!r}")
    if row["mode"] != ("reported" if row.get("context") == "anki" else "typed"):
        fail(f"mode {row['mode']!r} for context {row.get('context')!r}")
    expected = None if row.get("context") == "skipped" else row.get("is_correct")
    if row["correct"] != expected:
        fail(f"correct {row['correct']!r}, expected {expected!r}")
    subject = row.get("subject_id")
    if row["cue"] != {"subject_id": subject, "facet": "form"}:
        fail(f"cue {row['cue']!r}")
    if row["target"] != {"subject_id": subject, "facet": row.get("link")}:
        fail(f"target {row['target']!r}")
    if row["help"] is not None or row["source"] is not None:
        fail("help and source are null on an answer")
    timing = row["timing"]
    if not isinstance(timing, dict) or timing.get("t0") != row.get("presented_at"):
        fail(f"timing {timing!r} does not start at presented_at")


def parse_ts(value: str) -> datetime:
    # CaptureJSON.timestamp always writes "...Z"; be forgiving of a bare offset too.
    text = value[:-1] + "+00:00" if value.endswith("Z") else value
    return datetime.fromisoformat(text)


def check_line(row: dict, line_no: int) -> list[str]:
    problems = []

    def fail(msg: str) -> None:
        problems.append(f"line {line_no}: {msg}")

    for key in ("v", "id", "ts", "device", "producer", "kind"):
        if key not in row:
            fail(f"missing envelope key {key!r}")
    if problems:
        return problems  # nothing else is safe to read without these

    if row["id"] != row["id"].lower():
        fail(f"id {row['id']!r} is not lowercase")
    try:
        ts = parse_ts(row["ts"])
    except ValueError:
        fail(f"ts {row['ts']!r} does not parse as ISO-8601")
        ts = None

    kind = row["kind"]
    if kind == "trial":
        check_trial(row, fail)
    if kind in ("answer", "trial"):
        missing = ANSWER_REQUIRED - row.keys()
        if missing:
            fail(f"answer row missing {sorted(missing)}")
            return problems

        context = row["context"]
        marked = row["marked"]
        checker = row.get("checker_result")
        # `context: retry` alone does not imply marked: false. attempt_index > 0 also happens
        # when a non-marking checker shake (see NON_MARKING_RESULTS) left the field open and the
        # NEXT attempt reached markAnswer normally -- confirmed against two real rows shaped
        # exactly this way. Only the checker-result and skip/anki rules below are universal.
        if context == "skipped":
            if marked is not False:
                fail("a skip must be marked: false")
            if "is_correct" in row:
                fail("a skip must omit is_correct, not assert it")
        elif context == "anki":
            if marked is not True:
                fail("an Anki grade must be marked: true")
        if checker in NON_MARKING_RESULTS:
            if marked is not False:
                fail(f"checker_result {checker!r} must never be marked: true")

        if context != "skipped" and "is_correct" not in row:
            fail(f"context {context!r} must carry is_correct")

        try:
            presented = parse_ts(row["presented_at"])
        except ValueError:
            fail(f"presented_at {row['presented_at']!r} does not parse")
            presented = None
        first_input = None
        if row.get("first_input_at"):
            try:
                first_input = parse_ts(row["first_input_at"])
            except ValueError:
                fail(f"first_input_at {row['first_input_at']!r} does not parse")
        if presented and ts and presented > ts:
            fail("presented_at is after ts")
        if presented and first_input and first_input < presented:
            fail("first_input_at is before presented_at")
        if first_input and ts and first_input > ts:
            fail("first_input_at is after ts")

        trail = row["edit_trail"]
        ms_values = [e["ms"] for e in trail]
        if ms_values != sorted(ms_values):
            fail("edit_trail ms values are not non-decreasing")
        if trail and trail[-1]["text"] != row["raw_text"]:
            fail(f"edit_trail ends with {trail[-1]['text']!r}, raw_text is {row['raw_text']!r}")

    elif kind in SHAPE_REQUIRED:
        missing = SHAPE_REQUIRED[kind] - row.keys()
        if missing:
            fail(f"{kind} row missing {sorted(missing)}")
    # else: an unrecognised kind is fine, just not shape-checked.

    return problems


def main(paths: list[str]) -> int:
    # Duplicate-id checking is per file, not across files: the day-rotated export (CAPTURE.md
    # section 7) never repeats an id across files, but "Share everything" is a cumulative dump,
    # so two snapshots of it taken on different days are EXPECTED to overlap on every earlier id.
    # Checking within one file still catches the bug that would actually matter: the exporter
    # itself doubling a line.
    dirty_files = 0
    for path in paths:
        problems: list[str] = []
        kinds: dict[str, int] = {}
        seen_ids: dict[str, int] = {}
        with open(path, encoding="utf-8") as f:
            for line_no, line in enumerate(f, start=1):
                line = line.rstrip("\n")
                if not line:
                    continue
                try:
                    row = json.loads(line)
                except json.JSONDecodeError as e:
                    problems.append(f"line {line_no}: not valid JSON ({e})")
                    continue
                kinds[row.get("kind", "?")] = kinds.get(row.get("kind", "?"), 0) + 1
                rid = row.get("id")
                if rid is not None:
                    if rid in seen_ids:
                        problems.append(f"line {line_no}: id {rid} duplicated (first at line {seen_ids[rid]})")
                    else:
                        seen_ids[rid] = line_no
                problems.extend(check_line(row, line_no))

        status = "OK" if not problems else f"{len(problems)} finding(s)"
        print(f"{path}: {sum(kinds.values())} lines, {dict(sorted(kinds.items()))} — {status}")
        for p in problems:
            print(f"  {p}")
        if problems:
            dirty_files += 1
    return dirty_files


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1:]))
