// What the app asks of the judge (DrawJudge.swift), in one place: the calls Sumi's own pages make
// for a writing from memory, in the same order. JSON in, JSON out, so JavaScriptCore passes only
// strings. No rule of judging is written here.
//
// Points come in as the phone drew them, in points from the square's top left corner.

const fromPoints = (points, side) => points.map(([x, y]) => ({ x: x / side, y: y / side }));

/** The model's strokes in the square, as the judge sees them: 65 points a stroke, in square units. */
export function drawModel(json) {
  return JSON.stringify(referenceFromPaths(JSON.parse(json)).map((s) => s.map((p) => [p.x, p.y])));
}

/**
 * Judge one drawing.
 *   paths    the kanji's KanjiVG strokes
 *   strokes  the drawing: [[x, y], ...] a stroke, in points
 *   side     the square's side in points; pxPerMm the phone's points per millimetre
 *   tuning   what to change of the judge's shipped tuning ({} for none)
 *   char     the kanji; others [{ char, paths }] kanji a failed drawing may turn out to be
 *   tells    the look-alike table's entries for the kanji
 * Stroke numbers in the answer are the drawing's own, before any slip of the finger was dropped.
 */
export function drawJudge(json) {
  const { char, paths, strokes, side, pxPerMm, tuning, tells, others } = JSON.parse(json);
  const all = tuningFrom(tuning);
  const limits = tolerancesFor('recall', all, side, { pxPerMm });
  const ref = referenceFromPaths(paths);
  // As Sumi's pages do before they judge: the finger's dwell taken out, a mere touch dropped.
  const shortest = Math.min(...ref.map(pathLength));
  // `isTouch` turns millimetres into page pixels at the iPad's scale, so it is given the square at
  // that scale.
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
