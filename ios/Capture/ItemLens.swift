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

// FORK-ONLY. History's lens (docs/ITEM-HISTORY.md, step 4): a port of practice-sink's
// web/landscape/views/minilens.js `lensLayout`, compact size, line for line. The item sits at the
// centre; its learnt neighbours sit in six fixed sectors by the kind of link, nearer the centre the
// more kinds join them; arrows show what it was taken for (out) and what was taken for it (in). On
// the phone it is close-filtered: only the mix-ups and the neighbours linked two or more ways are
// drawn, and each sector keeps its kind's full count for the kind's button.
//
// Both copies run practice-sink's test/fixtures/item-lens.json (ItemLensTest), item_lens_v1. Change
// the layout and it is a new version, on both sides at once.
enum ItemLens {
  static let rulesVersion = "item_lens_v1"

  // MARK: - Kinds and sectors

  struct Kind {
    let key: String
    let label: String
    let types: [String]
  }

  /// The sink's KINDS (web/landscape/lib/model.js), in its order.
  static let kinds: [Kind] = [
    Kind(key: "look", label: "Looks alike",
         types: ["visually_similar", "shape_neighbour", "similar_slot_part", "same_slot_part"]),
    Kind(key: "parts", label: "Shares a part", types: ["shared_component", "has_component"]),
    Kind(key: "sound", label: "Sounds alike",
         types: ["shared_reading", "phonetic_series", "sounds_alike"]),
    Kind(key: "meaning", label: "Means alike",
         types: ["shared_meaning", "close_meaning", "anticipated_confusion", "near_synonym",
                 "antonym"]),
    Kind(key: "words", label: "Same word family",
         types: ["kanji_in_word", "shared_kanji", "transitivity_pair", "part_of_speech_pair",
                 "same_word", "alternative_kanji", "see_also"]),
    Kind(key: "twin", label: "Same characters", types: ["twin"]),
  ]
  static let kindKeys = kinds.map(\.key)
  static let kindOfType: [String: String] = {
    var out = [String: String]()
    for k in kinds { for t in k.types { out[t] = k.key } }
    return out
  }()

  static let short = ["look": "look", "parts": "parts", "sound": "sound", "meaning": "meaning",
                      "words": "words", "twin": "same"]

  /// Sector centres in degrees, clockwise from the right (y points down); the sink's.
  static let sector: [String: Double] = ["look": -150, "parts": -95, "sound": -40, "meaning": 15,
                                         "words": 70, "twin": 125]
  static let span = 50.0
  private static let rad = Double.pi / 180

  /// The sink's compact geometry (GEOMETRY.compact).
  enum G {
    static let size = 300.0, disc = 19.0
    static let centreFont = [0, 24, 17, 12.5, 10.0]
    static let font = [0, 13, 10.5, 9, 8.0]
    static let maxGlyphW = 36.0, rMax = 124.0, rMin = 31.0, step = 13.0, gapBase = 5.0
    static let gapMax = 30.0, cand = 2.5, mixMax = 10
    static let dotSlot = 6.0, dotR = 2.3, hitR = 4.6, pad = 2.5, confH = 17.0, wedgeR = 131.0
    static let labelR = 137.0, labelFont = 9.5, silentY = 164.0, silentW = 220.0
    static let silentExtra = 38.0, moreFont = 9.0, marker = 6.5
    static let stroke = [0.9, 0.8]
  }

  // MARK: - Input

  struct Item {
    var characters: String
    var isWord: Bool
    var level: Int
    var learnt: Bool
    var stage: Int
  }

  struct Confusion {
    var subject: Int64
    var target: Int64
    var axis: String
    var day: String
    var encounter: String
    var provenance: String
  }

  struct Input {
    var centre: Int64
    var items: [Int64: Item]
    /// Each neighbour of the centre and the relation types between them.
    var neighbours: [Int64: Set<String>]
    var list: [Confusion]
    var close = true
  }

  /// "words" for a word and its kanji, else the type's kind (the sink's `kindOf`).
  static func kindOf(_ type: String, _ a: Int64, _ b: Int64, _ items: [Int64: Item]) -> String? {
    if type == "has_component", items[a]?.isWord == true || items[b]?.isWord == true {
      return "words"
    }
    return kindOfType[type]
  }

  // MARK: - Output

  struct Box: Equatable {
    var x: Double, y: Double, w: Double, h: Double
  }

  struct Edge {
    var list: [Confusion]
    var axes: Set<String>
    var n: Int
  }

  struct Node {
    var id: Int64
    var x: Double, y: Double
    var shape: String
    var text: String
    var font: Double
    var w: Double, h: Double
    var kinds: [String]
    var sector: String
    var ring: Int
    var out: Edge?
    var into: Edge?
    var learnt: Bool
    var burned: Bool
  }

  struct Sector {
    var key: String
    var label: String
    var short: String
    var n = 0
    var drawn = 0
    var mode = "glyph"
    /// With the close filter: every neighbour with this kind of link.
    var total: Int?
  }

  struct More {
    var sector: String
    var ring: Int
    var n: Int
    var x: Double, y: Double
  }

  struct Arrow {
    var other: Int64
    var out: Bool
    var axis: String
    var encounters: Int
    var accounted: Bool
    var start: (x: Double, y: Double)
    var control: (x: Double, y: Double)
    var end: (x: Double, y: Double)
    var width: Double
  }

  struct Layout {
    var centre: String
    var centreFont: Double
    var sectors: [Sector]
    var nodes: [Node]
    var more: [More]
    var guides: [Double]
    var silent: (n: Int, y: Double, labelY: Double)?
    var arrows: [Arrow]
    var height: Double
    var neighbours: Int
    /// Each kind's neighbours, mix-ups first: the kind's list screen.
    var byKind: [String: [(id: Int64, kinds: Int, confused: Bool)]]
  }

  // MARK: - Geometry helpers

  static func chars(_ s: String) -> [Unicode.Scalar] { Array(s.unicodeScalars) }

  /// CJK characters are an em, anything else about 0.6.
  static func textWidth(_ text: String, _ font: Double) -> Double {
    var w = 0.0
    for c in text.unicodeScalars { w += c.value >= 0x2E80 ? font : 0.6 * font }
    return w
  }

  static func fontFor(_ text: String, _ table: [Double] = G.font) -> Double {
    table[min(chars(text).count, 4)]
  }

  /// Boxes already placed, bucketed on a coarse grid.
  final class BoxGrid {
    let cell: Double
    var cells = [String: [Box]]()
    init(_ cell: Double = 10) { self.cell = cell }

    func keys(_ b: Box) -> [String] {
      var out = [String]()
      var i = Int(floor((b.x - b.w / 2) / cell))
      while Double(i) <= floor((b.x + b.w / 2) / cell) {
        var j = Int(floor((b.y - b.h / 2) / cell))
        while Double(j) <= floor((b.y + b.h / 2) / cell) {
          out.append("\(i),\(j)")
          j += 1
        }
        i += 1
      }
      return out
    }

    func hits(_ b: Box) -> Bool {
      for k in keys(b) {
        for o in cells[k] ?? []
          where abs(o.x - b.x) * 2 < o.w + b.w && abs(o.y - b.y) * 2 < o.h + b.h {
          return true
        }
      }
      return false
    }

    func add(_ b: Box) { for k in keys(b) { cells[k, default: []].append(b) } }
    func remove(_ b: Box) { for k in keys(b) { cells[k]?.removeAll { $0 == b } } }
  }

  struct Wedge {
    var c: Double, rIn: Double, rOut: Double, a0: Double, a1: Double
  }

  static func inWedge(_ b: Box, _ w: Wedge) -> Bool {
    let xs = [b.x - b.w / 2, b.x + b.w / 2], ys = [b.y - b.h / 2, b.y + b.h / 2]
    for x in xs {
      for y in ys {
        let dx = x - w.c, dy = y - w.c
        let a = atan2(dy, dx)
        if a < w.a0 || a > w.a1 || dx * dx + dy * dy > w.rOut * w.rOut { return false }
      }
    }
    let nx = max(xs[0], min(w.c, xs[1])) - w.c
    let ny = max(ys[0], min(w.c, ys[1])) - w.c
    return nx * nx + ny * ny >= w.rIn * w.rIn
  }

  static func candidates(_ w: Wedge, _ d: Double) -> [(x: Double, y: Double)] {
    var out = [(x: Double, y: Double)]()
    let mid = (w.a0 + w.a1) / 2
    var r = w.rOut - d / 2
    while r >= w.rIn {
      let half = Int(floor(((w.a1 - w.a0) / 2) * r / d))
      if half >= 0 {
        for k in 0 ... half {
          for sgn in k > 0 ? [-1.0, 1.0] : [1.0] {
            let a = mid + (sgn * Double(k) * d) / r
            out.append((w.c + r * cos(a), w.c + r * sin(a)))
          }
        }
      }
      r -= d
    }
    return out
  }

  struct Placed {
    var item: Int
    var x: Double, y: Double
    var box: Box
    var alt: Int
  }

  /// Items in priority order into a band, each at the first candidate where one of its boxes (best
  /// first) is inside the wedge and clear of the grid.
  static func placeInBand(_ items: [Int], _ grid: BoxGrid, _ cands: [(x: Double, y: Double)],
                          _ wedge: Wedge,
                          _ boxOf: (Int) -> [(w: Double, h: Double)]) -> (placed: [Placed],
                                                                          failed: [Int]) {
    var placed = [Placed](), failed = [Int]()
    var from = [String: Int]()
    for item in items {
      let alts = boxOf(item)
      var hit: Box?
      var alt = 0
      while alt < alts.count, hit == nil {
        let (w, h) = alts[alt]
        let size = "\(w)x\(h)"
        var i = from[size] ?? 0
        while i < cands.count {
          let b = Box(x: cands[i].x, y: cands[i].y, w: w, h: h)
          if !inWedge(b, wedge) || grid.hits(b) {
            i += 1
            continue
          }
          hit = b
          from[size] = i + 1
          break
        }
        if hit == nil { from[size] = cands.count }
        alt += 1
      }
      if let b = hit {
        grid.add(b)
        placed.append(Placed(item: item, x: b.x, y: b.y, box: b, alt: alt - 1))
      } else {
        failed.append(item)
      }
    }
    return (placed, failed)
  }

  static func packLine(_ items: [Int64], _ cx: Double, _ width: Double,
                       _ widthOf: (Int64) -> Double,
                       _ moreW: Double) -> (placed: [(Int64, Double)], more: (n: Int, x: Double)?) {
    var out = [(Int64, Double)]()
    var used = 0.0
    var i = 0
    while i < items.count, used + widthOf(items[i]) <= width {
      used += widthOf(items[i])
      i += 1
    }
    var more: (n: Int, x: Double)?
    if i < items.count {
      while i > 0, used + moreW > width {
        i -= 1
        used -= widthOf(items[i])
      }
      more = (items.count - i, 0)
    }
    var x = cx - (used + (more != nil ? moreW : 0)) / 2
    for it in items.prefix(i) {
      let w = widthOf(it)
      out.append((it, x + w / 2))
      x += w
    }
    if more != nil { more!.x = x + moreW / 2 }
    return (out, more)
  }

  struct Fit {
    var undrawn = 0, dots = 0, n = 0
  }

  /// Rows for each ring present (1 outermost), a row at a time where the whole lens comes out best.
  static func allocateRows(_ rings: [Int],
                           _ fit: (Int, [Double]) -> Fit) -> (radii: [Int: [Double]],
                                                              guides: [Double])? {
    func layout(_ a: [Int: Int]) -> (radii: [Int: [Double]], guides: [Double])? {
      let k = a.values.reduce(0, +)
      let gn = rings.count
      let need = G.step * Double(max(0, k - 1)) + G.gapBase * Double(max(0, gn - 1))
      let slack = G.rMax - G.rMin - need
      if slack < 0 { return nil }
      let extra = gn > 1 ? min(slack / Double(gn), G.gapMax - G.gapBase) : 0
      var radii = [Int: [Double]]()
      var guides = [Double]()
      var r = G.rMax
      for (i, ring) in rings.enumerated() {
        if i > 0 {
          guides.append(r + G.step - (G.step + G.gapBase + extra) / 2)
          r -= G.gapBase + extra
        }
        var rs = [Double]()
        for _ in 0 ..< a[ring]! {
          rs.append(r)
          r -= G.step
        }
        radii[ring] = rs
      }
      return (radii, guides)
    }
    func cost(_ lay: (radii: [Int: [Double]], guides: [Double])) -> Double {
      var undrawn = 0.0, dots = 0.0
      for ring in rings {
        let f = fit(ring, lay.radii[ring]!)
        if f.n == 0 { continue }
        undrawn += Double(f.undrawn) / Double(f.n)
        dots += Double(f.dots) / Double(f.n)
      }
      return undrawn * 1000 + dots
    }
    var alloc = Dictionary(uniqueKeysWithValues: rings.map { ($0, 1) })
    guard var cur = layout(alloc) else { return nil }
    var now = cost(cur)
    while now > 1e-9 {
      var best: (c: Double, gain: Double, trial: [Int: Int], next: (radii: [Int: [Double]],
                                                                    guides: [Double]))?
      for ring in rings {
        for k in 1 ... 3 {
          var trial = alloc
          trial[ring] = alloc[ring]! + k
          guard let next = layout(trial) else { break }
          let c = cost(next)
          let gain = (now - c) / Double(k)
          if gain > 1e-9, best == nil || gain > best!.gain { best = (c, gain, trial, next) }
        }
      }
      guard let b = best else { break }
      alloc = b.trial
      cur = b.next
      now = b.c
    }
    return cur
  }

  static func edgePoint(_ s: Box, round: Bool, _ px: Double, _ py: Double,
                        _ gap: Double) -> (x: Double, y: Double) {
    let dx = px - s.x, dy = py - s.y
    let l = hypot(dx, dy) == 0 ? 1 : hypot(dx, dy)
    var t: Double
    if round { t = s.w / 2 } else {
      let hw = s.w / 2, hh = s.h / 2
      t = min(dx != 0 ? hw / abs(dx / l) : .infinity, dy != 0 ? hh / abs(dy / l) : .infinity)
    }
    t = min(t + gap, l)
    return (s.x + (dx / l) * t, s.y + (dy / l) * t)
  }

  // MARK: - The layout

  struct Neighbour {
    var id: Int64
    var kinds: [String]
    var sector: String?
    var ring: Int
    var confused: Bool
    var level: Int
  }

  private struct Bucket {
    var sector: Int
    var ring: Int
    var items: [Int]
  }

  private struct BucketResult {
    var mode: String
    var placed: [Placed]
    var failed: Int
    var more: (n: Int, x: Double, y: Double)?
    var left: [Int]
  }

  static func edges(_ list: [Confusion]) -> [(a: Int64, b: Int64, edge: Edge)] {
    var order = [String]()
    var by = [String: (a: Int64, b: Int64, list: [Confusion], enc: Set<String>,
                       axes: Set<String>)]()
    for c in list {
      let k = "\(c.subject)>\(c.target)"
      if by[k] == nil {
        order.append(k)
        by[k] = (c.subject, c.target, [], [], [])
      }
      by[k]!.list.append(c)
      by[k]!.enc.insert(c.encounter)
      by[k]!.axes.insert(c.axis)
    }
    return order.map { k in
      let e = by[k]!
      return (e.a, e.b, Edge(list: e.list, axes: e.axes, n: e.enc.count))
    }
  }

  /// The centre's learnt neighbours, each with its kinds of link (in the sinks' order), its
  /// sector (its first kind) and its ring: 1, 2, or 3 for three kinds or more, the sink's strength.
  static func neighbours(_ input: Input, confused: Set<Int64>) -> [Neighbour] {
    var neigh = [Neighbour]()
    let id = input.centre, items = input.items
    for (o, types) in input.neighbours.sorted(by: { $0.key < $1.key })
      where o != id && items[o]?.learnt == true {
      var ks = [String]()
      for t in types {
        if let k = kindOf(t, id, o, items), kindKeys.contains(k), !ks.contains(k) { ks.append(k) }
      }
      ks.sort { kindKeys.firstIndex(of: $0)! < kindKeys.firstIndex(of: $1)! }
      neigh.append(Neighbour(id: o, kinds: ks, sector: ks.first, ring: min(ks.count, 3),
                             confused: confused.contains(o), level: items[o]?.level ?? 0))
    }
    return neigh
  }

  /// What the centre was taken for, and what was taken for it.
  static func mixEdges(_ input: Input) -> (out: [Int64: Edge], into: [Int64: Edge]) {
    var outE = [Int64: Edge](), inE = [Int64: Edge]()
    for e in edges(input.list) where e.a != e.b {
      if e.a == input.centre { outE[e.b] = e.edge }
      else if e.b == input.centre { inE[e.a] = e.edge }
    }
    return (outE, inE)
  }

  static func layout(_ input: Input) -> Layout {
    let id = input.centre
    let items = input.items
    let c0 = G.size / 2
    let glyph = { (o: Int64) in items[o]?.characters ?? "#\(o)" }

    var outE = [Int64: Edge](), inE = [Int64: Edge]()
    for e in edges(input.list) where e.a != e.b {
      if e.a == id { outE[e.b] = e.edge } else if e.b == id { inE[e.a] = e.edge }
    }
    let confused = Set(outE.keys).union(inE.keys)

    var neigh = neighbours(input, confused: confused)
    // Every neighbour with each kind, for the kinds' counts and lists, before the close filter.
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
    if input.close { neigh.removeAll { !$0.confused && $0.kinds.count < 2 } }
    let linked = Set(neigh.map(\.id))

    let label = glyph
    let glyphW = { (o: Int64) in textWidth(label(o), fontFor(label(o))) }
    let confText = { (o: Int64) -> String in
      let c = chars(label(o))
      return c.count > 4 ? String(String.UnicodeScalarView(c.prefix(3))) + "…" : label(o)
    }
    let confW = { (o: Int64) in
      max(G.confH, textWidth(confText(o), fontFor(confText(o))) + G.confH * 0.45)
    }
    let moreW = textWidth("+000", G.moreFont)

    var sectors = kinds.map { k in
      Sector(key: k.key, label: k.label, short: short[k.key] ?? k.key,
             total: input.close ? totals[k.key] ?? 0 : nil)
    }
    var buckets = [Bucket]()
    for (si, sec) in sectors.enumerated() {
      let inSector = neigh.indices.filter { neigh[$0].sector == sec.key }
      sectors[si].n = inSector.count
      for ring in [3, 2, 1] {
        let its = inSector.filter { neigh[$0].ring == ring }.sorted { i, j in
          let a = neigh[i], b = neigh[j]
          if a.confused != b.confused { return a.confused }
          if a.kinds.count != b.kinds.count { return a.kinds.count > b.kinds.count }
          if a.level != b.level { return a.level < b.level }
          return a.id < b.id
        }
        if !its.isEmpty { buckets.append(Bucket(sector: si, ring: ring, items: its)) }
      }
    }
    let asGlyph = { (i: Int) in neigh[i].confused || glyphW(neigh[i].id) <= G.maxGlyphW }
    let pill = { (i: Int) in (w: confW(neigh[i].id) + G.pad, h: G.confH + G.pad) }
    let dot = (w: G.dotSlot, h: G.dotSlot)
    let boxGlyph = { (i: Int) -> (w: Double, h: Double) in
      if neigh[i].confused { return pill(i) }
      if asGlyph(i) {
        return (glyphW(neigh[i].id) + G.pad, fontFor(label(neigh[i].id)) + G.pad)
      }
      return dot
    }
    let boxDot = { (i: Int) in neigh[i].confused ? pill(i) : dot }
    let bandOf = { (rs: [Double]) in (rs.min()! - G.step / 2, rs.max()! + G.step / 2) }
    let wedgeOf = { (key: String, rIn: Double, rOut: Double) in
      Wedge(c: c0, rIn: rIn, rOut: rOut, a0: (sector[key]! - span / 2) * rad,
            a1: (sector[key]! + span / 2) * rad)
    }

    var memo = [String: BucketResult]()
    func placeBucket(_ b: Bucket, _ rs: [Double]) -> BucketResult {
      let key = "\(b.sector)|\(b.ring)|\(rs)"
      if let hit = memo[key] { return hit }
      let (rIn, rOut) = bandOf(rs)
      let secKey = sectors[b.sector].key
      let wedge = wedgeOf(secKey, rIn, rOut)
      let cands = candidates(wedge, G.cand)
      var grid = BoxGrid(G.step)
      var mode = "glyph"
      let bandArea = ((span * rad) / 2) * (rOut * rOut - rIn * rIn)
      let glyphArea = b.items.reduce(0.0) { t, n in let x = boxGlyph(n)
        return t + x.w * x.h
      }
      var res = glyphArea > 0.85 * bandArea ? (placed: [Placed](), failed: b.items)
        : placeInBand(b.items, grid, cands, wedge) { [boxGlyph($0)] }
      if !res.failed.isEmpty, b.items.count <= G.mixMax {
        grid = BoxGrid(G.step)
        mode = "mixed"
        res = placeInBand(b.items, grid, cands, wedge) { neigh[$0].confused ? [pill($0)]
          : [boxGlyph($0), dot]
        }
      }
      if !res.failed.isEmpty {
        grid = BoxGrid(G.step)
        mode = "dot"
        res = placeInBand(b.items, grid, cands, wedge) { [boxDot($0)] }
      }
      var moreAt: (n: Int, x: Double, y: Double)?
      let failed = res.failed.count
      if failed > 0 {
        while true {
          let n = b.items.count - res.placed.count
          let bw = textWidth("+\(n)", G.moreFont) + 2, bh = G.moreFont + 2
          let at = cands.first { c in
            let t = Box(x: c.x, y: c.y, w: bw, h: bh)
            return inWedge(t, wedge) && !grid.hits(t)
          }
          if at != nil || res.placed.isEmpty {
            let mid = (rIn + rOut) / 2
            moreAt = (n, at?.x ?? c0 + mid * cos(sector[secKey]! * rad),
                      at?.y ?? c0 + mid * sin(sector[secKey]! * rad))
            break
          }
          grid.remove(res.placed.removeLast().box)
        }
      }
      let got = Set(res.placed.map(\.item))
      let out = BucketResult(mode: mode, placed: res.placed, failed: failed, more: moreAt,
                             left: b.items.filter { !got.contains($0) })
      memo[key] = out
      return out
    }

    let rings = [1, 2, 3].filter { r in buckets.contains { $0.ring == r } }
    let alloc = rings.isEmpty ? (radii: [Int: [Double]](), guides: [Double]())
      : allocateRows(rings) { ring, rs in
        var t = Fit()
        for b in buckets where b.ring == ring {
          let r = placeBucket(b, rs)
          t.undrawn += r.failed
          t.dots += r.mode == "dot" ? b.items.count
            : r.mode == "mixed" ? r.placed.filter { $0.alt != 0 }.count : 0
          t.n += b.items.count
        }
        return t
      } ?? (radii: [Int: [Double]](), guides: [Double]())
    let radii = alloc.radii

    var nodes = [Node]()
    var more = [More]()
    var rescued = [Int: [Placed]]()
    for b in buckets {
      guard let rs = radii[b.ring] else { continue }
      let secKey = sectors[b.sector].key
      let res = placeBucket(b, rs)
      let mode = res.mode
      if mode != "glyph", sectors[b.sector].mode != "dot" { sectors[b.sector].mode = mode }
      if let m = res
        .more { more.append(More(sector: secKey, ring: b.ring, n: m.n, x: m.x, y: m.y)) }
      let lost = res.left.filter { neigh[$0].confused }
      var extra = [Placed]()
      if !lost.isEmpty {
        let grid = BoxGrid(G.step)
        for other in buckets where other.sector == b.sector {
          guard let ors = radii[other.ring] else { continue }
          let r = placeBucket(other, ors)
          for p in r.placed { grid.add(p.box) }
          if let m = r.more {
            grid.add(Box(x: m.x, y: m.y, w: textWidth("+\(m.n)", G.moreFont) + 2,
                         h: G.moreFont + 2))
          }
        }
        for x in rescued[b.sector] ?? [] { grid.add(x.box) }
        let rIn = G.rMin - G.step / 2, rOut = G.rMax + G.step / 2
        let wedge = wedgeOf(secKey, rIn, rOut)
        var got = placeInBand(lost, grid, candidates(wedge, G.cand), wedge) { [pill($0)] }
        for n in got.failed {
          let (bi, bo) = bandOf(rs)
          let p = pill(n)
          let box = Box(x: c0 + ((bi + bo) / 2) * cos(sector[secKey]! * rad),
                        y: c0 + ((bi + bo) / 2) * sin(sector[secKey]! * rad), w: p.w, h: p.h)
          got.placed.append(Placed(item: n, x: box.x, y: box.y, box: box, alt: 0))
        }
        extra = got.placed
        rescued[b.sector, default: []].append(contentsOf: got.placed)
        if let mi = more.firstIndex(where: { $0.sector == secKey && $0.ring == b.ring }) {
          more[mi].n -= lost.count
          if more[mi].n <= 0 { more.remove(at: mi) }
        }
      }
      for (pi, p) in (res.placed + extra).enumerated() {
        let n = neigh[p.item]
        let isExtra = pi >= res.placed.count
        let shape = n.confused ? "conf"
          : (mode == "glyph" || (mode == "mixed" && p.alt == 0 && !isExtra)) && asGlyph(p.item)
          ? "glyph" : "dot"
        let text = shape == "conf" ? confText(n.id) : label(n.id)
        let w = shape == "conf" ? confW(n.id) : shape == "glyph" ? glyphW(n.id) : G.dotSlot
        let h = shape == "conf" ? G.confH : shape == "glyph" ? fontFor(text) : G.dotSlot
        nodes.append(Node(id: n.id, x: p.x, y: p.y, shape: shape, text: text, font: fontFor(text),
                          w: w, h: h, kinds: n.kinds, sector: secKey, ring: b.ring,
                          out: outE[n.id], into: inE[n.id], learnt: items[n.id]?.learnt ?? false,
                          burned: items[n.id]?.stage == 9))
      }
      sectors[b.sector].drawn += res.placed.count + extra.count
    }

    // Confused, but no link: a row below the circle.
    let total = { (o: Int64) in (outE[o]?.n ?? 0) + (inE[o]?.n ?? 0) }
    let silentIds = confused.filter { !linked.contains($0) }.sorted {
      total($0) != total($1) ? total($0) > total($1) : $0 < $1
    }
    var silent: (n: Int, y: Double, labelY: Double)?
    if !silentIds.isEmpty {
      let y = c0 + G.silentY
      let res = packLine(silentIds, c0, G.silentW, { confW($0) + G.pad * 2 }, moreW)
      for (o, x) in res.placed {
        let text = confText(o)
        nodes.append(Node(id: o, x: x, y: y, shape: "conf", text: text, font: fontFor(text),
                          w: confW(o), h: G.confH, kinds: [], sector: "silent", ring: 0,
                          out: outE[o], into: inE[o], learnt: items[o]?.learnt ?? false,
                          burned: items[o]?.stage == 9))
      }
      if let m = res.more { more.append(More(sector: "silent", ring: 0, n: m.n, x: m.x, y: y)) }
      silent = (silentIds.count, y, y + G.confH / 2 + G.labelFont + 2)
    }

    // Arrows, one per side an edge ran on.
    let centreBox = Box(x: c0, y: c0, w: G.disc * 2, h: G.disc * 2)
    var arrows = [Arrow]()
    for n in nodes {
      let nb = Box(x: n.x, y: n.y, w: n.w, h: n.h)
      for out in [true, false] {
        guard let e = out ? n.out : n.into else { continue }
        let axes = ["meaning", "reading"].filter { e.axes.contains($0) }
        for (i, ax) in axes.enumerated() {
          let on = e.list.filter { $0.axis == ax }
          let enc = Set(on.map(\.encounter)).count
          let (from, fromRound) = out ? (centreBox, true) : (nb, false)
          let (to, toRound) = out ? (nb, false) : (centreBox, true)
          let bend = (out ? -1.0 : 1.0) * (axes.count == 1 ? 0.14 : 0.1 + 0.1 * Double(i))
          let mx = (from.x + to.x) / 2 - (to.y - from.y) * bend
          let my = (from.y + to.y) / 2 + (to.x - from.x) * bend
          arrows.append(Arrow(other: n.id, out: out, axis: ax, encounters: enc,
                              accounted: on.contains { $0.provenance == "acc" },
                              start: edgePoint(from, round: fromRound, mx, my, 2),
                              control: (mx, my),
                              end: edgePoint(to, round: toRound, mx, my, 2.5),
                              width: G.stroke[0] + G.stroke[1] * Double(enc).squareRoot()))
        }
      }
    }

    let centreText = items[id] != nil ? label(id) : "#\(id)"
    return Layout(centre: centreText, centreFont: fontFor(items[id] != nil ? centreText : "#",
                                                          G.centreFont),
                  sectors: sectors, nodes: nodes, more: more, guides: alloc.guides,
                  silent: silent, arrows: arrows,
                  height: G.size + (silent != nil ? G.silentExtra : 0), neighbours: neigh.count,
                  byKind: byKind)
  }
}
