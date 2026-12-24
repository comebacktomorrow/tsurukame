// Made by ios/Draw/Tools/build.mjs from sumi-kanji's judge. Do not edit: see draw-pins.json.
(function (root) {
'use strict';
const S = {};
(function () {
const JUDGE_VERSION = 2;
const N = 32;
const DOT = 0.08;
const TOLERANCE = {
  trace:   { offset: 0.025, reach: 0.02, angle: 19, long: 1.5, short: 0.54, minLen: 0.45, overshoot: 0.05, align: 0 },
  context: { shape: 0.025, angle: 23, place: 0.07, firstPlace: 0.16, long: 1.4, short: 0.8, minLen: 0.4, align: 0 },
  recall:  { shape: 0.07, angle: 30, place: 0.12, long: 2.0, short: 0.58, minLen: 0.3, unmatched: 0.2, order: 'fail', joined: 'fail', align: 0 },
};
const FLOOR_MM = { offset: 1.5, reach: 2, shape: 1, place: 2.5, firstPlace: 4 };
const PX_PER_MM = 6.4;
function forCell(t, cellPx, pxPerMm = PX_PER_MM, floor = 1) {
  const out = { ...t };
  for (const [k, mm] of Object.entries(FLOOR_MM)) if (k in out) out[k] = Math.max(out[k], floor * mm * pxPerMm / Math.max(1, cellPx));
  return out;
}
const REF_MM = 25;
function easeForSize(t, cellMm, leniency = 1) {
  const f = Math.max(1, Math.min(1.8, Math.sqrt(REF_MM / Math.max(1, cellMm)))) * leniency;
  const out = { ...t };
  for (const key of ['offset', 'reach', 'shape', 'place', 'firstPlace', 'overshoot']) if (key in out) out[key] = out[key] * f;
  if ('angle' in out) out.angle = Math.min(45, out.angle * f);
  if ('long' in out) out.long = 1 + (out.long - 1) * f;
  if ('short' in out) out.short = Math.pow(out.short, f);
  return out;
}
function tolerancesFor(judge, tuning, cellPx, { grid = false, leniency = 1, pxPerMm = PX_PER_MM } = {}) {
  const t = tuningFrom(tuning);
  const floored = forCell(t[judge], cellPx, pxPerMm, t.floor);
  return grid ? easeForSize(floored, cellPx / pxPerMm, leniency) : floored;
}
const TUNING = {
  trace: TOLERANCE.trace, context: TOLERANCE.context, recall: TOLERANCE.recall,
  floor: 1, touchMm: 3, touchOfStroke: 0.25, settleMs: 600, idleMs: 4000,
};
function tuningFrom(over = {}) {
  const out = { ...TUNING, ...over };
  for (const g of ['trace', 'context', 'recall']) out[g] = { ...TUNING[g], ...(over[g] || {}) };
  return out;
}
function isTouch(pts, expectedLen, cellPx, tuning = TUNING) {
  const limit = Math.min(tuning.touchMm * PX_PER_MM / Math.max(1, cellPx), tuning.touchOfStroke * expectedLen);
  return pathLength(pts) < limit;
}
const hyp = (a, b) => Math.hypot(a.x - b.x, a.y - b.y);
const SIMPLIFY_PX = 1.5;
function simplify(pts, eps = SIMPLIFY_PX) {
  if (pts.length < 3 || !(eps > 0)) return pts.slice();
  const keep = new Uint8Array(pts.length);
  keep[0] = keep[pts.length - 1] = 1;
  const stack = [[0, pts.length - 1]];
  while (stack.length) {
    const [a, b] = stack.pop();
    const A = pts[a], B = pts[b];
    const dx = B.x - A.x, dy = B.y - A.y, L = Math.hypot(dx, dy);
    let far = -1, at = -1;
    for (let i = a + 1; i < b; i++) {
      const P = pts[i];
      const d = L < 1e-9 ? Math.hypot(P.x - A.x, P.y - A.y) : Math.abs(dy * P.x - dx * P.y + B.x * A.y - B.y * A.x) / L;
      if (d > far) { far = d; at = i; }
    }
    if (far > eps) { keep[at] = 1; stack.push([a, at], [at, b]); }
  }
  return pts.filter((_, i) => keep[i]);
}
function pathLength(pts) {
  let len = 0;
  for (let i = 1; i < pts.length; i++) len += hyp(pts[i - 1], pts[i]);
  return len;
}
function resample(pts, n = N) {
  if (!pts.length) return [];
  const total = pathLength(pts);
  if (pts.length < 2 || total < 1e-9) return Array.from({ length: n }, () => ({ x: pts[0].x, y: pts[0].y }));
  const out = [{ x: pts[0].x, y: pts[0].y }];
  const step = total / (n - 1);
  let want = step, walked = 0;
  for (let i = 1; i < pts.length && out.length < n - 1; i++) {
    const a = pts[i - 1], b = pts[i];
    const seg = hyp(a, b);
    while (seg > 0 && walked + seg >= want && out.length < n - 1) {
      const t = (want - walked) / seg;
      out.push({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });
      want += step;
    }
    walked += seg;
  }
  const last = pts[pts.length - 1];
  while (out.length < n) out.push({ x: last.x, y: last.y });
  return out;
}
const centroid = (pts) => {
  let x = 0, y = 0;
  for (const p of pts) { x += p.x; y += p.y; }
  return { x: x / pts.length, y: y / pts.length };
};
const toCell = (pts, cell) => pts.map((p) => ({ x: (p.x - cell.x) / cell.w, y: (p.y - cell.y) / cell.w }));
function referenceIn(kanji, transform, cell, steps = 64) {
  return kanji.strokes.map((st) => {
    const pts = [];
    for (let i = 0; i <= steps; i++) pts.push(transform(st.sample(i / steps)));
    return toCell(pts, cell);
  });
}
const CURVE_SEGMENTS = 16;
function flattenPath(d) {
  const tokens = d.match(/[a-zA-Z]|-?(?:\d+\.?\d*|\.\d+)(?:e-?\d+)?/g) || [];
  const out = [];
  let i = 0, cmd = '', x = 0, y = 0, sx = 0, sy = 0, lcx = null, lcy = null;
  const num = () => parseFloat(tokens[i++]);
  const cubic = (x1, y1, x2, y2, ex, ey) => {
    for (let k = 1; k <= CURVE_SEGMENTS; k++) {
      const t = k / CURVE_SEGMENTS, m = 1 - t;
      out.push({ x: m * m * m * x + 3 * m * m * t * x1 + 3 * m * t * t * x2 + t * t * t * ex,
                 y: m * m * m * y + 3 * m * m * t * y1 + 3 * m * t * t * y2 + t * t * t * ey });
    }
    lcx = x2; lcy = y2; x = ex; y = ey;
  };
  while (i < tokens.length) {
    if (/[a-zA-Z]/.test(tokens[i])) cmd = tokens[i++];
    const rel = cmd === cmd.toLowerCase();
    const ox = rel ? x : 0, oy = rel ? y : 0;
    switch (cmd.toLowerCase()) {
      case 'm': x = ox + num(); y = oy + num(); sx = x; sy = y; out.push({ x, y }); cmd = rel ? 'l' : 'L'; lcx = null; break;
      case 'l': x = ox + num(); y = oy + num(); out.push({ x, y }); lcx = null; break;
      case 'h': x = ox + num(); out.push({ x, y }); lcx = null; break;
      case 'v': y = oy + num(); out.push({ x, y }); lcx = null; break;
      case 'c': { const a = [num(), num(), num(), num(), num(), num()];
        cubic(ox + a[0], oy + a[1], ox + a[2], oy + a[3], ox + a[4], oy + a[5]); break; }
      case 's': { const a = [num(), num(), num(), num()];
        const x1 = lcx === null ? x : 2 * x - lcx, y1 = lcy === null ? y : 2 * y - lcy;
        cubic(x1, y1, ox + a[0], oy + a[1], ox + a[2], oy + a[3]); break; }
      case 'z': x = sx; y = sy; out.push({ x, y }); lcx = null; break;
      default: i++;
    }
  }
  return out;
}
const MARGIN = 0.12;
const VIEWBOX = 109;
function byLength(pts, steps) {
  const out = [];
  const total = pathLength(pts);
  let j = 0, walked = 0;
  for (let k = 0; k <= steps; k++) {
    const want = (total * k) / steps;
    while (j < pts.length - 2 && walked + hyp(pts[j], pts[j + 1]) < want) { walked += hyp(pts[j], pts[j + 1]); j++; }
    const a = pts[j], b = pts[Math.min(j + 1, pts.length - 1)], seg = hyp(a, b);
    const t = seg > 0 ? Math.max(0, Math.min(1, (want - walked) / seg)) : 0;
    out.push({ x: a.x + (b.x - a.x) * t, y: a.y + (b.y - a.y) * t });
  }
  return out;
}
function referenceFromPaths(paths, steps = 64) {
  const scale = (1 - 2 * MARGIN) / VIEWBOX;
  return paths.map((d) => byLength(flattenPath(d), steps).map((p) => ({ x: MARGIN + p.x * scale, y: MARGIN + p.y * scale })));
}
function distToSegment(p, a, b) {
  const dx = b.x - a.x, dy = b.y - a.y;
  const l2 = dx * dx + dy * dy;
  const t = l2 > 0 ? Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2)) : 0;
  return Math.hypot(p.x - (a.x + dx * t), p.y - (a.y + dy * t));
}
function distToPath(p, path) {
  if (path.length === 1) return hyp(p, path[0]);
  let best = Infinity;
  for (let i = 1; i < path.length; i++) best = Math.min(best, distToSegment(p, path[i - 1], path[i]));
  return best;
}
const meanToPath = (a, b) => a.reduce((s, p) => s + distToPath(p, b), 0) / a.length;
function pairMean(a, b, dx = 0, dy = 0) {
  let s = 0;
  for (let i = 0; i < a.length; i++) s += Math.hypot(a[i].x - b[i].x - dx, a[i].y - b[i].y - dy);
  return s / a.length;
}
const reversed = (pts) => pts.slice().reverse();
const apply = (fit, pts) => pts.map((p) => ({ x: fit.ax * p.x + fit.bx, y: fit.ay * p.y + fit.by }));
const IDENTITY = { ax: 1, bx: 0, ay: 1, by: 0 };
const part = (err, tol) => Math.max(0, Math.min(1, 1 - 0.5 * err / tol));
const WRONG_STROKE_MARGIN = 0.15;
const onlyLength = (m) => !m.backwards && m.scores.length < 0.5
  && Object.entries(m.scores).every(([k, v]) => k === 'length' || v >= 0.5);
const lengthErr = (ratio, t) => (ratio >= 1 ? Math.log(ratio) / Math.log(t.long) : Math.log(1 / Math.max(ratio, 1e-6)) / Math.log(1 / t.short));
const SLACK = 0.04;
const lengthRatio = (u, r, minLen = 0) => {
  const lu = pathLength(u), lr = Math.max(pathLength(r), 1e-6);
  return lu <= lr ? (lu + SLACK) / (lr + SLACK) : 1 + (lu - lr) / Math.max(lr, minLen);
};
function extended(path, by) {
  if (!(by > 0) || path.length < 2) return path;
  const dir = (a, b) => { const dx = b.x - a.x, dy = b.y - a.y, l = Math.hypot(dx, dy) || 1; return { x: dx / l, y: dy / l }; };
  const k = Math.min(3, path.length - 1);
  const s = dir(path[k], path[0]), e = dir(path[path.length - 1 - k], path[path.length - 1]);
  return [{ x: path[0].x + s.x * by, y: path[0].y + s.y * by }, ...path,
          { x: path[path.length - 1].x + e.x * by, y: path[path.length - 1].y + e.y * by }];
}
const TRIM = 3;
function formDistance(u, r) {
  let best = Infinity;
  for (const [ua, ra] of [[0, 0], [TRIM, 0], [0, TRIM]]) {
    for (const [ub, rb] of [[0, 0], [TRIM, 0], [0, TRIM]]) {
      const us = ua || ub ? resample(u.slice(ua, u.length - ub)) : u;
      const rs = ra || rb ? resample(r.slice(ra, r.length - rb)) : r;
      const cu = centroid(us), cr = centroid(rs);
      const k = pathLength(rs) / Math.max(1e-6, pathLength(us));
      let d = 0;
      for (let i = 0; i < N; i++) d += Math.hypot(cr.x + (us[i].x - cu.x) * k - rs[i].x, cr.y + (us[i].y - cu.y) * k - rs[i].y);
      best = Math.min(best, d / N + 0.002 * ((ua || ra ? 1 : 0) + (ub || rb ? 1 : 0)));
    }
  }
  return best;
}
function form(u, r, isDot) {
  const fwd = formDistance(u, r), back = formDistance(reversed(u), r);
  const backwards = !isDot && back < fwd * 0.8 && fwd - back > 0.015;
  return { backwards, fwd, back };
}
const CHORD = 0.1, TRACE_CHORD = 0.05, STRAIGHT = 0.8;
function turn(u, r, backwards, minChord = CHORD) {
  const rx = r[r.length - 1].x - r[0].x, ry = r[r.length - 1].y - r[0].y;
  const chord = Math.hypot(rx, ry);
  if (chord < minChord || chord < STRAIGHT * pathLength(r)) return 0;
  const [s, e] = backwards ? [u[u.length - 1], u[0]] : [u[0], u[u.length - 1]];
  if (Math.hypot(e.x - s.x, e.y - s.y) < 1e-6) return 180;
  const d = Math.atan2(e.y - s.y, e.x - s.x) - Math.atan2(ry, rx);
  return Math.abs(Math.atan2(Math.sin(d), Math.cos(d))) * 180 / Math.PI;
}
function inPlace(user, ref, t) {
  const u = resample(user), r = resample(ref);
  const refLen = pathLength(r);
  const isDot = refLen < DOT;
  const dir = form(u, r, isDot);
  const offset = meanToPath(u, extended(r, t.overshoot));
  const reach = meanToPath(r, u);
  const len = lengthRatio(u, r, t.minLen);
  const angle = t.angle ? turn(u, r, dir.backwards, TRACE_CHORD) : 0;
  const scores = { offset: part(offset, t.offset), reach: part(reach, t.reach), angle: t.angle ? part(angle, t.angle) : 1,
                   length: part(lengthErr(len, t), 1) };
  const score = dir.backwards ? 0 : Math.min(...Object.values(scores));
  return { score, backwards: dir.backwards, offset, reach, angle, len, scores, isDot };
}
function traceStroke(user, ref, index, t = TOLERANCE.trace) {
  if (user.length < 2) return { pass: false, score: 0, reasons: ['too short'], wrote: null };
  const m = inPlace(user, ref[index], t);
  const pass = m.score >= 0.5;
  const reasons = [];
  let wrote = null;
  if (!pass && !onlyLength(m)) {
    let best = m.score + WRONG_STROKE_MARGIN;
    ref.forEach((r, j) => {
      if (j === index) return;
      const o = inPlace(user, r, t);
      if (o.score >= 0.5 && o.score > best) { best = o.score; wrote = j; }
    });
    if (wrote !== null) reasons.push('another stroke');
    else {
      if (m.backwards) reasons.push('backwards');
      if (m.scores.offset < 0.5) reasons.push('off the line');
      if (m.scores.angle < 0.5) reasons.push('angle');
      if (m.scores.reach < 0.5 && m.scores.offset >= 0.5) reasons.push(m.len < 0.85 ? 'too short' : 'missed part');
      if (m.scores.length < 0.5) reasons.push(m.len < 1 ? 'too short' : 'too long');
    }
  }
  return { pass, score: Math.round(m.score * 100), reasons: [...new Set(reasons)], wrote,
           backwards: m.backwards, offset: m.offset, reach: m.reach, angle: m.angle, len: m.len };
}
const RIDGE = 0.004;
const ASPECT = 1.45;
function fitAxes(pairs, scale = 1) {
  if (!pairs.length) return { ax: scale, bx: 0, ay: scale, by: 0 };
  let W = 0, mux = 0, muy = 0, mrx = 0, mry = 0;
  for (const [u, r, w = 1] of pairs) { W += w; mux += w * u.x; muy += w * u.y; mrx += w * r.x; mry += w * r.y; }
  mux /= W; muy /= W; mrx /= W; mry /= W;
  let vx = 0, vy = 0, cx = 0, cy = 0;
  for (const [u, r, w = 1] of pairs) {
    vx += w * (u.x - mux) ** 2; cx += w * (u.x - mux) * (r.x - mrx);
    vy += w * (u.y - muy) ** 2; cy += w * (u.y - muy) * (r.y - mry);
  }
  vx /= W; vy /= W; cx /= W; cy /= W;
  const clamp = (v, lo, hi) => Math.max(lo, Math.min(hi, v));
  const s = clamp((cx + cy + RIDGE * scale) / (vx + vy + RIDGE), 0.3, 3);
  const ax = clamp((cx + RIDGE * s) / (vx + RIDGE), s / ASPECT, s * ASPECT);
  const ay = clamp((cy + RIDGE * s) / (vy + RIDGE), s / ASPECT, s * ASPECT);
  return { ax, bx: mrx - ax * mux, ay, by: mry - ay * muy };
}
function relative(u, r, t, placeTol) {
  const isDot = pathLength(r) < DOT;
  const f = form(u, r, isDot);
  const place = hyp(centroid(u), centroid(r));
  const len = lengthRatio(u, r, t.minLen);
  const shape = f.backwards ? f.back : f.fwd;
  const angle = isDot ? 0 : turn(u, r, f.backwards);
  const scores = { shape: part(shape, t.shape), angle: part(angle, t.angle), place: part(place, placeTol),
                   length: part(lengthErr(len, t), 1) };
  const score = f.backwards ? 0 : Math.min(...Object.values(scores));
  return { score, backwards: f.backwards, shape, angle, place, len, scores, isDot };
}
function reasonsOf(m) {
  const out = [];
  if (m.backwards) out.push('backwards');
  if (m.scores.shape < 0.5) out.push('shape');
  if (m.scores.angle < 0.5) out.push('angle');
  if (m.scores.place < 0.5) out.push('placement');
  if (m.scores.length < 0.5) out.push(m.len < 1 ? 'too short' : 'too long');
  return out;
}
function contextFrame(written, ref) {
  const pairs = [];
  written.forEach((w, i) => {
    if (!ref[i]) return;
    const a = resample(w), b = resample(ref[i]);
    for (let k = 0; k < N; k++) pairs.push([a[k], b[k]]);
  });
  return fitAxes(pairs);
}
function framePlacer(transform, cell, fit) {
  return (pt) => {
    const p = transform(pt);
    const cx = (p.x - cell.x) / cell.w, cy = (p.y - cell.y) / cell.w;
    return { x: cell.x + ((cx - fit.bx) / fit.ax) * cell.w, y: cell.y + ((cy - fit.by) / fit.ay) * cell.w };
  };
}
function contextStroke(user, written, ref, index, t = TOLERANCE.context) {
  if (user.length < 2) return { pass: false, score: 0, reasons: ['too short'], wrote: null };
  const fit = contextFrame(written, ref);
  const u = resample(apply(fit, user));
  const first = !written.length;
  const tt = first ? { ...t, long: t.long * 1.4, short: t.short / 1.4 } : t;
  const placeTol = first ? t.firstPlace : t.place;
  const m = relative(u, resample(ref[index]), tt, placeTol);
  const pass = m.score >= 0.5;
  let wrote = null;
  if (!pass && !onlyLength(m)) {
    let best = m.score + WRONG_STROKE_MARGIN;
    ref.forEach((r, j) => {
      if (j === index || j < written.length) return;
      const o = relative(u, resample(r), tt, placeTol);
      if (o.score >= 0.5 && o.score > best) { best = o.score; wrote = j; }
    });
  }
  return { pass, score: Math.round(m.score * 100), reasons: wrote !== null ? ['another stroke'] : pass ? [] : reasonsOf(m),
           wrote, backwards: m.backwards, shape: m.shape, angle: m.angle, place: m.place, len: m.len, fit };
}
function formOf(strokes, ref, pairing = null) {
  const mine = strokes.filter((s) => s.length >= 2);
  const pick = pairing || mine.slice(0, ref.length).map((_, i) => [i, i, false]);
  const used = [];
  const pairs = [];
  for (const [i, j, backwards] of pick) {
    if (!mine[i] || !ref[j]) continue;
    const u = resample(mine[i]), r = resample(ref[j]);
    const uu = backwards ? reversed(u) : u;
    used.push([uu, r]);
    for (let k = 0; k < N; k++) pairs.push([uu[k], r[k]]);
  }
  if (!used.length) return null;
  const fit = fitAxes(pairs);
  let resid = 0;
  for (const [u, r] of used) {
    const f = apply(fit, u);
    for (let k = 0; k < N; k++) resid += Math.hypot(f[k].x - r[k].x, f[k].y - r[k].y);
  }
  return { n: used.length, fit, resid: resid / (used.length * N) };
}
const pairingOf = (result) => (result?.strokes || [])
  .filter((s) => (s.status === 'ok' || s.status === 'wrong') && s.user !== null && s.user !== undefined)
  .map((s) => [s.user, s.ref, !!s.backwards]);
function moments(strokes) {
  let w = 0, x = 0, y = 0;
  const pts = [];
  for (const s of strokes) {
    const r = resample(s);
    const each = Math.max(pathLength(s), 1e-3) / N;
    for (const p of r) { pts.push([p, each]); w += each; x += p.x * each; y += p.y * each; }
  }
  const c = { x: x / w, y: y / w };
  let spread = 0;
  for (const [p, each] of pts) spread += each * ((p.x - c.x) ** 2 + (p.y - c.y) ** 2);
  return { c, rms: Math.sqrt(spread / w) };
}
function hungarian(cost) {
  const n = cost.length;
  const u = new Array(n + 1).fill(0), v = new Array(n + 1).fill(0);
  const p = new Array(n + 1).fill(0), way = new Array(n + 1).fill(0);
  for (let i = 1; i <= n; i++) {
    p[0] = i;
    let j0 = 0;
    const minv = new Array(n + 1).fill(Infinity), used = new Array(n + 1).fill(false);
    do {
      used[j0] = true;
      const i0 = p[j0];
      let delta = Infinity, j1 = 0;
      for (let j = 1; j <= n; j++) {
        if (used[j]) continue;
        const cur = cost[i0 - 1][j - 1] - u[i0] - v[j];
        if (cur < minv[j]) { minv[j] = cur; way[j] = j0; }
        if (minv[j] < delta) { delta = minv[j]; j1 = j; }
      }
      for (let j = 0; j <= n; j++) {
        if (used[j]) { u[p[j]] += delta; v[j] -= delta; } else minv[j] -= delta;
      }
      j0 = j1;
    } while (p[j0] !== 0);
    do { const j1 = way[j0]; p[j0] = p[j1]; j0 = j1; } while (j0);
  }
  const rowToCol = new Array(n).fill(-1);
  for (let j = 1; j <= n; j++) if (p[j]) rowToCol[p[j] - 1] = j - 1;
  return rowToCol;
}
function match(us, rs, unmatched) {
  const m = us.length, n = rs.length, size = m + n;
  const BIG = 1e6;
  const cost = Array.from({ length: size }, () => new Array(size).fill(0));
  for (let i = 0; i < size; i++) for (let j = 0; j < size; j++) {
    if (i < m && j < n) {
      const d = Math.min(pairMean(us[i], rs[j]), pairMean(reversed(us[i]), rs[j]));
      cost[i][j] = d + Math.min(0.04, 0.01 * Math.abs(i - j));
    } else if (i < m) cost[i][j] = j - n === i ? unmatched : BIG;
    else if (j < n) cost[i][j] = i - m === j ? unmatched : BIG;
  }
  const rowToCol = hungarian(cost);
  const userToRef = new Array(m).fill(null);
  for (let i = 0; i < m; i++) if (rowToCol[i] < n) userToRef[i] = rowToCol[i];
  return userToRef;
}
function outOfOrder(seq) {
  const n = seq.length;
  if (!n) return [];
  const len = new Array(n).fill(1), prev = new Array(n).fill(-1);
  for (let i = 0; i < n; i++) for (let j = 0; j < i; j++) {
    if (seq[j] < seq[i] && len[j] + 1 > len[i]) { len[i] = len[j] + 1; prev[i] = j; }
  }
  let end = 0;
  for (let i = 1; i < n; i++) if (len[i] > len[end]) end = i;
  const keep = new Set();
  for (let i = end; i >= 0; i = prev[i]) keep.add(seq[i]);
  return seq.filter((s) => !keep.has(s));
}
function recallVerdicts(result) {
  if (!result || !Array.isArray(result.strokes) || result.strokes.length === 0) return null;
  return {
    shape: result.strokes.every((s) => s.status === 'ok') && !(result.extra?.length),
    orderOk: !(Array.isArray(result.order) && result.order.length > 0),
  };
}
function recallWriting(user, ref, t = TOLERANCE.recall, { refit = true } = {}) {
  const strokes = user.filter((s) => s.length >= 2);
  const rs = ref.map((r) => resample(r));
  if (!strokes.length) {
    return { pass: false, score: 0, strokes: rs.map((_, j) => ({ ref: j, user: null, status: 'missing', score: 0, reasons: ['missing'] })),
             extra: [], order: [], fit: { ...IDENTITY } };
  }
  const mu = moments(strokes), mr = moments(ref);
  const s = mr.rms / Math.max(1e-6, mu.rms);
  let fit = { ax: s, bx: mr.c.x - s * mu.c.x, ay: s, by: mr.c.y - s * mu.c.y };
  let userToRef = null;
  for (let round = 0; round < 3; round++) {
    const us = strokes.map((st) => resample(apply(fit, st)));
    userToRef = match(us, rs, t.unmatched);
    if (round === 2) break;
    const pairs = [];
    userToRef.forEach((j, i) => {
      if (j === null) return;
      const f = pairMean(us[i], rs[j]), b = pairMean(reversed(us[i]), rs[j]);
      const w = round === 0 ? 1 : 1 / (1 + (Math.min(f, b) / 0.04) ** 2);
      const raw = resample(strokes[i]);
      const a = f <= b ? raw : reversed(raw);
      for (let k = 0; k < N; k++) pairs.push([a[k], rs[j][k], w]);
    });
    if (refit && pairs.length >= N * Math.min(2, ref.length)) fit = fitAxes(pairs, Math.sqrt(fit.ax * fit.ay));
  }
  const us = strokes.map((st) => resample(apply(fit, st)));
  const refToUser = new Array(ref.length).fill(null);
  userToRef.forEach((j, i) => { if (j !== null) refToUser[j] = i; });
  const out = rs.map((r, j) => {
    const i = refToUser[j];
    if (i === null) return { ref: j, user: null, status: 'missing', score: 0, reasons: ['missing'] };
    const m = relative(us[i], r, t, t.place);
    return { ref: j, user: i, status: m.score >= 0.5 ? 'ok' : 'wrong', backwards: m.backwards,
             shape: m.shape, angle: m.angle, place: m.place, len: m.len, score: Math.round(m.score * 100), reasons: reasonsOf(m) };
  });
  for (const o of out) {
    if (o.status !== 'missing') continue;
    for (const nb of [o.ref - 1, o.ref + 1]) {
      const other = out[nb];
      if (!other || other.user === null) continue;
      const both = resample(nb < o.ref ? [...ref[nb], ...ref[o.ref]] : [...ref[o.ref], ...ref[nb]]);
      const u = us[other.user];
      const d = Math.min(pairMean(u, both), pairMean(reversed(u), both));
      if (d <= t.shape * 1.5) {
        if (t.joined === 'pass') {
          o.status = 'ok'; o.user = other.user; o.reasons = ['joined'];
          other.status = 'ok'; other.reasons = ['joined'];
        } else { o.status = 'joined'; o.user = other.user; o.reasons = ['joined']; }
        break;
      }
    }
  }
  const extra = [];
  userToRef.forEach((j, i) => {
    if (j !== null) return;
    let split = null;
    for (const nb of [i - 1, i + 1]) {
      const rj = userToRef[nb];
      if (rj == null) continue;
      const joinedUser = resample(apply(fit, nb < i ? [...strokes[nb], ...strokes[i]] : [...strokes[i], ...strokes[nb]]));
      const d = Math.min(pairMean(joinedUser, rs[rj]), pairMean(reversed(joinedUser), rs[rj]));
      const alone = Math.min(pairMean(us[nb], rs[rj]), pairMean(reversed(us[nb]), rs[rj]));
      if (d < alone && d <= t.shape * 1.5) { split = rj; break; }
    }
    extra.push({ user: i, split });
  });
  for (const e of extra) if (e.split !== null) out[e.split].reasons = [...new Set([...out[e.split].reasons, 'split'])];
  const seq = userToRef.filter((j) => j !== null);
  const order = outOfOrder(seq);
  if (t.order !== 'ignore') for (const j of order) out[j].reasons = [...new Set([...out[j].reasons, 'order'])];
  const splitRefs = new Set(extra.filter((e) => e.split !== null).map((e) => e.split));
  const scored = out.map((o) => {
    let sc = o.status === 'ok' || o.status === 'wrong' ? o.score : 0;
    if (t.order === 'fail' && order.includes(o.ref)) sc = Math.min(sc, 49);
    if (splitRefs.has(o.ref)) sc = Math.min(sc, 49);
    return sc;
  });
  const score = Math.round(scored.reduce((a, b) => a + b, 0) / (ref.length + extra.filter((e) => e.split === null).length));
  const pass = out.every((o) => o.status === 'ok') && !extra.length && (t.order !== 'fail' || !order.length);
  return { pass, score, strokes: out, extra, order, fit };
}
function recallSoFar(user, ref, t = TOLERANCE.recall) {
  const strokes = user.filter((s) => s.length >= 2);
  if (!strokes.length || !ref.length) return null;
  const judgeOn = (reached) => {
    const r = recallWriting(strokes, reached.map((j) => ref[j]), t, { refit: reached.length > 1 });
    const whole = (j) => (j === null || j === undefined ? j : reached[j]);
    return {
      ...r,
      strokes: r.strokes.map((s) => ({ ...s, ref: whole(s.ref) })),
      extra: r.extra.map((e) => ({ ...e, split: whole(e.split) })),
      order: r.order.map(whole),
      reached,
    };
  };
  const inOrder = judgeOn(ref.map((_, j) => j).slice(0, strokes.length));
  if (recallVerdicts(inOrder)?.shape) return inOrder;
  const near = match(strokes.map((s) => resample(s)), ref.map((r) => resample(r)), 1e3);
  const reached = [...new Set(near.filter((j) => j !== null))].sort((a, b) => a - b);
  if (reached.join() === inOrder.reached.join()) return inOrder;
  const nearest = judgeOn(reached);
  return recallVerdicts(nearest)?.shape ? nearest : inOrder;
}
function keptStrokes(result) {
  const keep = new Set(), drop = new Set();
  for (const st of result?.strokes || []) {
    if (st.user === null || st.user === undefined) continue;
    if (st.status === 'ok') keep.add(st.user); else drop.add(st.user);
  }
  for (const e of result?.extra || []) drop.add(e.user);
  return new Set([...keep].filter((u) => !drop.has(u)));
}
function judgeAgain({ judge, attempts = [], strokes = [], complete = true }, ref, t) {
  if (judge === 'recall') return { recall: complete ? recallWriting(strokes, ref, t) : recallSoFar(strokes, ref, t) };
  const written = [];
  return {
    attempts: attempts.map((a) => {
      const r = judge === 'trace' ? traceStroke(a.ink, ref, a.i, t) : contextStroke(a.ink, written, ref, a.i, t);
      if (a.stood) written.push(a.ink);
      return r;
    }),
  };
}
Object.assign(S, { JUDGE_VERSION, N, DOT, TOLERANCE, FLOOR_MM, PX_PER_MM, forCell, REF_MM, easeForSize, tolerancesFor, TUNING, tuningFrom, isTouch, SIMPLIFY_PX, simplify, pathLength, resample, centroid, toCell, referenceIn, flattenPath, MARGIN, VIEWBOX, referenceFromPaths, traceStroke, fitAxes, contextFrame, framePlacer, contextStroke, formOf, pairingOf, hungarian, recallVerdicts, recallWriting, recallSoFar, keptStrokes, judgeAgain });
})();
(function () {
const { recallWriting, resample, pathLength, TOLERANCE } = S;
const TELL = {
  touch: 0.03,
  poke: 0.07,
  apart: 0.08,
  near: 0.5,
  parallel: 25,
  straight: 0.85,
  longer: 1.15,
};
const READ = {
  stop: 0.25,
  poke: 0.5,
  even: 1.1,
  longer: 1.15,
  mm: 1.5,
};
const RANK = { poke: 0, cross: 1, longer: 2, touch: 3 };
function crossing(p, q, r, s) {
  const d1x = q.x - p.x, d1y = q.y - p.y, d2x = s.x - r.x, d2y = s.y - r.y, den = d1x * d2y - d1y * d2x;
  if (Math.abs(den) < 1e-12) return null;
  const t = ((r.x - p.x) * d2y - (r.y - p.y) * d2x) / den, u = ((r.x - p.x) * d1y - (r.y - p.y) * d1x) / den;
  return t >= 0 && t <= 1 && u >= 0 && u <= 1 ? t : null;
}
function distToPath(p, path) {
  let best = Infinity;
  for (let i = 1; i < path.length; i++) {
    const a = path[i - 1], b = path[i], dx = b.x - a.x, dy = b.y - a.y, l2 = dx * dx + dy * dy;
    const t = l2 > 0 ? Math.max(0, Math.min(1, ((p.x - a.x) * dx + (p.y - a.y) * dy) / l2)) : 0;
    best = Math.min(best, Math.hypot(p.x - (a.x + dx * t), p.y - (a.y + dy * t)));
  }
  return best;
}
function overshoot(P, Q, atStart, within = 0.8) {
  const p = atStart ? P : P.slice().reverse();
  const total = pathLength(p);
  let walked = 0;
  for (let i = 1; i < p.length; i++) {
    const L = Math.hypot(p[i].x - p[i - 1].x, p[i].y - p[i - 1].y);
    let best = null;
    for (let j = 1; j < Q.length; j++) {
      const t = crossing(p[i - 1], p[i], Q[j - 1], Q[j]);
      if (t !== null && (best === null || t < best)) best = t;
    }
    if (best !== null && walked + best * L <= within * total) return walked + best * L;
    walked += L;
    if (walked > within * total) break;
  }
  return -distToPath(p[0], Q);
}
const direction = (s) => Math.atan2(s[s.length - 1].y - s[0].y, s[s.length - 1].x - s[0].x) * 180 / Math.PI;
const straightness = (s) => Math.hypot(s[s.length - 1].x - s[0].x, s[s.length - 1].y - s[0].y) / Math.max(1e-6, pathLength(s));
const LAY = { ...TOLERANCE.recall, shape: 0.2, place: 0.4, angle: 60, long: 3, short: 0.3, unmatched: 0.5, order: 'ignore' };
function layPair(refA, refB) {
  if (refA.length !== refB.length) return null;
  const r = recallWriting(refB, refA, LAY);
  if (r.extra.length || r.strokes.some((s) => s.user === null || s.user === undefined)) return null;
  const a = refA.map((s) => resample(s));
  const b = r.strokes.map((s) => {
    const p = resample(refB[s.user].map((q) => ({ x: r.fit.ax * q.x + r.fit.bx, y: r.fit.ay * q.y + r.fit.by })));
    return s.backwards ? p.reverse() : p;
  });
  return { a, b };
}
function tellsOf(refA, refB, L = TELL) {
  const pair = layPair(refA, refB);
  if (!pair) return [];
  const { a, b } = pair, n = a.length, out = [];
  for (let i = 0; i < n; i++) for (let j = 0; j < n; j++) {
    if (i === j) continue;
    for (const atStart of [true, false]) {
      const na = overshoot(a[i], a[j], atStart, L.near), nb = overshoot(b[i], b[j], atStart, L.near);
      const fa = overshoot(a[i], a[j], atStart, 1), fb = overshoot(b[i], b[j], atStart, 1);
      const pa = na >= L.poke, pb = nb >= L.poke;
      if (pa !== pb) {
        const far = pa ? fb : fa;
        if (far <= L.touch) {
          out.push({ kind: far >= -0.06 ? 'poke' : 'cross', i, j, atStart, a: pa ? na : Math.min(fa, 0), b: pb ? nb : Math.min(fb, 0), size: pa ? na : nb });
          continue;
        }
      }
      const lo = Math.min(fa, fb), hi = Math.max(fa, fb);
      if (hi <= L.touch && hi >= -L.touch && lo <= -L.apart) out.push({ kind: 'touch', i, j, atStart, a: fa, b: fb, size: hi - lo });
    }
  }
  const la = a.map(pathLength), lb = b.map(pathLength), da = a.map(direction);
  for (let i = 0; i < n; i++) for (let j = i + 1; j < n; j++) {
    if (Math.min(straightness(a[i]), straightness(a[j]), straightness(b[i]), straightness(b[j])) < L.straight) continue;
    let turn = Math.abs(da[i] - da[j]); if (turn > 180) turn = 360 - turn;
    if (turn > L.parallel) continue;
    const ra = Math.log(la[i] / la[j]), rb = Math.log(lb[i] / lb[j]);
    if (ra * rb < 0 && Math.min(Math.abs(ra), Math.abs(rb)) >= Math.log(L.longer)) out.push({ kind: 'longer', i, j, a: ra, b: rb, size: Math.abs(ra - rb) });
  }
  return out.sort((x, y) => RANK[x.kind] - RANK[y.kind] || y.size - x.size);
}
function matchedStrokes(ink, result) {
  const strokes = (ink || []).filter((s) => s.length >= 2), out = [];
  for (const s of result?.strokes || []) {
    if (s.user === null || s.user === undefined || !strokes[s.user]) return null;
    const p = strokes[s.user].map((q) => ({ x: result.fit.ax * q.x + result.fit.bx, y: result.fit.ay * q.y + result.fit.by }));
    out[s.ref] = s.backwards ? p.reverse() : p;
  }
  return out.length ? out : null;
}
function readTells(mine, tells, cellMm = 98, K = READ) {
  const floor = K.mm / Math.max(1, cellMm), by = [];
  for (const t of tells) {
    let side = 'unclear', v;
    if (t.kind === 'longer') {
      const li = pathLength(mine[t.i]), lj = pathLength(mine[t.j]);
      v = Math.log(li / lj);
      const s = Math.sign(t.a);
      if (Math.abs(li - lj) >= 2 * floor) side = s * v >= Math.log(K.even) ? 'own' : -s * v >= Math.log(K.longer) ? 'other' : 'unclear';
    } else {
      v = overshoot(mine[t.i], mine[t.j], t.atStart);
      const touch = t.kind === 'touch';
      const far = touch ? (t.a < t.b ? 'own' : 'other') : (t.a > t.b ? 'own' : 'other');
      const near = far === 'own' ? 'other' : 'own';
      const nearAt = near === 'own' ? t.a : t.b;
      const size = touch ? Math.abs(t.a - t.b) : Math.max(t.a, t.b);
      const d = touch ? nearAt - v : v;
      if (size >= 2 * floor) side = d >= Math.max(K.poke * size, floor) ? far : d <= K.stop * size ? near : 'unclear';
    }
    by.push({ tell: t, v, side });
  }
  if (!by.length) return { verdict: 'none', by };
  const top = by.filter((b) => b.tell.kind === by[0].tell.kind);
  const own = top.some((b) => b.side === 'own'), other = top.some((b) => b.side === 'other');
  return { verdict: other && !own ? 'other' : own && !other ? 'own' : 'unclear', by };
}
const VERDICTS = ['own', 'unclear', 'other', 'none'];
function readAll(mine, others, cellMm = 98, K = READ) {
  if (!Array.isArray(mine) || !mine.length) return [];
  const has = (k) => Number.isInteger(k) && Array.isArray(mine[k]) && mine[k].length >= 2;
  const out = [];
  for (const o of others || []) {
    if (!o || typeof o.c !== 'string' || !Array.isArray(o.tells) || !o.tells.every((t) => has(t.i) && has(t.j))) continue;
    const r = readTells(mine, o.tells, cellMm, K);
    const kind = r.by[0]?.tell.kind;
    out.push({ char: o.c, verdict: r.verdict, by: r.by.filter((b) => b.tell.kind === kind) });
  }
  return out;
}
function tellApart(ink, result, own, others, { cellMm = 98, K = READ } = {}) {
  const mine = matchedStrokes(ink, result);
  if (!mine || !own?.ref || mine.length !== own.ref.length) return null;
  let worst = null;
  for (const o of others || []) {
    if (!o?.ref || o.char === own.char || o.ref.length !== own.ref.length) continue;
    const r = readTells(mine, o.tells || tellsOf(own.ref, o.ref), cellMm, K);
    if (r.verdict === 'other') return { char: o.char, ...r };
    if (r.verdict === 'unclear' && !worst) worst = { char: o.char, ...r };
  }
  return worst;
}
Object.assign(S, { TELL, READ, overshoot, layPair, tellsOf, matchedStrokes, readTells, VERDICTS, readAll, tellApart });
})();
(function () {
const { recallWriting } = S;
const LOOKALIKE = { least: 3, other: 75, own: 50, margin: 25 };
function lookalike(ink, own, others, { opening = false, L = LOOKALIKE } = {}) {
  const strokes = (ink || []).filter((s) => s.length >= 2);
  if (strokes.length < L.least || !own?.ref) return null;
  const ownScore = Number.isFinite(own.score) ? own.score
    : recallWriting(strokes, strokes.length < own.ref.length ? own.ref.slice(0, strokes.length) : own.ref).score;
  if (ownScore > L.own) return null;
  let best = null;
  for (const o of others || []) {
    if (!o?.ref || o.char === own.char) continue;
    const longer = o.ref.length > strokes.length;
    if (opening && !longer) continue;
    const whole = opening ? 0 : recallWriting(strokes, o.ref).score;
    const start = longer ? recallWriting(strokes, o.ref.slice(0, strokes.length)).score : 0;
    const score = Math.max(whole, start);
    if (!best || score > best.score) best = { char: o.char, score, own: ownScore, opening: start > whole, strokes: o.ref.length };
  }
  return best && best.score >= L.other && best.score - ownScore >= L.margin ? best : null;
}
Object.assign(S, { LOOKALIKE, lookalike });
})();
(function () {
const { referenceFromPaths, recallWriting, recallVerdicts, tolerancesFor, tuningFrom, simplify, isTouch, pathLength, PX_PER_MM, JUDGE_VERSION, matchedStrokes, readAll, lookalike } = S;
const fromPoints = (points, side) => points.map(([x, y]) => ({ x: x / side, y: y / side }));
function drawModel(json) {
  return JSON.stringify(referenceFromPaths(JSON.parse(json)).map((s) => s.map((p) => [p.x, p.y])));
}
function drawJudge(json) {
  const { char, paths, strokes, side, pxPerMm, tuning, tells, others } = JSON.parse(json);
  const all = tuningFrom(tuning);
  const limits = tolerancesFor('recall', all, side, { pxPerMm });
  const ref = referenceFromPaths(paths);
  const shortest = Math.min(...ref.map(pathLength));
  const padSide = side / pxPerMm * PX_PER_MM;
  const kept = [], ink = [];
  strokes.forEach((s, i) => {
    const cell = fromPoints(simplify(s.map(([x, y]) => ({ x, y }))).map((p) => [p.x, p.y]), side);
    if (cell.length < 2 || isTouch(cell, shortest, padSide, all)) return;
    kept.push(i);
    ink.push(cell);
  });
  const result = recallWriting(ink, ref, limits);
  const verdicts = ink.length ? recallVerdicts(result) : { shape: false, orderOk: true };
  const own = (u) => (u === null || u === undefined ? null : kept[u]);
  let read = [], other = null;
  if (verdicts.shape) {
    const mine = matchedStrokes(ink, result);
    if (mine) read = readAll(mine, tells, side / pxPerMm);
  } else {
    other = lookalike(ink, { char, ref, score: result.score },
      others.map((o) => ({ char: o.char, ref: referenceFromPaths(o.paths) })));
  }
  return JSON.stringify({
    version: JUDGE_VERSION, limits,
    shape: verdicts.shape, orderOk: verdicts.orderOk, score: result.score,
    strokes: result.strokes.map((s) => ({ ...s, user: own(s.user) })),
    extra: result.extra.map((e) => ({ ...e, user: own(e.user) })),
    order: result.order, fit: result.fit, dropped: strokes.map((_, i) => i).filter((i) => !kept.includes(i)),
    tells: read, other: other ? { char: other.char, score: other.score } : null,
  });
}
Object.assign(S, { drawModel, drawJudge });
})();
root.drawModel = S.drawModel;
root.drawJudge = S.drawJudge;
})(this);
