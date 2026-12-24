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

/// The home screen's graph by health (HomeHealth.swift).
class HomeHealthTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("home-health-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
  }

  override func tearDownWithError() throws {
    store = nil
    try? FileManager.default.removeItem(at: directory)
  }

  private func noon(_ day: String) -> Date {
    LeechRules.date(LeechRules.parseInstant("\(day)T12:00:00.000Z")!)
  }

  private func assignment(_ id: Int64, stage: Int32, passed: Bool = true) -> TKMAssignment {
    var a = TKMAssignment()
    a.id = id + 1000
    a.subjectID = id
    a.subjectType = .kanji
    a.srsStageNumber = stage
    a.startedAt = 1
    if passed { a.passedAt = 1 }
    return a
  }

  /// One review of an item on one day, answered and accepted.
  private func review(_ id: Int64, _ day: String, correct: Bool, from: Int32, to: Int32) {
    var subject = TKMSubject()
    subject.id = id
    subject.kanji = TKMKanji()
    let a = assignment(id, stage: from), at = noon(day)
    let session = CaptureSession(isPracticeSession: false, store: store)
    session.taskPresented(item: ReviewItem(assignment: a, subject: subject), taskType: .reading,
                          now: at)
    session.recordSubmitted(rawText: "み", normalizedText: "み",
                            result: correct ? .Precise : .Incorrect, subject: subject,
                            studyMaterials: nil, now: at)
    var progress = TKMProgress()
    progress.assignment = a
    progress.readingWrong = !correct
    progress.readingWrongCount = correct ? 0 : 1
    progress.createdAt = Int32(at.timeIntervalSince1970)
    session.recordEncounterQueued(progress, now: at)
    CaptureSubmissions.record(progress, updated: assignment(id, stage: to), rejected: false,
                              store: store, now: at, fallenOn: false)
  }

  func testItIsOffUntilRoundSevenHasClosed() throws {
    try needsPlan()
    XCTAssertFalse(HomeHealth.isOn(today: "2027-01-10", enabled: true))
    XCTAssertTrue(HomeHealth.isOn(today: "2027-01-11", enabled: true))
    XCTAssertFalse(HomeHealth.isOn(today: "2027-01-11", enabled: false))
  }

  func testTheGroupedLogIsTheItemByItemOne() {
    review(1, "2027-01-02", correct: false, from: 5, to: 3)
    review(1, "2027-01-03", correct: true, from: 3, to: 4)
    review(1, "2027-01-03", correct: false, from: 4, to: 2)
    review(2, "2027-01-03", correct: true, from: 6, to: 7)
    let log = store.healthLog()
    XCTAssertEqual(Set(log.answers.keys), [1, 2])
    for id in [Int64(1), 2] {
      XCTAssertEqual(log.answers[id], store.healthAnswers(subjectId: id))
      XCTAssertEqual(log.stages[id], store.loggedReviews(subjectId: id).healthStages)
    }
    XCTAssertEqual(log.stages[1]?.map { $0.stage }, [3, 2], "the day's lowest")
  }

  func testGradesNeedALogAndStatistics() {
    review(1, "2027-01-10", correct: false, from: 5, to: 3)
    let log = store.healthLog(), items = [assignment(1, stage: 3), assignment(2, stage: 7),
                                          assignment(3, stage: 1, passed: false)]
    var leech = TKMReviewStatistic()
    leech.meaningCorrect = 10
    leech.readingCorrect = 10
    leech.readingIncorrect = 9
    leech.readingCurrentStreak = 1
    leech.readingMaxStreak = 4
    let span = ItemHealth.LogSpan(firstDay: "2026-09-23", lastDay: "2027-01-10", answers: 9000)
    func grades(_ s: ItemHealth.LogSpan?, _ stats: [Int64: TKMReviewStatistic])
      -> [Int64: ItemHealth.Verdict]? {
      HomeHealth.grades([1, 2, 3], assignments: items, statistics: stats, log: log, span: s,
                        today: "2027-01-11")
    }
    XCTAssertEqual(grades(span, [2: leech]),
                   [1: .graded(.trouble), 2: .graded(.recovering), 3: .graded(.healthy)])
    XCTAssertEqual(grades(span, [1: leech])?[1], .graded(.chronic))
    var few = leech
    few.meaningCorrect = 9
    XCTAssertEqual(grades(span, [2: few])?[2], .tooEarly)
    XCTAssertNil(grades(span, [:]))
    XCTAssertNil(grades(nil, [2: leech]))
    var thin = span
    thin.firstDay = "2027-01-01"
    XCTAssertNil(grades(thin, [2: leech]), "a reinstalled phone")
  }

  func testBothViewsAddUpOrHealthIsNotShown() {
    let hours = [ReviewComposition(availableReviews: 3, subjectIds: [1, 2, 3]),
                 ReviewComposition(),
                 ReviewComposition(availableReviews: 1, subjectIds: [2])]
    XCTAssertEqual(HomeHealth.counts(hours, grades: [
      1: .graded(.healthy),
      2: .tooEarly,
      3: .graded(.healthy),
    ]),
    [[.graded(.healthy): 2, .tooEarly: 1], [:], [.tooEarly: 1]])
    XCTAssertNil(HomeHealth.counts(hours, grades: [1: .graded(.healthy), 2: .tooEarly]))
    XCTAssertEqual((hours[0] + hours[2]).subjectIds, [1, 2, 3, 2])
  }

  /// The key's names fit one line in the card of a 375-point iPhone, and take two at 320.
  func testTheKeyFitsOneLineFrom375Points() {
    let both: [HomeHealth.Counts] = [[.graded(.healthy): 1, .tooEarly: 2]]
    let margins = 2 * HomeHealth.Key.inset
    for screen: CGFloat in [375, 390, 402, 440] {
      XCTAssertEqual(HomeHealth.Key.height(for: both, width: screen - margins), 16, "\(screen)")
    }
    XCTAssertEqual(HomeHealth.Key.height(for: both, width: 320 - margins), 36)
    XCTAssertEqual(HomeHealth.Key.height(for: [[.graded(.healthy): 1]], width: 320 - margins), 16,
                   "nothing too early: the four grades alone")
  }

  func testTheBarsPartsLeaveRoomForTheirNumbers() {
    XCTAssertEqual(HomeHealth.widths([3, 1], minimums: [10, 10], total: 100), [75, 25])
    XCTAssertEqual(HomeHealth.widths([98, 1, 1], minimums: [16, 10, 10], total: 100),
                   [80, 10, 10])
    XCTAssertEqual(HomeHealth.widths([], minimums: [], total: 100), [])
  }
}
