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

/// The boxes in the Reviews card, Start all, and what keeps the custody test out of Leeches.
class ReviewBoxesTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!
  private var saved: (enabled: Bool, limitOn: Bool, limit: Int)!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("review-boxes-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
    saved = (CaptureSettings.enabled, Settings.reviewItemsLimitEnabled, Settings.reviewItemsLimit)
    CaptureSettings.enabled = true
    Settings.reviewItemsLimitEnabled = false
  }

  override func tearDownWithError() throws {
    CaptureSettings.enabled = saved.enabled
    Settings.reviewItemsLimitEnabled = saved.limitOn
    Settings.reviewItemsLimit = saved.limit
    store = nil
    try? FileManager.default.removeItem(at: directory)
  }

  private func noon(_ day: String) -> Date {
    LeechRules.date(LeechRules.parseInstant("\(day)T12:00:00.000Z")!)
  }

  private func item(_ id: Int64, stage: Int32 = 6, availableAt: Int32 = 1) -> ReviewItem {
    var a = TKMAssignment()
    a.id = id + 1000
    a.subjectID = id
    a.subjectType = .kanji
    a.srsStageNumber = stage
    a.passedAt = 1
    a.availableAt = availableAt
    var s = TKMSubject()
    s.id = id
    s.japanese = "字"
    s.kanji = TKMKanji()
    return ReviewItem(assignment: a, subject: s)
  }

  private func ids(_ items: [ReviewItem]) -> [Int64] { items.map { $0.assignment.subjectID } }

  /// One review of an item, answered and accepted by WaniKani.
  private func review(_ id: Int64, _ day: String, correct: Bool, from: Int32, to: Int32) {
    let before = item(id, stage: from), at = noon(day)
    let session = CaptureSession(isPracticeSession: false, store: store)
    session.taskPresented(item: before, taskType: .reading, now: at)
    session.recordSubmitted(rawText: "み", normalizedText: "み",
                            result: correct ? .Precise : .Incorrect, subject: before.subject!,
                            studyMaterials: nil, now: at)
    var progress = TKMProgress()
    progress.assignment = before.assignment
    progress.readingWrong = !correct
    progress.readingWrongCount = correct ? 0 : 1
    progress.createdAt = Int32(at.timeIntervalSince1970)
    session.recordEncounterQueued(progress, now: at)
    CaptureSubmissions.record(progress, updated: item(id, stage: to).assignment, rejected: false,
                              store: store, now: at, fallenOn: false)
  }

  // MARK: - When

  func testOffBefore1FebruaryAndByItsSwitch() throws {
    try needsPlan()
    XCTAssertFalse(ReviewBoxes.isOn(today: "2026-12-22", enabled: true))
    XCTAssertFalse(ReviewBoxes.isOn(today: "2027-01-31", enabled: true))
    XCTAssertTrue(ReviewBoxes.isOn(today: "2027-02-01", enabled: true))
    XCTAssertFalse(ReviewBoxes.isOn(today: "2027-02-01", enabled: false))
    XCTAssertTrue(CaptureSettings.$reviewBoxesOn.defaultValue)
  }

  // MARK: - The boxes

  func testABoxPerStackThatHasReviewsWithRecoveryInStandard() {
    let boxes = ReviewBoxes.boxes(reviews: 19, leeches: 5, fallen: 2, recovery: 4,
                                  showLeeches: true)
    XCTAssertEqual(boxes.map { $0.name }, ["Standard", "Leeches", "Fallen"])
    XCTAssertEqual(boxes.map { $0.count }, ["19+4", "5", "2"])
    XCTAssertEqual(boxes[0].spoken, "Start Standard, 19 reviews and 4 recovery")
    XCTAssertEqual(ReviewBoxes.boxes(reviews: 0, leeches: 3, fallen: 0, recovery: 0,
                                     showLeeches: true).map { $0.stack }, [.leeches])
  }

  func testNoBoxesWhenOnlyStandardHasAnything() {
    XCTAssertTrue(ReviewBoxes.boxes(reviews: 19, leeches: 0, fallen: 0, recovery: 4,
                                    showLeeches: true).isEmpty)
    XCTAssertTrue(ReviewBoxes.boxes(reviews: 0, leeches: 0, fallen: 0, recovery: 0,
                                    showLeeches: true).isEmpty)
  }

  func testAHiddenLeechesCountIsNeitherShownNorSpoken() {
    let boxes = ReviewBoxes.boxes(reviews: 1, leeches: 5, fallen: 0, recovery: 0,
                                  showLeeches: false)
    XCTAssertEqual(boxes[1].count, "")
    XCTAssertEqual(boxes[1].spoken, "Start Leeches")
  }

  // MARK: - Start all

  func testStartAllServesEveryStackInTheQueuesOrderEachWithItsStack() {
    let sorted = [item(1), item(2, availableAt: 9), item(3), item(4, availableAt: 5), item(5)]
    var due = ReviewStacks.Partition<ReviewItem>()
    due.reviews = [sorted[0]]
    due.leeches = [sorted[1], sorted[3]]
    due.fallen = [sorted[2]]
    // 5 is due but custody holds it: in no stack, so not served.
    let all = ReviewBoxes.startAll(due, sorted: sorted)
    XCTAssertEqual(ids(all.items), [1, 2, 3, 4])
    XCTAssertEqual(all.stacks, [1: .reviews, 2: .leeches, 3: .fallen, 4: .leeches])

    let one = ReviewBoxes.startAll(due, sorted: sorted, leeches: 1)
    XCTAssertEqual(ids(one.items), [1, 3, 4], "the leech due longest")

    Settings.reviewItemsLimitEnabled = true
    Settings.reviewItemsLimit = 2
    XCTAssertEqual(ids(ReviewBoxes.startAll(due, sorted: sorted).items), [1, 2])
  }

  func testStartAllServesAsManyAsTheCardCounts() {
    XCTAssertEqual(ReviewBoxes.startAllLeeches, 0)
  }

  func testEachAnswerRecordsItsOwnStack() throws {
    let session = CaptureSession(isPracticeSession: false,
                                 reviewStacks: [1: .leeches, 2: .fallen, 3: .reviews],
                                 store: store)
    for id in 1 ... 4 {
      let next = item(Int64(id))
      session.taskPresented(item: next, taskType: .meaning, now: noon("2027-02-01"))
      var progress = TKMProgress()
      progress.assignment = next.assignment
      session.recordEncounterQueued(progress, now: noon("2027-02-01"))
    }
    let url = directory.appendingPathComponent("all.jsonl")
    _ = try store.writeEverything(to: url)
    let rows = try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
      try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
    }
    XCTAssertEqual(rows.filter { $0["kind"] as? String == "encounter" }
      .map { $0["review_stack"] as? String }, ["leeches", "fallen", "reviews", "reviews"])
  }

  // MARK: - The custody test

  func testAnItemThatFellStaysInStandardUntilItsGuru2ReviewIsAnswered() throws {
    try needsPlan()
    review(9, "2026-12-01", correct: true, from: 5, to: 6) // the log starts before the test
    review(1, "2027-01-12", correct: false, from: 5, to: 2) // a fall in the test
    review(2, "2027-01-08", correct: false, from: 5, to: 2) // before it
    review(3, "2027-01-12", correct: false, from: 8, to: 6) // a miss that is no fall
    for id in Int64(1) ... 3 { review(id, "2027-01-20", correct: true, from: 4, to: 5) }

    func kept(_ day: String, _ stages: [Int64: Int]) -> Set<Int64> {
      ReviewBoxes.keptFromLeeches(stages, store: store, now: noon(day))
    }
    XCTAssertEqual(kept("2027-02-02", [1: 5, 2: 5, 3: 5]), [1])
    XCTAssertEqual(kept("2027-01-10", [1: 5, 2: 5, 3: 5]), [], "not before the test")

    review(1, "2027-02-03", correct: true, from: 5, to: 6)
    XCTAssertEqual(kept("2027-02-04", [1: 6]), [1], "at Guru 2, its review not yet answered")
    review(1, "2027-02-18", correct: false, from: 6, to: 4)
    XCTAssertEqual(kept("2027-02-19", [1: 4]), [], "answered, wrong: a miss to Apprentice 4")
    review(1, "2027-03-01", correct: false, from: 5, to: 2)
    XCTAssertEqual(kept("2027-03-02", [1: 5]), [1], "fell again")
  }

  func testAFallOnlyASyncShowedKeepsItOutToo() throws {
    try needsPlan()
    review(9, "2026-12-01", correct: true, from: 5, to: 6)
    store.syncedFalls = [4: [noon("2027-01-15").timeIntervalSince1970]]
    XCTAssertEqual(ReviewBoxes.keptFromLeeches([4: 5, 5: 5], store: store,
                                               now: noon("2027-02-02")), [4])
  }

  func testALogThatStartsAfterTheTestKeepsEveryItemOutUntilGuru2() throws {
    try needsPlan()
    review(9, "2027-01-25", correct: true, from: 5, to: 6)
    XCTAssertEqual(ReviewBoxes.keptFromLeeches([4: 5, 5: 6, 6: 7], store: store,
                                               now: noon("2027-02-02")), [4, 5])
  }

  func testAKeptLeechIsShownInReviewsAndWaitsForNothing() throws {
    try needsPlan()
    review(9, "2026-12-01", correct: true, from: 5, to: 6)
    review(1, "2027-01-12", correct: false, from: 5, to: 2)
    let now = noon("2027-02-02")
    let due = ReviewStacks.partition([item(1), item(2)],
                                     switches: .init(fallen: true, leeches: true)) { review in
      let id = review.assignment.subjectID
      let kept = ReviewBoxes.keptFromLeeches([id: 6], store: store, now: now)
      return .init(passed: true, stage: 6, leechMember: kept.isEmpty, overflowed: false)
    }
    XCTAssertEqual(ids(due.reviews), [1])
    XCTAssertEqual(ids(due.leeches), [2])
  }
}
