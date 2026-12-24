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

/// FORK-ONLY. How often the learner gets items of a type and five-level band wrong, over every
/// lifetime answer: what an item's own count is drawn against on its History page. A port of
/// practice-sink src/wrongrates.js, held to its vectors (Tests/Fixtures/wrong-rates.json), worked
/// out here from WaniKani's review statistics, so it is always current and needs no sink.
struct WrongRates: Equatable {
  static let rulesVersion = "wrong_rates_v1"
  static let bandLevels = 5

  /// One learnt item's lifetime answers. `type` is WaniKani's: `kana_vocabulary` is its own.
  struct Item: Equatable {
    var type: String
    var level: Int
    var hidden = false
    var meaning: Count
    var reading: Count
  }

  struct Count: Equatable {
    var wrong: Int
    var total: Int
  }

  struct Key: Hashable {
    var type: String
    var band: Int
    var axis: String
  }

  private(set) var counts = [Key: Count]()

  static func band(_ level: Int) -> Int { (level - 1) / bandLevels }

  /// Radicals and kana-only words are never asked for a reading.
  static func hasReading(_ type: String) -> Bool { type != "radical" && type != "kana_vocabulary" }

  /// `items`: the learnt ones (their lesson done).
  init(items: [Item]) {
    for item in items where !item.hidden {
      for (axis, count) in [("meaning", item.meaning), ("reading", item.reading)] {
        guard count.total > 0, axis == "meaning" || Self.hasReading(item.type) else { continue }
        let key = Key(type: item.type, band: Self.band(item.level), axis: axis)
        counts[key, default: Count(wrong: 0, total: 0)].wrong += count.wrong
        counts[key, default: Count(wrong: 0, total: 0)].total += count.total
      }
    }
  }

  init(assignments: [TKMAssignment], statistics: [Int64: TKMReviewStatistic]) {
    self.init(items: assignments.compactMap { a in
      guard a.hasStartedAt, let s = statistics[a.subjectID] else { return nil }
      let type: String
      switch a.subjectType {
      case .radical: type = "radical"
      case .kanji: type = "kanji"
      default: type = a.isKanaOnlyVocab ? "kana_vocabulary" : "vocabulary"
      }
      return Item(type: type, level: Int(a.level), hidden: s.hidden,
                  meaning: Count(wrong: Int(s.meaningIncorrect),
                                 total: Int(s.meaningIncorrect + s.meaningCorrect)),
                  reading: Count(wrong: Int(s.readingIncorrect),
                                 total: Int(s.readingIncorrect + s.readingCorrect)))
    })
  }

  /// The wrong answers `total` answers predict, to two places; nil with nothing to go by.
  func expected(type: String, level: Int, axis: String, total: Int) -> Double? {
    guard total > 0, let c = counts[Key(type: type, band: Self.band(level), axis: axis)] else {
      return nil
    }
    return (Double(total * c.wrong) / Double(c.total) * 100).rounded() / 100
  }
}
