#!/usr/bin/env python3
"""FORK-ONLY. Input for TileReplayTest (ios/Tests/TileReplayTest.swift), the offline replay of the
pair screen's tile finder, v8 against v9 (2026-11-30).

Reads a practice-sink snapshot (the accounts that named another item, with what was typed) and a
Tsurukame local cache (the subjects the finder indexes, as the phone holds them), and writes one
JSON file. Nothing typed leaves the machine: the output goes to utils/tile_replay/out/, which git
ignores.

    python3 utils/tile_replay/prepare.py SINK.sqlite LOCAL-CACHE.db [--from 2026-10-01] [--to 2026-11-28]
"""
import argparse
import base64
import json
import os
import sqlite3
import sys

HERE = os.path.dirname(os.path.abspath(__file__))


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument('sink')
    ap.add_argument('cache')
    ap.add_argument('--from', dest='since', default='2026-10-01')
    ap.add_argument('--to', dest='until', default='2026-11-28')
    ap.add_argument('--out', default=os.path.join(HERE, 'out', 'input.json'))
    args = ap.parse_args()

    sink = sqlite3.connect(f'file:{args.sink}?mode=ro', uri=True)
    # Every account that named another item, with the answer it was about. An attempt with more
    # than one account (in review, then after) is kept once per account; the report also counts
    # by attempt, taking the latest.
    rows = sink.execute(
        """
        SELECT a.event_id, a.kind, a.attempt_id, a.ts, a.day, a.chosen,
               json_extract(e.line, '$.chosen_via'), json_extract(e.line, '$.candidate_source'),
               json_extract(e.line, '$.chosen_positions'),
               COALESCE(w.subject_id, t.subject_id),
               COALESCE(w.axis, CASE WHEN t.link LIKE '%reading%' THEN 'reading' ELSE 'meaning' END),
               COALESCE(json_extract(ans.line, '$.raw_text'), w.text, t.text),
               s.type
        FROM account a
        JOIN events e ON e.id = a.event_id
        LEFT JOIN wrong_answer w ON w.attempt_id = a.attempt_id
        LEFT JOIN trial_wrong t ON t.attempt_id = a.attempt_id
        LEFT JOIN events ans ON ans.id = a.attempt_id
        LEFT JOIN subject_ref s ON s.id = COALESCE(w.subject_id, t.subject_id)
        WHERE a.route = 'another_character' AND a.day BETWEEN ? AND ?
        ORDER BY a.ts
        """, (args.since, args.until)).fetchall()
    accounts = []
    for (event_id, kind, attempt_id, ts, day, chosen, via, source, positions, subject_id, axis,
         typed, subject_type) in rows:
        if subject_id is None or typed is None:
            print(f'skipped {event_id}: no answer row', file=sys.stderr)
            continue
        accounts.append({
            'event_id': event_id, 'kind': kind, 'attempt_id': attempt_id, 'ts': ts, 'day': day,
            'chosen': json.loads(chosen), 'chosen_via': json.loads(via) if via else [],
            'candidate_source': source, 'chosen_positions': json.loads(positions) if positions else None,
            'subject_id': subject_id, 'subject_type': subject_type, 'axis': axis, 'typed': typed,
        })
    learnt = {str(sid): started for sid, started in
              sink.execute('SELECT subject_id, started_at FROM learnt_ref')}

    cache = sqlite3.connect(f'file:{args.cache}?mode=ro', uri=True)
    subjects = [base64.b64encode(pb).decode() for (pb,) in cache.execute('SELECT pb FROM subjects')]

    os.makedirs(os.path.dirname(args.out), exist_ok=True)
    with open(args.out, 'w') as f:
        json.dump({'from': args.since, 'to': args.until, 'sink': os.path.basename(args.sink),
                   'accounts': accounts, 'learnt': learnt, 'subjects': subjects}, f)
    print(f'{len(accounts)} accounts, {len(learnt)} learnt, {len(subjects)} subjects -> {args.out}')


if __name__ == '__main__':
    main()
