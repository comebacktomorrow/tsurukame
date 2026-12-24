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

/// When an item's health is left out for the custody and shaky-climb tests (HealthHold.swift), and
/// that it never shows on a review or answer screen.
class HealthHoldTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!
  private let utc = TimeZone(identifier: "UTC")!
  private let item: Int64 = 21510

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("health-hold-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
  }

  override func tearDownWithError() throws {
    store = nil
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Helpers

  /// Noon UTC, which is the same local day from Honolulu to Brisbane.
  private func noon(_ day: String) -> Date {
    LeechRules.date(LeechRules.parseInstant("\(day)T12:00:00.000Z")!)
  }

  private func review(_ day: String, from before: Int?, to after: Int?, missed: Bool,
                      passed: Bool = true) -> LoggedReview {
    LoggedReview(at: noon(day), day: day, stageBefore: before, stageAfter: after, passed: passed,
                 missed: missed, isLesson: false)
  }

  private func hides(_ reviews: [LoggedReview], synced: [Date] = [], stage: Int? = 3,
                     on day: String) -> Bool {
    HealthHold.custodyHides(reviews: reviews, syncedFalls: synced, stage: stage, now: noon(day),
                            timeZone: utc)
  }

  // MARK: - Custody's trigger

  func testAFallToApprentice1Or2HidesIt() throws {
    try needsPlan()
    XCTAssertTrue(hides([review("2027-01-12", from: 3, to: 2, missed: true)], on: "2027-01-13"))
    XCTAssertTrue(hides([review("2027-01-12", from: 1, to: 1, missed: true)], on: "2027-01-13"))
    XCTAssertTrue(hides([review("2027-01-11", from: 3, to: 2, missed: true)], on: "2027-01-11"),
                  "from the first day")
  }

  func testWhatIsNotTheTrigger() {
    XCTAssertFalse(hides([review("2027-01-12", from: 5, to: 3, missed: true)], on: "2027-01-13"),
                   "a fall to Apprentice 3")
    XCTAssertFalse(hides([review("2027-01-12", from: 1, to: 2, missed: false)], on: "2027-01-13"),
                   "a right answer")
    XCTAssertFalse(hides([review("2027-01-12", from: 3, to: 2, missed: true, passed: false)],
                         on: "2027-01-13"), "an item that never passed")
    XCTAssertFalse(hides([review("2027-01-10", from: 3, to: 2, missed: true)], on: "2027-01-13"),
                   "a fall before custody starts")
    XCTAssertFalse(hides([], on: "2027-01-13"))
  }

  // MARK: - Until the later of Guru 2 and ten weeks

  /// A fall on 12 January; ten weeks later is 23 March.
  private var climb: [LoggedReview] {
    [review("2027-01-12", from: 3, to: 2, missed: true),
     review("2027-01-13", from: 2, to: 3, missed: false),
     review("2027-01-14", from: 3, to: 4, missed: false),
     review("2027-01-16", from: 4, to: 5, missed: false),
     review("2027-01-23", from: 5, to: 6, missed: false)]
  }

  func testTheTenWeekFloor() throws {
    try needsPlan()
    let answered = climb + [review("2027-02-06", from: 6, to: 7, missed: false)]
    XCTAssertTrue(hides(answered, stage: 7, on: "2027-02-07"), "Guru 2 answered, ten weeks not up")
    XCTAssertTrue(hides(answered, stage: 7, on: "2027-03-22"))
    XCTAssertFalse(hides(answered, stage: 7, on: "2027-03-23"), "both done")
  }

  func testTheFirstGuru2ReviewEndsItRightOrWrong() throws {
    try needsPlan()
    XCTAssertTrue(hides(climb, stage: 6, on: "2027-06-01"), "ten weeks up, Guru 2 not answered")
    let missed = climb + [review("2027-05-30", from: 6, to: 4, missed: true)]
    XCTAssertFalse(hides(missed, stage: 4, on: "2027-06-01"))
    let noEncounter = climb + [review("2027-05-30", from: nil, to: 4, missed: true)]
    XCTAssertFalse(hides(noEncounter, stage: 4, on: "2027-06-01"), "known from the review before")
    XCTAssertFalse(hides(climb, stage: 7, on: "2027-06-01"), "answered outside the app")
  }

  func testAGuru2ReviewBeforeTheFallDoesNotCount() throws {
    try needsPlan()
    let before = [review("2027-01-05", from: 6, to: 4, missed: true),
                  review("2027-01-12", from: 3, to: 2, missed: true)]
    XCTAssertTrue(hides(before, on: "2027-06-01"))
  }

  func testAnotherFallStartsAgain() throws {
    try needsPlan()
    let again = climb + [review("2027-02-06", from: 6, to: 4, missed: true),
                         review("2027-03-20", from: 3, to: 2, missed: true)]
    XCTAssertTrue(hides(again, on: "2027-04-01"))
  }

  // MARK: - Falls only a sync showed

  private func assignment(stage: Int32, passed: Bool = true, due: String? = nil,
                          id: Int64? = nil) -> TKMAssignment {
    var a = TKMAssignment()
    a.id = 9
    a.subjectID = id ?? item
    a.srsStageNumber = stage
    a.startedAt = 1_700_000_000
    if passed { a.passedAt = 1_710_000_000 }
    if let due = due {
      a.availableAt = Int32(LeechRules.date(LeechRules.parseInstant(due)!).timeIntervalSince1970)
    }
    return a
  }

  func testAFallSeenInTheSync() throws {
    try needsPlan()
    let now = noon("2027-01-13")
    func fall(_ a: TKMAssignment, last: Int?) -> Date? {
      HealthHold.syncedFall(assignment: a, lastLoggedStage: last, now: now)
    }
    let due = "2027-01-13T14:00:00.000Z"
    XCTAssertEqual(fall(assignment(stage: 2, due: due), last: 5),
                   now.addingTimeInterval(-6 * 3600), "eight hours before it is due")
    XCTAssertEqual(fall(assignment(stage: 1, due: due), last: nil),
                   now.addingTimeInterval(-2 * 3600), "four")
    XCTAssertNil(fall(assignment(stage: 2, due: due), last: 2), "the log has its review")
    XCTAssertNil(fall(assignment(stage: 3, due: due), last: 5))
    XCTAssertNil(fall(assignment(stage: 2, passed: false, due: due), last: nil))
    XCTAssertNil(fall(assignment(stage: 1, due: due), last: 9), "brought back from burned")
    XCTAssertTrue(hides([], synced: [now], on: "2027-01-13"))
    XCTAssertFalse(hides([], synced: [noon("2027-01-10")], on: "2027-01-13"))
  }

  func testSyncedFallsAreKeptOnce() throws {
    try needsPlan()
    let now = noon("2027-01-13")
    let fallen = assignment(stage: 2, due: "2027-01-13T14:00:00.000Z")
    let before = assignment(stage: 2, due: "2027-01-10T14:00:00.000Z", id: 7)
    HealthHold.record([fallen, before], store: store, now: now)
    HealthHold.record([fallen, before], store: store, now: now.addingTimeInterval(3600))
    XCTAssertEqual(store.syncedFalls, [item: [now.addingTimeInterval(-6 * 3600)
        .timeIntervalSince1970]])
  }

  // MARK: - Shaky climbs

  func testTheShakyClimbItems() throws {
    try needsPlan()
    func isOne(_ reviews: [LoggedReview]) -> Bool {
      HealthHold.isShakyClimbItem(reviews: reviews)
    }
    let climbing = review("2026-11-15", from: 5, to: 6, missed: false)
    XCTAssertTrue(isOne([climbing]))
    XCTAssertTrue(isOne([climbing, review("2026-12-01", from: 6, to: 4, missed: true)]),
                  "what happened after the cut doesn't matter")
    XCTAssertFalse(isOne([review("2026-11-15", from: 7, to: 5, missed: true)]), "no climb yet")
    XCTAssertFalse(isOne([review("2026-11-15", from: 7, to: 8, missed: false)]), "Enlightened")
    XCTAssertFalse(isOne([review("2026-11-15", from: 3, to: 4, missed: false)]))
    XCTAssertFalse(isOne([review("2026-11-21", from: 5, to: 6, missed: false)]), "after the cut")
    XCTAssertFalse(isOne([]))
  }

  // MARK: - One item, from the log

  private func answers(_ count: Int, on day: String) {
    for _ in 0 ..< count {
      let answer = AnswerPayload(subjectId: 7, axis: "meaning", submittedText: "x", rawText: "x",
                                 checkerResult: nil, isCorrect: true, marked: true,
                                 acceptedAnswersSnapshot: nil, encounterId: "e", sessionId: "s",
                                 context: "normal", practiceSession: false, attemptIndex: 0,
                                 presentedAt: noon(day), firstInputAt: nil, editTrail: [],
                                 editTrailTruncated: nil, ankiCombined: nil, skippedVia: nil,
                                 assignment: AssignmentSnapshot(srsStage: 5))
      store.append(TrialPayload(answer), at: noon(day))
    }
  }

  private func logged(_ day: String, stage: Int, wrong: Int) {
    store.append(EncounterResultPayload(subjectId: item, assignmentId: 9, status: "submitted",
                                        createdAt: noon(day),
                                        meaningWrongCount: wrong, readingWrongCount: 0,
                                        after: AssignmentSnapshot(srsStage: stage,
                                                                  passedAt: noon("2026-01-01"))),
                 at: noon(day))
  }

  private func hidden(stage: Int32 = 6, on day: String) -> Bool {
    HealthHold.healthHidden(subject: item, assignment: assignment(stage: stage), store: store,
                            now: noon(day))
  }

  func testAShakyClimbItemShowsFrom1February() throws {
    try needsPlan()
    answers(300, on: "2026-10-01")
    logged("2026-11-15", stage: 6, wrong: 0)
    XCTAssertTrue(hidden(on: "2026-12-21"))
    XCTAssertTrue(hidden(on: "2027-01-31"))
    XCTAssertFalse(hidden(on: "2027-02-01"))
  }

  func testAnyOtherItemShows() {
    answers(300, on: "2026-10-01")
    logged("2026-11-15", stage: 4, wrong: 1)
    XCTAssertFalse(hidden(stage: 4, on: "2026-12-21"))
    XCTAssertFalse(hidden(stage: 4, on: "2027-01-20"))
  }

  func testAFallInTheLogHidesIt() throws {
    try needsPlan()
    answers(300, on: "2026-10-01")
    logged("2027-01-12", stage: 2, wrong: 2)
    XCTAssertTrue(hidden(stage: 2, on: "2027-01-12"))
    XCTAssertTrue(hidden(stage: 5, on: "2027-06-01"))
    XCTAssertFalse(hidden(stage: 7, on: "2027-06-01"))
  }

  func testAFallASyncShowedStaysHiddenAsItClimbs() throws {
    try needsPlan()
    answers(300, on: "2026-10-01")
    XCTAssertTrue(hidden(stage: 2, on: "2027-01-13"), "seen now")
    XCTAssertFalse(hidden(stage: 4, on: "2027-01-20"), "nothing remembers it")
    HealthHold.record([assignment(stage: 2)], store: store, now: noon("2027-01-13"))
    XCTAssertTrue(hidden(stage: 4, on: "2027-01-20"))
  }

  func testAnEmptyOrShortLogHidesEverything() throws {
    try needsPlan()
    XCTAssertTrue(hidden(on: "2026-12-21"), "an empty log")
    XCTAssertTrue(HealthHold.healthHidden(subject: item, assignment: assignment(stage: 6),
                                          store: nil, now: noon("2026-12-21")))
    answers(300, on: "2027-02-01")
    XCTAssertTrue(hidden(on: "2027-02-20"), "thin")
    XCTAssertTrue(hidden(on: "2027-03-15"), "a fall from before a reinstall would be missing")
    XCTAssertFalse(hidden(on: "2027-04-13"))
  }

  // MARK: - Named on another item's page

  /// Item 1 was taken for 2 and 3, and 2 was taken for 1. `hidden` is what a running test hides.
  private func leavingOut(_ hidden: Set<Int64>,
                          for id: Int64 = 1) -> (mixups: ItemTimeline.Mixups,
                                                 left: ItemTimeline.LeftOut) {
    var all = ItemTimeline.Mixups(wrongs: [], accounts: [:], forgiven: [],
                                  index: ItemTimeline.Index(subjects: [], assignments: [],
                                                            timeZone: utc))
    func mixup(_ subject: Int64, _ target: Int64?, asked: Bool) -> ItemTimeline.Mixup {
      ItemTimeline.Mixup(asked: asked, day: "2026-12-01", axis: "meaning", target: target,
                         typed: "x", accounted: true, provenance: "acc", subject: subject,
                         encounter: "\(subject)-\(target ?? 0)")
    }
    func wrong(_ target: Int64?) -> ItemMistakes.Wrong {
      ItemMistakes.Wrong(encounter: "1-\(target ?? 0)", axis: "meaning", typed: "x", accepted: [],
                         target: target, route: nil)
    }
    all.asked[1] = [mixup(1, 2, asked: true), mixup(1, 3, asked: true), mixup(1, nil, asked: true)]
    all.takenFor[1] = [mixup(2, 1, asked: false)]
    all.wrongs[1] = [wrong(2), wrong(3), wrong(nil)]
    all.asked[2] = [mixup(2, 1, asked: true)]
    return all.leavingOut(for: id) { hidden.contains($0) }
  }

  func testAnotherItemsPageDoesNotNameAHiddenItem() {
    let (mixups, left) = leavingOut([2])
    XCTAssertEqual(mixups.asked[1]?.map { $0.target }, [3, nil], "a slip with no item stays")
    XCTAssertEqual(mixups.takenFor[1]?.count, 0, "nor when it was the one asked")
    XCTAssertEqual(mixups.wrongs[1]?.map { $0.target }, [3, nil])
    XCTAssertEqual(ItemMistakes.confusions(mixups, id: 1).map { $0.target }, [3])
    XCTAssertEqual(left, ItemTimeline.LeftOut(mixups: true, types: true), "and the titles say so")
  }

  func testATakenForAloneMarksOnlyTheMixups() {
    let (_, left) = leavingOut([1], for: 2)
    XCTAssertEqual(left, ItemTimeline.LeftOut(mixups: true, types: false))
  }

  func testNothingHiddenLeavesThePageAsItWas() {
    let (mixups, left) = leavingOut([])
    XCTAssertEqual(mixups.asked[1]?.count, 3)
    XCTAssertEqual(mixups.takenFor[1]?.count, 1)
    XCTAssertEqual(mixups.wrongs[1]?.count, 3)
    XCTAssertEqual(left, ItemTimeline.LeftOut())
    XCTAssertEqual(leavingOut([1]).left, ItemTimeline.LeftOut(), "never the page's own item")
  }

  // MARK: - Reviews

  func testHealthNeverShowsOnAReviewScreen() {
    answers(300, on: "2026-10-01")
    for day in ["2026-12-21", "2027-02-01", "2028-06-01"] {
      func shows(_ browsing: Bool) -> Bool {
        ItemHistory.showsHealth(subject: item, assignment: assignment(stage: 5),
                                browsing: browsing, store: store, now: noon(day))
      }
      XCTAssertTrue(shows(true), day)
      XCTAssertFalse(shows(false), day)
    }
  }
}
