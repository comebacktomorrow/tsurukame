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

// FORK-ONLY. Where the lens puts a mix-up that has no direct link (docs/ITEM-HISTORY.md, step 4):
// the first rule that fits says which wedge it joins, as any other mix-up there
// (ItemLensPie.swift).
// With none it stays in the row under the circle, "no link".
//
// For the lens, and for the line under each of History's Mixed up with rows, which says the same
// (ItemMistakesPage.swift; Dave, 23 Dec). Labels, tiles, Mistakes by type, custody and the leech
// rules never read it, and nothing here is logged or sent. The rules are pure: what they read
// comes in through `Source` (ItemLensReader.swift fills it on the phone).
// Tests/Fixtures/via-label.json holds their cases, for any other copy to run too. Change a rule
// and it is a new version.
enum LensVia {
  static let rulesVersion = "via_label_v1"

  enum ItemType: String { case radical, kanji, word }

  struct Item {
    var id: Int64
    var type: ItemType
    /// Empty for a radical that is only a picture.
    var characters: String
    /// A word's kanji. Empty for anything else.
    var kanji = Set<Int64>()
    /// The words a kanji is part of. Empty for anything else.
    var words = Set<Int64>()
    /// Its accepted readings, in hiragana.
    var readings = [String]()
  }

  struct Source {
    var item: (Int64) -> Item?
    /// The kanji written with these characters: what a radical stands for.
    var kanjiNamed: (String) -> [Int64]
    /// The relation types between two items. Nil when the phone has no link table: no `look`.
    var links: ((Int64, Int64) -> Set<String>)?
    /// The best cosine between two items' accepted meanings. Nil when the phone has no vectors: no
    /// `meaning`.
    var closeness: ((Int64, Int64) -> Float?)?
  }

  /// In the order they are tried.
  enum Reason: String, CaseIterable {
    /// A kanji of one looks like a different kanji of the other.
    case look
    /// They share a kanji: a radical and a word using it.
    case same
    /// A word holds both items' kanji.
    case word
    /// The same okurigana, and a similar reading.
    case ending
    case sound
    case meaning

    /// The kind of link whose wedge it joins (ItemLens.kinds).
    var wedge: String {
      switch self {
      case .look: return "look"
      case .same, .word: return "words"
      case .ending, .sound: return "sound"
      case .meaning: return "meaning"
      }
    }
  }

  /// The first reason that fits, and what fitted it, for Mixed up with to name.
  struct Match: Equatable {
    var reason: Reason
    /// `look`: the two kanji that look alike, the asked item's first. `same`: the shared kanji.
    /// WaniKani's look-alikes come first, then the order they are written in.
    var kanji = [Int64]()
    /// `word`: every word holding both kanji, by id.
    var words = [Int64]()
  }

  static let closeMeaning: Float = 0.70

  /// The first reason that fits, whichever of the two is asked about.
  static func reason(_ id: Int64, _ other: Int64, _ source: Source) -> Reason? {
    match(id, other, source)?.reason
  }

  static func match(_ id: Int64, _ other: Int64, _ source: Source) -> Match? {
    guard id != other, let a = source.item(id), let b = source.item(other) else { return nil }
    let ka = kanji(of: a, source), kb = kanji(of: b, source)
    if let pair = look(written(ka, in: a, source), written(kb, in: b, source), source) {
      return Match(reason: .look, kanji: pair)
    }
    let shared = ka.intersection(kb)
    if !shared.isEmpty {
      return Match(reason: .same, kanji: Array(written(shared, in: a, source).prefix(1)))
    }
    if ka.count == 1, kb.count == 1 {
      let words = sharedWords(ka.first!, kb.first!, source)
      if !words.isEmpty { return Match(reason: .word, words: words) }
    }
    let ending = okurigana(a.characters)
    if !ending.isEmpty, ending == okurigana(b.characters),
       near(a.readings, b.readings, within: 2) { return Match(reason: .ending) }
    if near(a.readings, b.readings, within: 1, longerAtLeast: 3) { return Match(reason: .sound) }
    if let c = source.closeness?(id, other), c >= closeMeaning { return Match(reason: .meaning) }
    return nil
  }

  /// The wedge each of `others` joins on `id`'s lens, where a rule fits.
  static func wedges(for others: [Int64], on id: Int64, _ source: Source) -> [Int64: String] {
    var out = [Int64: String]()
    for o in others { out[o] = reason(id, o, source)?.wedge }
    return out
  }

  /// The kanji an item stands for: itself, a word's own, or those a radical is written as.
  private static func kanji(of item: Item, _ source: Source) -> Set<Int64> {
    switch item.type {
    case .kanji: return [item.id]
    case .word: return item.kanji
    case .radical: return item.characters.isEmpty ? [] : Set(source.kanjiNamed(item.characters))
    }
  }

  /// `kanji` in the order `item` writes them; one it doesn't write comes last, by id.
  private static func written(_ kanji: Set<Int64>, in item: Item, _ source: Source) -> [Int64] {
    guard kanji.count > 1 else { return Array(kanji) }
    func place(_ k: Int64) -> Int {
      guard let c = source.item(k)?.characters, !c.isEmpty,
            let r = item.characters.range(of: c) else { return Int.max }
      return item.characters.distance(from: item.characters.startIndex, to: r.lowerBound)
    }
    return kanji.map { (place($0), $0) }.sorted { $0 < $1 }.map(\.1)
  }

  /// WaniKani lists the two kanji as look-alikes, or the terrain has them as near in shape and with
  /// the same part in the same place.
  private static func look(_ ka: [Int64], _ kb: [Int64], _ source: Source) -> [Int64]? {
    guard let links = source.links else { return nil }
    var near: [Int64]?
    for x in ka {
      for y in kb where x != y {
        let types = links(x, y)
        if types.contains("visually_similar") { return [x, y] }
        if near == nil, types.isSuperset(of: ["shape_neighbour", "same_slot_part"]) {
          near = [x, y]
        }
      }
    }
    return near
  }

  private static func sharedWords(_ x: Int64, _ y: Int64, _ source: Source) -> [Int64] {
    guard let a = source.item(x), let b = source.item(y) else { return [] }
    return a.words.intersection(b.words).filter { source.item($0)?.type == .word }.sorted()
  }

  /// The hiragana a word ends in, after something else: 固まる → まる. Empty when there is none or
  /// the word is hiragana throughout.
  static func okurigana(_ word: String) -> String {
    let all = Array(word.unicodeScalars)
    let tail = all.reversed().prefix { (0x3041 ... 0x3093).contains($0.value) }.count
    guard tail > 0, tail < all.count else { return "" }
    return String(String.UnicodeScalarView(all.suffix(tail)))
  }

  private static func near(_ a: [String], _ b: [String], within most: Int,
                           longerAtLeast: Int = 0) -> Bool {
    a.contains { x in
      b.contains { y in
        max(x.unicodeScalars.count, y.unicodeScalars.count) >= longerAtLeast
          && PostReviewFlag.editDistance(x, y) <= most
      }
    }
  }
}
