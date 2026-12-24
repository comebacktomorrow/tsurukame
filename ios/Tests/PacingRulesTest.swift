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

// FORK-ONLY. Lessons recommended today (D67): PacingRules held to the sink's hand-written
// vectors, every case of every array. Fixtures/pacing-rules.json is a byte-identical copy of
// practice-sink's test/fixtures/pacing-rules.json (Fixtures/PACING-RULES.md), the same file
// src/pacingrules.js runs in test/pacingrules.test.js.
class PacingRulesTest: XCTestCase {
  /// practice-sink#64 at `b3e9d6f`.
  private static let sinkSHA256 = "35b886c0038159c446b070ed52694a704b3fb4b9d468a7f3db1262c57c2556c9"

  private static let fixture = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .appendingPathComponent("Fixtures/pacing-rules.json")

  private static let arrays = ["rates", "forecast", "solve", "fixed", "headline"]
  private static let eps = 1e-9

  private func vectors() throws -> [String: Any] {
    let data = try Data(contentsOf: Self.fixture)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  private func cases(_ name: String) throws -> [[String: Any]] {
    let list = try XCTUnwrap(vectors()[name] as? [[String: Any]], name)
    XCTAssertFalse(list.isEmpty, "\(name) has no cases")
    return list
  }

  // MARK: - JSON helpers (null is NSNull)

  private func millis(_ v: Any?) -> PacingRules.Millis? {
    v is NSNull ? nil : (v as? NSNumber)?.int64Value
  }

  private func int(_ v: Any?) -> Int? { v is NSNull ? nil : (v as? NSNumber)?.intValue }
  private func double(_ v: Any?) -> Double? { v is NSNull ? nil : (v as? NSNumber)?.doubleValue }

  private func histogram(_ v: Any?) throws -> PacingRules.Histogram {
    let pairs = try XCTUnwrap(v as? [[NSNumber]])
    return pairs.map { ($0[0].intValue, $0[1].doubleValue) }
  }

  private func rates(_ v: Any?) throws -> [Int: [String: Double]] {
    let rows = try XCTUnwrap(v as? [String: [String: NSNumber]])
    var out = [Int: [String: Double]]()
    for (s, row) in rows { out[Int(s)!] = row.mapValues { $0.doubleValue } }
    return out
  }

  private func input(_ c: [String: Any]) throws -> PacingRules.Input {
    let delays = try XCTUnwrap(c["delays"] as? [String: Any])
    let items = try XCTUnwrap(c["items"] as? [[String: Any]]).map {
      PacingRules.Item(stage: int($0["stage"])!, due: millis($0["due"])!,
                       group: $0["group"] as! String)
    }
    return try PacingRules.Input(now: XCTUnwrap(millis(c["now"])),
                                 nextMidnight: XCTUnwrap(millis(c["next_midnight"])),
                                 days: XCTUnwrap(int(c["days"])), items: items,
                                 lessonsNow: double(c["lessons_now"]) ?? 0,
                                 lessonsPerDay: double(c["lessons_per_day"]) ?? 0,
                                 rates: rates(c["rates"]),
                                 delays: PacingRules
                                   .Delays(apprentice: histogram(delays["apprentice"]),
                                           guruUp: histogram(delays["guru_up"])),
                                 lessonHourUTC: int(c["lesson_hour_utc"]),
                                 custodyFrom: millis(c["custody_from"]),
                                 sessions: (c["sessions"] as? [NSNumber])?
                                   .map { $0.int64Value } ?? [])
  }

  private func assertClose(_ actual: [Double], _ expected: Any?, _ why: String) throws {
    let e = try XCTUnwrap(expected as? [NSNumber], why).map { $0.doubleValue }
    XCTAssertEqual(actual.count, e.count, "\(why): length")
    for (i, (a, x)) in zip(actual, e).enumerated() {
      XCTAssertEqual(a, x, accuracy: Self.eps, "\(why)[\(i)]")
    }
  }

  private func assertClose(_ actual: PacingRules.Histogram, _ expected: Any?,
                           _ why: String) throws {
    let e = try histogram(expected)
    XCTAssertEqual(actual.map { $0.0 }, e.map { $0.0 }, "\(why): bins")
    for (a, x) in zip(actual, e) { XCTAssertEqual(a.1, x.1, accuracy: Self.eps, why) }
  }

  // MARK: - The file itself

  func testTheCopyIsTheSinks() throws {
    let data = try Data(contentsOf: Self.fixture)
    let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(hex, Self.sinkSHA256, "Fixtures/pacing-rules.json is not the sink's")
  }

  /// Fails when the sink is checked out beside this repository with the file and its copy differs.
  func testTheCopyMatchesTheSinkCheckedOutBeside() throws {
    let sink = Self.fixture
      .deletingLastPathComponent() // Fixtures
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // ios
      .deletingLastPathComponent() // the repository
      .deletingLastPathComponent() // Japanese Apps/tsurukame
      .deletingLastPathComponent() // Japanese Apps
      .appendingPathComponent("practice-sink/test/fixtures/pacing-rules.json")
    guard FileManager.default.fileExists(atPath: sink.path) else {
      throw XCTSkip("practice-sink with the pacing rules is not checked out beside this repository")
    }
    XCTAssertEqual(try Data(contentsOf: Self.fixture), try Data(contentsOf: sink),
                   "pacing-rules.json has drifted from the sink's checkout; copy it again, unchanged")
  }

  func testEveryArrayIsRun() throws {
    XCTAssertEqual(try Set(vectors().keys),
                   Set(Self.arrays + ["rules_version", "about", "parameters"]))
  }

  func testTheParametersAreTheConstants() throws {
    let v = try vectors()
    XCTAssertEqual(v["rules_version"] as? String, PacingRules.rulesVersion)
    let p = try XCTUnwrap(v["parameters"] as? [String: Any])
    XCTAssertEqual(p["rules_version"] as? String, PacingRules.rulesVersion)
    let iv = try XCTUnwrap(p["interval_hours"] as? [String: Int])
    XCTAssertEqual(iv, Dictionary(uniqueKeysWithValues: PacingRules.intervalHours.map {
      (String($0.key), $0.value)
    }))
    XCTAssertEqual(int(p["rates_window_days"]), PacingRules.ratesWindowDays)
    XCTAssertEqual(double(p["pseudo_reviews"]), PacingRules.pseudoReviews)
    XCTAssertEqual(int(p["delay_cap_hours"]), PacingRules.delayCapHours)
    XCTAssertEqual(int(p["thin_log_reviews"]), PacingRules.thinLogReviews)
    XCTAssertEqual(double(p["leech_score"]), PacingRules.leechScore)
    XCTAssertEqual(int(p["default_days"]), PacingRules.defaultDays)
    XCTAssertEqual(int(p["review_average_days"]), PacingRules.reviewAverageDays)
    XCTAssertEqual(double(p["custody_share"]), PacingRules.custodyShare)
    XCTAssertEqual(p["custody_session_hours"] as? [Int], PacingRules.custodySessionHours)
    XCTAssertEqual(Set(p.keys).count, 11)
  }

  // MARK: - The arrays

  func testRates() throws {
    for c in try cases("rates") {
      let name = c["name"] as! String
      let i = try XCTUnwrap(c["input"] as? [String: Any])
      let reviews = try XCTUnwrap(i["reviews"] as? [[String: Any]]).map {
        PacingRules.Review(at: millis($0["at"])!, stageBefore: int($0["stage_before"]),
                           stageAfter: int($0["stage_after"])!, passedAt: millis($0["passed_at"]),
                           leech: $0["leech"] as! Bool, dueBefore: millis($0["due_before"]))
      }
      let lessons = try XCTUnwrap(i["lessons"] as? [NSNumber]).map { $0.int64Value }
      let r = PacingRules.rates(now: millis(i["now"])!, reviews: reviews, lessons: lessons)
      let e = try XCTUnwrap(c["expected"] as? [String: Any])
      let er = try rates(e["rates"])
      for s in 1 ... 8 {
        for g in PacingRules.groups {
          XCTAssertEqual(r.rates[s]?[g] ?? -1, er[s]![g]!, accuracy: Self.eps, "\(name) \(s) \(g)")
        }
      }
      let ed = try XCTUnwrap(e["delays"] as? [String: Any])
      try assertClose(r.delays.apprentice, ed["apprentice"], "\(name) apprentice delays")
      try assertClose(r.delays.guruUp, ed["guru_up"], "\(name) guru delays")
      XCTAssertEqual(r.lessonHourUTC, int(e["lesson_hour_utc"]), name)
      XCTAssertEqual(r.reviewsInWindow, int(e["reviews_in_window"]), name)
      XCTAssertEqual(r.thin, e["thin"] as? Bool, name)
    }
  }

  func testForecast() throws {
    for c in try cases("forecast") {
      let name = c["name"] as! String
      let f = try PacingRules.forecast(input(XCTUnwrap(c["input"] as? [String: Any])))
      let e = try XCTUnwrap(c["expected"] as? [String: Any])
      try assertClose(f.apprentice, e["apprentice"], "\(name) apprentice")
      try assertClose(f.reviews, e["reviews"], "\(name) reviews")
    }
  }

  func testSolve() throws {
    for c in try cases("solve") {
      let name = c["name"] as! String
      let i = try XCTUnwrap(c["input"] as? [String: Any])
      let p = try PacingRules.solve(input(i), apprenticeLimit: int(i["apprentice_limit"]),
                                    reviewTarget: int(i["review_target"]),
                                    done: int(i["done"]) ?? 0)
      let e = try XCTUnwrap(c["expected"] as? [String: Any])
      XCTAssertEqual(p.n, int(e["n"]), "\(name) n")
      XCTAssertEqual(p.pApprentice, int(e["p_apprentice"]), "\(name) p_apprentice")
      XCTAssertEqual(p.pReviews, int(e["p_reviews"]), "\(name) p_reviews")
      XCTAssertEqual(p.binding, e["binding"] as? String, "\(name) binding")
      XCTAssertEqual(p.bindingDay, int(e["binding_day"]), "\(name) binding_day")
      XCTAssertEqual(p.days, int(e["days"]), "\(name) days")
    }
  }

  func testFixed() throws {
    for c in try cases("fixed") {
      let stored = (c["stored"] as? [String: Any])
        .map { (day: $0["day"] as! String, n: int($0["n"])!) }
      XCTAssertEqual(PacingRules.fixedToday(stored: stored, day: c["day"] as! String,
                                            computed: int(c["computed"])),
                     int(c["expected"]), c["name"] as? String ?? "")
    }
  }

  func testHeadline() throws {
    for c in try cases("headline") {
      let i = try XCTUnwrap(c["input"] as? [String: Any])
      let h = PacingRules.headline(n: int(i["n"]), done: int(i["done"])!,
                                   unlocked: int(i["unlocked"])!, apprentice: int(i["apprentice"])!,
                                   apprenticeLimit: int(i["apprentice_limit"]))
      let e = try XCTUnwrap(c["expected"] as? [String: Any])
      XCTAssertEqual(h.kind, e["kind"] as? String, c["name"] as? String ?? "")
      XCTAssertEqual(h.number, int(e["number"]), c["name"] as? String ?? "")
    }
  }

  // MARK: - The card's words

  func testTheCardSaysWhatTheMockUpSays() {
    func card(_ h: PacingRules.Headline, ready: Int = 10) -> LessonPacing.Card {
      LessonPacing.Card(headline: h, ready: ready, apprenticeLimit: 75)
    }
    XCTAssertEqual(card(.today(6)).caption, "LESSONS · 10")
    XCTAssertEqual([card(.today(6)).big, card(.today(6)).detail], ["6", "today"])
    XCTAssertEqual([card(.remain(4)).big, card(.remain(4)).detail], ["4", "remain"])
    XCTAssertEqual(card(.done).big, "Done")
    XCTAssertNil(card(.done).detail)
    XCTAssertFalse(card(.done).startProminent)
    XCTAssertEqual([card(.limit(apprentice: 75)).big, card(.limit(apprentice: 75)).detail],
                   ["Limit", "75 / 75"])
    XCTAssertFalse(card(.limit(apprentice: 75)).showsButtons)
    XCTAssertEqual([card(.zero).big, card(.zero).detail], ["0", "today"])
    XCTAssertEqual(card(.zero).accessibilityLabel,
                   "Lessons: no lessons recommended today, 10 ready")
    XCTAssertEqual(card(.ready, ready: 0).caption, "LESSONS")
    XCTAssertEqual([card(.ready, ready: 0).big, card(.ready, ready: 0).detail], ["0", "ready"])
    XCTAssertFalse(card(.ready, ready: 0).buttonsEnabled)
  }

  func testTheFallbackFeedParses() throws {
    let body = """
    {"version":"pacing_rules_v1","computed_at":"2026-12-22T00:30:00.000Z","window_days":90,
     "rates":{"1":{"new":0.9,"leech":0.6,"other":0.8},"2":{"new":0.9,"leech":0.6,"other":0.8},
              "3":{"new":0.9,"leech":0.6,"other":0.8},"4":{"new":0.9,"leech":0.6,"other":0.8},
              "5":{"new":0.9,"leech":0.6,"other":0.8},"6":{"new":0.9,"leech":0.6,"other":0.8},
              "7":{"new":0.9,"leech":0.6,"other":0.8},"8":{"new":0.9,"leech":0.6,"other":0.8}},
     "delays":{"apprentice":[[0,0.5],[3,0.5]],"guru_up":[[1,1]]},
     "lesson_hour_utc":4,"reviews_in_window":1200}
    """
    let r = try XCTUnwrap(PacingFallback.parse(Data(body.utf8)))
    XCTAssertEqual(r.rates[3]?["leech"], 0.6)
    XCTAssertEqual(r.delays.apprentice.map { $0.0 }, [0, 3])
    XCTAssertEqual(r.lessonHourUTC, 4)
    XCTAssertNil(PacingFallback.parse(Data(body.replacingOccurrences(of: "pacing_rules_v1",
                                                                     with: "pacing_rules_v2")
        .utf8)))
  }
}
