# The leech rules vectors, copied from the sink

`leech-rules.json` is a **byte-identical copy** of practice-sink's `test/fixtures/leech-rules.json`,
taken 2026-12-04 from practice-sink `main` at `a44771a` (the file last changed there in `e87194a`,
practice-sink#55, build step S1 of japanese-apps `docs/CUSTODY-STACKS-QUESTIONS.md`). The vectors
are hand-written; never regenerate or edit them here. A change to a rule is a new rules version,
made in the sink first and copied here unchanged.

`LeechRulesTest` runs every array in it against `Capture/LeechRules.swift` and checks its
`parameters` against the Swift constants. `testTheCopyIsTheSinksMain` pins the SHA-256 below;
`testTheCopyMatchesTheSinkCheckedOutBeside` also compares it with the sink when it is checked out
beside this repository.

| file | SHA-256 |
|---|---|
| `leech-rules.json` | `ee54540e9f2474a5c4bb8df433d139a0d7b6b8de6298fd3591eba00e1f95c898` |
