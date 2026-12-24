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

// FORK-ONLY. History's "Mixed up with" and "Mistakes by type" (docs/ITEM-HISTORY.md, step 3). The
// other copies are practice-sink's web/landscape/lib/model.js `itemPairs` and src/itemmistakes.js
// `mistakeTypes`; both run practice-sink's test/fixtures/item-mistakes.json (ItemMistakesTest).
// Change a rule and it is a new `rulesVersion`, on both sides at once.
//
// Mixed up with: every other item this one was taken for, or that was taken for it, with the
// encounters each way (a retry in the same encounter counts once). Most first, then most days,
// then the lower id.
//
// Mistakes by type: one type per wrong answer, on its side, the first that applies:
//   1. the item it was taken for (an account's item, else a single exact match, else the first item
//      the reading split names);
//   2. the account's route, in AccountWording's words; "Near miss" and "As labelled" defer to 5;
//   3. a reading of the item this answer doesn't accept ("Other reading");
//   4. a reading of one of its own kanji on its own ("Its own kanji");
//   5. a slip on the right reading, by the kana diff's first change (Voicing, Length ...);
//   6. what the reading split says, when it names a source (ReadingSplit.name: Looks alike,
//      Shares a kanji, Mixed readings ...). Only for an answer with no account: Dave's own word
//      wins;
//   7. else "Near miss" when the account said so, else Unlabelled.
// Each type counts once per encounter on its side. v2 (2026-12-23) added the reading split, in 1
// and 6. With no split data on the phone nothing has a split, which is v1.
enum ItemMistakes {
  static let rulesVersion = "item_mistakes_v2"

  // MARK: - Mixed up with

  /// One mix-up: `subject` was taken for `target`.
  struct Confusion: Equatable {
    var subject: Int64
    var target: Int64
    var axis: String
    var day: String
    var encounter: String
    var provenance: String
  }

  struct Pair: Equatable {
    var other: Int64
    /// Encounters in which this item was taken for `other`, and `other` for this item.
    var asked: Int
    var taken: Int
    var days: [String]
    var axes: [String]
    var provenances: [String]
    var total: Int { asked + taken }
  }

  static func pairs(_ list: [Confusion], id: Int64) -> [Pair] {
    // The sink's `edges`: one edge per asked → taken-for, counting its encounters.
    var encounters = [String: Set<String>]()
    var order = [String]()
    var by = [Int64: (asked: Int, taken: Int, days: Set<String>, axes: Set<String>,
                      provs: Set<String>)]()
    var edgeOf = [String: (a: Int64, b: Int64)]()
    for c in list where c.subject == id || c.target == id {
      let key = "\(c.subject)>\(c.target)"
      if encounters[key] == nil { order.append(key)
        edgeOf[key] = (c.subject, c.target)
      }
      encounters[key, default: []].insert(c.encounter)
      let other = c.subject == id ? c.target : c.subject
      var p = by[other] ?? (0, 0, [], [], [])
      p.days.insert(c.day)
      p.axes.insert(c.axis)
      p.provs.insert(c.provenance)
      by[other] = p
    }
    for key in order {
      guard let e = edgeOf[key], let n = encounters[key]?.count else { continue }
      if e.a == id { by[e.b]?.asked += n } else { by[e.a]?.taken += n }
    }
    return by.map { other, p in
      Pair(other: other, asked: p.asked, taken: p.taken, days: p.days.sorted(),
           axes: p.axes.sorted(), provenances: p.provs.sorted())
    }.sorted {
      if $0.total != $1.total { return $0.total > $1.total }
      if $0.days.count != $1.days.count { return $0.days.count > $1.days.count }
      return $0.other < $1.other
    }
  }

  // MARK: - Mistakes by type

  struct Wrong: Equatable {
    var encounter: String
    var axis: String
    var typed: String
    /// The readings it was marked against; none for a meaning.
    var accepted: [String]
    var target: Int64?
    var route: String?
    /// ReadingSplit.name's words for it; nil when the split names no source, or wasn't asked.
    var split: String? = nil
  }

  enum Kind: Hashable {
    case item(Int64)
    case name(String)
  }

  struct Count: Equatable {
    var kind: Kind
    var n: Int
  }

  /// AccountWording.category's words (PostReviewSummary.swift, not in the tests' target), as the
  /// sink's ROUTE_NAMES gives them.
  static func routeName(_ route: String) -> String {
    switch route {
    case "misremembered": return "Misremembered it"
    case "typo": return "Typo"
    case "near_miss": return "Near miss"
    case "drew_a_blank": return "Forgot"
    case "something_else": return "Note"
    case "another_character": return "Another item"
    default: return route
    }
  }

  /// Routes that defer to the kana diff: it says more than they do.
  private static let fallThrough: Set<String> = ["as_labelled", "near_miss"]

  /// A slip's name from its first change, in SystemLabel.shortName's order.
  private static let slips: [(String, String)] = [
    ("vowel_length", "Length"), ("voicing", "Voicing"), ("small_kana", "Small kana"),
    ("yoon", "Contraction"), ("same_sound", "Spelling"), ("gemination", "Small っ"),
    ("nasal", "ん"), ("transposed", "Swapped"), ("vowel_quality", "Vowel"),
    ("consonant", "Consonant"),
  ]

  /// readings: every reading of the item; own: every reading of its own kanji.
  static func kind(_ w: Wrong, readings: [String] = [], own: [String] = []) -> Kind {
    if let t = w.target { return .item(t) }
    if let r = w.route, !fallThrough.contains(r) { return .name(routeName(r)) }
    let left = Kind.name(w.route == "near_miss" ? routeName("near_miss") : "Unlabelled")
    guard w.axis == "reading" else { return left }
    let key = ItemTimeline.readingKey
    let typed = key(w.typed)
    let accepted = w.accepted.map(key)
    if !accepted.contains(typed), readings.map(key).contains(typed) {
      return .name("Other reading")
    }
    if own.map(key).contains(typed) { return .name("Its own kanji") }
    if !accepted.isEmpty, let d = KanaDiff.diff(accepted: accepted, typed: typed), d.near,
       let first = d.edits.first {
      if d.edits.count > 2 { return .name("Several sounds") }
      let labels = Set(first.labels)
      return .name(slips.first { labels.contains($0.0) }?.1 ?? "Other slip")
    }
    if let s = w.split, w.route == nil { return .name(s) }
    return left
  }

  /// Each side's types with their counts: most first, then items before names, then by id or name.
  static func kinds(_ wrongs: [Wrong], readings: [String] = [],
                    own: [String] = []) -> (meaning: [Count], reading: [Count]) {
    func side(_ axis: String) -> [Count] {
      var counts = [Kind: Int]()
      var seen = Set<String>()
      for w in wrongs where w.axis == axis {
        let k = kind(w, readings: readings, own: own)
        let tag: String
        switch k {
        case let .item(id): tag = "i\(id)"
        case let .name(n): tag = "n\(n)"
        }
        if !w.encounter.isEmpty, !seen.insert("\(w.encounter)|\(tag)").inserted { continue }
        counts[k, default: 0] += 1
      }
      return counts.map { Count(kind: $0.key, n: $0.value) }.sorted { a, b in
        if a.n != b.n { return a.n > b.n }
        switch (a.kind, b.kind) {
        case let (.item(x), .item(y)): return x < y
        case (.item, .name): return true
        case (.name, .item): return false
        case let (.name(x), .name(y)): return Array(x.unicodeScalars.map(\.value))
          .lexicographicallyPrecedes(y.unicodeScalars.map(\.value))
        }
      }
    }
    return (side("meaning"), side("reading"))
  }
}
