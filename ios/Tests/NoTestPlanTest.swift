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

import WaniKaniAPI
import XCTest

/// FORK-ONLY. An app built with no tests (`TestPlan.none`): nothing hidden, locked or drawn at
/// random. And that an app with a plan still draws D26's halves exactly as before.
class NoTestPlanTest: XCTestCase {
  private var saved: TestPlan?
  private var stored = (false, false, "")
  private let day: TimeInterval = 24 * 3600
  /// Long past, so that nothing here can be read as a real item's half.
  private let missed = LeechRules.date(LeechRules.parseInstant("2020-02-02T12:00:00.000Z")!)

  override func setUp() {
    saved = TestPlan.current
    stored = (CaptureSettings.fallenStackStored, CaptureSettings.leechesStackStored,
              CaptureSettings.recoveryLockFrom)
    TestPlan.current = TestPlan.none
  }

  override func tearDown() {
    TestPlan.current = saved
    CaptureSettings.fallenStackStored = stored.0
    CaptureSettings.leechesStackStored = stored.1
    CaptureSettings.recoveryLockFrom = stored.2
  }

  /// A first fall, at Guru 2, to Apprentice 4.
  private func fall(_ id: Int64) -> Reinforcement.Review {
    Reinforcement.Review(subjectId: id, assignmentId: id + 1000, createdAt: missed, passed: true,
                         stageBefore: 6, passedAt: missed.addingTimeInterval(-60 * day),
                         availableAt: missed.addingTimeInterval(-3600), stageAfter: 4,
                         nextReviewAt: missed.addingTimeInterval(2 * day), meaningWrong: false,
                         readingWrong: true, at: missed)
  }

  // MARK: - What says there are no tests

  func testOnlyTheExactFileMeansNoTests() {
    XCTAssertEqual(TestPlan.parse(Data(#"{"format": "no_tests_v1"}"#.utf8)), TestPlan.none)
    for not in ["", "{}", "[]", "null", #"{"format": "test_plan_v1"}"#,
                #"{"format": "no_tests_v2"}"#, #"{"format": "no_tests_v1", "tests": {}}"#,
                #"{"format": "no_tests_v1", "note": "x"}"#] {
      XCTAssertNil(TestPlan.parse(Data(not.utf8)), "\(not) is unreadable, not no tests")
    }
    TestPlan.current = nil
    XCTAssertFalse(TestPlan.hasNoTests, "an unreadable plan is never no tests")
  }

  /// The made-up plan is one the app would accept, so it shows the format as it is.
  func testTheExamplePlanIsValid() throws {
    let plan = try PrivateFixtures.examplePlan()
    XCTAssertFalse(plan.isNone)
    XCTAssertEqual(Set(plan.tests.keys), ["round_7", "shaky_climb", "custody"])
  }

  // MARK: - Nothing hidden

  func testEverythingShowsAtOnce() throws {
    let today = "2020-01-01"
    XCTAssertTrue(HomeHealth.isOn(today: today, enabled: true))
    XCTAssertTrue(ReviewBoxes.isOn(today: today, enabled: true))
    XCTAssertTrue(ItemHistory.mayShow(browsing: false, today: today))
    XCTAssertFalse(CaptureSettings.leechThresholdLocked)
  }

  func testAFallNeverHidesAnItemsHealth() throws {
    let directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("no-plan-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
    let store = try XCTUnwrap(CaptureStore(databaseURL: directory
        .appendingPathComponent("c.sqlite"), deviceSeed: "test"))
    var a = TKMAssignment()
    a.subjectID = 1
    a.srsStageNumber = 1
    a.passedAt = 1_500_000_000
    let now = Date()
    a.availableAt = Int32(now.timeIntervalSince1970) + 3600
    XCTAssertFalse(HealthHold.healthHidden(subject: 1, assignment: a, store: store, now: now))
    HealthHold.record([a], store: store, now: now)
    XCTAssertTrue(store.syncedFalls.isEmpty, "falls are written down for the custody test alone")
    let logged = LoggedReview(at: now, day: CaptureStore.day(for: now), stageBefore: 5,
                              stageAfter: 1, passed: true, missed: true, isLesson: false)
    XCTAssertFalse(HealthHold.custodyHides(reviews: [logged], syncedFalls: [now], stage: 1,
                                           now: now))
    XCTAssertFalse(HealthHold.awaitsGuru2(reviews: [logged], syncedFalls: [now], stage: 1))
  }

  // MARK: - Nothing locked

  func testEverySwitchIsTheOwnersAndRecoveryIsOff() {
    // Even with a lock left over from an app that had tests.
    for lock in ["", "2020-01-01"] {
      CaptureSettings.recoveryLockFrom = lock
      XCTAssertNil(TestPlan.lockReason(\.fallen, today: "2020-01-02"))
      XCTAssertNil(TestPlan.lockReason(\.leeches, today: "2020-01-02"))
      for on in [true, false] {
        CaptureSettings.fallenStackOn = on
        CaptureSettings.leechesStackOn = on
        XCTAssertEqual(CaptureSettings.fallenStackOn, on)
        XCTAssertEqual(CaptureSettings.leechesStackOn, on)
      }
      XCTAssertFalse(CaptureSettings.recoveryLocked)
      for placement in CaptureSettings.RecoveryPlacement.allCases {
        XCTAssertEqual(CaptureSettings.placement(stored: placement, lockFrom: lock,
                                                 today: "2020-01-02"), .off)
      }
    }
  }

  // MARK: - Nothing drawn at random

  func testEveryFirstFallGetsItsPractice() throws {
    for id in Int64(1) ... 64 {
      let decision = try XCTUnwrap(Reinforcement.decide(fall(id)))
      XCTAssertEqual(decision.track, .firstFailure)
      XCTAssertNil(decision.holdout, "no draw")
      XCTAssertTrue(decision.makesPlan)
      XCTAssertEqual(decision.window,
                     LeechRules.reinforcementWindow(missAt: missed,
                                                    nextReviewAt: missed
                                                      .addingTimeInterval(2 * day), landed: 4))
    }
  }

  /// D26's halves with a plan, as they were before an app could have none. The expected string is
  /// from a separate Python script (hashlib) over made-up ids on a day long past, 1 for practice.
  func testWithAPlanTheHalvesAreExactlyAsBefore() throws {
    let expected = """
    1011001001011011111000110010111111100111001011110000100001000010
    """
    var plans = try [PrivateFixtures.examplePlan(), nil] // nil: a plan that can't be read
    // The running tests' own plan, where it is there to test.
    if let own = try? PrivateFixtures.plan() { plans.append(own) }
    for plan in plans {
      TestPlan.current = plan
      var got = ""
      for id in Int64(1) ... 64 {
        let decision = try XCTUnwrap(Reinforcement.decide(fall(id)))
        let holdout = try XCTUnwrap(decision.holdout, "always drawn")
        XCTAssertEqual(holdout, LeechRules.holdoutArm(subjectId: Int(id), missAt: missed))
        XCTAssertEqual(decision.makesPlan, holdout.arm == .reinforce)
        XCTAssertEqual(decision.window != nil, holdout.arm == .reinforce)
        got += holdout.arm == .reinforce ? "1" : "0"
      }
      XCTAssertEqual(got, expected)
    }
  }

  // MARK: - Labels

  /// How many of 500 wrong readings, with made-up ids, the summary's rule leaves unlabelled.
  private func unlabelled() -> Int {
    (0 ..< 500).filter { n in
      let id = UUID(uuid: (UInt8(n % 250), UInt8(n / 250), 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0,
                           0))
      return !(CaptureSettings.showSystemLabels || !ShownLabel.isInUnlabelledSample(id))
    }.count
  }

  /// Runs `body` as a fresh install, with nothing chosen on "Label every mistake": under a key of
  /// its own, because a simulator can hold a value for the real one that can't be removed from
  /// here.
  private func withLabelsUnset(_ body: () throws -> Void) rethrows {
    let key = CaptureSettings.showSystemLabelsKey
    CaptureSettings.showSystemLabelsKey = "test-labels-\(UUID().uuidString)"
    defer {
      UserDefaults.standard.removeObject(forKey: CaptureSettings.showSystemLabelsKey)
      CaptureSettings.showSystemLabelsKey = key
    }
    try body()
  }

  func testTheSettingKeepsItsStoredName() {
    XCTAssertEqual(CaptureSettings.showSystemLabelsKey, "captureShowSystemLabels")
  }

  func testWithNoTestsEveryMistakeIsLabelledUntilTurnedOff() {
    withLabelsUnset {
      XCTAssertTrue(CaptureSettings.showSystemLabels)
      XCTAssertEqual(unlabelled(), 0)
      CaptureSettings.showSystemLabels = false
      XCTAssertFalse(CaptureSettings.showSystemLabels, "the owner's choice stays")
      XCTAssertEqual(unlabelled(), 100)
    }
  }

  func testWithAPlanOneInFiveIsStillLeftUnlabelled() throws {
    var plans = try [PrivateFixtures.examplePlan(), nil] // nil: a plan that can't be read
    if let own = try? PrivateFixtures.plan() { plans.append(own) }
    for plan in plans {
      TestPlan.current = plan
      withLabelsUnset {
        XCTAssertFalse(CaptureSettings.showSystemLabels)
        XCTAssertEqual(unlabelled(), 100)
        CaptureSettings.showSystemLabels = true
        XCTAssertEqual(unlabelled(), 0)
      }
    }
  }
}
