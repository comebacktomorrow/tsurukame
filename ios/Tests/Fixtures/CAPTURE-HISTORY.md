# The capture history vectors, copied from the sink

`capture-history.json` is a **byte-identical copy** of practice-sink's `test/fixtures/capture-history.json`
(practice-sink#74, READ-API.md `capture-history` version 1). Hand-written, with made-up items. Never edit
it here: a change is made in the sink first and copied unchanged.

`CaptureRestoreTest` restores its `pages` into an empty log, and checks the lines and everything in
`rebuilt`. It pins the SHA-256 below.

| file | SHA-256 |
|---|---|
| `capture-history.json` | `4ebd6d2b380788e67c9125a0dcb6b4497d71055785f5303915856076c9a1f950` |
