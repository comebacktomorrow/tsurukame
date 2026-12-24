// Copyright 2026 comebacktomorrow
//
// Licensed under the Apache License, Version 2.0 (the "License");
// you may not use this file except in compliance with the License.
// You may obtain a copy of the License at
//
//     http://www.apache.org/licenses/LICENSE-2.0
//
// Unless required by applicable law or agreed to in writing, software
// distributed under the License is distributed on an "AS IS" BASIS,
// WITHOUT WARRANTIES OR CONDITIONS OF ANY KIND, either express or implied.
// See the License for the specific language governing permissions and
// limitations under the License.

import Foundation

// FORK-ONLY. The lens as Dave chose it on 22 Dec (version D of the "pie with a hub" mock-ups): the
// item is a hub in the middle, and every kind of link that has links gets an equal wedge around it,
// 7° apart, in the sink's order with parts centred at the top. So four kinds today are about 90°
// each, and the wedges narrow as the terrain adds kinds. A kind with nothing (0, or not available)
// leaves the circle for a quiet line beneath it.
//
// Each wedge has three bands, the strongest innermost: the sink's strength, its ring, which is how
// many kinds of link join the two (three or more innermost, two in the middle, one outermost). Your
// mix-ups and the items linked two or more ways are tiles; every other linked item is a dot.
//
// Which items appear, their kinds and their strength come from ItemLens.neighbours, the shared
// classification the sink's vectors hold; only this geometry is the phone's own. The sink's web
// lens keeps its fixed sectors.
//
// One step is the phone's alone: a mix-up with no link that LensVia has a reason for joins that
// reason's wedge, outermost, before any of this is laid out.
extension ItemLens {
  enum Pie {
    /// The drawing's box: the hub at (180, 214) in 360 by 420.
    static let width = 360.0, height = 420.0
    static let cx = 180.0, cy = 214.0
    static let hubR = 30.0, ringR = 37.0
    static let rIn = 42.0, rOut = 150.0
    /// The bands' edges as shares of rIn...rOut, strongest (ring 3) innermost, 2 apart.
    static let bandEdges = [0.0, 0.36, 0.68, 1.0]
    static let bandGap = 2.0
    static let gap = 7.0 * Double.pi / 180
    static let labelR = 166.0, labelWidth = 22.0
    /// Dots sit on a lattice `dotStep` apart; each keeps a box just its own size clear.
    static let tileH = 26.0, dotStep = 7.5, dotSlot = 5.4, dotR = 2.6, pad = 2.0
    static let quietY = 412.0
    /// The line under the circle for kinds the phone's data can't fill ("sound n/a"); a kind with
    /// no links just doesn't appear (Dave, 22 Dec), so without such a kind the line goes.
    static let quietH = 18.0
    /// Mix-ups with no link: a row under the circle, its label under it, then the quiet line.
    static let silentY = 404.0, silentW = 300.0, silentExtra = 34.0
    static let pillH = 22.0
    static let glyphFont = [0, 15, 12.5, 11, 10.0]

    /// A band's radii: ring 3 is the innermost.
    static func band(_ ring: Int) -> (Double, Double) {
      let i = 3 - min(3, max(1, ring))
      let a = rIn + (rOut - rIn) * bandEdges[i], b = rIn + (rOut - rIn) * bandEdges[i + 1]
      return (a + (i > 0 ? bandGap / 2 : 0), b - (i < 2 ? bandGap / 2 : 0))
    }

    /// A mix-up's pill: its characters (three and "…" past four) with room either side, never
    /// narrower than it is tall, as the web's.
    static func pillText(_ s: String) -> String { s.count > 4 ? String(s.prefix(3)) + "…" : s }
    static func pillWidth(_ text: String) -> Double {
      max(pillH, ItemLens.textWidth(text, 14) + pillH * 0.45)
    }

    /// A bare character's size: smaller for longer words; past four characters it's a dot, as on
    /// the web.
    static func glyphSize(_ text: String) -> (w: Double, h: Double, font: Double)? {
      let n = text.count
      guard n >= 1, n <= 4 else { return nil }
      let f = glyphFont[n]
      return (ItemLens.textWidth(text, f), f, f)
    }
  }

  struct PieWedge {
    var key: String
    /// Centre and half-width, in radians clockwise from the right (y points down).
    var mid: Double
    var half: Double
    var total: Int
  }

  struct PieNode {
    var id: Int64
    var x: Double, y: Double
    /// "pill" for a mix-up (ringed, as the web draws one), "glyph" for a bare character, "dot".
    var shape: String
    var tile: Bool { shape == "pill" }
    var text: String
    var w: Double, h: Double
    var kind: String
    var ring: Int
    var burned: Bool
    var out: Edge?
    var into: Edge?
  }

  struct PieLayout {
    var centre: String
    var wedges: [PieWedge]
    /// Kinds off the circle: "sound n/a", "same 0".
    var quiet: [(key: String, available: Bool)]
    var nodes: [PieNode]
    var more: [(kind: String, ring: Int, n: Int, x: Double, y: Double)]
    var arrows: [Arrow]
    var byKind: [String: [(id: Int64, kinds: Int, confused: Bool)]]
    var totals: [String: Int]
    /// Mix-ups with no link the lens can draw: a row under the circle, as the web's.
    var silentY: Double?
    var height: Double
  }

  /// Whether a box lies inside a wedge's band, angles measured from the wedge's centre.
  static func inPie(_ b: Box, _ w: PieWedge, _ r0: Double, _ r1: Double) -> Bool {
    for x in [b.x - b.w / 2, b.x + b.w / 2] {
      for y in [b.y - b.h / 2, b.y + b.h / 2] {
        let dx = x - Pie.cx, dy = y - Pie.cy
        var a = atan2(dy, dx) - w.mid
        while a > Double.pi { a -= 2 * Double.pi }
        while a < -Double.pi { a += 2 * Double.pi }
        if abs(a) > w.half || dx * dx + dy * dy > r1 * r1 { return false }
      }
    }
    let nx = max(b.x - b.w / 2, min(Pie.cx, b.x + b.w / 2)) - Pie.cx
    let ny = max(b.y - b.h / 2, min(Pie.cy, b.y + b.h / 2)) - Pie.cy
    return nx * nx + ny * ny >= r0 * r0
  }

  /// Candidate centres in a band, from its middle radius outwards and inwards, and from the wedge's
  /// centre line outwards, alternately either side.
  static func pieCandidates(_ w: PieWedge, _ r0: Double, _ r1: Double,
                            _ d: Double) -> [(x: Double, y: Double)] {
    var radii = [Double]()
    let mid = (r0 + r1) / 2
    var k = 0.0
    while mid - k * d >= r0 || mid + k * d <= r1 {
      if mid + k * d <= r1 { radii.append(mid + k * d) }
      if k > 0, mid - k * d >= r0 { radii.append(mid - k * d) }
      k += 1
    }
    var out = [(x: Double, y: Double)]()
    for r in radii {
      let steps = Int(floor(w.half * r / d))
      for s in 0 ... max(0, steps) {
        for sgn in s > 0 ? [-1.0, 1.0] : [1.0] {
          let a = w.mid + sgn * Double(s) * d / r
          out.append((Pie.cx + r * cos(a), Pie.cy + r * sin(a)))
        }
      }
    }
    return out
  }

  /// Dot positions in a band: rows a dot apart from the outer edge in, each row a dot apart from
  /// the wedge's centre line outwards.
  static func dotLattice(_ w: PieWedge, _ r0: Double, _ r1: Double) -> [(x: Double, y: Double)] {
    var out = [(x: Double, y: Double)]()
    let d = Pie.dotStep
    var r = r1 - d / 2
    var row = 0
    while r - d / 2 >= r0 {
      // Every other row is offset by half a step, so the dots stagger.
      let offset = row % 2 == 1 ? 0.5 : 0
      let steps = Int(floor(w.half * r / d))
      for k in -steps - 1 ... steps + 1 {
        let a = w.mid + (Double(k) + offset) * d / r
        out.append((Pie.cx + r * cos(a), Pie.cy + r * sin(a)))
      }
      r -= d
      row += 1
    }
    return out
  }

  /// Where `count` dots go in a band: spread evenly over its whole arc and depth, each at the
  /// nearest free lattice point to its place in a golden-ratio scatter. Nil once the band is full.
  static func scatter(_ count: Int, _ w: PieWedge, _ r0: Double, _ r1: Double,
                      _ free: ([(x: Double, y: Double)]) -> [Int]) -> [Int?] {
    let lattice = dotLattice(w, r0, r1)
    var open = free(lattice)
    var out = [Int?]()
    let m = Pie.dotStep / 2
    let ra = r0 + m, rb = max(ra, r1 - m)
    let aw = max(0, w.half * 2 - 2 * m / ((r0 + r1) / 2))
    for i in 0 ..< count {
      guard !open.isEmpty else {
        out.append(nil)
        continue
      }
      // Even in area: the radius by its square, the angle by the golden ratio.
      let fr = (Double(i) + 0.5) / Double(count)
      let fa = (Double(i) * 0.618_033_988_75 + 0.5).truncatingRemainder(dividingBy: 1)
      let r = (ra * ra + fr * (rb * rb - ra * ra)).squareRoot()
      let a = w.mid - aw / 2 + fa * aw
      let tx = Pie.cx + r * cos(a), ty = Pie.cy + r * sin(a)
      var best = 0
      var bestD = Double.infinity
      for (j, k) in open.enumerated() {
        let d = hypot(lattice[k].x - tx, lattice[k].y - ty)
        if d < bestD { best = j
          bestD = d
        }
      }
      out.append(open.remove(at: best))
    }
    return out
  }

  /// `count` places spread evenly over a band: the radius by its square, the angle by the golden
  /// ratio, as `scatter` spreads its dots.
  static func scatterTargets(_ count: Int, _ w: PieWedge, _ r0: Double,
                             _ r1: Double) -> [(x: Double, y: Double)] {
    let m = 6.0
    let ra = r0 + m, rb = max(ra, r1 - m)
    let aw = max(0, w.half * 2 - 2 * m / ((r0 + r1) / 2))
    return (0 ..< count).map { i in
      let fr = (Double(i) + 0.5) / Double(count)
      let fa = (Double(i) * 0.618_033_988_75 + 0.5).truncatingRemainder(dividingBy: 1)
      let r = (ra * ra + fr * (rb * rb - ra * ra)).squareRoot()
      let a = w.mid - aw / 2 + fa * aw
      return (Pie.cx + r * cos(a), Pie.cy + r * sin(a))
    }
  }

  /// `via` gives the kind each mix-up with no link belongs to, where a rule fits (LensVia): asked
  /// only when there is one. Those are then like any other mix-up with one kind of link, counts and
  /// lists included, and the kind gets a wedge if it had none.
  static func pie(_ input: Input, available: Set<String>,
                  via: ([Int64]) -> [Int64: String] = { _ in [:] }) -> PieLayout {
    let (outE, inE) = mixEdges(input)
    let confused = Set(outE.keys).union(inE.keys)
    var neigh = neighbours(input, confused: confused)
    let linked = Set(neigh.map(\.id))
    let unlinked = confused.filter { !linked.contains($0) }.sorted()
    let explained = unlinked.isEmpty ? [:] : via(unlinked)
    for o in unlinked {
      guard let k = explained[o] else { continue }
      neigh.append(Neighbour(id: o, kinds: [k], sector: k, ring: 1, confused: true,
                             level: input.items[o]?.level ?? 0))
    }
    var totals = [String: Int]()
    var byKind = [String: [(id: Int64, kinds: Int, confused: Bool)]]()
    for n in neigh {
      for k in n.kinds {
        totals[k, default: 0] += 1
        byKind[k, default: []].append((n.id, n.kinds.count, n.confused))
      }
    }
    for k in byKind.keys {
      byKind[k]!.sort {
        if $0.confused != $1.confused { return $0.confused }
        if $0.kinds != $1.kinds { return $0.kinds > $1.kinds }
        return $0.id < $1.id
      }
    }

    // Equal wedges for the kinds with links, parts (or the first) centred at the top.
    let kept = available.union(explained.values)
    let present = kindKeys.filter { kept.contains($0) && (totals[$0] ?? 0) > 0 }
    let quiet = kindKeys.filter { !present.contains($0) }.map { ($0, available.contains($0)) }
    let share = present.isEmpty ? 0 : 2 * Double.pi / Double(present.count)
    let anchor = present.firstIndex(of: "parts") ?? 0
    let wedges = present.enumerated().map { i, k in
      PieWedge(key: k, mid: -Double.pi / 2 + Double(i - anchor) * share,
               half: max(0, share / 2 - Pie.gap / 2), total: totals[k] ?? 0)
    }

    let items = input.items
    let glyph = { (o: Int64) in items[o]?.characters ?? "#\(o)" }
    let burned = { (o: Int64) in items[o]?.stage == 9 }
    var nodes = [PieNode]()
    var more = [(kind: String, ring: Int, n: Int, x: Double, y: Double)]()
    for w in wedges {
      // A wedge's items: tiles (mix-ups and the twice-linked) first, then dots, by the sink's
      // order.
      let mine = neigh.filter { $0.sector == w.key }.sorted { a, b in
        if a.confused != b.confused { return a.confused }
        if a.kinds.count != b.kinds.count { return a.kinds.count > b.kinds.count }
        if a.level != b.level { return a.level < b.level }
        return a.id < b.id
      }
      let grid = BoxGrid(8)
      var rescue = [Neighbour]()
      for ring in [3, 2, 1] {
        let (r0, r1) = Pie.band(ring)
        let cands = pieCandidates(w, r0, r1, 2.5)
        // Mix-ups first, as ringed pills in the band their strength sets (the web's rule). A pill's
        // centre sits in its band; it may cross into the next one, inside its wedge.
        for n in mine where n.ring == ring && n.confused {
          let text = Pie.pillText(glyph(n.id))
          let bw = Pie.pillWidth(text) + Pie.pad, bh = Pie.pillH + Pie.pad
          let at = cands.first { c in
            let b = Box(x: c.x, y: c.y, w: bw, h: bh)
            return inPie(b, w, Pie.rIn, Pie.rOut) && !grid.hits(b)
          }
          guard let c = at else {
            rescue.append(n)
            continue
          }
          let b = Box(x: c.x, y: c.y, w: bw, h: bh)
          grid.add(b)
          nodes.append(PieNode(id: n.id, x: b.x, y: b.y, shape: "pill", text: text,
                               w: Pie.pillWidth(text), h: Pie.pillH, kind: w.key, ring: ring,
                               burned: burned(n.id), out: outE[n.id], into: inE[n.id]))
        }
        // Then every other item as its bare character, spread over the band, where one fits.
        let others = mine.filter { $0.ring == ring && !$0.confused }
        var asDots = [Neighbour]()
        var targets = scatterTargets(others.count, w, r0, r1)
        for (i, n) in others.enumerated() {
          let text = glyph(n.id)
          guard let size = Pie.glyphSize(text) else {
            asDots.append(n)
            continue
          }
          let bw = size.w + Pie.pad, bh = size.h + Pie.pad
          let t = targets[i]
          var best: Box?
          var bestD = Double.infinity
          for c in cands {
            let d = hypot(c.x - t.x, c.y - t.y)
            if d >= bestD { continue }
            let b = Box(x: c.x, y: c.y, w: bw, h: bh)
            if inPie(b, w, r0, r1), !grid.hits(b) {
              best = b
              bestD = d
            }
          }
          guard let b = best else {
            asDots.append(n)
            continue
          }
          grid.add(b)
          nodes.append(PieNode(id: n.id, x: b.x, y: b.y, shape: "glyph", text: text, w: size.w,
                               h: size.h, kind: w.key, ring: ring, burned: burned(n.id), out: nil,
                               into: nil))
        }
        targets = []
        // As the web decides a ring: characters when they all fit; a few (ten or fewer) as
        // characters where they fit and dots where not; many that don't all fit, all as dots.
        if !asDots.isEmpty, others.count > ItemLens.G.mixMax {
          for (k, node) in nodes.enumerated().reversed()
            where node.shape == "glyph" && node.kind == w.key && node.ring == ring {
            grid.remove(Box(x: node.x, y: node.y, w: node.w + Pie.pad, h: node.h + Pie.pad))
            nodes.remove(at: k)
          }
          asDots = others
        }
        // The rest as dots, scattered over what's left of the band.
        let lattice = dotLattice(w, r0, r1)
        let spots = scatter(asDots.count, w, r0, r1) { pts in
          pts.indices.filter { k in
            let b = Box(x: pts[k].x, y: pts[k].y, w: Pie.dotSlot, h: Pie.dotSlot)
            return inPie(b, w, r0, r1) && !grid.hits(b)
          }
        }
        var placed = [Box]()
        var failed = 0
        for (n, spot) in zip(asDots, spots) {
          guard let k = spot else {
            failed += 1
            continue
          }
          let b = Box(x: lattice[k].x, y: lattice[k].y, w: Pie.dotSlot, h: Pie.dotSlot)
          grid.add(b)
          placed.append(b)
          nodes.append(PieNode(id: n.id, x: b.x, y: b.y, shape: "dot", text: glyph(n.id),
                               w: Pie.dotR * 2, h: Pie.dotR * 2, kind: w.key, ring: ring,
                               burned: burned(n.id), out: nil, into: nil))
        }
        // The rest as a count where the dots run out: the dots under it join the count.
        if failed > 0 {
          let lw = 20.0, lh = 11.0
          let mid = (r0 + r1) / 2
          let at: (x: Double, y: Double) = placed.last.map { (x: $0.x, y: $0.y) }
            ?? (x: Pie.cx + mid * cos(w.mid), y: Pie.cy + mid * sin(w.mid))
          let box = Box(x: at.x, y: at.y, w: lw, h: lh)
          for b in placed
            where abs(b.x - box.x) * 2 < b.w + box.w && abs(b.y - box.y) * 2 < b.h + box.h {
            grid.remove(b)
            if let k = nodes.lastIndex(where: { $0.shape == "dot" && $0.x == b.x && $0.y == b.y }) {
              nodes.remove(at: k)
              failed += 1
            }
          }
          grid.add(box)
          more.append((w.key, ring, failed, at.x, at.y))
        }
      }
      // A mix-up is never left out: anywhere in its wedge, else over what is there.
      for n in rescue {
        let text = Pie.pillText(glyph(n.id))
        let bw = Pie.pillWidth(text) + Pie.pad, bh = Pie.pillH + Pie.pad
        let cands = pieCandidates(w, Pie.rIn, Pie.rOut, 2.5)
        let at = cands.first { c in
          let b = Box(x: c.x, y: c.y, w: bw, h: bh)
          return inPie(b, w, Pie.rIn, Pie.rOut) && !grid.hits(b)
        } ?? (Pie.cx + 96 * cos(w.mid), Pie.cy + 96 * sin(w.mid))
        let b = Box(x: at.x, y: at.y, w: bw, h: bh)
        grid.add(b)
        nodes.append(PieNode(id: n.id, x: b.x, y: b.y, shape: "pill", text: text,
                             w: Pie.pillWidth(text), h: Pie.pillH, kind: w.key, ring: n.ring,
                             burned: burned(n.id), out: outE[n.id], into: inE[n.id]))
      }
    }

    // Mix-ups with no link the lens draws: a row under the circle, most encounters first, as the
    // web's "confused, no link".
    let drawn = Set(nodes.map(\.id))
    let total = { (o: Int64) in (outE[o]?.n ?? 0) + (inE[o]?.n ?? 0) }
    let silentIds = confused.filter { !drawn.contains($0) }
      .sorted { total($0) != total($1) ? total($0) > total($1) : $0 < $1 }
    var silentY: Double?
    if !silentIds.isEmpty {
      let y = Pie.silentY
      let res = packLine(silentIds, Pie.cx, Pie.silentW,
                         { Pie.pillWidth(Pie.pillText(glyph($0))) + Pie.pad * 3 },
                         ItemLens.textWidth("+000", 9.5))
      for (o, x) in res.placed {
        let text = Pie.pillText(glyph(o))
        nodes.append(PieNode(id: o, x: x, y: y, shape: "pill", text: text,
                             w: Pie.pillWidth(text), h: Pie.pillH, kind: "silent", ring: 0,
                             burned: burned(o), out: outE[o], into: inE[o]))
      }
      if let m = res.more { more.append(("silent", 0, m.n, m.x, y)) }
      silentY = y
    }

    // Arrows, from the hub's ring to each mix-up's tile.
    let hub = Box(x: Pie.cx, y: Pie.cy, w: Pie.ringR * 2, h: Pie.ringR * 2)
    var arrows = [Arrow]()
    for n in nodes where n.tile {
      let nb = Box(x: n.x, y: n.y, w: n.w, h: n.h)
      for out in [true, false] {
        guard let e = out ? n.out : n.into else { continue }
        let axes = ["meaning", "reading"].filter { e.axes.contains($0) }
        for (i, ax) in axes.enumerated() {
          let on = e.list.filter { $0.axis == ax }
          let enc = Set(on.map(\.encounter)).count
          let (from, fr) = out ? (hub, true) : (nb, false)
          let (to, tr) = out ? (nb, false) : (hub, true)
          let bend = (out ? -1.0 : 1.0) * (axes.count == 1 ? 0.1 : 0.06 + 0.08 * Double(i))
          let mx = (from.x + to.x) / 2 - (to.y - from.y) * bend
          let my = (from.y + to.y) / 2 + (to.x - from.x) * bend
          arrows.append(Arrow(other: n.id, out: out, axis: ax, encounters: enc,
                              accounted: on.contains { $0.provenance == "acc" },
                              start: edgePoint(from, round: fr, mx, my, 1),
                              control: (mx, my), end: edgePoint(to, round: tr, mx, my, 2),
                              width: 1.2 + 0.7 * Double(enc).squareRoot()))
        }
      }
    }
    let centre = glyph(input.centre)
    return PieLayout(centre: centre, wedges: wedges, quiet: quiet, nodes: nodes, more: more,
                     arrows: arrows, byKind: byKind, totals: totals, silentY: silentY,
                     height: Pie.height - (quiet.contains { !$0.1 } ? 0 : Pie.quietH) +
                       (silentY != nil ? Pie.silentExtra : 0))
  }
}
