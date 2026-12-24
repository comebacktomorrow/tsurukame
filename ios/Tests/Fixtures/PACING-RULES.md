# The pacing rules vectors, copied from the sink

`pacing-rules.json` is a **byte-identical copy** of practice-sink's `test/fixtures/pacing-rules.json`,
taken 2026-12-22 from practice-sink branch `claude/project-thread-8ef0wo` at `b3e9d6f`
(practice-sink#64, lessons recommended today, japanese-apps `docs/LESSON-PACING.md`, D67). The
inputs are hand-written; the forecast and solve values come from the back-test's Python, not from
either copy of the rules. Never regenerate or edit them here. A change to a rule is a new rules
version, made in the sink first and copied here unchanged.

`PacingRulesTest` runs every array in it against `Capture/PacingRules.swift` and checks its
`parameters` against the Swift constants. `testTheCopyIsTheSinks` pins the SHA-256 below;
`testTheCopyMatchesTheSinkCheckedOutBeside` also compares it with the sink when it is checked out
beside this repository.

| file | SHA-256 |
|---|---|
| `pacing-rules.json` | `35b886c0038159c446b070ed52694a704b3fb4b9d468a7f3db1262c57c2556c9` |
