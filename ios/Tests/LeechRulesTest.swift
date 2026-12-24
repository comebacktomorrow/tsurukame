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

// FORK-ONLY. Build step F1 (japanese-apps docs/CUSTODY-STACKS-QUESTIONS.md): LeechRules held to
// the sink's hand-written vectors, every case of every array. Fixtures/leech-rules.json is a
// byte-identical copy of practice-sink's test/fixtures/leech-rules.json (Fixtures/LEECH-RULES.md),
// the same file src/leechrules.js runs in test/leechrules.test.js.
class LeechRulesTest: XCTestCase {
  /// practice-sink `main` at `a44771a` (the file last changed there in `e87194a`,
  /// practice-sink#55).
  private static let sinkSHA256 = "ee54540e9f2474a5c4bb8df433d139a0d7b6b8de6298fd3591eba00e1f95c898"

  private static let fixture = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .appendingPathComponent("Fixtures/leech-rules.json")

  private static let arrays = ["landing", "trough", "window", "holdout", "custody_trigger",
                               "custody_clock", "custody_lapse", "miss_track", "leech_membership",
                               "leech_seed", "stack"]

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

  private func int(_ v: Any?, _ why: String) throws -> Int {
    try XCTUnwrap(v as? Int, "\(why): not an integer")
  }

  private func bool(_ v: Any?, _ why: String) throws -> Bool {
    try XCTUnwrap(v as? Bool, "\(why): not a boolean")
  }

  private func string(_ v: Any?, _ why: String) throws -> String {
    try XCTUnwrap(v as? String, "\(why): not a string")
  }

  private func optionalInt(_ v: Any?) -> Int? { v is NSNull ? nil : v as? Int }
  private func optionalDouble(_ v: Any?) -> Double? { v is NSNull ? nil : v as? Double }
  private func optionalString(_ v: Any?) -> String? { v is NSNull ? nil : v as? String }

  private func iso(_ millis: LeechRules.Millis?) -> String? { millis.map(LeechRules.isoString) }

  private func review(_ r: [String: Any], _ why: String) throws -> LeechRules.Review {
    try LeechRules.Review(passed: bool(r["passed"], why),
                          stageBefore: int(r["stage_before"], why),
                          stageAfter: int(r["stage_after"], why),
                          correct: bool(r["correct"], why))
  }

  // MARK: - The file itself

  func testTheCopyIsTheSinksMain() throws {
    let data = try Data(contentsOf: Self.fixture)
    let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(hex, Self.sinkSHA256, "Fixtures/leech-rules.json is not practice-sink main's")
  }

  /// Fails when the sink is checked out beside this repository and its copy differs from ours.
  func testTheCopyMatchesTheSinkCheckedOutBeside() throws {
    let sink = Self.fixture
      .deletingLastPathComponent() // Fixtures
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // ios
      .deletingLastPathComponent() // the repository
      .deletingLastPathComponent() // Japanese Apps/tsurukame
      .deletingLastPathComponent() // Japanese Apps
      .appendingPathComponent("practice-sink/test/fixtures/leech-rules.json")
    guard FileManager.default.fileExists(atPath: sink.path) else {
      throw XCTSkip("practice-sink is not checked out beside this repository")
    }
    XCTAssertEqual(try Data(contentsOf: Self.fixture), try Data(contentsOf: sink),
                   "leech-rules.json has drifted from the sink's checkout; copy it again, unchanged")
  }

  /// A new array in the vectors must be run here before this passes.
  func testEveryArrayIsRun() throws {
    let keys = try Set(vectors().keys)
    XCTAssertEqual(keys, Set(Self.arrays + ["rules_version", "about", "parameters"]))
  }

  func testTheVectorsAreForThisVersion() throws {
    XCTAssertEqual(try vectors()["rules_version"] as? String, LeechRules.rulesVersion)
    XCTAssertEqual(LeechRules.rulesVersion, "leech_rules_v1")
  }

  func testTheParametersAreTheConstants() throws {
    let p = try XCTUnwrap(vectors()["parameters"] as? [String: Any])
    XCTAssertEqual(Set(p.keys), ["window_share", "window_close", "holdout_salt", "custody"])

    let share = try XCTUnwrap(p["window_share"] as? [String: Double])
    let swiftShare = Dictionary(uniqueKeysWithValues: LeechRules.windowShare.map {
      (String($0.key), $0.value)
    })
    XCTAssertEqual(share, swiftShare)

    XCTAssertEqual(p["window_close"] as? Double, LeechRules.windowClose)
    XCTAssertEqual(p["holdout_salt"] as? String, LeechRules.holdoutSalt)

    let custody = try XCTUnwrap(p["custody"] as? [String: Int])
    XCTAssertEqual(custody, ["sessions": LeechRules.Custody.sessions,
                             "min_gap_days": LeechRules.Custody.minGapDays,
                             "release_after_days": LeechRules.Custody.releaseAfterDays,
                             "lapse_session_days": LeechRules.Custody.lapseSessionDays])
  }

  // MARK: - Every array

  func testLanding() throws {
    for c in try cases("landing") {
      let why = try string(c["why"], "landing")
      XCTAssertEqual(try LeechRules.landingStage(stageBefore: int(c["stage_before"], why),
                                                 wrong: int(c["wrong"], why)),
                     try int(c["landed"], why), why)
    }
  }

  func testTrough() throws {
    for c in try cases("trough") {
      let why = try string(c["why"], "trough")
      let reviews = try XCTUnwrap(c["reviews"] as? [[String: Any]], why)
      let expected = try XCTUnwrap(c["failures"] as? [Any], why).map(optionalInt)
      XCTAssertEqual(reviews.count, expected.count, why)
      var state = LeechRules.TroughState()
      var failures: [Int?] = []
      for r in reviews {
        let step = try LeechRules.troughStep(state, review(r, why))
        state = step.state
        failures.append(step.failure)
      }
      XCTAssertEqual(failures, expected, why)
      let final = try XCTUnwrap(c["final"] as? [String: Any], why)
      XCTAssertEqual(state, try LeechRules.TroughState(inTrough: bool(final["in_trough"], why),
                                                       failures: int(final["failures"], why)), why)
    }
  }

  func testWindow() throws {
    for c in try cases("window") {
      let why = try string(c["why"], "window")
      let input = try XCTUnwrap(c["input"] as? [String: Any], why)
      let missAt = try string(input["miss_at"], why)
      let nextAt = try string(input["next_review_at"], why)
      let landed = try int(input["landed"], why)
      let window = LeechRules.reinforcementWindow(missAt: missAt, nextReviewAt: nextAt,
                                                  landed: landed)
      if c.keys.contains("window") {
        XCTAssertTrue(c["window"] is NSNull, why)
        XCTAssertNil(window, why)
        continue
      }
      let w = try XCTUnwrap(window, why)
      XCTAssertEqual(w.share, c["share"] as? Double, why)
      XCTAssertEqual(LeechRules.isoString(w.opensAt), try string(c["opens_at"], why), why)
      XCTAssertEqual(LeechRules.isoString(w.closesAt), try string(c["closes_at"], why), why)
      // The Date overload, from the instant as a capture line records it, gives the same window.
      let fromDates = try LeechRules
        .reinforcementWindow(missAt: LeechRules.date(XCTUnwrap(LeechRules.parseInstant(missAt))),
                             nextReviewAt: LeechRules
                               .date(XCTUnwrap(LeechRules
                                   .parseInstant(nextAt))),
                             landed: landed)
      XCTAssertEqual(fromDates, w, why)
    }
  }

  func testHoldout() throws {
    var arms = Set<LeechRules.Arm>()
    for c in try cases("holdout") {
      let why = try string(c["why"], "holdout")
      let input = try XCTUnwrap(c["input"] as? [String: Any], why)
      let subjectId = try int(input["subject_id"], why)
      let missAt = try string(input["miss_at"], why)
      let h = try XCTUnwrap(LeechRules.holdoutArm(subjectId: subjectId, missAt: missAt), why)
      XCTAssertEqual(h.day, try string(c["day"], why), why)
      XCTAssertEqual(Int(h.byte), try int(c["byte"], why), why)
      XCTAssertEqual(h.arm.rawValue, try string(c["arm"], why), why)
      arms.insert(h.arm)
      let fromDate = try LeechRules.holdoutArm(subjectId: subjectId,
                                               missAt: LeechRules
                                                 .date(XCTUnwrap(LeechRules.parseInstant(missAt))))
      XCTAssertEqual(fromDate, h, why)
    }
    XCTAssertEqual(arms, [.reinforce, .none], "both arms are present in the vectors")
  }

  func testCustodyTrigger() throws {
    for c in try cases("custody_trigger") {
      let why = try string(c["why"], "custody_trigger")
      let input = try XCTUnwrap(c["input"] as? [String: Any], why)
      XCTAssertEqual(try LeechRules.custodyTrigger(passed: bool(input["passed"], why),
                                                   correct: bool(input["correct"], why),
                                                   stageAfter: int(input["stage_after"], why)),
                     try bool(c["trigger"], why), why)
    }
  }

  func testCustodyClock() throws {
    for c in try cases("custody_clock") {
      let why = try string(c["why"], "custody_clock")
      let input = try XCTUnwrap(c["input"] as? [String: Any], why)
      let enteredAt = try string(input["entered_at"], why)
      let sessions = try XCTUnwrap(input["sessions"] as? [String], why)
      let clock = try XCTUnwrap(LeechRules.custodyClock(enteredAt: enteredAt, sessions: sessions),
                                why)
      XCTAssertEqual(iso(clock.nextSessionFrom), optionalString(c["next_session_from"]), why)
      XCTAssertEqual(iso(clock.releaseAt), optionalString(c["release_at"]), why)
      let fromDates = try LeechRules
        .custodyClock(enteredAt: LeechRules.date(XCTUnwrap(LeechRules.parseInstant(enteredAt))),
                      sessions: sessions
                        .map {
                          try LeechRules
                            .date(XCTUnwrap(LeechRules.parseInstant($0)))
                        })
      XCTAssertEqual(fromDates, clock, why)
    }
  }

  func testCustodyLapse() throws {
    for c in try cases("custody_lapse") {
      let why = try string(c["why"], "custody_lapse")
      let input = try XCTUnwrap(c["input"] as? [String: Any], why)
      let lapse = try LeechRules.custodyLapse(lastWorkedDay: string(input["last_worked_day"], why),
                                              sessionDays: XCTUnwrap(input["session_days"] as? [String],
                                                                     why))
      XCTAssertEqual(lapse.idleSessionDays, try int(c["idle_session_days"], why), why)
      XCTAssertEqual(lapse.lapsed, try bool(c["lapsed"], why), why)
    }
  }

  func testMissTrack() throws {
    for c in try cases("miss_track") {
      let why = try string(c["why"], "miss_track")
      let reviews = try XCTUnwrap(c["reviews"] as? [[String: Any]], why)
      let tracks = try XCTUnwrap(c["tracks"] as? [Any], why).map(optionalString)
      let failures = try XCTUnwrap(c["failures"] as? [Any], why).map(optionalInt)
      XCTAssertEqual(reviews.count, tracks.count, why)
      XCTAssertEqual(reviews.count, failures.count, why)
      var state = LeechRules.TroughState()
      var gotTracks: [String?] = []
      var gotFailures: [Int?] = []
      for r in reviews {
        let step = try LeechRules.missTrack(state, review(r, why))
        state = step.state
        gotTracks.append(step.track?.rawValue)
        gotFailures.append(step.failure)
      }
      XCTAssertEqual(gotTracks, tracks, why)
      XCTAssertEqual(gotFailures, failures, why)
    }
  }

  func testLeechMembership() throws {
    for c in try cases("leech_membership") {
      let why = try string(c["why"], "leech_membership")
      let reviews = try XCTUnwrap(c["reviews"] as? [[String: Any]], why)
      let expected = try XCTUnwrap(c["member"] as? [Bool], why)
      XCTAssertEqual(reviews.count, expected.count, why)
      var member = false
      var got: [Bool] = []
      for r in reviews {
        member = try LeechRules.leechStep(member: member,
                                          stageBefore: int(r["stage_before"], why),
                                          stageAfter: int(r["stage_after"], why),
                                          enhanced: optionalDouble(r["enhanced"]))
        got.append(member)
      }
      XCTAssertEqual(got, expected, why)
    }
  }

  func testLeechSeed() throws {
    for c in try cases("leech_seed") {
      let why = try string(c["why"], "leech_seed")
      let input = try XCTUnwrap(c["input"] as? [String: Any], why)
      XCTAssertEqual(try LeechRules.leechSeed(stage: int(input["stage"], why),
                                              passed: bool(input["passed"], why),
                                              enhanced: optionalDouble(input["enhanced"])),
                     try bool(c["member"], why), why)
    }
  }

  func testStack() throws {
    for c in try cases("stack") {
      let why = try string(c["why"], "stack")
      let input = try XCTUnwrap(c["input"] as? [String: Any], why)
      let stack = try LeechRules.stackOf(passed: bool(input["passed"], why),
                                         stage: int(input["stage"], why),
                                         leechMember: bool(input["leech_member"], why),
                                         fallenOn: bool(input["fallen_on"], why),
                                         leechesOn: bool(input["leeches_on"], why))
      XCTAssertEqual(stack.rawValue, try string(c["stack"], why), why)
    }
    // With every switch off, everything is in Reviews: today's single queue.
    for stage in 1 ... 9 {
      for passed in [false, true] {
        for member in [false, true] {
          XCTAssertEqual(LeechRules.stackOf(passed: passed, stage: stage, leechMember: member,
                                            fallenOn: false, leechesOn: false), .reviews)
        }
      }
    }
  }

  // MARK: - The instants, against JS Date (cases worked in node)

  func testInstantsReadAndWriteAsJSDoes() {
    let cases: [(String, LeechRules.Millis?)] = [
      ("2026-11-20T09:00:00.000Z", 1_795_165_200_000),
      ("2026-11-20T09:00:00Z", 1_795_165_200_000),
      ("2026-11-20T09:00Z", 1_795_165_200_000),
      ("2026-11-20t09:00:00.000z", 1_795_165_200_000),
      ("+002026-11-20T09:00:00.000Z", 1_795_165_200_000),
      ("2026-11-20T19:00:00.000+10:00", 1_795_165_200_000),
      ("2026-11-20T09:00:00.000+1000", 1_795_129_200_000),
      ("2026-11-20T09:00:00.1239Z", 1_795_165_200_123),
      ("2026-11-20T24:00:00.000Z", 1_795_219_200_000),
      ("2026-11-20", 1_795_132_800_000),
      ("2026-11", 1_793_491_200_000),
      ("2026", 1_767_225_600_000),
      ("2024-02-29T00:00:00.000Z", 1_709_164_800_000),
      ("2026-02-29T00:00:00.000Z", 1_772_323_200_000), // V8 rolls it to 1 March
      ("2026-04-31T00:00:00.000Z", 1_777_593_600_000),
      ("1969-12-31T23:59:59.999Z", -1),
      ("2026-11-20T09:00:00", nil), // local time in JS: never written by the capture
      ("2026-02-32T00:00:00.000Z", nil),
      ("2026-02-00T00:00:00.000Z", nil),
      ("2026-11-20T24:00:01.000Z", nil),
      ("2026-11-20T09:60:00.000Z", nil),
      ("2026-11-20T09:00:60.000Z", nil),
      ("2026-11-20T09:00:00.Z", nil),
      ("2026-11-20T09:00:00.000+24:00", nil),
      ("-000000-01-01T00:00:00.000Z", nil),
      ("not a date", nil),
    ]
    for (text, millis) in cases {
      XCTAssertEqual(LeechRules.parseInstant(text), millis, text)
    }
    XCTAssertEqual(LeechRules.isoString(1_795_165_200_123), "2026-11-20T09:00:00.123Z")
    XCTAssertEqual(LeechRules.isoString(-1), "1969-12-31T23:59:59.999Z")
    XCTAssertEqual(LeechRules.isoString(253_402_300_800_000), "+010000-01-01T00:00:00.000Z")
  }

  func testRoundingIsJSMathRound() {
    XCTAssertEqual(LeechRules.jsRound(2.5), 3)
    XCTAssertEqual(LeechRules.jsRound(-2.5), -2)
    XCTAssertEqual(LeechRules.jsRound(2.4999), 2)
    XCTAssertEqual(LeechRules.jsRound(0.49999999999999994), 0)
  }

  func testUnparsableInstantsGiveNoAnswer() {
    XCTAssertNil(LeechRules.reinforcementWindow(missAt: "nope", nextReviewAt:
      "2026-11-20T09:00:00.000Z", landed: 1))
    XCTAssertNil(LeechRules.holdoutArm(subjectId: 1, missAt: "nope"))
    XCTAssertNil(LeechRules.custodyClock(enteredAt: "nope"))
  }
}
