# The drawing screen's data

Made by `Draw/Tools/build.mjs`. Do not edit: a test checks each file against `draw-pins.json`.

| File | What it is |
|---|---|
| `draw-judge.js` | Sumi's judge (`assess.js`, `tells.js`, `lookalike.js`) and `Tools/adapter.js` as one plain script for JavaScriptCore. Comments are taken out; no rule is changed. |
| `draw-tells.json` | Sumi's look-alike table, as it is: what tells each pair apart, worked out from KanjiVG. |
| `draw-strokes.json` | The strokes of the 2,136 jōyō kanji, from KanjiVG. |
| `draw-pins.json` | The Sumi commit, and the SHA-256 of each source and each file here. |

Sumi is a separate writing app, whose repository is not public. With a checkout of it beside this one,
this checks the files, or builds them again without `--check` (`--pin <ref>` moves to another Sumi
commit first):

```bash
node ios/Draw/Tools/build.mjs "../../sumi-kanji" --check
```

## Licence

`draw-judge.js` is this project's own code, under the Apache License 2.0 as the rest of the repository
is (`LICENSE`).

The strokes in `draw-strokes.json`, and `draw-tells.json`, which is worked out from them, come from
[KanjiVG](https://kanjivg.tagaini.net), copyright © Ulrich Apel, under
[CC BY-SA 3.0](https://creativecommons.org/licenses/by-sa/3.0/). Both files are under the same
licence. What was changed: `draw-strokes.json` keeps only each stroke's path, for the jōyō kanji, from
the release of 16 August 2025. `draw-tells.json` keeps no path: it lists which pairs of kanji a loose
judge would confuse, and the measurements that tell them apart, all worked out from KanjiVG's strokes.
Nothing in either comes from WaniKani or from anyone's answers. The app credits KanjiVG in Settings ›
Credits.
