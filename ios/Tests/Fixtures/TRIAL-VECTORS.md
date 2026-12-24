# The trial vectors, copied from the sink

`trial-vectors.json` and `trial-contract.json` are **byte-identical copies** of practice-sink's
`test/fixtures/trial-vectors.json` and `test/fixtures/trial-contract.json`, taken 2026-10-30 from
practice-sink `main` at `4ff2474` (both files last changed there in `1c0e274`, step S0 of
japanese-apps `docs/MIGRATION-PLAN.md`). The vectors are hand-written; never regenerate or edit
them here. A change belongs in the sink (and Sumi's copy) first, then copied here unchanged.

They are copied rather than read across the folder so the fork's own test of its `trial` lines
(`TrialVectorTest`) runs without the sink checked out beside it. When it is checked out,
`TrialVectorTest.testTheCopiesAreTheSinksOwn` fails if a copy has drifted from the sink's.

| file | SHA-256 |
|---|---|
| `trial-vectors.json` | `9701ea0eebfb1ff553d232bda6b538f3ce4ff532d8e97250eedaccefe94d98ca` |
| `trial-contract.json` | `453e784f5bd483a55351934b7f9832e83ca32b35701f7a4d0ed67032a762f423` |
