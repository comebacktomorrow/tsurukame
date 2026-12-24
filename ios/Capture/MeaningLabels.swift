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

import Accelerate
import Foundation

// FORK-ONLY. Meaning labels on the device (Japanese Apps "Meaning labels on the phone: snap first
// (plan)"): the rules of practice-sink's embedder/labels.py, meaning_labels_v5, line for line.
//
// The other copy is practice-sink's embedder/labels.py. They must agree on every input, because the
// phone shows the label and the sink recomputes it: practice-sink's
// test/fixtures/meaning-labels.json is the check both copies run (MeaningLabelsTest). Change a
// rule,
// a cut-off or a tie-break and it is a new `version`, changed on both sides at once.
//
// What needs a language model (an answer that is neither stored English nor a likely typo of learnt
// English) is not decided here: `label` answers `.needsModel`, and the caller asks the sink, or the
// on-device model when there is one.
enum MeaningLabels {
  static let version = "meaning_labels_v5"

  // Against the pinned model's calibration (labels.py): NEAR sits above nearly every unrelated
  // pair, FAR at the unrelated median, OTHER is a near-duplicate.
  static let near: Float = 0.65
  static let far: Float = 0.45
  static let other: Float = 0.90

  /// Strongest first (labels.py RELATION_ORDER).
  static let relationOrder = ["transitivity_pair", "twin", "shared_kanji", "has_component",
                              "shared_component", "same_slot_part", "visually_similar",
                              "shape_neighbour", "close_meaning", "shared_meaning", "near_synonym"]

  /// The stored vectors: unit length, one per normalized English the terrain holds.
  protocol Vectors {
    /// Every stored English, sorted (labels.py's `terrain.texts`).
    var texts: [String] { get }
    func vector(_ text: String) -> [Float]?
    func contains(_ text: String) -> Bool
    /// The cosine of `v` with every stored English, in `texts` order.
    func cosines(_ v: [Float]) -> [Float]
  }

  /// What the rules read from a terrain file (labels.py's `Terrain`).
  struct Terrain {
    /// Each subject's accepted English, blacklist left out: (as shown, normalized).
    let meanings: [Int64: [(meaning: String, normalized: String)]]
    let characters: [Int64: String]
    let vectors: Vectors
    /// The strongest relation between two subjects: its place in `relationOrder`, or nil.
    let relatedRank: (Pair) -> Int?
    let partners: [Int64: Set<Int64>]
    let valency: [Int64: [String]]
    /// Every English, with its owners in subject order.
    let owners: [String: [(subject: Int64, meaning: String)]]
    let ownerOrder: [String]
    /// `ownerOrder`'s English as Unicode scalars, and each one's typo tolerance.
    let ownerScalars: [[UInt32]]
    let ownerTolerance: [Int]
    /// `ownerOrder`'s indices by length in scalars: an English can only be within its tolerance
    /// of a typed answer of about its own length.
    let ownersByLength: [Int: [Int]]
    /// Each English's letter counts (a to z, then everything else), flat, `histogramBins` apiece:
    /// an edit changes them by at most 2, so half their difference is a floor on the distance,
    /// and most English is ruled out without computing it.
    let ownerHistograms: [UInt8]

    /// The indices of English whose length is within its own tolerance of `length`.
    func candidates(length: Int) -> [Int] {
      var out = [Int]()
      for (n, indices) in ownersByLength
        where abs(n - length) <= MeaningLabels.tolerance(String(repeating: "a",
                                                                count: n)) {
        out += indices
      }
      return out
    }

    /// Every word of every stored English: what counts as a real word for the snap.
    let words: Set<String>

    struct Pair: Hashable {
      let a: Int64, b: Int64
      init(_ x: Int64, _ y: Int64) { a = min(x, y)
        b = max(x, y)
      }
    }

    init(meanings: [Int64: [(meaning: String, normalized: String)]], characters: [Int64: String],
         vectors: Vectors, related: [Pair: Int], partners: [Int64: Set<Int64>],
         valency: [Int64: [String]]) {
      self.init(meanings: meanings, characters: characters, vectors: vectors,
                relatedRank: { related[$0] }, partners: partners, valency: valency)
    }

    init(meanings: [Int64: [(meaning: String, normalized: String)]], characters: [Int64: String],
         vectors: Vectors, relatedRank: @escaping (Pair) -> Int?, partners: [Int64: Set<Int64>],
         valency: [Int64: [String]]) {
      var kept = [Int64: [(meaning: String, normalized: String)]]()
      var owners = [String: [(subject: Int64, meaning: String)]]()
      var order = [String]()
      for subject in meanings.keys.sorted() {
        for entry in meanings[subject] ?? [] where vectors.contains(entry.normalized) {
          kept[subject, default: []].append(entry)
          if owners[entry.normalized] == nil { order.append(entry.normalized) }
          owners[entry.normalized, default: []].append((subject, entry.meaning))
        }
      }
      self.meanings = kept
      self.characters = characters
      self.vectors = vectors
      self.relatedRank = relatedRank
      self.partners = partners
      self.valency = valency
      self.owners = owners
      ownerOrder = order
      ownerScalars = order.map { $0.unicodeScalars.map(\.value) }
      ownerTolerance = order.map { MeaningLabels.tolerance($0) }
      var byLength = [Int: [Int]]()
      for (k, scalars) in ownerScalars
        .enumerated() { byLength[scalars.count, default: []].append(k) }
      ownersByLength = byLength
      var histograms = [UInt8](repeating: 0, count: order.count * MeaningLabels.histogramBins)
      for (k, scalars) in ownerScalars.enumerated() {
        for c in scalars {
          let bin = k * MeaningLabels.histogramBins + MeaningLabels.histogramBin(c)
          histograms[bin] = histograms[bin] &+ 1
        }
      }
      ownerHistograms = histograms
      words = Set(vectors.texts.flatMap { MeaningLabels.words($0) })
    }

    func closeness(_ s: Int64, _ asked: Int64) -> Int {
      relatedRank(Pair(s, asked)) ?? MeaningLabels.relationOrder.count
    }
  }

  /// A label, with what the summary and the records need.
  struct Label: Equatable {
    var text: String
    /// `other_item`, `other_direction`, `M9` (near meaning) or `M10` (different meaning).
    var labelClass: String
    var subject: Int64? = nil
    var exact = false
    var typo = false
    var flip: String? = nil
    /// The learnt English a likely typo was snapped to (v5).
    var snapped: String? = nil
    /// How far the deciding cosines sit from a cut-off; nil when no cosine decided it.
    var margin: Float? = nil
  }

  enum Outcome: Equatable {
    case label(Label)
    /// Nothing to say.
    case nothing
    /// Only a language model can say: the sink, or the on-device model.
    case needsModel
  }

  // MARK: - Strings

  static func isSwiftWhitespace(_ c: Character) -> Bool {
    c == "\t" || c.unicodeScalars.allSatisfy { $0.properties.generalCategory == .spaceSeparator }
  }

  /// The terrain's meaning rule (labels.py normalize_meaning: AnswerChecker.normalizedString).
  static func normalize(_ text: String) -> String {
    var chars = Array(text)
    while let first = chars.first, isSwiftWhitespace(first) { chars.removeFirst() }
    while let last = chars.last, isSwiftWhitespace(last) { chars.removeLast() }
    return String(chars).lowercased()
      .replacingOccurrences(of: "-", with: " ")
      .replacingOccurrences(of: ".", with: "")
      .replacingOccurrences(of: "'", with: "")
      .replacingOccurrences(of: "/", with: "")
  }

  static func words(_ text: String) -> [String] {
    var out = [String](), current = ""
    for scalar in text.unicodeScalars {
      if scalar.value >= 97, scalar.value <= 122 { current.unicodeScalars.append(scalar) }
      else if !current.isEmpty { out.append(current)
        current = ""
      }
    }
    if !current.isEmpty { out.append(current) }
    return out
  }

  /// The checker's typo tolerance, measured on the accepted meaning.
  static func tolerance(_ accepted: String) -> Int {
    let n = accepted.unicodeScalars.count
    if n <= 3 { return 0 }
    if n <= 5 { return 1 }
    if n <= 7 { return 2 }
    return 2 + n / 7
  }

  /// Levenshtein with adjacent transposition (optimal string alignment), as labels.py counts.
  /// The same distance on scalars, giving up (any value over `limit`) as soon as the answer must
  /// be over `limit`: two rows in a row whose every entry is over it can only lead to more.
  static func osa(_ a: [UInt32], _ b: [UInt32], limit: Int) -> Int {
    let n = a.count, m = b.count
    if abs(n - m) > limit { return limit + 1 }
    if n == 0 { return m }
    if m == 0 { return n }
    var prev2 = [Int](repeating: 0, count: m + 1)
    var prev = Array(0 ... m)
    var row = [Int](repeating: 0, count: m + 1)
    var prevMin = 0
    for i in 1 ... n {
      row[0] = i
      var rowMin = i
      for j in 1 ... m {
        let cost = a[i - 1] == b[j - 1] ? 0 : 1
        var v = min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + cost)
        if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] { v = min(v, prev2[j - 2] + 1) }
        row[j] = v
        if v < rowMin { rowMin = v }
      }
      if rowMin > limit, prevMin > limit { return limit + 1 }
      prevMin = rowMin
      swap(&prev2, &prev)
      swap(&prev, &row)
    }
    return prev[m]
  }

  static func osa(_ a: String, _ b: String) -> Int {
    let a = Array(a.unicodeScalars), b = Array(b.unicodeScalars)
    var rows = [Array(0 ... b.count)]
    if a.isEmpty { return b.count }
    for i in 1 ... a.count {
      var row = [i] + Array(repeating: 0, count: b.count)
      if !b.isEmpty {
        for j in 1 ... b.count {
          let cost = a[i - 1] == b[j - 1] ? 0 : 1
          row[j] = min(rows[i - 1][j] + 1, row[j - 1] + 1, rows[i - 1][j - 1] + cost)
          if i > 1, j > 1, a[i - 1] == b[j - 2], a[i - 2] == b[j - 1] {
            row[j] = min(row[j], rows[i - 2][j - 2] + 1)
          }
        }
      }
      rows.append(row)
    }
    return rows[a.count][b.count]
  }

  static let histogramBins = 27

  static func histogramBin(_ c: UInt32) -> Int { c >= 97 && c <= 122 ? Int(c - 97) : 26 }

  static func histogram(_ scalars: [UInt32]) -> [Int] {
    var h = [Int](repeating: 0, count: histogramBins)
    for c in scalars { h[histogramBin(c)] += 1 }
    return h
  }

  /// Whether English `k` can be within `limit` edits of an answer with histogram `h`.
  static func mayBeWithin(_ t: Terrain, _ k: Int, _ h: [Int], limit: Int) -> Bool {
    var diff = 0
    let base = k * histogramBins
    for bin in 0 ..< histogramBins {
      diff += abs(Int(t.ownerHistograms[base + bin]) - h[bin])
      if diff > 2 * limit { return false }
    }
    return true
  }

  static let suffixes = ["s", "es", "ed", "d", "ing", "ly", "er", "ers", "est", "ness"]

  /// A word the terrain's English holds, or holds without a plain ending ("lowered").
  static func knownWord(_ words: Set<String>, _ w: String) -> Bool {
    if words.contains(w) { return true }
    for suffix in suffixes where w.hasSuffix(suffix) && w.count > suffix.count + 1 {
      let stem = String(w.dropLast(suffix.count))
      if words.contains(stem) || words.contains(stem + "e") { return true }
      let chars = Array(stem)
      if chars.count > 2, chars[chars.count - 1] == chars[chars.count - 2],
         words.contains(String(chars.dropLast())) { return true }
    }
    return false
  }

  // MARK: - The rules

  /// (distance, subject, meaning, normalized) when `text` is, within the checker's tolerance but
  /// not exactly, a learnt item's accepted English (labels.py typo_of_another).
  static func typoOfAnother(_ t: Terrain, _ subject: Int64, _ text: String,
                            _ learnt: Set<Int64>?) -> (Int, Int64, String, String)? {
    for entry in t.meanings[subject] ?? [] {
      let d = osa(text, entry.normalized)
      if d > 0, d <= tolerance(entry.normalized) { return nil }
    }
    var best: (Int, Int, Int64, String, String)?
    let typed = text.unicodeScalars.map(\.value)
    let hist = histogram(typed)
    for k in t.candidates(length: typed.count) {
      let normalized = t.ownerOrder[k]
      let tol = t.ownerTolerance[k]
      if tol == 0 || abs(t.ownerScalars[k].count - typed.count) > tol || normalized == text {
        continue
      }
      if !mayBeWithin(t, k, hist, limit: tol) { continue }
      let d = osa(typed, t.ownerScalars[k], limit: tol)
      if d > tol { continue }
      for (s, meaning) in t.owners[normalized] ?? []
        where s != subject && (learnt?.contains(s) ?? true) {
        let cand = (d, t.closeness(s, subject), s, meaning, normalized)
        if best == nil || (cand.0, cand.1, cand.2, cand.3, cand.4) < (best!.0, best!.1, best!.2,
                                                                      best!.3, best!.4) {
          best = cand
        }
      }
    }
    return best.map { ($0.0, $0.2, $0.3, $0.4) }
  }

  static let voice = ["to be ", "to get ", "to become "]

  /// The asked verb's own English in the other voice (labels.py voice_flip).
  static func voiceFlip(_ t: Terrain, _ subject: Int64, _ text: String) -> String? {
    for prefix in voice where text.hasPrefix(prefix) {
      let word = String(text.dropFirst(prefix.count)).split(separator: " ",
                                                            omittingEmptySubsequences: false)
        .first.map(String.init) ?? ""
      for entry in t.meanings[subject] ?? [] {
        let n = entry.normalized
        guard n.hasPrefix("to "), !voice.contains(where: { n.hasPrefix($0) }) else { continue }
        let verb = String(n.dropFirst(3)).split(separator: " ", omittingEmptySubsequences: false)
          .first.map(String.init) ?? ""
        if verb.count >= 3, word.hasPrefix(String(verb.prefix(max(3, verb.count - 1)))) {
          return entry.meaning
        }
      }
    }
    return nil
  }

  /// The learnt English a likely typo stands for (labels.py snap, v5).
  static func snap(_ t: Terrain, _ subject: Int64, _ text: String,
                   _ learnt: Set<Int64>?) -> String? {
    if words(text).allSatisfy({ knownWord(t.words, $0) }) { return nil }
    var best: (Int, Int, Int64, String)?
    let typed = text.unicodeScalars.map(\.value)
    let hist = histogram(typed)
    for k in t.candidates(length: typed.count) {
      let normalized = t.ownerOrder[k]
      let tol = t.ownerTolerance[k]
      if tol == 0 || abs(t.ownerScalars[k].count - typed.count) > tol || normalized == text {
        continue
      }
      if !mayBeWithin(t, k, hist, limit: tol) { continue }
      let d = osa(typed, t.ownerScalars[k], limit: tol)
      if d > tol { continue }
      for (s, _) in t.owners[normalized] ?? [] {
        let close: Int
        if s == subject { close = -1 }
        else if learnt?.contains(s) ?? true { close = t.closeness(s, subject) }
        else { continue }
        let cand = (d, close, s, normalized)
        if best == nil || cand < best! { best = cand }
      }
    }
    return best?.3
  }

  static func dot(_ a: [Float], _ b: [Float]) -> Float {
    var out: Float = 0
    vDSP_dotpr(a, 1, b, 1, &out, vDSP_Length(min(a.count, b.count)))
    return out
  }

  /// The `k` largest values' indices, largest first (ties by lower index): labels.py's
  /// `np.argsort(-cosines)[:50]`, without sorting all of them.
  static func topIndices(_ values: [Float], _ k: Int) -> [Int] {
    var top = [Int]()
    top.reserveCapacity(k + 1)
    for i in values.indices {
      let v = values[i]
      if top.count == k, let last = top.last, values[last] >= v { continue }
      var at = top.count
      while at > 0, values[top[at - 1]] < v { at -= 1 }
      top.insert(i, at: at)
      if top.count > k { top.removeLast() }
    }
    return top
  }

  static func round4(_ x: Float) -> Float { (x * 10000).rounded() / 10000 }

  /// What the summary shows for one wrong meaning answer (labels.py label). `embed` gives the
  /// model's vector for a normalized answer, or nil when no model is at hand.
  static func label(_ t: Terrain, subject: Int64, typed: String, learnt: Set<Int64>?,
                    embed: (String) -> [Float]?) -> Outcome {
    guard let asked = t.meanings[subject], !asked.isEmpty else { return .nothing }
    let text = normalize(typed)
    guard text.count >= 2 else { return .nothing }
    let known = { (s: Int64) in s != subject && (learnt?.contains(s) ?? true) }
    let partners = (t.partners[subject] ?? []).filter(known).sorted()

    func named(_ s: Int64, _ template: String, _ base: Label) -> Label {
      var label = base
      let name = t.characters[s] ?? "?"
      if partners.contains(s) {
        let valency = (t.valency[s] ?? []).joined(separator: "/")
        label.text = "Other direction: \(name)" + (valency.isEmpty ? "" : " (\(valency))")
        label.labelClass = "other_direction"
      } else {
        label.text = template.replacingOccurrences(of: "{}", with: name)
        label.labelClass = "other_item"
      }
      label.subject = s
      return label
    }
    let blank = Label(text: "", labelClass: "")

    let exact = (t.owners[text] ?? []).map(\.subject).filter(known).sorted()
    if !exact.isEmpty {
      let pick = exact.first(where: { partners.contains($0) })
        ?? exact.min(by: { (t.closeness($0, subject), $0) < (t.closeness($1, subject), $1) })!
      var base = blank
      base.exact = true
      return .label(named(pick, "Same English as {}", base))
    }
    if let flipped = voiceFlip(t, subject, text), let first = partners.first {
      var base = blank
      base.flip = flipped
      return .label(named(first, "", base))
    }

    var vector = t.vectors.vector(text)
    var snapped: String?
    if vector == nil {
      snapped = snap(t, subject, text, learnt)
      if let snapped = snapped {
        vector = t.vectors.vector(snapped)
      } else {
        vector = embed(text)
      }
    }
    guard let v = vector else { return .needsModel }

    var own: (Float, String)?
    for entry in asked {
      guard let w = t.vectors.vector(entry.normalized) else { continue }
      let c = dot(v, w)
      if own == nil || c > own!.0 { own = (c, entry.meaning) }
    }
    guard let ownBest = own else { return .nothing }
    var result = blank
    result.snapped = snapped

    if let typo = typoOfAnother(t, subject, text, learnt), let w = t.vectors.vector(typo.3) {
      let cosine = dot(v, w)
      if cosine >= ownBest.0 {
        var base = result
        base.typo = true
        base.margin = round4(cosine - ownBest.0)
        return .label(named(typo.1, "Same English as {}", base))
      }
    }

    let cosines = t.vectors.cosines(v)
    let texts = t.vectors.texts
    let top = topIndices(cosines, 50)
    var other: (Float, Int64, String)?
    var nearestOther: Float?
    for i in top {
      let c = cosines[i]
      let owners = t.owners[texts[i]] ?? []
      if owners.contains(where: { known($0.subject) }), nearestOther == nil { nearestOther = c }
      if c < MeaningLabels.other {
        if nearestOther != nil { break }
        continue
      }
      if let o = owners.first(where: { known($0.subject) }) {
        other = (c, o.subject, o.meaning)
        break
      }
    }
    var edges = [abs(ownBest.0 - near), abs(ownBest.0 - far)]
    if let n = nearestOther {
      edges += [abs(n - MeaningLabels.other), abs(n - (ownBest.0 + 0.1))]
    }
    result.margin = round4(edges.min()!)

    if let o = other, o.0 > ownBest.0 + 0.1 {
      let template = o.0 >= 0.99 ? "Same English as {}" : "Close to {} (\(o.2))"
      return .label(named(o.1, template, result))
    }
    if ownBest.0 >= near {
      result.text = "Near meaning (\(ownBest.1))"
      result.labelClass = "M9"
      return .label(result)
    }
    if ownBest.0 < far, other == nil {
      result.text = "Different meaning"
      result.labelClass = "M10"
      return .label(result)
    }
    return .nothing
  }
}

/// Vectors held in memory: what the shared test cases use, and fine for a terrain file's few
/// thousand English (a flat row-major matrix, one row per text in `texts` order).
struct InMemoryMeaningVectors: MeaningLabels.Vectors {
  /// Rows already in `texts` order (the meaning bundle's matrix).
  init(texts: [String], dims: Int, matrix: [Float]) {
    self.texts = texts
    self.dims = dims
    self.matrix = matrix
    var rows = [String: Int]()
    for (i, t) in texts.enumerated() { rows[t] = i }
    self.rows = rows
  }

  let texts: [String]
  let dims: Int
  let matrix: [Float]
  private let rows: [String: Int]

  init(_ vectors: [String: [Float]]) {
    texts = vectors.keys.sorted()
    dims = vectors.values.first?.count ?? 0
    matrix = texts.flatMap { vectors[$0]! }
    var rows = [String: Int]()
    for (i, t) in texts.enumerated() { rows[t] = i }
    self.rows = rows
  }

  func contains(_ text: String) -> Bool { rows[text] != nil }

  func vector(_ text: String) -> [Float]? {
    guard let i = rows[text] else { return nil }
    return Array(matrix[i * dims ..< (i + 1) * dims])
  }

  func cosines(_ v: [Float]) -> [Float] {
    var out = [Float](repeating: 0, count: texts.count)
    guard !texts.isEmpty else { return out }
    cblas_sgemv(CblasRowMajor, CblasNoTrans, Int32(texts.count), Int32(dims), 1, matrix,
                Int32(dims), v, 1, 0, &out, 1)
    return out
  }
}
