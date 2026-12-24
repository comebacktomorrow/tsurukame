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

/// The test plan (TestPlan.swift): that it holds the dates the tests registered, what it locks on
/// each side of them, what happens without it, and that the Tests page gives nothing away.
class TestPlanTest: XCTestCase {
  private var saved: TestPlan?
  private var stored = (false, false, CaptureSettings.recoveryLockFrom)
  private let custody = "2027-01-11"

  override func setUpWithError() throws {
    saved = TestPlan.current
    stored = (CaptureSettings.fallenStackStored, CaptureSettings.leechesStackStored,
              CaptureSettings.recoveryLockFrom)
    // An app built with no tests has no plan of its own to look at.
    if TestPlan.hasNoTests { TestPlan.current = try PrivateFixtures.plan() }
  }

  override func tearDown() {
    TestPlan.current = saved
    CaptureSettings.fallenStackStored = stored.0
    CaptureSettings.leechesStackStored = stored.1
    CaptureSettings.recoveryLockFrom = stored.2
  }

  /// The plan with one thing changed.
  private func parsed(_ change: (inout [String: Any]) -> Void) throws -> TestPlan? {
    var json = try XCTUnwrap(JSONSerialization
      .jsonObject(with: PrivateFixtures.data("test-plan.json")) as? [String: Any])
    change(&json)
    return try TestPlan.parse(JSONSerialization.data(withJSONObject: json))
  }

  // MARK: - The plan

  func testTheAppHasThePlanAndItsDatesAreTheRegisteredOnes() throws {
    let plan = try XCTUnwrap(TestPlan.current, "in the app's bundle")
    XCTAssertEqual(plan, try PrivateFixtures.plan())
    XCTAssertEqual(HealthHold.custodyFrom, "2027-01-11")
    XCTAssertEqual(HealthHold.custodyFloor, 10 * 7 * 24 * 3600)
    XCTAssertEqual(HealthHold.shakyClimbLastDay, "2027-01-31")
    XCTAssertEqual(LeechRules.isoString(LeechRules.millis(HealthHold.shakyClimbCut)),
                   "2026-11-20T04:07:13.000Z")
    XCTAssertEqual(HomeHealth.firstDay, "2027-01-11")
    XCTAssertEqual(ReviewBoxes.firstDay, "2027-02-01")
    XCTAssertEqual(ItemHistory.everywhereFrom, "2027-02-01")
    XCTAssertTrue(CaptureSettings.leechThresholdLocked)
    XCTAssertEqual(plan.tests["round_7"]?.to, "2027-01-10")
  }

  func testAPlanWithAnythingMissingOrWrongIsNoPlan() throws {
    XCTAssertNotNil(try parsed { _ in })
    XCTAssertNil(TestPlan.parse(Data("{}".utf8)))
    XCTAssertNil(TestPlan.parse(Data("not json".utf8)))
    XCTAssertNil(try parsed { $0["format"] = "test_plan_v2" })
    XCTAssertNil(try parsed { $0["switches"] = nil })
    XCTAssertNil(try parsed { $0["leech_threshold_locked"] = nil })
    for id in ["round_7", "shaky_climb", "custody"] {
      XCTAssertNil(try parsed {
        var tests = $0["tests"] as! [String: Any]
        tests[id] = nil
        $0["tests"] = tests
      }, id)
    }
    for bad in ["2027-02-30", "2027-1-11", "11 January", ""] {
      XCTAssertNil(try parsed {
        var shows = $0["shows_from"] as! [String: Any]
        shows["home_health"] = bad
        $0["shows_from"] = shows
      }, bad)
    }
  }

  // MARK: - The locks

  func testFallenIsOffBeforeItsDayWhateverIsStored() {
    for (day, on) in [("2027-01-10", false), ("2027-01-11", true)] {
      XCTAssertEqual(CaptureSettings.fallen(stored: true, lockFrom: "", today: day), on, day)
      XCTAssertFalse(CaptureSettings.fallen(stored: false, lockFrom: "", today: day),
                     "nothing turns itself on")
    }
    XCTAssertEqual(TestPlan.lockReason(\.fallen, today: "2027-01-10"),
                   "Locked until 11 January, for the Round 7 test")
    XCTAssertNil(TestPlan.lockReason(\.fallen, today: "2027-01-11"))
  }

  func testLeechesIsOffBeforeItsDayWhateverIsStored() {
    for (day, on) in [("2027-01-31", false), ("2027-02-01", true)] {
      XCTAssertEqual(TestPlan.inForce(true, \.leeches, today: day), on, day)
      XCTAssertFalse(TestPlan.inForce(false, \.leeches, today: day))
    }
    XCTAssertEqual(TestPlan.lockReason(\.leeches, today: "2027-01-31"),
                   "Locked until 1 February, for the Shaky climbs test")
    XCTAssertNil(TestPlan.lockReason(\.leeches, today: "2027-02-01"))
  }

  func testRecoveryIsOffBeforeItsDayWhateverIsStored() {
    for stored in CaptureSettings.RecoveryPlacement.allCases {
      XCTAssertEqual(CaptureSettings.placement(stored: stored, lockFrom: "",
                                               today: "2027-01-10"), .off)
      XCTAssertEqual(CaptureSettings.placement(stored: stored, lockFrom: "",
                                               today: "2027-01-11"), stored)
    }
    XCTAssertEqual(TestPlan.lockReason(\.recovery, today: "2027-01-10"),
                   "Locked until 11 January, for the Round 7 test")
  }

  func testTheCustodyTestHoldsFallenOnUntilItEnds() {
    XCTAssertFalse(CaptureSettings.fallen(stored: false, lockFrom: custody, today: "2027-01-10"))
    for day in ["2027-01-11", "2027-02-01", "2028-03-01"] {
      XCTAssertTrue(CaptureSettings.fallen(stored: false, lockFrom: custody, today: day), day)
      XCTAssertEqual(TestPlan.lockReason(\.fallen, testLocked: true, today: day),
                     "Locked until the Recovery test ends")
    }
    // The sink's plans say it has ended (`CustodyPlans.lockFrom`): the stored value again.
    XCTAssertFalse(CaptureSettings.fallen(stored: false, lockFrom: "", today: "2028-03-01"))
    XCTAssertTrue(CaptureSettings.fallen(stored: true, lockFrom: "", today: "2028-03-01"))
  }

  func testASettingRefusesAChangeWhileLockedAndReadsAsInForce() throws {
    // A plan whose days are long past, then one whose days never come.
    var plan = try XCTUnwrap(TestPlan.current)
    func set(_ day: String) {
      plan.switches.fallen.notBefore = day
      plan.switches.leeches.notBefore = day
      TestPlan.current = plan
    }
    CaptureSettings.recoveryLockFrom = ""
    set("2020-01-01")
    CaptureSettings.fallenStackOn = true
    CaptureSettings.leechesStackOn = true
    XCTAssertTrue(CaptureSettings.fallenStackOn)
    XCTAssertTrue(ReviewStacks.Switches.current.leeches)
    set("2999-01-01")
    XCTAssertFalse(CaptureSettings.fallenStackOn, "stored on, not in force")
    XCTAssertFalse(ReviewStacks.Switches.current.fallen)
    XCTAssertFalse(ReviewStacks.Switches.current.leeches)
    CaptureSettings.fallenStackStored = false
    CaptureSettings.fallenStackOn = true
    XCTAssertFalse(CaptureSettings.fallenStackStored, "refused")
    // The custody test running: on, and can't be turned off.
    set("2020-01-01")
    CaptureSettings.recoveryLockFrom = "2020-01-01"
    XCTAssertTrue(CaptureSettings.fallenStackOn)
    CaptureSettings.fallenStackStored = true
    CaptureSettings.fallenStackOn = false
    XCTAssertTrue(CaptureSettings.fallenStackStored, "refused")
  }

  func testASwitchLeftOnEarlyDoesNotTurnItselfOnWhenItsDayComes() {
    CaptureSettings.fallenStackStored = true
    CaptureSettings.leechesStackStored = true
    CaptureSettings.clearSwitchesSetEarly(today: "2027-01-31")
    XCTAssertTrue(CaptureSettings.fallenStackStored, "its day has come: left alone")
    XCTAssertFalse(CaptureSettings.leechesStackStored)
    CaptureSettings.clearSwitchesSetEarly(today: "2027-01-10")
    XCTAssertFalse(CaptureSettings.fallenStackStored)
  }

  // MARK: - Without a plan

  func testWithoutAPlanEverythingIsHiddenAndTheSwitchesStayAsTheyAre() {
    TestPlan.current = nil
    for day in ["2026-12-23", "2027-02-01", "2030-01-01"] {
      XCTAssertFalse(HomeHealth.isOn(today: day, enabled: true))
      XCTAssertFalse(ReviewBoxes.isOn(today: day, enabled: true))
      XCTAssertFalse(ItemHistory.mayShow(browsing: false, today: day))
    }
    XCTAssertTrue(HealthHold.healthHidden(subject: 1, assignment: TKMAssignment(), store: nil))
    XCTAssertTrue(CaptureSettings.leechThresholdLocked)
    for stored in [true, false] {
      XCTAssertEqual(CaptureSettings.fallen(stored: stored, lockFrom: "", today: custody), stored)
      XCTAssertEqual(TestPlan.inForce(stored, \.leeches, today: custody), stored)
    }
    XCTAssertTrue(CaptureSettings.fallen(stored: false, lockFrom: custody, today: custody),
                  "the sink's lock still holds")
    let was = CaptureSettings.fallenStackStored
    CaptureSettings.fallenStackOn = !was
    XCTAssertEqual(CaptureSettings.fallenStackStored, was, "refused")
    CaptureSettings.clearSwitchesSetEarly(today: "2026-12-23")
    XCTAssertEqual(CaptureSettings.fallenStackStored, was, "nothing cleared")
  }

  // MARK: - The Tests page

  func testThePageSaysWhatIsRunningOnEachDay() throws {
    let plan = try XCTUnwrap(TestPlan.current)
    func statuses(_ day: String, fallen: Bool = false, custody: Bool = false) -> [String] {
      plan.entries(today: day, fallenOn: fallen, custodyLocked: custody).map { $0.status }
    }
    XCTAssertEqual(plan.entries(today: "2026-12-23", fallenOn: false, custodyLocked: false)
      .map { $0.name }, ["Shaky climbs", "Round 7", "Recovery", "Practice after a first fall"])
    XCTAssertEqual(statuses("2026-12-23"), ["Running until 31 January", "Running until 10 January",
                                            "Due 11 January", "Due 11 January"])
    XCTAssertEqual(statuses("2027-01-10")[1], "Running until 10 January")
    XCTAssertEqual(statuses("2027-01-11"), ["Running until 31 January", "Ended 10 January",
                                            "Not running on this phone", "Waiting for Fallen"])
    XCTAssertEqual(statuses("2027-02-01", fallen: true, custody: true),
                   ["Ended 31 January", "Ended 10 January", "Running", "Running"])
    let ended = plan.entries(today: "2027-01-11", fallenOn: false, custodyLocked: false)[1]
    XCTAssertEqual(ended.hides + ended.locks, [], "over: it hides and locks nothing")
    XCTAssertNil(ended.leaveAlone)
  }

  func testThePageGivesNoItemArmResultOrCount() throws {
    let plan = try XCTUnwrap(TestPlan.current)
    for day in ["2026-12-23", "2027-01-11", "2027-02-01"] {
      for entry in plan.entries(today: day, fallenOn: true, custodyLocked: true) {
        let said = ([entry.name, entry.about, entry.status, entry.leaveAlone ?? ""] +
          entry.hides + entry.locks).joined(separator: "\n")
        XCTAssertNil(said.unicodeScalars.first { $0.value >= 0x3000 }, "Japanese names an item")
        for word in ["arm", "control", "holdout", "held out", "reinforce", "242", "entered"] {
          XCTAssertNil(said.range(of: "\\b\(word)\\b",
                                  options: [.regularExpression, .caseInsensitive]),
                       "\(word) in \(entry.name)")
        }
      }
    }
  }
}
