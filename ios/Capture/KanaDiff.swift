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

// FORK-ONLY. The feature-labelled kana diff: the edit script from an accepted reading to what was
// typed, one mora at a time, each edit labelled by what changed (vowel length, voicing, the same
// sound spelled differently...). The specification is practice-sink's KANA-DIFF.md, and it is the
// first logic that exists on both the device and the sink (CAPTURE.md section 2.8).
//
// The other copy is practice-sink's src/kanadiff.js. They must agree on every input, ties included,
// because the device records the label it showed beside `labelVersion` and the sink recomputes it:
// any disagreement is a cross-language bug. practice-sink's test/fixtures/kana-diff-golden.json is
// the check both copies run (KanaDiffTest). Change a rule, a cost or the tie-break order and it is
// a new `labelVersion`, changed on both sides at once.
//
// Used after the session only, never on the review path, and never to decide anything: the raw
// pair is what the sink reads.
enum KanaDiff {
  static let labelVersion = "kana_diff_v1"

  struct Edit: Codable, Equatable {
    /// `sub`, `del`, `ins` or `swap`.
    let op: String
    /// The mora index where the edit starts, in the target and in the typed text.
    let t: Int
    let y: Int
    /// The text the edit covers on each side; empty for an insertion or a deletion.
    let target: String
    let typed: String
    /// Sorted by code point, as the JS copy sorts them.
    let labels: [String]
  }

  struct Result: Equatable {
    /// The accepted reading diffed against, normalised.
    let target: String
    let typed: String
    let targetMorae: [String]
    let typedMorae: [String]
    let edits: [Edit]
    /// Internal: it chooses between alignments and readings, and is never recorded.
    let cost: Int
    /// Whether the edits explain the answer at all (KANA-DIFF.md section 6).
    let near: Bool
  }

  // MARK: - The kana table

  private struct Features {
    let row: String
    let vowel: Character
    let dia: String
    let small: Bool
    let base: String
  }

  private static let vowels: [Character] = ["a", "i", "u", "e", "o"]

  private static let kana: [Character: Features] = {
    let plain: [String: String] = [
      "": "あいうえお", "k": "かきくけこ", "s": "さしすせそ", "t": "たちつてと", "n": "なにぬねの",
      "h": "はひふへほ", "m": "まみむめも", "y": "や.ゆ.よ", "r": "らりるれろ", "w": "わゐ.ゑを",
    ]
    let dakuten = ["k": "がぎぐげご", "s": "ざじずぜぞ", "t": "だぢづでど", "h": "ばびぶべぼ", "": "..ゔ.."]
    let handakuten = ["h": "ぱぴぷぺぽ"]
    let small = ["": "ぁぃぅぇぉ", "t": "..っ..", "y": "ゃ.ゅ.ょ", "w": "ゎ....", "k": "ゕ...ゖ"]
    var table = [Character: Features]()
    func add(_ rows: [String: String], dia: String, small: Bool) {
      for (row, chars) in rows {
        let bases = Array(plain[row]!)
        for (i, ch) in chars.enumerated() where ch != "." {
          table[ch] = Features(row: row, vowel: vowels[i], dia: dia, small: small,
                               base: String(bases[i]))
        }
      }
    }
    add(plain, dia: "", small: false)
    add(dakuten, dia: "d", small: false)
    add(handakuten, dia: "h", small: false)
    add(small, dia: "", small: true)
    return table
  }()

  private static let yoonRows: Set<String> = ["k", "s", "t", "n", "h", "m", "r"]
  private static let smallY: Set<Character> = ["ゃ", "ゅ", "ょ"]
  /// The yotsugana: じ/ぢ and ず/づ are pronounced alike.
  private static let sameSound: [Character: Character] = ["じ": "ぢ", "ぢ": "じ", "ず": "づ", "づ": "ず"]

  // MARK: - Morae

  enum Kind { case syll, sokuon, nasal, long, other }

  struct Mora {
    var text: String
    var kind: Kind
    var row = ""
    var vowel: Character?
    var dia = ""
    var small = false
    var yoon = false
    var base = ""
  }

  /// NFC, trimmed, katakana ァ..ヶ folded to hiragana. ー is kept.
  static func normalise(_ text: String) -> String {
    var out = String.UnicodeScalarView()
    for scalar in text.precomposedStringWithCanonicalMapping
      .trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars {
      if (0x30A1 ... 0x30F6).contains(scalar.value),
         let folded = Unicode.Scalar(scalar.value - 0x60) {
        out.append(folded)
      } else {
        out.append(scalar)
      }
    }
    return String(out)
  }

  /// One scalar at a time, never grapheme clusters: the JS copy walks code points, and a
  /// contraction (きゃ) is built here from two scalars on purpose.
  static func parse(_ text: String) -> [Mora] {
    var morae = [Mora]()
    for scalar in normalise(text).unicodeScalars {
      let ch = Character(scalar)
      if smallY.contains(ch), var prev = morae.last, prev.kind == .syll, prev.vowel == "i",
         !prev.small, !prev.yoon, yoonRows.contains(prev.row) {
        prev.text.unicodeScalars.append(scalar)
        prev.vowel = kana[ch]!.vowel
        prev.yoon = true
        morae[morae.count - 1] = prev
        continue
      }
      let text = String(ch)
      switch ch {
      case "ん":
        morae.append(Mora(text: text, kind: .nasal))
      case "ー":
        morae.append(Mora(text: text, kind: .long, vowel: morae.last?.vowel))
      case "っ":
        let f = kana[ch]!
        morae.append(Mora(text: text, kind: .sokuon, row: f.row, vowel: nil, dia: f.dia,
                          small: f.small, base: f.base))
      default:
        if let f = kana[ch] {
          morae.append(Mora(text: text, kind: .syll, row: f.row, vowel: f.vowel, dia: f.dia,
                            small: f.small, base: f.base))
        } else {
          morae.append(Mora(text: text, kind: .other))
        }
      }
    }
    return morae
  }

  // MARK: - Labels and costs

  private static let labelCost: [String: Int] = [
    "same_sound": 2, "small_kana": 3, "voicing": 4, "yoon": 4, "vowel_quality": 5,
    "gemination": 5, "consonant": 7, "nasal": 7, "different": 10,
  ]
  private static let maxCost = 10
  private static let swapCost = 8
  /// きゃ written きや, or じゆ written じゅ.
  private static let splitCost = 3

  private static func cost(of labels: [String]) -> Int {
    min(maxCost, labels.reduce(0) { $0 + labelCost[$1]! })
  }

  /// Whether `m` lengthens the vowel of `prev`: ああ, いい, うう, えい/ええ, おう/おお, ー.
  private static func lengthens(_ prev: Mora?, _ m: Mora) -> Bool {
    guard let v = prev?.vowel else { return false }
    if m.kind == .long { return true }
    guard m.kind == .syll, m.row == "", m.dia == "", !m.small, !m.yoon, let mv = m.vowel else {
      return false
    }
    return mv == v || (v == "e" && mv == "i") || (v == "o" && mv == "u")
  }

  /// The same mora spelled with the other yotsugana (じ↔ぢ, ず↔づ), or nil.
  private static func respelled(_ m: Mora) -> Mora? {
    guard m.kind == .syll, let first = m.text.unicodeScalars.first,
          let other = sameSound[Character(first)], let f = kana[other] else { return nil }
    var r = m
    r.text = String(other) + String(String.UnicodeScalarView(m.text.unicodeScalars.dropFirst()))
    r.row = f.row
    r.dia = f.dia
    r.small = f.small
    r.base = f.base
    return r
  }

  /// Labels for two syllabic morae, from the features that differ.
  private static func featureLabels(_ a: Mora, _ b: Mora) -> [String] {
    if a.row != b.row, a.vowel != b.vowel { return ["different"] }
    var labels = [String]()
    if a.row != b.row {
      labels.append("consonant")
    } else if a.dia != b.dia {
      labels.append("voicing")
    }
    if a.yoon != b.yoon {
      labels.append("yoon")
      // き against きゃ: the vowel change is part of the contraction, not a separate one.
      let plain = a.yoon ? b : a
      let contracted = a.yoon ? a : b
      if a.vowel != b.vowel, !(plain.vowel == "i" && plain.row == contracted.row) {
        labels.append("vowel_quality")
      }
    } else if a.vowel != b.vowel {
      labels.append("vowel_quality")
    }
    if a.small != b.small { labels.append("small_kana") }
    return labels.isEmpty ? ["different"] : labels
  }

  /// Labels for the typed mora `y` in place of the target mora `t`, given the mora before each
  /// in its own string (KANA-DIFF.md section 4, rules 1 to 7, in order).
  private static func substitution(_ t: Mora, _ y: Mora, _ tPrev: Mora?,
                                   _ yPrev: Mora?) -> [String] {
    if lengthens(tPrev, t), lengthens(yPrev, y), tPrev?.vowel == yPrev?.vowel {
      return ["same_sound"] // とう written とお, せい written せえ, こう written こー
    }
    if t.kind == .other || y.kind == .other || t.kind == .long || y.kind == .long {
      return ["different"]
    }
    if t.kind == .nasal || y.kind == .nasal { return ["nasal"] }
    if t.kind == .sokuon || y.kind == .sokuon {
      let full = t.kind == .sokuon ? y : t
      if full.kind == .syll, full.base == "つ" {
        return full.dia == "" ? ["small_kana"] : ["small_kana", "voicing"]
      }
      return ["gemination"]
    }
    let rt = respelled(t)
    let ry = respelled(y)
    if let rt = rt, rt.text == y.text { return ["same_sound"] } // じ written ぢ, づ written ず
    // A respelling can still make the rest of the change smaller: つ written ず is voicing (to
    // づ) plus the spelling, where read literally it would be a different consonant.
    var best = featureLabels(t, y)
    for (a, b) in [(rt, Optional(y)), (Optional(t), ry)] {
      guard let a = a, let b = b else { continue }
      let features = featureLabels(a, b)
      if features.contains("different") { continue }
      let labels = features + ["same_sound"]
      if cost(of: labels) < cost(of: best) { best = labels }
    }
    return best
  }

  private static func indel(_ m: Mora, after prev: Mora?,
                            structural: String) -> (labels: [String], cost: Int) {
    if lengthens(prev, m) { return ([structural, "vowel_length"], 5) }
    if m.kind == .sokuon { return ([structural, "gemination"], 5) }
    if m.kind == .nasal { return ([structural, "nasal"], 6) }
    return ([structural], 10)
  }

  /// Full-size や/ゆ/よ with the given vowel.
  private static func isFullY(_ m: Mora, _ vowel: Character?) -> Bool {
    m.kind == .syll && m.row == "y" && !m.small && m.vowel == vowel
  }

  // MARK: - Alignment

  private struct Move {
    let di: Int
    let dj: Int
    let cost: Int
    /// nil for a match.
    let op: String?
    let labels: [String]
  }

  /// The edit script from `target` (an accepted reading) to `typed`.
  static func diff(target: String, typed: String) -> Result {
    let T = parse(target)
    let Y = parse(typed)
    let n = T.count
    let m = Y.count

    func expands(_ i: Int, _ j: Int) -> Bool {
      T[i].yoon && Y[j].text == String(T[i].text.unicodeScalars.first!) &&
        isFullY(Y[j + 1], T[i].vowel)
    }
    func contracts(_ i: Int, _ j: Int) -> Bool {
      Y[j].yoon && T[i].text == String(Y[j].text.unicodeScalars.first!) &&
        isFullY(T[i + 1], Y[j].vowel)
    }
    func swaps(_ i: Int, _ j: Int) -> Bool {
      T[i].text != T[i + 1].text && T[i].text == Y[j + 1].text && T[i + 1].text == Y[j].text
    }

    // The moves into cell (i, j), in tie-break order. Tracing back from the end, the first move
    // that accounts for the cell's cost is taken. The order is part of the specification.
    func moves(_ i: Int, _ j: Int) -> [Move] {
      var out = [Move]()
      if i > 0, j > 0 {
        if T[i - 1].text == Y[j - 1].text {
          out.append(Move(di: 1, dj: 1, cost: 0, op: nil, labels: []))
        } else {
          let labels = substitution(T[i - 1], Y[j - 1], i > 1 ? T[i - 2] : nil,
                                    j > 1 ? Y[j - 2] : nil)
          out.append(Move(di: 1, dj: 1, cost: cost(of: labels), op: "sub", labels: labels))
        }
      }
      if i > 0, j > 1, expands(i - 1, j - 2) {
        out.append(Move(di: 1, dj: 2, cost: splitCost, op: "sub", labels: ["small_kana"]))
      }
      if i > 1, j > 0, contracts(i - 2, j - 1) {
        out.append(Move(di: 2, dj: 1, cost: splitCost, op: "sub", labels: ["small_kana"]))
      }
      if i > 1, j > 1, swaps(i - 2, j - 2) {
        out.append(Move(di: 2, dj: 2, cost: swapCost, op: "swap", labels: ["transposed"]))
      }
      if i > 0 {
        let d = indel(T[i - 1], after: i > 1 ? T[i - 2] : nil, structural: "dropped_mora")
        out.append(Move(di: 1, dj: 0, cost: d.cost, op: "del", labels: d.labels))
      }
      if j > 0 {
        let a = indel(Y[j - 1], after: j > 1 ? Y[j - 2] : nil, structural: "added_mora")
        out.append(Move(di: 0, dj: 1, cost: a.cost, op: "ins", labels: a.labels))
      }
      return out
    }

    let unreachable = Int.max / 4
    var D = Array(repeating: Array(repeating: unreachable, count: m + 1), count: n + 1)
    D[0][0] = 0
    for i in 0 ... n {
      for j in 0 ... m {
        for mv in moves(i, j) {
          D[i][j] = min(D[i][j], D[i - mv.di][j - mv.dj] + mv.cost)
        }
      }
    }

    var edits = [Edit]()
    var i = n
    var j = m
    while i > 0 || j > 0 {
      let mv = moves(i, j).first { D[i - $0.di][j - $0.dj] + $0.cost == D[i][j] }!
      i -= mv.di
      j -= mv.dj
      if let op = mv.op {
        edits.append(Edit(op: op, t: i, y: j,
                          target: T[i ..< i + mv.di].map { $0.text }.joined(),
                          typed: Y[j ..< j + mv.dj].map { $0.text }.joined(),
                          labels: mv.labels.sorted()))
      }
    }
    edits.reverse()

    return Result(target: normalise(target), typed: normalise(typed),
                  targetMorae: T.map { $0.text }, typedMorae: Y.map { $0.text },
                  edits: edits, cost: D[n][m], near: isNear(n, edits))
  }

  private static let uninformative: Set<String> = ["different", "dropped_mora", "added_mora"]

  /// たば for は is "a mora added and voiced": true, and no explanation. Up to one edit for one
  /// or two mora, two for three to five, three for six or more; and at most one of them may say
  /// nothing more than "this mora differs" (none at one or two mora).
  private static func isNear(_ n: Int, _ edits: [Edit]) -> Bool {
    if n == 0 || edits.isEmpty { return false }
    let limit = n <= 2 ? 1 : n <= 5 ? 2 : 3
    let vague = edits.filter { $0.labels.allSatisfy { uninformative.contains($0) } }.count
    return edits.count <= limit && vague <= (n <= 2 ? 0 : 1)
  }

  /// The diff against whichever accepted reading it is cheapest from, in the order given
  /// (primary, then alternate); the first on a tie. nil when there is nothing to diff against.
  static func diff(accepted: [String], typed: String) -> Result? {
    var best: Result?
    for reading in accepted {
      let d = diff(target: reading, typed: typed)
      if best == nil || d.cost < best!.cost { best = d }
    }
    return best
  }
}

extension KanaDiff.Edit {
  /// The naming chip this edit falls under on the post-review card (`length`, `voicing`,
  /// `vowel`, `consonant`), or nil for one no chip covers (the same sound spelled otherwise,
  /// swapped order). Big or small kana (ゃゅょ size, つ ↔ っ) is Length, as the chip's example
  /// says (David, 2026-12-01: 血圧 けっあつ had gone red under Length).
  var namingChip: String? {
    let labels = Set(self.labels)
    if !labels.isDisjoint(with: ["vowel_length", "gemination", "nasal", "dropped_mora",
                                 "added_mora"]) { return "length" }
    if !labels.isDisjoint(with: ["voicing", "rendaku", "handakuten"]) { return "voicing" }
    if !labels.isDisjoint(with: ["small_kana", "yoon"]) { return "length" }
    if labels.contains("vowel_quality") { return "vowel" }
    if labels.contains("consonant") { return "consonant" }
    return nil
  }
}
