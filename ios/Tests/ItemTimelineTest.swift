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

// FORK-ONLY. The timeline's columns held to the sink's vectors, every case.
// Fixtures/item-timeline.json
// is a byte-identical copy of practice-sink's test/fixtures/item-timeline.json, the same file
// web/landscape/views/minitime.js runs in test/timeline.test.js.
class ItemTimelineTest: XCTestCase {
  private static let sinkSHA256 = "c29aacaf0913c10639c2c07285bbcd422c661be8f709d91eda9fd6d65b92154e"

  private static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .appendingPathComponent("Fixtures")

  struct Vectors: Decodable {
    struct Case: Decodable {
      struct Item: Decodable {
        var started_at: String?
        var passed_at: String?
        var burned_at: String?
        var srs_stage: Int?
      }

      struct Answer: Decodable {
        var day: String
        var ax: String
        var ctx: String
        var o: String
        var n: Int
      }

      struct Mixup: Decodable {
        var asked: Bool
        var day: String
        var ax: String
        var tgt: Int64?
        var tx: String
        var acc: Bool
        var prov: String?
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

      struct Counts: Decodable {
        var ok: Int
        var wrong: Int
        var wrongClean: Int
        var skip: Int
      }

      struct Conf: Decodable {
        var ax: String
        var tgt: Int64?
        var tx: String
        var acc: Bool
        var prov: String?
      }

      struct Column: Decodable {
        var day: String
        var stage: Int
        var coarse: Bool
        var ms: [String]
        var meaning: Counts
        var reading: Counts
        var conf: [Conf]
        var taken: Int
      }

      struct Expect: Decodable {
        var cols: [Column]
        var passed_at: Int
        var t0: Double
        var t1: Double
      }

      var name: String
      var real: Bool?
      var tz: String
      var first_day: String?
      var last_day: String?
      var item: Item
      var stages: [Stage]
      var answers: [Answer]
      var list: [Mixup]
      var expect: Expect

      var input: ItemTimeline.Input {
        // Seconds are enough for a day; the sink's instants may carry microseconds.
        func date(_ s: String?) -> Date? {
          guard let s = s else { return nil }
          return LeechRules.parseInstant(String(s.prefix(19)) + ".000Z").map(LeechRules.date)
        }
        return ItemTimeline.Input(startedAt: date(item.started_at), passedAt: date(item.passed_at),
                                  burnedAt: date(item.burned_at), stage: item.srs_stage,
                                  timeZone: TimeZone(identifier: tz)!, firstDay: first_day,
                                  lastDay: last_day,
                                  stages: stages.map { ($0.day, $0.stage) },
                                  answers: answers.map {
                                    ItemTimeline.Answer(day: $0.day, axis: $0.ax, context: $0.ctx,
                                                        outcome: .init(rawValue: $0.o)!,
                                                        count: $0.n)
                                  },
                                  mixups: list.map {
                                    ItemTimeline.Mixup(asked: $0.asked, day: $0.day, axis: $0.ax,
                                                       target: $0.tgt, typed: $0.tx,
                                                       accounted: $0.acc,
                                                       provenance: $0.prov ?? "")
                                  })
      }
    }

    var rules_version: String
    var cases: [Case]
  }

  private func vectors() throws -> Vectors {
    try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: Self.fixtures
        .appendingPathComponent("item-timeline.json")))
  }

  func testEveryCaseGetsTheSinksColumns() throws {
    let v = try vectors()
    XCTAssertEqual(v.rules_version, ItemTimeline.rulesVersion)
    XCTAssertGreaterThanOrEqual(v.cases.count, 17)
    for c in v.cases {
      let got = ItemTimeline.layout(c.input)
      let want = c.expect
      XCTAssertEqual(got.columns.count, want.cols.count, c.name)
      XCTAssertEqual(got.passedAt, want.passed_at, c.name)
      XCTAssertEqual(got.t0, want.t0, c.name)
      XCTAssertEqual(got.t1, want.t1, c.name)
      for (g, w) in zip(got.columns, want.cols) {
        let at = "\(c.name), \(w.day)"
        XCTAssertEqual(g.day, w.day, at)
        XCTAssertEqual(g.stage, w.stage, at)
        XCTAssertEqual(g.coarse, w.coarse, at)
        XCTAssertEqual(g.marks, w.ms, at)
        for (gc, wc) in [(g.meaning, w.meaning), (g.reading, w.reading)] {
          XCTAssertEqual([gc.ok, gc.wrong, gc.wrongClean, gc.skip],
                         [wc.ok, wc.wrong, wc.wrongClean, wc.skip], at)
        }
        XCTAssertEqual(g.mixups.map { [$0.axis, $0.target.map(String.init) ?? "-", $0.typed,
                                       "\($0.accounted)", $0.provenance] },
                       w.conf.map { [$0.ax, $0.tgt.map(String.init) ?? "-", $0.tx, "\($0.acc)",
                                     $0.prov ?? ""] }, at)
        XCTAssertEqual(g.taken, w.taken, at)
      }
    }
  }

  func testTheCopyIsTheSinks() throws {
    let data = try Data(contentsOf: Self.fixtures.appendingPathComponent("item-timeline.json"))
    let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(hex, Self.sinkSHA256, "Fixtures/item-timeline.json is not the sink's")
  }

  func testTheDaysNumber() {
    var c = ItemTimeline.Column(day: "2026-12-04", stage: 6)
    c.meaning.wrong = 1
    c.reading.wrong = 3
    XCTAssertEqual(c.wrong, 4, "meaning and reading together")
  }
}

extension ItemTimelineTest {
  /// The day card names each item taken for this one, "域 → 減 ×2": the column keeps who asked.
  func testADayKeepsTheItemsTakenForIt() {
    func taken(_ by: Int64) -> ItemTimeline.Mixup {
      .init(asked: false, day: "2026-11-29", axis: "meaning", target: 23240, typed: "x",
            accounted: true, provenance: "acc", subject: by)
    }
    let input = ItemTimeline.Input(startedAt: nil, passedAt: nil, burnedAt: nil, stage: 3,
                                   timeZone: TimeZone(identifier: "UTC")!,
                                   firstDay: "2026-11-01", lastDay: "2026-11-30",
                                   stages: [(day: "2026-11-29", stage: 3)],
                                   answers: [.init(day: "2026-11-29", axis: "meaning",
                                                   context: "normal", outcome: .ok)],
                                   mixups: [taken(2), taken(7), taken(2)])
    let day = ItemTimeline.layout(input).columns.first { $0.day == "2026-11-29" }
    XCTAssertEqual(day?.taken, 3)
    XCTAssertEqual(day?.takenBy, [2, 7, 2])
  }

  func testRecoverysSessionsAreColumnsOfTheirOwn() {
    let layout = ItemTimeline.Layout(columns: [.init(day: "2026-11-10", stage: 5),
                                               .init(day: "2026-11-15", stage: 2),
                                               .init(day: "2026-11-20", stage: 3)],
                                     passedAt: 0, t0: 0, t1: 1, capture: nil)
    func session(_ n: Int, _ day: String) -> ItemTimeline.Recovery.Session {
      .init(number: n, day: day, at: Date(), result: "")
    }
    let r = ItemTimeline.Recovery(entryDay: "2026-11-15", endDay: nil,
                                  sessions: [session(1, "2026-11-15"), session(2, "2026-11-17"),
                                             session(3, "2026-11-25")])
    XCTAssertEqual(ItemTimeline.slots(layout, recovery: r),
                   [.day(0), .day(1), .session(0), .session(1), .day(2), .session(2)],
                   "after the review day they share, else in day order")
    XCTAssertEqual(ItemTimeline.slots(layout, recovery: nil), [.day(0), .day(1), .day(2)])
  }
}

extension ItemTimelineTest {
  /// The sink's `windowWidths` for the same arguments, to three places.
  func testTheWindowIsTheSinks() {
    let round = { (a: [Double]) in a.map { ($0 * 1000).rounded() / 1000 } }
    XCTAssertEqual(round(ItemTimeline.windowWidths(40, span: 330, target: 18, focus: 39.5)),
                   [1.676, 1.732, 1.792, 1.856, 1.925, 1.999, 2.078, 2.165, 2.259, 2.362, 2.474,
                    2.598, 2.735, 2.887, 3.057, 3.248, 3.464, 3.712, 3.997, 4.33, 4.724, 5.196,
                    5.774, 6.495, 7.423, 8.66, 10.392, 12.99, 18, 18, 18, 18, 18, 18, 18, 18, 18,
                    18, 18, 18], "at the latest days")
    XCTAssertEqual(round(ItemTimeline.windowWidths(40, span: 330, target: 18, focus: 10)),
                   [5.78, 6.743, 8.092, 10.115, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18, 18,
                    10.115, 8.092, 6.743, 5.78, 5.057, 4.495, 4.046, 3.678, 3.372, 3.112, 2.89,
                    2.697, 2.529, 2.38, 2.248, 2.129, 2.023, 1.927, 1.839, 1.759, 1.686, 1.618,
                    1.556, 1.498], "in the middle: narrower with distance on both sides")
    XCTAssertEqual(ItemTimeline.windowWidths(10, span: 330, target: 18, focus: 5),
                   Array(repeating: 33, count: 10), "everything fits: even")
    XCTAssertEqual(ItemTimeline.windowSpan(40, span: 330, target: 18, focus: 39.5).count, 12)
  }

  func testTheDayCardsArrow() {
    func col(_ stage: Int, ok: Int = 0, wrong: Int = 0) -> ItemTimeline.Column {
      var c = ItemTimeline.Column(day: "2026-10-01", stage: stage)
      c.meaning.ok = ok
      c.meaning.wrong = wrong
      return c
    }
    let layout = ItemTimeline.Layout(columns: [col(5), col(6, ok: 1), col(4, wrong: 1),
                                               col(4, ok: 2), col(4, ok: 1, wrong: 1), col(4)],
                                     passedAt: 0, t0: 0, t1: 0, capture: nil)
    XCTAssertEqual((0 ..< 6).map { ItemTimeline.change(layout, at: $0) },
                   [nil, .up, .down, .up, nil, nil],
                   "the first has none; held with none wrong is a pass; held otherwise, none")
  }

  func testTheColumnsHeightFollowsItsStage() {
    XCTAssertEqual(ItemTimeline.heightShare(stage: 1, byStage: true), 0.72, accuracy: 1e-9)
    XCTAssertEqual(ItemTimeline.heightShare(stage: 5, byStage: true), 0.86, accuracy: 1e-9)
    XCTAssertEqual(ItemTimeline.heightShare(stage: 9, byStage: true), 1, accuracy: 1e-9)
    XCTAssertEqual(ItemTimeline.heightShare(stage: 0, byStage: true), 0.72, accuracy: 1e-9,
                   "a lesson's column")
  }

  func testTheHeightsCanBeTurnedOff() {
    for stage in 0 ... 9 {
      XCTAssertEqual(ItemTimeline.heightShare(stage: stage, byStage: false), 1, "\(stage)")
    }
  }

  func testTheHeightsFollowTheSetting() {
    let was = CaptureSettings.timelineHeightByStage
    defer { CaptureSettings.timelineHeightByStage = was }
    CaptureSettings.timelineHeightByStage = true
    XCTAssertEqual(ItemTimeline.heightShare(stage: 1), 0.72, accuracy: 1e-9)
    CaptureSettings.timelineHeightByStage = false
    XCTAssertEqual(ItemTimeline.heightShare(stage: 1), 1)
  }
}
