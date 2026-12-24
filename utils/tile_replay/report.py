#!/usr/bin/env python3
"""FORK-ONLY. The table from TileReplayTest's results.jsonl (see prepare.py): the pair screen's
tile finder v8 against v9, on every account that named another item.

    python3 utils/tile_replay/report.py [utils/tile_replay/out/results.jsonl] [--by-attempt] [--pair=v9,v10]

(a) Named by search: is the named item on a tile under v9 (and was it under v8)? Also: is it
    anywhere in the finder's list, below the 8 shown?
(b) Picked from a tile: is it still on a tile under v9, and where, against v8?
"On a tile" means within the first 8 (the phone's "8"), and "top 4" within the first 4. Positions
are 1-based, in ranked order: the one-in-five shuffle is left out. A tile matches when any id it
stands for (item, twin, folded radical) was named.
"""
import json
import os
import sys
from collections import defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))


def position(tiles, ids, limit=None):
    for i, tile in enumerate(tiles[:limit] if limit else tiles):
        if any(x in tile for x in ids):
            return i + 1
    return None


def label(k):
    return 'all' if k[0] == 'all' else f'{k[0]} {k[1]}'


def main():
    args = [a for a in sys.argv[1:] if not a.startswith('--')]
    path = args[0] if args else os.path.join(HERE, 'out', 'results.jsonl')
    rows = [json.loads(l) for l in open(path) if l.strip()]
    # --pair=v9,v10: compare those two finders instead of v8 and v9 (batch 3, 2026-11-30).
    pair = next((x.split('=', 1)[1].split(',') for x in sys.argv if x.startswith('--pair=')), None)
    if pair:
        old, new = pair
        for r in rows:
            r['v8'], r['v9'] = r[old], r[new]
            r['v9_sources'] = r[f'{new}_sources']
            r['v9_radical_found'] = r.get(f'{new}_radical_found', [])
    if '--by-attempt' in sys.argv:
        latest = {}
        for r in sorted(rows, key=lambda r: r['ts']):
            latest[r['attempt_id']] = r
        rows = list(latest.values())

    groups = defaultdict(list)
    for r in rows:
        groups[(r['subject_type'] or '?', r['axis'])].append(r)
    order = sorted(groups, key=lambda k: (-len(groups[k]), k)) + [('all', '')]
    pick = lambda k: rows if k[0] == 'all' else groups[k]

    print('### (a) Named by search\n')
    print('| item × axis | searched | on a tile, v8 | on a tile, v9 | v9 top 4 | anywhere in list, v8 | anywhere, v9 |')
    print('|---|---:|---:|---:|---:|---:|---:|')
    for k in order:
        a = [r for r in pick(k) if 'searched' in r['chosen_via']]
        c = lambda f: sum(1 for r in a if f(r))
        print(f"| {label(k)} | {len(a)} | {c(lambda r: position(r['v8'], r['chosen'], 8))} "
              f"| {c(lambda r: position(r['v9'], r['chosen'], 8))} | {c(lambda r: position(r['v9'], r['chosen'], 4))} "
              f"| {c(lambda r: position(r['v8'], r['chosen']))} | {c(lambda r: position(r['v9'], r['chosen']))} |")

    print('\n### (b) Picked from a tile\n')
    print('| item × axis | picked | on a tile, v8 | on a tile, v9 | v9 top 4 | same place | moved up | moved down | fell off | mean place v8 → v9 |')
    print('|---|---:|---:|---:|---:|---:|---:|---:|---:|---|')
    for k in order:
        b = [r for r in pick(k) if 'searched' not in r['chosen_via']]
        on8 = on9 = top4 = same = up = down = fell = 0
        p8s, p9s = [], []
        for r in b:
            p8 = position(r['v8'], r['chosen'], 8)
            p9 = position(r['v9'], r['chosen'], 8)
            on8 += bool(p8)
            on9 += bool(p9)
            top4 += bool(position(r['v9'], r['chosen'], 4))
            if p8 and p9:
                p8s.append(p8)
                p9s.append(p9)
                same += p8 == p9
                up += p9 < p8
                down += p9 > p8
            elif p8:
                fell += 1
        mean = f'{sum(p8s) / len(p8s):.2f} → {sum(p9s) / len(p9s):.2f}' if p8s else '–'
        print(f'| {label(k)} | {len(b)} | {on8} | {on9} | {top4} | {same} | {up} | {down} | {fell} | {mean} |')

    # What v9 newly finds for a searched item, and how far down.
    print('\n### Searched items v9 finds and v8 does not (anywhere in the list)\n')
    print('| item × axis | place in v9 list | of | v9 sources |')
    print('|---|---:|---:|---|')
    for r in rows:
        if 'searched' not in r['chosen_via']:
            continue
        p9 = position(r['v9'], r['chosen'])
        if p9 and not position(r['v8'], r['chosen']):
            print(f"| {r['subject_type']} {r['axis']} | {p9} | {len(r['v9'])} | {', '.join(r['v9_sources'][p9 - 1])} |")

    folded = sum(1 for r in rows if any(r.get('v9_radical_found', [])[:8]))
    picked_radical = [r for r in rows if 'searched' not in r['chosen_via']
                      and any(x in r.get('v9_radical_found', []) for x in r['chosen'] if x)]
    word_tiles = sum(1 for r in rows if any(set(s) <= {'kanji_in_word', 'kanji_in_family', 'kanji_in_typed_word'}
                                           for s in r['v9_sources'][:8]))
    blank = sum(1 for r in rows if r['blank'])
    print(f'\n{len(rows)} rows. Screens with a word-kanji-only tile in the first 8: {word_tiles}. '
          f'Screens where a found radical was folded into its kanji: {folded}; of those, the radical '
          f'was the pick {len(picked_radical)} times. Blank answers (no tiles): {blank}.')

if __name__ == '__main__':
    pair = next((x.split('=', 1)[1].split(',') for x in sys.argv if x.startswith('--pair=')), None)
    if pair:
        import io, contextlib, re
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            main()
        out = re.sub(r'\bv9\b', 'v9NEW', re.sub(r'\bv8\b', 'v8OLD', buf.getvalue()))
        print(out.replace('v8OLD', pair[0]).replace('v9NEW', pair[1]), end='')
    else:
        main()
