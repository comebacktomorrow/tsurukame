# The item health and average vectors, copied from the sink

`item-health.json` and `wrong-rates.json` are **byte-identical copies** of practice-sink's files of the
same names in `test/fixtures/`, taken 2026-12-21 from its branch `claude/item-history-health`. The sink's `bin/health-vectors`
writes both. The first holds cases small enough to check by hand (`why` is the arithmetic) and six of Dave's own
items from the 20 December snapshot, graded by `web/landscape/lib/health.js`; the second, made-up
items and the averages `src/wrongrates.js` gives them. Grades are written as the sink's keys
(`healthy`, `trouble`, `recovering`, `chronic`); on screen they are Healthy, Slipping,
Dormant and Leech. Never edit them here. A
changed rule is a new `rules_version`, made in the sink first and copied here unchanged.

`ItemHealthTest` runs every case against `Capture/ItemHealth.swift` and `Capture/WrongRates.swift`, pins the SHA-256 below, and
compares the copies with the sink's when it is checked out beside this repository and has them.

| file | SHA-256 |
|---|---|
| `item-health.json` | `e56f1179f2add5030ca43516577be335d7d1fdbb27ac8f9529024d404bcd8b2b` |
| `wrong-rates.json` | `535bbd877b33b4c45ac551eb8541043a83e8f0422e41acc0bbd89a6766fc3876` |
