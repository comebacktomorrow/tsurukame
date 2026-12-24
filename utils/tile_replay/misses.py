#!/usr/bin/env python3
"""FORK-ONLY. The searched picks no tile shows under v9 (results.jsonl from TileReplayTest), each
classed by how the named item relates to the asked item and to what was typed, using the sink
snapshot (learnt dates, the screen recorded at the time) and a terrain file (relations the phone's
finder doesn't load). Also: the searched picks v8 already had on a tile, and whether that tile was
on the screen at the time. Prints what was typed: keep the output out of git.

    python3 utils/tile_replay/misses.py SINK.sqlite TERRAIN.sqlite [results.jsonl]

Classes, first that applies:
  the asked item    the named item is the asked one, or its twin (same characters)
  same reading      the named item reads what was typed, or shares a reading with the asked item
  reads the swap    v9's kanji_in_typed_word: it reads what the typed reading has in one kanji's place
  terrain relation  a terrain relation between asked and named of a type the phone doesn't load
  shares a kanji    asked and named have a kanji in common
  word together     v9's kanji_in_word / kanji_in_family: they make a learnt word together
  meaning only      the typed English is (or is near) the named item's, or near the asked item's
  none found
"""
import json
import os
import sqlite3
import sys
import unicodedata
from collections import Counter, defaultdict

HERE = os.path.dirname(os.path.abspath(__file__))
# What the phone's finder reads from WaniKani itself: look-alikes, components, words of a kanji.
PHONE_LOADS = {'visually_similar', 'has_component', 'shared_kanji', 'twin'}
MEANING_TYPES = {'close_meaning', 'shared_meaning', 'near_synonym', 'anticipated_confusion'}


def kanji_chars(s):
    return {c for c in s or '' if 0x4E00 <= ord(c) <= 0x9FFF or c == '々'}


def kata_to_hira(s):
    return ''.join(chr(ord(c) - 0x60) if 'ァ' <= c <= 'ヶ' else c for c in s)


def main():
    sink_path, terrain_path = sys.argv[1], sys.argv[2]
    results = sys.argv[3] if len(sys.argv) > 3 else os.path.join(HERE, 'out', 'results.jsonl')
    sink = sqlite3.connect(f'file:{sink_path}?mode=ro', uri=True)
    terrain = sqlite3.connect(f'file:{terrain_path}?mode=ro', uri=True)
    ref = {i: (c, t) for i, c, t in sink.execute('SELECT id, characters, type FROM subject_ref')}
    learnt = dict(sink.execute('SELECT subject_id, started_at FROM learnt_ref'))
    readings = defaultdict(set)
    for sid, h in terrain.execute('SELECT subject, hiragana FROM subject_reading'):
        readings[sid].add(h)
    meanings = defaultdict(set)
    for sid, n in terrain.execute('SELECT subject, normalized FROM subject_meaning WHERE accepted = 1'):
        meanings[sid].add(n)
    accounts = {a['event_id']: a for a in json.load(open(os.path.join(HERE, 'out', 'input.json')))['accounts']}
    screen = {}
    for event_id, line in sink.execute("SELECT id, line FROM events WHERE kind IN ('annotation', 'reflection')"):
        screen[event_id] = json.loads(line)

    def relations(a, b):
        return {t for (t,) in terrain.execute(
            'SELECT type FROM relation WHERE (a = ? AND b = ?) OR (a = ? AND b = ?)', (a, b, b, a))}

    def position(tiles, ids, limit=None):
        for i, t in enumerate(tiles[:limit] if limit else tiles):
            if any(x in t for x in ids):
                return i + 1

    rows = [json.loads(l) for l in open(results) if l.strip()]
    searched = [r for r in rows if 'searched' in r['chosen_via']]
    misses = [r for r in searched if not position(r['v9'], r['chosen'], 8)]
    counts = defaultdict(Counter)
    examples = []
    for r in misses:
        a = accounts[r['event_id']]
        asked, named = r['subject_id'], r['chosen'][0]
        typed = a['typed'].strip().lower()
        rel = relations(asked, named)
        ac, nc = ref.get(asked, ('?', '?')), ref.get(named, ('?', '?'))
        typed_h = kata_to_hira(typed)
        p9 = position(r['v9'], r['chosen'])
        src = set(r['v9_sources'][p9 - 1]) if p9 else set()
        if named == asked or (nc[0] and nc[0] == ac[0]):
            cls = 'the asked item'
        elif (r['axis'] == 'reading' and typed_h in readings[named]) or (readings[asked] & readings[named]) \
                or 'shared_reading' in rel:
            cls = 'same reading'
        elif 'kanji_in_typed_word' in src:
            cls = 'reads the swap'
        elif rel - PHONE_LOADS - {'shared_reading'}:
            cls = 'terrain relation'
        elif kanji_chars(ac[0]) & kanji_chars(nc[0]):
            cls = 'shares a kanji'
        elif src & {'kanji_in_word', 'kanji_in_family'}:
            cls = 'word together'
        elif (r['axis'] == 'meaning' and typed in meanings[named]) or rel & MEANING_TYPES \
                or src & {'meaning_exact', 'meaning_near_miss'}:
            cls = 'meaning only'
        else:
            cls = 'none found'
        started = learnt.get(named)
        why = []
        if not started or started > r['ts']:
            why.append('not learnt then')
        why.append(f"v9 place {p9}: {', '.join(sorted(src))}" if p9 else 'not in v9 list')
        counts[f"{r['subject_type']} {r['axis']}"][cls] += 1
        examples.append((cls, ac[0], r['axis'], typed, nc[0], nc[1], sorted(rel - PHONE_LOADS), '; '.join(why)))

    classes = ['the asked item', 'same reading', 'reads the swap', 'terrain relation', 'shares a kanji',
               'word together', 'meaning only', 'none found']
    print(f'### Searched picks on no v9 tile: {len(misses)} of {len(searched)}\n')
    print('| item × axis | ' + ' | '.join(classes) + ' | total |')
    print('|---|' + '---:|' * (len(classes) + 1))
    total = Counter()
    for k in sorted(counts, key=lambda k: -sum(counts[k].values())):
        total.update(counts[k])
        print(f'| {k} | ' + ' | '.join(str(counts[k][c]) for c in classes) + f' | {sum(counts[k].values())} |')
    print('| all | ' + ' | '.join(str(total[c]) for c in classes) + f' | {sum(total.values())} |')
    print('\n| class | asked | axis | typed | named | terrain relations (not loaded) | note |')
    print('|---|---|---|---|---|---|---|')
    for e in sorted(examples):
        print(f'| {e[0]} | {e[1]} | {e[2]} | {e[3]} | {e[4]} ({e[5]}) | {", ".join(e[6]) or "–"} | {e[7]} |')

    # The searched picks v8 already had on a tile: was that tile on the screen then?
    print('\n### Searched picks v8 already puts on a tile\n')
    on = [r for r in searched if position(r['v8'], r['chosen'], 8)]
    tally = Counter()
    for r in on:
        ev = screen.get(r['event_id'], {})
        offered = {o['subject_id'] for o in ev.get('offered', []) if isinstance(o, dict)}
        shown_then = any(x in offered for x in r['chosen'])
        source = ev.get('candidate_source') or 'none'
        tiles = ev.get('tiles_shown')
        p8 = position(r['v8'], r['chosen'], 8)
        started = learnt.get(r['chosen'][0])
        if shown_then:
            why = 'on the screen then: searched anyway'
        elif source in (None, 'none'):
            why = ('no tiles on the screen: an in-review screen with no list' if ev.get('kind') == 'annotation'
                   else 'no tiles on the screen: the October pair screen (every pick there was a search)'
                   if r['ts'] < '2026-11-01' else 'no tiles on the screen: a November pair screen showing none')
        elif not started or started > r['ts']:
            why = 'not learnt then'
        elif tiles and p8 > tiles:
            why = f'below the {tiles} tiles shown then'
        elif source != 'rung1_local_v8':
            why = f'not on the {source} screen'
        else:
            why = 'not on the v8 screen then (part named, or a different order)'
        tally[why] += 1
    for why, n in tally.most_common():
        print(f'- {why}: {n}')


if __name__ == '__main__':
    main()
