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

// FORK-ONLY. The running tests, in one file (Dave, 2026-12-23): each one's dates, what it hides and
// which settings it locks. The file is private, named by `FORK_TEST_PLAN` (BuildConfigs), copied
// into the app by the "Bundle Test Plan" build phase (`ios/scripts/bundle-test-plan.sh`), which
// fails the build when it is missing or invalid. Nothing else in the app writes a test's date down.
//
// An app with no tests (`TestPlan.none`) hides and locks nothing, and draws nothing at random. The
// build phase writes a file that says so, only when the build settings ask for it; a file that is
// missing or can't be read never means "no tests".
//
// Not here: D26's holdout salt. It is part of `LeechRules`, which the sink shares through pinned
// vectors, and a salt that could fail to load could change an arm.
//
// Should the file ever fail to load at run time, everything a test hides is hidden, everything it
// holds back is held back, and the stack switches keep the value they have.
struct TestPlan: Decodable, Equatable {
  struct Switch: Decodable, Equatable {
    /// The first local day it may be turned on. It is turned on by hand: nothing starts by date.
    var notBefore: String
    /// The id of the test it waits for.
    var waitsFor: String
  }

  struct Switches: Decodable, Equatable {
    var fallen: Switch
    var recovery: Switch
    var leeches: Switch
  }

  /// The first local day each of these shows.
  struct ShowsFrom: Decodable, Equatable {
    var homeHealth: String
    var reviewBoxes: String
    var historyEverywhere: String
  }

  /// A test, as the Tests page describes it, with the numbers its hiding rule needs.
  struct Test: Decodable, Equatable {
    var name: String
    var about: String
    /// Local days, both included. No `to`: it ends by its own rule.
    var from: String
    var to: String?
    var hides: [String]
    var locks: [String]
    var leaveAlone: String?
    /// Shaky climbs: the last review its items were chosen from.
    var cut: String?
    /// Custody: how long a fall hides the item, at least.
    var floorDays: Int?
  }

  static let format = "test_plan_v1"

  var format: String
  var leechThresholdLocked: Bool
  var showsFrom: ShowsFrom
  var switches: Switches
  var tests: [String: Test]

  // MARK: - Loading

  /// The app's plan, or `none` when it says there are no tests; nil if it can't be read. Tests
  /// replace it.
  static var current: TestPlan? = Bundle.main
    .url(forResource: "test-plan", withExtension: "json")
    .flatMap { try? Data(contentsOf: $0) }.flatMap(parse)

  /// The plan, or nil when anything the app relies on is missing or isn't a real date. The build
  /// phase checks the same.
  static func parse(_ data: Data) -> TestPlan? {
    if let marker = try? JSONDecoder().decode([String: String].self, from: data),
       marker == ["format": noTestsFormat] {
      return none
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    guard let plan = try? decoder.decode(TestPlan.self, from: data), plan.isValid
    else { return nil }
    return plan
  }

  // MARK: - No tests

  static let noTestsFormat = "no_tests_v1"

  /// An app with no tests: everything shows, and every switch is the owner's.
  static let none: TestPlan = {
    let free = Switch(notBefore: always, waitsFor: "")
    return TestPlan(format: noTestsFormat, leechThresholdLocked: false,
                    showsFrom: ShowsFrom(homeHealth: always, reviewBoxes: always,
                                         historyEverywhere: always),
                    switches: Switches(fallen: free, recovery: free, leeches: free), tests: [:])
  }()

  var isNone: Bool { format == Self.noTestsFormat }

  /// Whether this app runs no tests. False when the plan can't be read.
  static var hasNoTests: Bool { current?.isNone ?? false }

  private var isValid: Bool {
    // A dictionary's keys aren't converted from snake case, so the ids are as written.
    guard format == Self.format, tests["round_7"]?.to != nil,
          let shaky = tests["shaky_climb"], shaky.to != nil,
          let cut = shaky.cut, LeechRules.parseInstant(cut) != nil,
          let floor = tests["custody"]?.floorDays, floor > 0 else { return false }
    let switches = [self.switches.fallen, self.switches.recovery, self.switches.leeches]
    let days = [showsFrom.homeHealth, showsFrom.reviewBoxes, showsFrom.historyEverywhere] +
      switches.map(\.notBefore) + tests.values.flatMap { [$0.from] + [$0.to].compactMap { $0 } }
    return days.allSatisfy(Self.isDay) && switches.allSatisfy { tests[$0.waitsFor] != nil }
  }

  /// Whether `day` is a real `YYYY-MM-DD`, which is what makes comparing them as text safe.
  static func isDay(_ day: String) -> Bool {
    guard day.count == 10, let at = LeechRules.parseInstant("\(day)T00:00:00.000Z") else {
      return false
    }
    return LeechRules.isoString(at).hasPrefix(day)
  }

  // MARK: - Stand-in days for a plan that can't be read

  static let never = "9999-12-31"
  static let always = "0000-01-01"

  // MARK: - Words

  /// "11 January", as the rest of the app writes a test's dates.
  static func title(_ day: String) -> String {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    let months = ["January", "February", "March", "April", "May", "June", "July", "August",
                  "September", "October", "November", "December"]
    guard parts.count == 3, (1 ... 12).contains(parts[1]) else { return day }
    return "\(parts[2]) \(months[parts[1] - 1])"
  }

  /// Why a stack's switch can't be changed now, and until when; nil when it can.
  /// `testLocked`: the custody test has started and is fixing it (`CaptureSettings.isLocked`).
  static func lockReason(_ which: KeyPath<Switches, Switch>, testLocked: Bool = false,
                         today: String, plan: TestPlan? = current) -> String? {
    guard let plan = plan else { return "Locked: the test plan can't be read" }
    if testLocked {
      return "Locked until the \(plan.tests["custody"]?.name ?? "Recovery") test ends"
    }
    let rule = plan.switches[keyPath: which]
    guard today < rule.notBefore else { return nil }
    return "Locked until \(title(rule.notBefore)), for the " +
      "\(plan.tests[rule.waitsFor]?.name ?? "running") test"
  }

  /// The value in force for a stack's switch: a stored "on" doesn't count before its day.
  static func inForce(_ stored: Bool, _ which: KeyPath<Switches, Switch>, today: String,
                      plan: TestPlan? = current) -> Bool {
    guard let plan = plan else { return stored }
    return stored && today >= plan.switches[keyPath: which].notBefore
  }

  // MARK: - The Tests page

  struct Entry: Equatable {
    var name: String
    var about: String
    var status: String
    var hides: [String]
    var locks: [String]
    var leaveAlone: String?
  }

  /// What the Tests page says, oldest test first. It is made only from the plan, the day, and
  /// whether Fallen is on and the custody test has started: no store, no plans from the sink, so
  /// it can't show an item, an arm, a result or a count.
  func entries(today: String, fallenOn: Bool, custodyLocked: Bool) -> [Entry] {
    tests.sorted { ($0.value.from, $0.key) < ($1.value.from, $1.key) }.map { id, test in
      // A test that has ended hides and locks nothing any more.
      let over = test.to.map { today > $0 } ?? false
      return Entry(name: test.name, about: test.about,
                   status: status(id, test, today: today, fallenOn: fallenOn,
                                  custodyLocked: custodyLocked),
                   hides: over ? [] : test.hides, locks: over ? [] : test.locks,
                   leaveAlone: over ? nil : test.leaveAlone)
    }
  }

  private func status(_ id: String, _ test: Test, today: String, fallenOn: Bool,
                      custodyLocked: Bool) -> String {
    if id == "custody", custodyLocked { return "Running" }
    if today < test.from { return "Due \(Self.title(test.from))" }
    if let to = test.to {
      return today <= to ? "Running until \(Self.title(to))" : "Ended \(Self.title(to))"
    }
    switch id {
    case "custody": return "Not running on this phone"
    case "first_fall": return fallenOn ? "Running" : "Waiting for Fallen"
    default: return "Running"
    }
  }
}
