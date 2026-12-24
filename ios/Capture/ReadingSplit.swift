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

// FORK-ONLY. The reading split (practice-sink READING-SPLIT.md): a wrong reading, cut along the
// asked word's kanji, with where each kanji's sound came from. The other copy is practice-sink's
// src/readingsplit.js and src/keyboard.js. Both run reading-split-golden.json (ReadingSplitTest);
// change a rule, an order or a text and it is a new `version`, on both sides at once.
//
// It reads the meaning bundle's `split_*` tables (ReadingSplitData.swift). History's "Mistakes by
// type" and "Mixed up with" use it. Labels after a review still come from the sink.
enum ReadingSplit {
  static let version = "reading_split_v3"

  // MARK: - What it answers

  struct Whole: Codable, Equatable {
    var subject: Int64
    var relation: String
    var relations: [String]
  }

  struct Alternative: Codable, Equatable {
    var source: String
    var cls: String?
    var labels: [String]?
    var keyboard: String?
    var words: String

    enum CodingKeys: String, CodingKey {
      case source, cls = "class", labels, keyboard, words
    }
  }

  struct Piece: Codable, Equatable {
    var characters = ""
    var kanji: Int64?
    var kana: String?
    var typed = ""
    var source: String
    var cls: String?
    var relation: String?
    var readings: [String]?
    var word: Int64?
    var via: Int64?
    var elsewhere: Bool?
    var changes: [String]?
    var labels: [String]?
    var keyboard: String?
    var alternative: Alternative?
    /// Its words in the label. Not part of the answer.
    var text = ""

    enum CodingKeys: String, CodingKey {
      case characters, kanji, kana, typed, source, cls = "class", relation, readings, word, via,
           elsewhere, changes, labels, keyboard, alternative
    }

    init(source: String, cls: String? = nil, text: String = "") {
      self.source = source
      self.cls = cls
      self.text = text
    }
  }

  struct Label: Codable, Equatable {
    var text: String?
    var cls: String
    var sourced: Bool
    var subjects: [Int64]
    var whole: Whole?
    var reading: String?
    var pieces: [Piece]?

    enum CodingKeys: String, CodingKey {
      case text, cls = "class", sourced, subjects, whole, reading, pieces
    }
  }

  // MARK: - What it reads

  struct Subject {
    var id: Int64
    var type: String
    var level: Int
    var characters: String?
  }

  struct Reading {
    var position: Int
    var reading: String
    var hiragana: String
    var isPrimary: Bool
    var type: String?
    var accepted: Bool
  }

  struct Segment {
    var position = 0
    var characters: String
    var kana: String
    var kind: String
    var kanji: Int64?
    var base: String?
    var readingType: String?
    /// The sound changes the terrain gives it; nil when it doesn't say.
    var changes: [String]?
  }

  /// One word's segment of a kanji, with the whole word's segments.
  struct Use {
    var word: Int64
    var position: Int
    var kana: String
    var base: String?
    var readingType: String?
    var all: [Segment]
  }

  /// A kind of link, by its place in the bundle's `split_link` (practice-sink SPLIT_LINKS).
  enum Link: Int {
    case looksAlike, sharedMeaning, closeMeaning, twin, transitivityPair, sharedComponent
  }

  private struct Context {
    var asked: Int64
    var learnt: (Int64) -> Bool
    var before = false
    var after = false
  }

  // MARK: - The orders and names (readingsplit.js)

  private static let relationOrder = [
    "looks_alike", "twin", "transitivity_pair", "shares_kanji", "same_meaning", "close_meaning",
    "partner", "shares_component", "none",
  ]
  private static let rank = [
    "right": 0, "sound_change": 1, "other_reading": 2, "partner": 3, "blend": 4, "looks_alike": 5,
    "same_meaning": 6, "close_meaning": 7, "shape": 8, "slip": 9, "near": 10, "missing": 11,
    "none": 12,
  ]
  private static let exact: Set<String> = [
    "sound_change", "other_reading", "partner", "looks_alike", "same_meaning", "close_meaning",
  ]
  private static let known = exact.union(["right"])
  private static let sourcedKinds = exact.union(["blend", "near"])
  private static let retrieval: Set<String> = [
    "other_reading", "partner", "blend", "looks_alike", "same_meaning", "close_meaning",
  ]
  private static let voicingChanges: Set<String> = ["rendaku", "handakuten"]
  private static let slipWords = [
    "flick": "one flick", "next_key": "next key", "modifier": "゛/small key",
  ]
  private static let changeName = [
    "rendaku": "rendaku", "sokuon": "small っ", "handakuten": "handakuten",
  ]
  private static let nearMinMorae = 2
  private static let shapeClasses = [
    ("vowel_length", "R1"), ("vowel_quality", "R2"), ("voicing", "R3"), ("small_kana", "R6"),
    ("yoon", "R6"), ("same_sound", "R7"), ("gemination", "R5"), ("nasal", "R8"),
    ("transposed", "R8"), ("consonant", "R18"), ("dropped_mora", "R8"), ("added_mora", "R8"),
  ]

  private static let voiced: [Character: [String]] = {
    var out = [Character: [String]]()
    for (plain, voiced) in [("かきくけこ", "がぎぐげご"), ("さしすせそ", "ざじずぜぞ"),
                            ("たちつてと", "だぢづでど"), ("はひふへほ", "ばびぶべぼ")] {
      for (p, v) in zip(plain, voiced) { out[p] = [String(v)] }
    }
    out["ち"]!.append("じ")
    out["つ"]!.append("ず")
    return out
  }()

  private static let halfVoiced = Dictionary(uniqueKeysWithValues: zip("はひふへほ", "ぱぴぷぺぽ"))

  // MARK: - Helpers

  private static func morae(_ text: String) -> [String] { KanaDiff.parse(text).map { $0.text } }

  /// JavaScript's sort is stable, and the order of ties is part of the answer.
  private static func stable<T>(_ list: [T], _ compare: (T, T) -> Int) -> [T] {
    list.enumerated().sorted { a, b in
      let c = compare(a.element, b.element)
      return c == 0 ? a.offset < b.offset : c < 0
    }.map { $0.element }
  }

  private static func chars(_ t: ReadingSplitData, _ id: Int64) -> String {
    t.subject(id)?.characters ?? "?"
  }

  private static func byLevelThenId(_ t: ReadingSplitData, _ x: Int64, _ y: Int64) -> Int {
    let a = t.subject(x)?.level ?? 0, b = t.subject(y)?.level ?? 0
    return a != b ? a - b : x == y ? 0 : x < y ? -1 : 1
  }

  /// The kanji segments either side of index `i`, kana segments passed over: before, then after.
  private static func neighbours(_ segments: [Segment], _ i: Int) -> [Segment] {
    var out = [Segment]()
    for j in stride(from: i - 1, through: 0, by: -1) {
      if segments[j].kind == "kanji" { out.append(segments[j]) }
      if segments[j].kind != "kana" { break }
    }
    for j in segments.indices.dropFirst(i + 1) {
      if segments[j].kind == "kanji" { out.append(segments[j]) }
      if segments[j].kind != "kana" { break }
    }
    return out
  }

  /// A learnt word's use of `k`, not in `asked`, with the kanji segments beside it.
  private static func uses(_ t: ReadingSplitData, _ k: Int64,
                           _ ctx: Context) -> [(use: Use, beside: [Segment])] {
    t.uses(k).filter { $0.word != ctx.asked && ctx.learnt($0.word) }.map { use in
      let i = use.all.firstIndex { $0.position == use.position } ?? 0
      return (use, neighbours(use.all, i))
    }
  }

  private static func partnerWord(_ t: ReadingSplitData, _ k: Int64, _ j: Int64,
                                  _ ctx: Context) -> Int64? {
    stable(uses(t, k, ctx).filter { $0.beside.contains { $0.kanji == j } }.map { $0.use.word }) {
      byLevelThenId(t, $0, $1)
    }.first
  }

  private static func rendaku(_ r: String) -> [String] {
    guard let first = r.first else { return [] }
    return (voiced[first] ?? []).map { $0 + r.dropFirst() }
  }

  private static func handakuten(_ r: String) -> [String] {
    guard let first = r.first, let v = halfVoiced[first] else { return [] }
    return [String(v) + r.dropFirst()]
  }

  private static func sokuon(_ r: String) -> [String] {
    let m = morae(r)
    return m.count == 1 ? [r + "っ"] : [m.dropLast().joined() + "っ"]
  }

  /// The device's few words for one edit (SystemLabel.shortName), lower-cased.
  private static func shortName(_ e: KanaDiff.Edit) -> String {
    let has = { (l: String) in e.labels.contains(l) }
    if has("vowel_length") {
      return e.op == "ins" ? "vowel extension" : e.op == "del" ? "vowel shortened" : "vowel length"
    }
    if has("voicing") { return "voicing" }
    if has("small_kana") { return "small kana" }
    if has("yoon") { return "contraction" }
    if has("same_sound") { return "same sound, other spelling" }
    if has("gemination") { return "small っ" }
    if has("nasal") { return e.op == "ins" ? "ん added" : e.op == "del" ? "ん dropped" : "ん" }
    if has("transposed") { return "swapped order" }
    if has("vowel_quality") { return "vowel" }
    if has("consonant") { return "consonant" }
    return e.op == "del" ? "sound dropped" : e.op == "ins" ? "sound added" : "different sound"
  }

  private static func shapeClass(_ edits: [KanaDiff.Edit]) -> String? {
    for e in edits {
      if let hit = shapeClasses.first(where: { e.labels.contains($0.0) }) { return hit.1 }
    }
    return nil
  }

  // MARK: - The whole answer (§2)

  private struct Relation {
    var name: String
    var kanji: Int64?
    var word: Int64?
  }

  private struct Match {
    var subject: Subject
    var relations: [Relation]
    var first: Relation { relations.first ?? Relation(name: "none") }
    var record: Whole {
      Whole(subject: subject.id, relation: first.name, relations: relations.map { $0.name })
    }
  }

  private static func relations(_ t: ReadingSplitData, _ a: Subject, _ s: Subject,
                                _ ctx: Context) -> [Relation] {
    let kA = t.kanji(of: a.id), kS = t.kanji(of: s.id)
    var found = [Relation]()
    if let look = kS.first(where: { k in
      !kA.contains(k) && kA.contains { t.linked(.looksAlike, $0).contains(k) }
    }) { found.append(Relation(name: "looks_alike", kanji: look)) }
    if t.has(.twin, a.id, s.id) { found.append(Relation(name: "twin")) }
    if t.has(.transitivityPair, a.id, s.id) { found.append(Relation(name: "transitivity_pair")) }
    if let shared = kA.first(where: { kS.contains($0) }) {
      found.append(Relation(name: "shares_kanji", kanji: shared))
    }
    if t.has(.sharedMeaning, a.id, s.id) { found.append(Relation(name: "same_meaning")) }
    if t.has(.closeMeaning, a.id, s.id) { found.append(Relation(name: "close_meaning")) }
    if a.type == "kanji", s.type == "kanji", let word = partnerWord(t, a.id, s.id, ctx) {
      found.append(Relation(name: "partner", word: word))
    }
    if kA.contains(where: { x in kS.contains { $0 != x && t.has(.sharedComponent, x, $0) } }) {
      found.append(Relation(name: "shares_component"))
    }
    return found
  }

  private static func wholeMatch(_ t: ReadingSplitData, _ a: Subject, _ text: String,
                                 _ ctx: Context) -> Match? {
    let matches = t.accepting(text).filter { $0 != ctx.asked && ctx.learnt($0) }
      .compactMap { t.subject($0) }
      .map { Match(subject: $0, relations: relations(t, a, $0, ctx)) }
    func key(_ m: Match) -> [Int] {
      [relationOrder.firstIndex(of: m.first.name)!, m.subject.type == a.type ? 0 : 1,
       Int(m.subject.id)]
    }
    return matches.min { key($0).lexicographicallyPrecedes(key($1)) }
  }

  private static func wholeLabel(_ t: ReadingSplitData, _ a: Subject, _ m: Match,
                                 sourced: Bool) -> Label {
    let S = m.subject.characters ?? "?", A = a.characters ?? "?"
    let f = m.first
    var subjects = [m.subject.id]
    let text: String
    switch f.name {
    case "looks_alike":
      let k = f.kanji!
      text = "Looks like \(chars(t, k))" + (k == m.subject.id ? "" : " (\(S))")
      subjects = k == m.subject.id ? [k] : [k, m.subject.id]
    case "twin": text = "\(m.subject.type == "kanji" ? "Kanji's" : "Word's") reading (\(S))"
    case "transitivity_pair": text = "Transitivity pair (\(S))"
    case "shares_kanji":
      if S.contains(A) {
        text = "Longer word's reading (\(S))"
      } else if A.contains(S) {
        text = "\(m.subject.type == "kanji" ? "Kanji's" : "Part's") reading (\(S))"
      } else {
        text = "Shares \(chars(t, f.kanji!)) (\(S))"
      }
    case "same_meaning": text = "Same meaning as \(S)"
    case "close_meaning": text = "Close in meaning to \(S)"
    case "partner":
      text = "\(A) → \(S) (\(chars(t, f.word!)))"
      subjects.append(f.word!)
    case "shares_component": text = "Shares a part with \(S)"
    default: text = "Same reading as \(S)"
    }
    return Label(text: text, cls: f.name == "twin" ? "R9" : "R15", sourced: sourced,
                 subjects: subjects, whole: m.record, reading: nil, pieces: nil)
  }

  // MARK: - The split (§3)

  private struct Entry {
    var reading: String
    var segments: [Segment]
  }

  private static func entries(_ t: ReadingSplitData, _ a: Subject) -> [Entry] {
    if a.type == "kanji" {
      return t.readings(a.id).filter { $0.accepted }.map { r in
        Entry(reading: r.hiragana,
              segments: [Segment(characters: a.characters ?? "", kana: r.hiragana, kind: "kanji",
                                 kanji: a.id, base: r.hiragana, readingType: r.type, changes: [])])
      }
    }
    return stable(t.readings(a.id)) {
      $0.isPrimary != $1.isPrimary ? ($0.isPrimary ? -1 : 1) : $0.position - $1.position
    }.compactMap { r in
      let segments = t.segments(a.id, r.reading)
      return segments.isEmpty ? nil : Entry(reading: r.hiragana, segments: segments)
    }
  }

  /// Every cut of `count` morae over `segments`, leftmost boundaries first; `visit` returns true
  /// to stop.
  private static func cuts(_ count: Int, _ segments: [Segment],
                           _ allowed: (Segment, Int, Int) -> Bool, _ visit: ([Int]) -> Bool) {
    var ends = [Int]()
    func walk(_ from: Int, _ i: Int) -> Bool {
      if i == segments.count { return from == count && visit(ends) }
      let first = i == segments.count - 1 ? count : from
      for end in first ... count where allowed(segments[i], from, end) {
        ends.append(end)
        if walk(end, i + 1) { return true }
        ends.removeLast()
      }
      return false
    }
    _ = walk(0, 0)
  }

  /// What a sound change or slip of the segment's own reading would make of `p` (§3.4), or nil.
  private static func transformation(_ seg: Segment,
                                     _ p: String) -> (piece: Piece, words: String)? {
    let d = KanaDiff.diff(target: seg.kana, typed: p)
    let slip = KanaKeyboard.slip(meant: seg.kana, typed: p)
    if d.near {
      var names = [String]()
      for n in d.edits.map(shortName) where !names.contains(n) { names.append(n) }
      let words = names.joined(separator: ", ") +
        (slip == "next_key" ? " (\(slipWords["next_key"]!))" : "")
      var piece = Piece(source: "shape", cls: shapeClass(d.edits),
                        text: "\(seg.characters): \(words)")
      piece.labels = d.edits.flatMap { $0.labels }
      piece.keyboard = slip
      return (piece, words)
    }
    if let slip = slip, KanaKeyboard.isImpossible(p), !KanaKeyboard.isImpossible(seg.kana) {
      let words = "typo (\(slipWords[slip]!))"
      var piece = Piece(source: "slip", cls: "B3", text: "\(seg.characters): \(words)")
      piece.keyboard = slip
      return (piece, words)
    }
    return nil
  }

  /// The kanji's other readings and the learnt word that names each, lowest level first.
  private static func otherReadings(_ t: ReadingSplitData, _ k: Int64, _ own: [String],
                                    _ ctx: Context) -> [(reading: String, word: Int64?)] {
    var found = [(reading: String, word: Int64?)]()
    func add(_ r: String?, _ word: Int64?) {
      guard let r = r, !r.isEmpty, !own.contains(r),
            !found.contains(where: { $0.reading == r }) else { return }
      found.append((r, word))
    }
    let words = stable(uses(t, k, ctx).map { $0.use }) { byLevelThenId(t, $0.word, $1.word) }
    // A word that says the reading before one that only has it as a base.
    for u in words { add(u.kana, u.word) }
    for u in words { add(u.base, u.word) }
    for r in t.readings(k) { add(r.hiragana, nil) }
    return found
  }

  /// The start of one of the kanji's readings joined to the end of another (§3.2 blend).
  private static func blend(_ t: ReadingSplitData, _ seg: Segment, _ p: String,
                            _ ctx: Context) -> Piece? {
    let m = morae(p)
    guard m.count >= 2 else { return nil }
    let others = otherReadings(t, seg.kanji!, [seg.kana, seg.base].compactMap { $0 }, ctx)
    if others.contains(where: { $0.reading == p }) { return nil }
    let mine = seg.kana
    var best: (readings: [String], word: Int64?)?
    for (other, word) in others {
      for i in 1 ..< m.count {
        let x = m[..<i].joined(), y = m[i...].joined()
        var pair: [String]?
        if mine.hasPrefix(x), other.hasSuffix(y), x != mine, y != other {
          pair = [mine, other]
        } else if other.hasPrefix(x), mine.hasSuffix(y), x != other, y != mine {
          pair = [other, mine]
        }
        guard let readings = pair else { continue }
        if best == nil || (best!.word == nil && word != nil) { best = (readings, word) }
        break
      }
    }
    guard let b = best else { return nil }
    var piece = Piece(source: "blend", cls: "R17")
    piece.readings = b.readings
    piece.word = b.word
    piece.text = "\(seg.characters): \(b.readings[0]) and \(b.readings[1]) mixed" +
      (b.word.map { " (\(chars(t, $0)))" } ?? "")
    return piece
  }

  /// One substitution of one feature between readings of two morae or more (§3.2 near).
  private static func nearOne(_ r: String?, _ p: String) -> Bool {
    guard let r = r, morae(r).count >= nearMinMorae, morae(p).count >= nearMinMorae else {
      return false
    }
    let d = KanaDiff.diff(target: r, typed: p)
    return d.edits.count == 1 && d.edits[0].op == "sub" && d.edits[0].labels.count == 1 &&
      d.edits[0].labels[0] != "different"
  }

  private struct Partner {
    var word: Int64
    var via: Int64
    var side: Int
  }

  /// The kanji beside `k` in learnt words that `holds` accepts: lowest level first, then the one
  /// before `k`.
  private static func partner(_ t: ReadingSplitData, _ k: Int64, _ ctx: Context,
                              _ holds: (Segment, Int64) -> Bool) -> Partner? {
    var found = [Partner]()
    for (use, beside) in uses(t, k, ctx) {
      for j in beside {
        guard let via = j.kanji, via != k, holds(j, via) else { continue }
        found.append(Partner(word: use.word, via: via, side: j.position < use.position ? 0 : 1))
      }
    }
    return stable(found) {
      let c = byLevelThenId(t, $0.word, $1.word)
      return c != 0 ? c : $0.side - $1.side
    }.first
  }

  private static func near(_ t: ReadingSplitData, _ seg: Segment, _ p: String,
                           _ ctx: Context) -> Piece? {
    let k = seg.kanji!, K = seg.characters
    if let hit = partner(t, k, ctx, { j, _ in nearOne(j.kana, p) || nearOne(j.base, p) }) {
      var piece = Piece(source: "near", cls: "R16",
                        text: "\(K) ≈ \(chars(t, hit.via)) (\(chars(t, hit.word)))")
      piece.relation = "partner"
      piece.via = hit.via
      piece.word = hit.word
      return piece
    }
    guard let look = t.linked(.looksAlike, k).first(where: { j in
      ctx.learnt(j) && t.subject(j)?.type == "kanji" &&
        t.readings(j).contains { nearOne($0.hiragana, p) }
    }) else { return nil }
    var piece = Piece(source: "near", cls: "R16", text: "\(K) ≈ \(chars(t, look)) (looks alike)")
    piece.relation = "looks_alike"
    piece.via = look
    return piece
  }

  private static func piece(_ t: ReadingSplitData, _ seg: Segment, _ p: String,
                            _ ctx: Context) -> Piece {
    var found = find(t, seg, p, ctx)
    // A retrieval, or a voicing change, keeps the transformation that would also explain it.
    let keeps = retrieval.contains(found.source) || (found.source == "sound_change" &&
      (found.changes ?? []).contains { voicingChanges.contains($0) })
    guard keeps, let alt = transformation(seg, p) else { return found }
    if morae(seg.kana).count < 2, alt.piece.keyboard == nil { return found }
    found.alternative = Alternative(source: alt.piece.source, cls: alt.piece.cls,
                                    labels: alt.piece.labels, keyboard: alt.piece.keyboard,
                                    words: alt.words)
    found.text += ", or \(alt.words)"
    return found
  }

  private static func find(_ t: ReadingSplitData, _ seg: Segment, _ p: String,
                           _ ctx: Context) -> Piece {
    let K = seg.characters
    if p == seg.kana { return Piece(source: "right") }
    if p.isEmpty { return Piece(source: "missing", cls: "R8", text: "\(K): missing") }

    // A sound change missed where one belongs, or added where none does.
    if let changes = seg.changes, let base = seg.base {
      var hit: (changes: [String], how: String)?
      if !changes.isEmpty {
        if p == base { hit = (changes, "missed") }
      } else if ctx.before, rendaku(seg.kana).contains(p) {
        hit = (["rendaku"], "added")
      } else if ctx.before, handakuten(seg.kana).contains(p) {
        hit = (["handakuten"], "added")
      } else if ctx.after, sokuon(seg.kana).contains(p) {
        hit = (["sokuon"], "added")
      }
      if let hit = hit {
        let names = hit.changes.map { changeName[$0] ?? $0 }.joined(separator: ", ")
        var piece = Piece(source: "sound_change",
                          cls: hit.changes.contains("rendaku") ? "R4" : "R5",
                          text: "\(K): \(names) \(hit.how)")
        piece.changes = hit.changes
        return piece
      }
    }

    if let k = seg.kanji {
      // Another reading of the same kanji.
      let words = stable(uses(t, k, ctx).map { $0.use }.filter { $0.kana == p || $0.base == p }) {
        let a = $0.kana == p ? 0 : 1, b = $1.kana == p ? 0 : 1
        return a != b ? a - b : byLevelThenId(t, $0.word, $1.word)
      }
      let listed = t.readings(k).first { $0.hiragana == p }
      if !words.isEmpty || listed != nil {
        let type = words.isEmpty ? listed?.type : words[0].readingType
        let differs = seg.readingType != nil && type != nil && seg.readingType != type
        var piece = Piece(source: "other_reading", cls: differs ? "R9" : "R10",
                          text: "\(K)'s other reading")
        if let w = words.first?.word {
          piece.word = w
          piece.text += ", as in \(chars(t, w))"
        }
        return piece
      }

      // The reading of the kanji beside it in a learnt word; failing that, another of that kanji's.
      let there = partner(t, k, ctx) { j, _ in j.kana == p || j.base == p }
      if let hit = there ?? partner(t, k, ctx, { _, via in
        t.readings(via).contains { $0.hiragana == p }
      }) {
        var piece = Piece(source: "partner", cls: "R19",
                          text: "\(K) → \(chars(t, hit.via)) (\(chars(t, hit.word)))")
        piece.via = hit.via
        piece.word = hit.word
        if there == nil { piece.elsewhere = true }
        return piece
      }

      if let blend = blend(t, seg, p, ctx) { return blend }

      // The reading of a learnt kanji that looks like it, means the same, or nearly.
      for (link, source, words) in [(Link.looksAlike, "looks_alike", "looks alike"),
                                    (.sharedMeaning, "same_meaning", "same meaning"),
                                    (.closeMeaning, "close_meaning", "close meaning")] {
        if let via = t.linked(link, k).first(where: { j in
          ctx.learnt(j) && t.subject(j)?.type == "kanji" &&
            t.readings(j).contains { $0.hiragana == p }
        }) {
          var piece = Piece(source: source, cls: "R15", text: "\(K) → \(chars(t, via)) (\(words))")
          piece.via = via
          return piece
        }
      }
    }

    if let own = transformation(seg, p) { return own.piece }
    if seg.kanji != nil, let near = near(t, seg, p, ctx) { return near }
    return Piece(source: "none", text: "\(K): not known")
  }

  private struct Best {
    var score: [Int]
    var ends: [Int]
    var pieces: [Piece]
    var reading: String
  }

  private static func split(_ t: ReadingSplitData, _ entry: Entry, _ typed: [String],
                            _ ctx: Context) -> Best? {
    let segments = entry.segments
    let slice = { (from: Int, to: Int) in typed[from ..< to].joined() }
    var memo = [String: Piece]()
    var best: Best?
    cuts(typed.count, segments, { $0.kind != "kana" || slice($1, $2) == $0.kana }) { ends in
      let pieces = segments.indices.map { i -> Piece in
        let seg = segments[i]
        let p = slice(i == 0 ? 0 : ends[i - 1], ends[i])
        var out: Piece
        if seg.kind == "kana" {
          out = Piece(source: "right")
        } else if let hit = memo["\(i)|\(p)"] {
          out = hit
        } else {
          var here = ctx
          here.before = i > 0
          here.after = i < segments.count - 1
          out = piece(t, seg, p, here)
          memo["\(i)|\(p)"] = out
        }
        out.characters = seg.characters
        out.kanji = seg.kind == "kanji" ? seg.kanji : nil
        out.kana = seg.kana
        out.typed = p
        return out
      }
      let count = { (holds: (String) -> Bool) in pieces.filter { holds($0.source) }.count }
      let score = [-count { known.contains($0) }, count { $0 == "none" }, -count { $0 == "right" },
                   count { $0 == "missing" }, pieces.reduce(0) { $0 + rank[$1.source]! }]
      if best == nil || score.lexicographicallyPrecedes(best!.score) {
        best = Best(score: score, ends: ends, pieces: pieces, reading: entry.reading)
      }
      return false
    }
    return best
  }

  /// An irregular reading read kanji by kanji (§3.3), or nil.
  private static func kanjiByKanji(_ t: ReadingSplitData, _ entry: Entry,
                                   _ typed: [String]) -> [Piece]? {
    var segments = [Segment]()
    for seg in entry.segments {
      switch seg.kind {
      case "kanji_group":
        for ch in seg.characters {
          guard let k = t.kanji(written: String(ch)) else { return nil }
          segments.append(Segment(characters: String(ch), kana: "", kind: "kanji", kanji: k))
        }
      case "kanji":
        guard seg.kanji != nil else { return nil }
        segments.append(seg)
      default: segments.append(seg)
      }
    }
    let slice = { (from: Int, to: Int) in typed[from ..< to].joined() }
    var out: [Piece]?
    cuts(typed.count, segments, { seg, from, to in
      if seg.kind == "kana" { return slice(from, to) == seg.kana }
      return to > from && t.readings(seg.kanji!).contains { $0.hiragana == slice(from, to) }
    }) { ends in
      out = segments.indices.map { i in
        let seg = segments[i]
        var p = Piece(source: seg.kind == "kana" ? "right" : "kanji_reading")
        p.characters = seg.characters
        p.kanji = seg.kind == "kana" ? nil : seg.kanji
        p.kana = seg.kind == "kana" ? seg.kana : nil
        p.typed = slice(i == 0 ? 0 : ends[i - 1], ends[i])
        return p
      }
      return true
    }
    return out
  }

  // MARK: - The label (§4)

  /// The label for one wrong reading of `asked`. `learnt`: whether the learner has started an item;
  /// only those are ever named. Nil when there is nothing to say.
  static func label(_ t: ReadingSplitData, asked: Int64, typed: String,
                    learnt: @escaping (Int64) -> Bool = { _ in true }) -> Label? {
    let text = KanaDiff.normalise(typed)
    guard !text.isEmpty, let a = t.subject(asked), a.type == "kanji" || a.type == "vocabulary"
    else { return nil }
    let own = t.readings(asked)
    if own.isEmpty || own.contains(where: { $0.accepted && $0.hiragana == text }) { return nil }
    let ctx = Context(asked: asked, learnt: learnt)

    let match = wholeMatch(t, a, text, ctx)
    if let m = match, m.first.name != "none" { return wholeLabel(t, a, m, sourced: true) }

    let typedMorae = morae(text)
    let entries = self.entries(t, a)
    let grouped = { (e: Entry) in e.segments.contains { $0.kind == "kanji_group" } }
    for entry in entries where grouped(entry) {
      if let pieces = kanjiByKanji(t, entry, typedMorae) {
        return Label(text: "Read kanji by kanji", cls: "R12", sourced: true, subjects: [],
                     whole: match?.record, reading: entry.reading, pieces: pieces)
      }
    }

    var best: (full: [Int], cut: Best)?
    for (i, entry) in entries.enumerated() where !grouped(entry) {
      guard let b = split(t, entry, typedMorae, ctx) else { continue }
      let full = b.score + [i] + b.ends
      if best == nil || full.lexicographicallyPrecedes(best!.full) { best = (full, b) }
    }

    let pieces = best?.cut.pieces
    let sources = (pieces ?? []).map { $0.source }
    let wrong = (pieces ?? []).filter { $0.source != "right" }
    var out = Label(text: wrong.map { $0.text }.joined(separator: " · "), cls: "split",
                    sourced: true, subjects: wrong.flatMap { [$0.via, $0.word].compactMap { $0 } },
                    whole: match?.record, reading: best?.cut.reading, pieces: pieces)
    if sources.contains(where: { sourcedKinds.contains($0) }) { return out }
    out.sourced = false
    if let m = match {
      var label = wholeLabel(t, a, m, sourced: false)
      label.reading = out.reading
      label.pieces = out.pieces
      return label
    }
    if sources.contains("shape") || sources.contains("slip") ||
      (sources.contains("missing") && sources.allSatisfy { $0 == "missing" || $0 == "right" }) {
      return out
    }
    out.text = nil
    out.cls = "none"
    out.subjects = []
    return out
  }

  // MARK: - History's "Mistakes by type"

  private static let linkNames = [
    "looks_alike": "Looks alike", "twin": "Its own kanji", "transitivity_pair": "Transitivity pair",
    "shares_kanji": "Shares a kanji", "same_meaning": "Same meaning",
    "close_meaning": "Close in meaning", "partner": "Paired kanji",
    "shares_component": "Shares a part",
  ]

  /// A sourced label's type in a few words (readingsplit.js `splitName`), or nil for a label that
  /// names no source.
  static func name(_ label: Label?) -> String? {
    guard let label = label, label.sourced else { return nil }
    if label.cls == "R12" { return "Kanji by kanji" }
    guard let pieces = label.pieces else { return label.whole.flatMap { linkNames[$0.relation] } }
    guard let p = pieces.first(where: { sourcedKinds.contains($0.source) }) else { return nil }
    switch p.source {
    case "sound_change": return (p.changes ?? []).contains("sokuon") ? "Small っ" : "Voicing"
    case "other_reading": return "Other reading"
    case "blend": return "Mixed readings"
    case "near": return p.relation.flatMap { linkNames[$0] }
    default: return linkNames[p.source]
    }
  }
}

/// The iPhone's 12-key kana keyboard (practice-sink src/keyboard.js, `kana_12key_v1`): which kana
/// differences are one physical slip on it.
enum KanaKeyboard {
  private struct Place {
    var row: Int
    var column: Int
    var direction: Int
    var modifier = "none"
  }

  private static let places: [Character: Place] = {
    let grid = [["あいうえお", "かきくけこ", "さしすせそ"], ["たちつてと", "なにぬねの", "はひふへほ"],
                ["まみむめも", "や ゆ よ", "らりるれろ"], ["", "わをんー", ""]]
    var out = [Character: Place]()
    for (r, row) in grid.enumerated() {
      for (c, key) in row.enumerated() {
        for (d, kana) in key.enumerated() where kana != " " {
          out[kana] = Place(row: r, column: c, direction: d)
        }
      }
    }
    for (kana, base, modifier) in [
      ("がぎぐげござじずぜぞだぢづでどばびぶべぼ", "かきくけこさしすせそたちつてとはひふへほ", "voiced"),
      ("ぱぴぷぺぽ", "はひふへほ", "semi"), ("ぁぃぅぇぉっゃゅょゎ", "あいうえおつやゆよわ", "small"),
    ] {
      for (k, b) in zip(kana, base) {
        out[k] = out[b]
        out[k]?.modifier = modifier
      }
    }
    return out
  }()

  /// `flick`, `modifier` or `next_key` when the two differ in exactly one kana, one movement away.
  static func slip(meant: String, typed: String) -> String? {
    let a = Array(meant), b = Array(typed)
    guard a.count == b.count else { return nil }
    let differing = a.indices.filter { a[$0] != b[$0] }
    guard differing.count == 1, let x = places[a[differing[0]]], let y = places[b[differing[0]]]
    else { return nil }
    let sameKey = x.row == y.row && x.column == y.column
    let sameWay = x.direction == y.direction, sameModifier = x.modifier == y.modifier
    if sameKey, sameWay, !sameModifier { return "modifier" }
    if sameKey, !sameWay, sameModifier { return "flick" }
    if !sameKey, sameWay, sameModifier, abs(x.row - y.row) + abs(x.column - y.column) == 1 {
      return "next_key"
    }
    return nil
  }

  private static let iRow = Set("きぎしじちぢにひびぴみり")

  /// Whether it holds a small ゃゅょ after a kana that can't take one, which Japanese never writes.
  static func isImpossible(_ text: String) -> Bool {
    let chars = Array(text)
    return chars.indices.contains {
      "ゃゅょ".contains(chars[$0]) && !($0 > 0 && iRow.contains(chars[$0 - 1]))
    }
  }
}
