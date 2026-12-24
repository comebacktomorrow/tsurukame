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

import CryptoKit
import XCTest

// FORK-ONLY. An item's health held to the sink's vectors, every case. Fixtures/item-health.json is
// a byte-identical copy of practice-sink's test/fixtures/item-health.json
// (Fixtures/ITEM-HEALTH.md),
// the same file web/landscape/lib/health.js runs in test/health.test.js.
class ItemHealthTest: XCTestCase {
  private static let sinkSHA256 = [
    "item-health.json": "a6fcc933cb96bc3622a639e1c5fef5b831a8591d1850f503e2b84d8f9d87b706",
    "wrong-rates.json": "535bbd877b33b4c45ac551eb8541043a83e8f0422e41acc0bbd89a6766fc3876",
  ]

  private static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .appendingPathComponent("Fixtures")

  struct Vectors: Decodable {
    struct Case: Decodable {
      struct Item: Decodable {
        var type: String?
        var srs_stage: Int
        var passed: Bool
        var burned: Bool
        var statistics: [String: Int]?
      }

      struct Answer: Decodable {
        var day: String
        var axis: String
        var context: String
        var outcome: String
        var n: Int
      }

      struct Stage: Decodable {
        var day: String
        var stage: Int

        init(from decoder: Decoder) throws {
          var c = try decoder.unkeyedContainer()
          day = try c.decode(String.self)
          stage = try c.decode(Int.self)
        }
      }

      struct Expect: Decodable {
        var grade: String
        var enhanced: Double?
        var active: Double
      }

      var name: String
      var real: Bool?
      var last_day: String
      var item: Item
      var answers: [Answer]
      var stages: [Stage]
      var expect: Expect

      /// As the phone reads it: only normal reviews, which `CaptureStore.healthAnswers` selects.
      var input: ItemHealth.Input {
        func axis(_ s: [String: Int], _ name: String) -> ReviewStacks.AxisStats {
          ReviewStacks.AxisStats(correct: s["\(name)_correct"]!, incorrect: s["\(name)_incorrect"]!,
                                 currentStreak: s["\(name)_current_streak"]!,
                                 maxStreak: s["\(name)_max_streak"]!)
        }
        return ItemHealth.Input(stage: item.srs_stage, passed: item.passed, burned: item.burned,
                                enhanced: item.statistics.flatMap {
                                  ReviewStacks.enhancedScore(meaning: axis($0, "meaning"),
                                                             reading: axis($0, "reading"))
                                }, lastDay: last_day,
                                answers: answers.filter { $0.context == "normal" }.map {
                                  ItemHealth.Answers(day: $0.day, axis: $0.axis,
                                                     correct: $0.outcome == "ok", count: $0.n)
                                },
                                stages: stages.map {
                                  ItemHealth.StageAfter(day: $0.day, stage: $0.stage)
                                },
                                sideAnswers: sideAnswers)
      }

      /// As `ItemHealth.sideAnswers` reads WaniKani's statistics.
      var sideAnswers: [Int]? {
        guard let s = item.statistics, s["hidden"] ?? 0 == 0 else { return nil }
        let total = { (side: String) in s["\(side)_correct"]! + s["\(side)_incorrect"]! }
        let hasReading = !["radical", "kana_vocabulary"].contains(item.type ?? "kanji")
        return hasReading ? [total("meaning"), total("reading")] : [total("meaning")]
      }
    }

    var rules_version: String
    var cases: [Case]
  }

  private func vectors() throws -> Vectors {
    try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: Self.fixtures
        .appendingPathComponent("item-health.json")))
  }

  func testEveryCaseGetsTheSinksGrade() throws {
    let v = try vectors()
    XCTAssertEqual(v.rules_version, ItemHealth.rulesVersion)
    XCTAssertGreaterThanOrEqual(v.cases.count, 29)
    for c in v.cases {
      XCTAssertEqual(ItemHealth.verdict(c.input).rawValue, c.expect.grade, c.name)
      XCTAssertEqual(ItemHealth.active(c.input), c.expect.active, accuracy: 1e-6, c.name)
      if let want = c.expect.enhanced {
        XCTAssertEqual(try XCTUnwrap(c.input.enhanced, c.name), want, accuracy: 0.0005001, c.name)
      } else {
        XCTAssertNil(c.input.enhanced, c.name)
      }
    }
    XCTAssertEqual(Set(v.cases.map { $0.expect.grade }),
                   Set(ItemHealth.Grade.allCases.map { $0.rawValue } + ["too_early"]),
                   "every grade, and too early, is reached")
  }

  /// Dave, 2026-12-24, in the bar's order.
  func testTheGradesNames() {
    XCTAssertEqual(ItemHealth.Grade.allCases.map { $0.name },
                   ["Healthy", "Slipping", "Dormant", "Leech"])
    XCTAssertEqual(ItemHealth.Grade.allCases.map { $0.shortName },
                   ["healthy", "slipping", "dormant", "leech"])
  }

  func testTheThreeItemsTheDesignShows() throws {
    let real = try vectors().cases.filter { $0.real == true }
    let grades = Dictionary(uniqueKeysWithValues: real
      .map { ($0.name, ItemHealth.verdict($0.input)) })
    XCTAssertEqual(grades["資本 (vocabulary)"], .graded(.healthy))
    XCTAssertEqual(grades["域 (kanji)"], .graded(.recovering))
    XCTAssertEqual(grades["罪 (kanji)"], .graded(.recovering))
  }

  /// The average wrong rates (WrongRates.swift; the sink's src/wrongrates.js).
  func testTheAveragesAreTheSinks() throws {
    struct Vectors: Decodable {
      struct Item: Decodable {
        var id: Int
        var type: String
        var level: Int
        var learnt: Bool
        var hidden: Bool
        var meaning: [Int] // [wrong, right]
        var reading: [Int]
      }

      struct Rate: Decodable {
        var type: String
        var band: Int
        var axis: String
        var wrong: Int
        var total: Int
      }

      struct Expected: Decodable {
        var id: Int
        var meaning: Double?
        var reading: Double?
      }

      var rules_version: String
      var items: [Item]
      var rates: [Rate]
      var expected: [Expected]
    }
    let v = try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: Self.fixtures
        .appendingPathComponent("wrong-rates.json")))
    XCTAssertEqual(v.rules_version, WrongRates.rulesVersion)
    func count(_ c: [Int]) -> WrongRates.Count { .init(wrong: c[0], total: c[0] + c[1]) }
    let rates = WrongRates(items: v.items.filter { $0.learnt }.map {
      WrongRates.Item(type: $0.type, level: $0.level, hidden: $0.hidden,
                      meaning: count($0.meaning), reading: count($0.reading))
    })
    XCTAssertEqual(rates.counts, Dictionary(uniqueKeysWithValues: v.rates.map {
      (WrongRates.Key(type: $0.type, band: $0.band, axis: $0.axis),
       WrongRates.Count(wrong: $0.wrong, total: $0.total))
    }))
    for (item, want) in zip(v.items, v.expected) {
      XCTAssertEqual(rates.expected(type: item.type, level: item.level, axis: "meaning",
                                    total: count(item.meaning).total), want.meaning, "\(item.id)")
      XCTAssertEqual(rates.expected(type: item.type, level: item.level, axis: "reading",
                                    total: count(item.reading).total), want.reading, "\(item.id)")
    }
  }

  func testTheCopiesAreTheSinks() throws {
    // Japanese Apps/tsurukame/<checkout>/ios/Tests/Fixtures: the sink is beside `tsurukame`.
    var beside = Self.fixtures
    for _ in 0 ..< 5 { beside.deleteLastPathComponent() }
    beside.appendPathComponent("practice-sink/test/fixtures")
    for (name, sha) in Self.sinkSHA256 {
      let data = try Data(contentsOf: Self.fixtures.appendingPathComponent(name))
      let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
      XCTAssertEqual(hex, sha, "Fixtures/\(name) is not the sink's")
      if let theirs = try? Data(contentsOf: beside.appendingPathComponent(name)) {
        XCTAssertEqual(data, theirs, name)
      }
    }
  }
}
