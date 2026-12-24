#!/usr/bin/env node
// FORK-ONLY. Makes the three files the Draw screen reads (Draw/Data), and their pins:
//
//   draw-judge.js      Sumi's judge (assess.js, tells.js, lookalike.js) and adapter.js as one plain
//                      script for JavaScriptCore: each file in its own scope, `import` and `export`
//                      gone, comments taken out. Not a word of the code is changed. Never edit it.
//   draw-tells.json    Sumi's look-alike table, as it is
//   draw-strokes.json  KanjiVG's stroke paths for the characters in Sumi's catalogue
//   draw-pins.json     the commit they came from and the SHA-256 of every source and every output
//
//   node ios/Draw/Tools/build.mjs <sumi-kanji checkout>             build again from the pinned commit
//   node ios/Draw/Tools/build.mjs <sumi-kanji checkout> --check     build in memory and compare
//   node ios/Draw/Tools/build.mjs <sumi-kanji checkout> --pin <ref> move the pin, then build
//
// Everything of Sumi's is read from its git history, never its working tree. The one exception is
// KanjiVG's release file, which Sumi keeps out of git: its SHA-256 is pinned instead.
import { execFileSync } from 'node:child_process';
import { createHash } from 'node:crypto';
import { existsSync, readFileSync, writeFileSync } from 'node:fs';
import { dirname, join } from 'node:path';
import { fileURLToPath } from 'node:url';
import { gunzipSync } from 'node:zlib';

const TOOLS = dirname(fileURLToPath(import.meta.url)), DATA = join(TOOLS, '../Data');
const PINS = join(DATA, 'draw-pins.json');
const MODULES = ['assess', 'tells', 'lookalike'];
const SOURCES = [...MODULES.map((m) => `public/js/${m}.js`), 'public/data/tells.json', 'public/data/catalogue.json'];
const KANJIVG = 'tools/.cache/kanjivg.xml.gz';

const args = process.argv.slice(2), sumi = args[0];
if (!sumi) { console.error('usage: build.mjs <sumi-kanji checkout> [--check | --pin <ref>]'); process.exit(2); }
const fail = (why) => { console.error(`error: ${why}`); process.exit(1); };
const git = (...a) => execFileSync('git', ['-C', sumi, ...a], { maxBuffer: 1 << 28 });
const sha = (data) => createHash('sha256').update(data).digest('hex');

const old = existsSync(PINS) ? JSON.parse(readFileSync(PINS, 'utf8')) : null;
const moving = args.includes('--pin');
const ref = moving ? args[args.indexOf('--pin') + 1] : old?.commit;
if (!ref) fail('no pinned commit yet: pass --pin <ref>');
const commit = git('rev-parse', `${ref}^{commit}`).toString().trim();
const read = Object.fromEntries(SOURCES.map((p) => [p, git('show', `${commit}:${p}`)]));
read[KANJIVG] = readFileSync(join(sumi, KANJIVG));
const sources = Object.fromEntries(Object.entries(read).map(([p, d]) => [p, sha(d)]));
if (!moving) for (const [p, s] of Object.entries(sources)) if (old.sources[p] !== s) fail(`${p} is not the pinned file`);

// ── the script ───────────────────────────────────────────────────────────────
/** The code without its comments. Knows strings, templates and regular expressions, so a `//` in one stays. */
function withoutComments(src) {
  let out = '', i = 0, last = '';
  const until = (end) => {                                   // a string, template or regex, copied whole
    let j = i + 1, inClass = false;
    for (; j < src.length; j++) {
      if (src[j] === '\\') { j++; continue; }
      if (end === '/' && src[j] === '[') inClass = true;
      if (end === '/' && src[j] === ']') inClass = false;
      if (src[j] === end && !inClass) break;
    }
    out += src.slice(i, j + 1); last = end; i = j + 1;
  };
  while (i < src.length) {
    const c = src[i], two = src.slice(i, i + 2);
    if (two === '//') { while (i < src.length && src[i] !== '\n') i++; continue; }
    if (two === '/*') { i = src.indexOf('*/', i) + 2; continue; }
    if (c === "'" || c === '"' || c === '`') { until(c); continue; }
    if (c === '/' && (last === '' || '(,=:[!&|?{};'.includes(last))) { until('/'); continue; }
    if (!/\s/.test(c)) last = c;
    out += c; i++;
  }
  return out.split('\n').map((l) => l.trimEnd()).filter((l) => l).join('\n');
}

/** One file as a function's body: what it imports taken from `S`, what it exports put on `S`. */
function scoped(name, src) {
  const names = [];
  let code = withoutComments(src);
  code = code.replace(/^import \{([^}]*)\} from '[^']*';$/gm, (_, list) => `const {${list}} = S;`);
  code = code.replace(/^export (?=(?:function|const|let|class) (\w+))/gm, (_, n) => { names.push(n); return ''; });
  if (/^\s*(import|export)\b/m.test(code)) fail(`${name}: an import or export this script does not know`);
  return `(function () {\n${code}\nObject.assign(S, { ${names.join(', ')} });\n})();`;
}

const all = MODULES.map((m) => scoped(m, read[`public/js/${m}.js`].toString('utf8')));
const adapter = readFileSync(join(TOOLS, 'adapter.js'), 'utf8');
const used = 'referenceFromPaths, recallWriting, recallVerdicts, tolerancesFor, tuningFrom, simplify, isTouch, pathLength, PX_PER_MM, JUDGE_VERSION, matchedStrokes, readAll, lookalike';
const judge = [
  '// Made by ios/Draw/Tools/build.mjs from sumi-kanji\'s judge. Do not edit: see draw-pins.json.',
  '(function (root) {', "'use strict';", 'const S = {};',
  ...all, scoped('adapter', `import { ${used} } from '';\n${adapter}`),
  'root.drawModel = S.drawModel;', 'root.drawJudge = S.drawJudge;', '})(this);', '',
].join('\n');

// ── the strokes ──────────────────────────────────────────────────────────────
const xml = gunzipSync(read[KANJIVG]).toString('utf8'), drawn = new Map();
for (const m of xml.matchAll(/<kanji id="kvg:kanji_([0-9a-f]+)">([\s\S]*?)<\/kanji>/g)) {
  drawn.set(String.fromCodePoint(parseInt(m[1], 16)),
    [...m[2].matchAll(/<path id="kvg:[0-9a-f]+(?:-[^"]*)?-s(\d+)"[^>]*? d="([^"]+)"/g)]
      .sort((a, b) => a[1] - b[1]).map((p) => p[2]));
}
// Only the characters are taken from the catalogue.
const chars = JSON.parse(read['public/data/catalogue.json']).kanji.map((k) => k.c).sort();
const missing = chars.filter((c) => !drawn.get(c)?.length);
if (missing.length) fail(`no strokes for ${missing.join('')}`);
const strokes = `{"format":"draw_strokes_v1","source":"KanjiVG 2025-08-16, https://kanjivg.tagaini.net",`
  + `"licence":"CC BY-SA 3.0, copyright Ulrich Apel","strokes":{\n`
  + chars.map((c) => `${JSON.stringify(c)}:${JSON.stringify(drawn.get(c))}`).join(',\n') + '\n}}\n';

// ── out ──────────────────────────────────────────────────────────────────────
const files = { 'draw-judge.js': Buffer.from(judge), 'draw-strokes.json': Buffer.from(strokes), 'draw-tells.json': read['public/data/tells.json'] };
const pins = JSON.stringify({
  format: 'draw_pins_v1', repository: 'sumi-kanji', commit, sources,
  files: Object.fromEntries(Object.entries(files).map(([n, d]) => [n, sha(d)])),
}, null, 2) + '\n';
files['draw-pins.json'] = Buffer.from(pins);
for (const [name, data] of Object.entries(files)) {
  const path = join(DATA, name);
  if (!args.includes('--check')) writeFileSync(path, data);
  else if (!existsSync(path) || !readFileSync(path).equals(data)) fail(`${name} is not what this builds: run without --check`);
}
console.log(`${args.includes('--check') ? 'checked' : 'built'} from sumi-kanji ${commit.slice(0, 8)}: ${chars.length} kanji`);
