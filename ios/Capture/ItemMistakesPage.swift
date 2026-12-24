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
import WaniKaniAPI

// FORK-ONLY. What History's "Mistakes by type" and "Mixed up with" say (docs/ITEM-HISTORY.md,
// step 3), drawn by ItemMistakesView.swift: the counts are ItemMistakes.swift's, the same as the
// sink's.
//
// Each mix-up has a second line saying how the two are linked, the first of these that has
// something to say, so that it agrees with the lens above it (Dave, 23 Dec):
//   1. WaniKani's look-alikes, parts and words, and the meaning bundle's strongest link (`links`);
//   2. the lens's own links for the pair (`direct`);
//   3. the reason the lens put an unlinked pair in a wedge (LensVia);
//   4. "No link"; or "Link unknown", when the phone lacks the data to tell.
// Only this line reads LensVia: Mistakes by type doesn't.
struct ItemMistakesPage {
  struct Other {
    var glyph: String
    var type: TKMSubject.TypeEnum
    var link: String
  }

  var meaning: [ItemMistakes.Count]
  var reading: [ItemMistakes.Count]
  var pairs: [ItemMistakes.Pair]
  var glyph: String
  /// Every item named in the counts or the pairs.
  var others: [Int64: Other]
  /// Whether the reading split was asked: the bundle had its data when the page was worked out.
  var hasSplit: Bool

  /// Nothing links the two, as the lens says under its circle.
  static let noLink = "No link"
  /// The phone lacks the terrain's links or the meaning vectors, so it can't tell.
  static let unknownLink = "Link unknown"

  /// Works the page out for `subject`. `lookup` is the subject cache; `learnt`, whether an item's
  /// lesson is done (a word counts as shared only once it is learnt). `neighbours` gives the lens's
  /// links for `subject`, and `via` what LensVia's rules read: each asked for only when a mix-up
  /// needs it. Off the main thread.
  static func make(subject: TKMSubject, mixups: ItemTimeline.Mixups, hasSplit: Bool,
                   lookup: (Int64) -> TKMSubject?, learnt: (Int64) -> Bool,
                   neighbours: () -> [Int64: Set<String>],
                   via: () -> LensVia.Source) -> ItemMistakesPage {
    let id = subject.id
    let ctx = ItemMistakes.context(subject, lookup: lookup)
    let kinds = ItemMistakes.kinds(mixups.wrongs[id] ?? [], readings: ctx.readings, own: ctx.own)
    let pairs = ItemMistakes.pairs(ItemMistakes.confusions(mixups, id: id), id: id)
    var ids = Set(pairs.map(\.other))
    for c in kinds.meaning + kinds.reading { if case let .item(t) = c.kind { ids.insert(t) } }
    let bundle = MeaningBundle
      .strongestRelations(pairs.map { MeaningLabels.Terrain.Pair(id, $0.other) })
    var others = [Int64: Other]()
    for o in ids {
      guard let s = lookup(o) else { continue }
      let link = pairs.contains { $0.other == o }
        ? links(subject, s, lookup: lookup, learnt: learnt,
                bundle: bundle[MeaningLabels.Terrain.Pair(id, o)])
        ?? direct(neighbours()[o] ?? [])
        ?? reason(id, o, lookup: lookup, learnt: learnt, via()) : ""
      others[o] = Other(glyph: name(s), type: s.subjectType, link: link)
    }
    return ItemMistakesPage(meaning: kinds.meaning, reading: kinds.reading, pairs: pairs,
                            glyph: name(subject), others: others, hasSplit: hasSplit)
  }

  static func name(_ s: TKMSubject) -> String {
    s.japanese.isEmpty ? (s.meanings.first?.meaning ?? "?") : s.japanese
  }

  /// "close meaning · both in 領域": what links the two, strongest first. Nil when neither
  /// WaniKani's data nor the bundle's strongest link says anything.
  static func links(_ a: TKMSubject, _ b: TKMSubject, lookup: (Int64) -> TKMSubject?,
                    learnt: (Int64) -> Bool, bundle: String?) -> String? {
    var out = [String]()
    var said = Set<String>()
    func add(_ text: String, _ kind: String) {
      if said.insert(kind).inserted { out.append(text) }
    }
    // The bundle's meaning links first: they are what WaniKani's data can't say.
    switch bundle {
    case "transitivity_pair": add("transitive pair", "meaning")
    case "twin": add("same characters", "twin")
    case "close_meaning": add("close meaning", "meaning")
    case "shared_meaning": add("share a meaning", "meaning")
    case "near_synonym": add("near synonyms", "meaning")
    default: break
    }
    if a.componentSubjectIds.contains(b.id) { add("\(name(b)) is in \(name(a))", "in") }
    if b.componentSubjectIds.contains(a.id) { add("\(name(a)) is in \(name(b))", "in") }
    if a.kanji.visuallySimilarKanjiIds.contains(b.id) || b.kanji.visuallySimilarKanjiIds
      .contains(a.id) {
      add("looks alike", "look")
    }
    let shared = a.componentSubjectIds.filter { b.componentSubjectIds.contains($0) }
      .compactMap(lookup)
    if !shared.isEmpty {
      let glyphs = shared.prefix(2).map(name).joined(separator: " ")
      add(a.subjectType == .vocabulary ? "both use \(glyphs)" : "both have \(glyphs)", "parts")
    }
    if a.subjectType == .kanji, b.subjectType == .kanji {
      let words = a.amalgamationSubjectIds.filter {
        b.amalgamationSubjectIds.contains($0) && learnt($0)
      }.compactMap(lookup)
      if let first = words.first {
        add("both in \(name(first))" + (words.count > 1 ? " +\(words.count - 1)" : ""), "word")
      }
    }
    // The bundle's other links, when WaniKani's data didn't already say as much.
    switch bundle {
    case "visually_similar": add("looks alike", "look")
    case "shape_neighbour": add("similar shape", "look")
    case "shared_kanji", "shared_component", "same_slot_part": add("share a part", "parts")
    case "has_component": add("one is in the other", "in")
    default: break
    }
    return out.isEmpty ? nil : out.joined(separator: " · ")
  }

  /// Every relation type of the lens's (ItemLens.kinds), strongest first, in this section's words.
  static let directWords: [(type: String, words: String)] = [
    ("transitivity_pair", "transitive pair"), ("twin", "same characters"),
    ("close_meaning", "close meaning"), ("shared_meaning", "share a meaning"),
    ("near_synonym", "near synonyms"), ("antonym", "opposites"), ("same_word", "same word"),
    ("alternative_kanji", "alternative kanji"), ("has_component", "one is in the other"),
    ("kanji_in_word", "one is in the other"), ("visually_similar", "looks alike"),
    ("shape_neighbour", "similar shape"), ("shared_kanji", "share a part"),
    ("shared_component", "share a part"), ("same_slot_part", "share a part"),
    ("similar_slot_part", "similar part"), ("shared_reading", "share a reading"),
    ("sounds_alike", "sound alike"), ("phonetic_series", "same sound part"),
    ("see_also", "related words"), ("part_of_speech_pair", "related words"),
    ("anticipated_confusion", "WaniKani expects this mix-up"),
  ]

  /// "share a reading · opposites": the two strongest of the lens's own links between a pair.
  static func direct(_ types: Set<String>) -> String? {
    var out = [String]()
    for (type, words) in directWords where types.contains(type) && !out.contains(words) {
      out.append(words)
    }
    return out.isEmpty ? nil : out.prefix(2).joined(separator: " · ")
  }

  /// For a pair with no link: why the lens has it in a wedge, or that there is none.
  static func reason(_ id: Int64, _ other: Int64, lookup: (Int64) -> TKMSubject?,
                     learnt: (Int64) -> Bool, _ source: LensVia.Source) -> String {
    func glyph(_ id: Int64) -> String { lookup(id).map(name) ?? "?" }
    guard let m = LensVia.match(id, other, source) else {
      return source.links == nil || source.closeness == nil ? unknownLink : noLink
    }
    switch m.reason {
    case .look: return "\(glyph(m.kanji[0])) looks like \(glyph(m.kanji[1]))"
    case .same: return "both have \(glyph(m.kanji[0]))"
    case .word:
      // A word he has learnt, then the shortest, the lowest level, the lowest id.
      let best = m.words.map { w -> (rank: (Int, Int, Int, Int64), id: Int64) in
        let s = lookup(w)
        return ((learnt(w) ? 0 : 1, s?.japanese.count ?? Int.max, Int(s?.level ?? 0), w), w)
      }.min { $0.rank < $1.rank }
      return "both in \(glyph(best?.id ?? 0))"
    case .ending, .sound: return "similar reading"
    case .meaning: return "close meaning"
    }
  }
}
