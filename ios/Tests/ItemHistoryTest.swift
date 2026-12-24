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

/// The item page's Stats card and the History page (docs/ITEM-HISTORY.md, step 1): what they say,
/// when they may show, and what they read from the capture log.
class ItemHistoryTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!
  private let utc = TimeZone(identifier: "UTC")!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("item-history-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
  }

  override func tearDownWithError() throws {
    store = nil
    try? FileManager.default.removeItem(at: directory)
  }

  private func date(_ text: String) -> Date {
    LeechRules.date(LeechRules.parseInstant(text)!)
  }

  private func seconds(_ text: String) -> Int32 { Int32(date(text).timeIntervalSince1970) }

  // MARK: - When it may show

  func testUntilTheTestsEndOnlyWhenBrowsing() throws {
    try needsPlan()
    for day in ["2026-12-21", "2027-01-11", "2027-01-31"] {
      XCTAssertTrue(ItemHistory.mayShow(browsing: true, today: day))
      XCTAssertFalse(ItemHistory.mayShow(browsing: false, today: day), day)
    }
    XCTAssertTrue(ItemHistory.mayShow(browsing: false, today: "2027-02-01"))
  }

  // MARK: - The steps

  private func assignment(stage: Int32 = 5) -> TKMAssignment {
    var a = TKMAssignment()
    a.id = 9
    a.subjectID = 21510
    a.srsStageNumber = stage
    a.startedAt = seconds("2026-03-29T10:32:00.000Z")
    a.passedAt = seconds("2025-04-05T00:05:00.000Z")
    a.availableAt = seconds("2026-12-27T05:00:00.000Z")
    return a
  }

  private let now = LeechRules.date(LeechRules.parseInstant("2026-12-21T00:00:00.000Z")!)

  func testTheThreeSteps() {
    let steps = ItemHistory.steps(assignment: assignment(),
                                  reached: date("2026-12-20T06:45:30.000Z"), now: now,
                                  timeZone: utc)
    XCTAssertEqual(steps, [
      .init(title: "Started", date: "29 Mar", stage: 1),
      .init(title: "Passed", date: "5 Apr 2025", stage: 5),
      .init(title: "Guru 1", date: "20 Dec", stage: 5),
    ], "dates only, each dot in its stage's colour; Next is the countdown's")
  }

  func testTimesAreTheDevicesLocalOnes() {
    let brisbane = TimeZone(identifier: "Australia/Brisbane")!
    let passed = ItemHistory.steps(assignment: assignment(), reached: nil, now: now,
                                   timeZone: brisbane)[1]
    XCTAssertEqual(passed.date, "5 Apr 2025", "10:05 AM there")
    let hero = ItemHistory.hero(assignment: assignment(), reached: nil, level: 9, now: now,
                                timeZone: brisbane)
    XCTAssertEqual(hero?.when, "27 Dec, 3:00 PM")
  }

  func testTheStepsWhenSomethingIsMissing() {
    var a = assignment(stage: 3)
    a.clearPassedAt()
    a.clearAvailableAt()
    let steps = ItemHistory.steps(assignment: a, reached: nil, now: now, timeZone: utc)
    XCTAssertEqual(steps.map { $0.title }, ["Started", "Passed", "Apprentice 3"])
    XCTAssertEqual(steps.map { $0.date }, ["29 Mar", "Not yet", ""])
    XCTAssertEqual(steps.map { $0.stage }, [1, nil, 3], "not passed: a hollow ring")

    var burned = assignment(stage: 9)
    burned.burnedAt = seconds("2026-08-01T01:00:00.000Z")
    let done = ItemHistory.steps(assignment: burned, reached: nil, now: now, timeZone: utc)
    XCTAssertEqual(done.map { $0.title }, ["Started", "Passed", "Burned"])
    XCTAssertEqual(done[2].stage, 9)

    let unstarted = ItemHistory.steps(assignment: TKMAssignment(), reached: nil)
    XCTAssertEqual(unstarted.map { $0.title }, ["Started", "Passed", "Apprentice"], "always three")
    XCTAssertEqual(unstarted.map { $0.date }, ["—", "—", "—"])
    XCTAssertEqual(unstarted.map { $0.stage }, [nil, nil, nil], "all hollow")
  }

  // MARK: - The countdown

  func testTheCountdownsUnits() {
    func count(_ to: String) -> [String] {
      let (n, unit) = ItemHistory.countdown(to: date(to), now: now, timeZone: utc)
      return [n, unit]
    }
    XCTAssertEqual(count("2027-01-03T21:00:00.000Z"), ["13", "days"], "days by the calendar")
    XCTAssertEqual(count("2026-12-22T00:30:00.000Z"), ["1", "day"], "over a day: tomorrow")
    XCTAssertEqual(count("2026-12-21T23:59:00.000Z"), ["23", "hours"], "under a day")
    XCTAssertEqual(count("2026-12-21T01:10:00.000Z"), ["1", "hour"])
    XCTAssertEqual(count("2026-12-21T00:44:10.000Z"), ["45", "min"], "under an hour")
    XCTAssertEqual(count("2026-12-21T00:00:00.000Z"), ["Now", ""], "due")
    XCTAssertEqual(count("2026-12-20T09:00:00.000Z"), ["Now", ""], "overdue")
  }

  func testTheNextReviewHero() {
    let hero = ItemHistory.hero(assignment: assignment(),
                                reached: date("2026-12-21T05:00:00.000Z"), level: 9,
                                now: date("2026-12-24T05:00:00.000Z"), timeZone: utc)
    XCTAssertEqual(hero, .init(level: 9, label: "Next review", count: "3", unit: "days",
                               when: "27 Dec, 5:00 AM", bar: .through(0.5)),
                   "halfway through Guru 1")
    var soon = assignment()
    soon.availableAt = seconds("2026-12-21T16:50:00.000Z")
    let today = ItemHistory.hero(assignment: soon, reached: nil, level: 9, now: now,
                                 timeZone: utc)
    XCTAssertEqual([today?.count, today?.unit, today?.when], ["16", "hours", "Today, 4:50 PM"])
    XCTAssertEqual(today?.bar, ItemHistory.Hero.Bar.none, "no bar without the stage's start")
    XCTAssertEqual(ItemHistory.endDay(date("2026-12-22T09:00:00.000Z"), now: now, timeZone: utc),
                   "Tomorrow")
    XCTAssertEqual(ItemHistory.when(date("2027-01-04T21:00:00.000Z"), now: now, timeZone: utc),
                   "4 Jan 2027, 9:00 PM")
  }

  func testBurnedAndNotStarted() {
    var burned = assignment(stage: 9)
    burned.burnedAt = seconds("2026-08-01T01:00:00.000Z")
    XCTAssertEqual(ItemHistory.hero(assignment: burned, reached: nil, level: 4, now: now,
                                    timeZone: utc),
                   .init(level: 4, label: "Burned", count: "1 Aug", when: "No more reviews",
                         isGrey: true, isWord: true), "the date, with no bar")
    var unknown = assignment()
    unknown.clearAvailableAt()
    XCTAssertNil(ItemHistory.hero(assignment: unknown, reached: nil, level: 4, now: now),
                 "no review time to count down to")
  }

  func testEveryState() {
    // Locked: no assignment yet.
    XCTAssertEqual(ItemHistory.hero(assignment: TKMAssignment(), reached: nil, level: 23,
                                    locked: true, now: now),
                   .init(level: 23, label: "Locked", count: "Level 23",
                         when: "Unlocks at level 23", isGrey: true, showsLevel: false,
                         isWord: true))
    // Lesson waiting: unlocked, not started.
    var lesson = TKMAssignment()
    lesson.srsStageNumber = 0
    XCTAssertEqual(ItemHistory.hero(assignment: lesson, reached: nil, level: 22, now: now),
                   .init(level: 22, label: "Lesson", count: "Ready",
                         when: "In your lessons", isWord: true))
    // Due now: the bar is full, whatever the log knows.
    var due = assignment()
    due.availableAt = seconds("2026-12-20T09:00:00.000Z")
    XCTAssertEqual(ItemHistory.hero(assignment: due, reached: nil, level: 12, now: now),
                   .init(level: 12, label: "Next review", count: "Now",
                         when: "In your reviews", bar: .through(1)))
    // Fallen back: passed before, now Apprentice 2 since it fell.
    var fallen = assignment(stage: 2)
    let steps = ItemHistory.steps(assignment: fallen, reached: date("2026-12-20T00:00:00.000Z"),
                                  now: now, timeZone: utc)
    XCTAssertEqual(steps.map { $0.stage }, [1, 5, 2], "all three filled")
    XCTAssertEqual(steps[2], .init(title: "Apprentice 2", date: "20 Dec", stage: 2))
    XCTAssertNil(ItemHistory.healthNote(fallen), "graded as usual")
    XCTAssertEqual(ItemHistory.healthNote(fallen, graded: false), "Not enough data yet",
                   "a thin log, or no statistics: said, not left out")
    // Apprentice, never passed, and burned: a note in place of a grade.
    fallen.clearPassedAt()
    XCTAssertEqual(ItemHistory.healthNote(fallen), "Not passed yet")
    var burned = assignment(stage: 9)
    burned.burnedAt = seconds("2026-08-01T01:00:00.000Z")
    XCTAssertEqual(ItemHistory.healthNote(burned), "Not graded once burned")
    XCTAssertEqual(ItemHistory.steps(assignment: burned, reached: nil, now: now, timeZone: utc)
      .map { $0.title }, ["Started", "Passed", "Burned"])
  }

  // MARK: - Since when

  private func result(_ stage: Int, _ at: String, lesson: Bool = false) -> LoggedReview {
    LoggedReview(at: date(at), day: String(at.prefix(10)), stageBefore: nil, stageAfter: stage,
                 passed: true, missed: false, isLesson: lesson)
  }

  func testSinceIsTheReviewThatReachedTheStage() {
    let log = [result(4, "2026-10-01T00:00:00.000Z"), result(5, "2026-10-03T00:00:00.000Z")]
    XCTAssertEqual(log.reached(stage: 5), log[1].at)
    XCTAssertNil(log.reached(stage: 6), "reviewed somewhere else since")
    XCTAssertNil([LoggedReview]().reached(stage: 5))
    XCTAssertEqual([log[1]].reached(stage: 5), log[1].at, "a review always changes the stage")
  }

  func testSinceAtApprentice1IsTheFirstOfTheMisses() {
    let misses = [result(1, "2026-10-04T00:00:00.000Z"), result(1, "2026-10-05T00:00:00.000Z")]
    XCTAssertEqual(([result(2, "2026-10-03T00:00:00.000Z")] + misses).reached(stage: 1),
                   misses[0].at)
    XCTAssertNil(misses.reached(stage: 1), "it may have been there before the log began")
    let lesson = result(1, "2026-10-04T00:00:00.000Z", lesson: true)
    XCTAssertEqual([lesson, misses[1]].reached(stage: 1), lesson.at)
  }

  func testTheDaysLowestStageIsTheOneAfterAMistake() {
    let log = [result(5, "2026-10-04T00:00:00.000Z"), result(3, "2026-10-04T09:00:00.000Z"),
               result(4, "2026-10-06T00:00:00.000Z")]
    XCTAssertEqual(log.healthStages, [.init(day: "2026-10-04", stage: 3),
                                      .init(day: "2026-10-06", stage: 4)])
  }

  // MARK: - The capture log

  private func answer(_ axis: String, correct: Bool?, context: String = "normal", stage: Int = 5,
                      at: String, subject: Int64 = 21510) {
    let answer = AnswerPayload(subjectId: subject, axis: axis, submittedText: "x", rawText: "x",
                               checkerResult: nil, isCorrect: correct, marked: true,
                               acceptedAnswersSnapshot: nil, encounterId: "e", sessionId: "s",
                               context: context, practiceSession: false, attemptIndex: 0,
                               presentedAt: date(at), firstInputAt: nil, editTrail: [],
                               editTrailTruncated: nil, ankiCombined: nil, skippedVia: nil,
                               assignment: AssignmentSnapshot(srsStage: stage))
    XCTAssertNotNil(store.append(TrialPayload(answer), at: date(at)))
  }

  private func reviewed(_ status: String = "submitted", stage: Int?, created: String,
                        sent: String) {
    XCTAssertNotNil(store.append(EncounterResultPayload(subjectId: 21510, assignmentId: 9,
                                                        status: status, createdAt: date(created),
                                                        meaningWrongCount: 0, readingWrongCount: 0,
                                                        after: stage
                                                          .map { AssignmentSnapshot(srsStage: $0)
                                                          }),
                                 at: date(sent)))
  }

  func testHealthReadsNormalReviewsOfThisItemOnly() {
    XCTAssertNil(store.answerSpan(), "an empty log")
    let at = "2026-12-01T02:00:00.000Z"
    answer("meaning", correct: false, at: at)
    answer("meaning", correct: false, at: at)
    answer("reading", correct: true, at: at)
    answer("meaning", correct: false, context: "retry", at: at)
    answer("meaning", correct: false, context: "primed", at: at)
    answer("meaning", correct: false, context: "practice", at: at)
    answer("meaning", correct: nil, context: "normal", at: at) // a shake
    answer("meaning", correct: false, stage: 0, at: at) // the lesson quiz
    answer("meaning", correct: false, at: "2026-12-03T02:00:00.000Z", subject: 7)
    let day = CaptureStore.day(for: date(at))
    XCTAssertEqual(store.healthAnswers(subjectId: 21510),
                   [.init(day: day, axis: "meaning", correct: false, count: 2),
                    .init(day: day, axis: "reading", correct: true, count: 1)])
    XCTAssertEqual(store.answerSpan(),
                   .init(firstDay: day, lastDay: CaptureStore
                     .day(for: date("2026-12-03T02:00:00.000Z")), answers: 9),
                   "the whole log's, not the item's")
  }

  func testReviewsAreTheOnesWaniKaniTook() {
    XCTAssertNotNil(store.append(EncounterPayload(subjectId: 21510, assignmentId: 9,
                                                  encounterId: "e", sessionId: "s",
                                                  status: "queued",
                                                  isLesson: false, srsStageBefore: 1,
                                                  meaningWrong: false, readingWrong: false,
                                                  meaningWrongCount: 0, readingWrongCount: 0,
                                                  createdAt: date("2026-12-03T00:00:00.000Z")),
                                 at: date("2026-12-03T00:00:00.000Z")))
    reviewed("lesson_started", stage: 1, created: "2026-12-01T00:00:00.000Z",
             sent: "2026-12-01T00:00:01.000Z")
    reviewed("rejected", stage: nil, created: "2026-12-02T00:00:00.000Z",
             sent: "2026-12-02T00:00:01.000Z")
    // Done offline, sent two days later: reached when it was done.
    reviewed(stage: 2, created: "2026-12-03T00:00:00.000Z", sent: "2026-12-05T00:00:00.000Z")
    let reviews = store.loggedReviews(subjectId: 21510)
    XCTAssertEqual(reviews.map { $0.stageAfter }, [1, 2])
    XCTAssertEqual(reviews.map { $0.stageBefore }, [nil, 1], "from the review's encounter")
    XCTAssertEqual(reviews.map { $0.isLesson }, [true, false])
    XCTAssertEqual(reviews.map { $0.passed }, [false, false])
    XCTAssertEqual(reviews.reached(stage: 2), date("2026-12-03T00:00:00.000Z"))
    XCTAssertEqual(reviews[1].day, CaptureStore.day(for: date("2026-12-05T00:00:00.000Z")))
    XCTAssertTrue(store.loggedReviews(subjectId: 7).isEmpty)
    XCTAssertEqual(store.lastLoggedStages(), [21510: 2])
  }

  func testAThinLog() {
    func span(_ first: String, _ answers: Int) -> ItemHealth.LogSpan {
      .init(firstDay: first, lastDay: "2026-12-28", answers: answers)
    }
    XCTAssertFalse(span("2026-12-01", 300).isThin(today: "2026-12-29"))
    XCTAssertTrue(span("2026-12-01", 299).isThin(today: "2026-12-29"), "too few answers")
    XCTAssertTrue(span("2026-12-02", 5000).isThin(today: "2026-12-29"), "27 days, a reinstall")
    // The card says "Not enough data yet" for this, where it leaves a test's hold out.
    XCTAssertTrue(ItemHistory.logIsThin(store, now: now), "an empty log")
    XCTAssertFalse(ItemHistory.logIsThin(nil, now: now), "no log at all: nothing to say")
  }

  func testNoGradeWhereSomethingItReadsIsMissing() {
    var stat = TKMReviewStatistic()
    stat.meaningCorrect = 10
    stat.meaningCurrentStreak = 10
    stat.meaningMaxStreak = 10
    stat.readingCorrect = 10
    stat.readingCurrentStreak = 10
    stat.readingMaxStreak = 10
    func grade(_ a: TKMAssignment, _ s: TKMReviewStatistic?,
               _ store: CaptureStore?) -> ItemHealth.Verdict? {
      ItemHealth.verdict(assignment: a, statistic: s, store: store,
                         now: date("2026-12-30T02:00:00.000Z"))
    }
    XCTAssertNil(grade(assignment(), stat, store), "no answers in the log")
    answer("meaning", correct: true, at: "2026-12-01T02:00:00.000Z")
    XCTAssertNil(grade(assignment(), stat, store), "one answer is a thin log")
    for _ in 0 ..< 299 {
      answer("meaning", correct: true, at: "2026-12-02T02:00:00.000Z", subject: 7)
    }
    XCTAssertEqual(grade(assignment(), stat, store), .graded(.healthy))
    var few = stat
    few.readingCorrect = 9
    XCTAssertEqual(grade(assignment(), few, store), .tooEarly, "nine readings: too early")
    XCTAssertNil(grade(assignment(), nil, store))
    XCTAssertNil(grade(assignment(), stat, nil))
    XCTAssertNil(grade(TKMAssignment(), stat, store), "a lesson not done")
  }

  // MARK: - Lifetime attempts

  private func subject(level: Int32 = 24) -> TKMSubject {
    var s = TKMSubject()
    s.id = 21510
    s.level = level
    s.japanese = "域"
    s.kanji = TKMKanji()
    return s
  }

  private func statistic() -> TKMReviewStatistic {
    var s = TKMReviewStatistic()
    s.meaningCorrect = 74
    s.meaningIncorrect = 13
    s.readingCorrect = 74
    s.readingIncorrect = 25
    return s
  }

  func testTheSplitBar() {
    // 資本 on 20 December: meaning 5 wrong where 3.1 is usual, reading none of 21.
    let meaning = ItemHistory.Attempts(axis: "meaning", wrong: 5, total: 26, average: 3.1)
    XCTAssertEqual(meaning.ratio ?? 0, 1.613, accuracy: 0.001)
    XCTAssertEqual(meaning.split, 1.613 / 3, accuracy: 0.001, "a third of each side is 1×")
    XCTAssertEqual(meaning.splitText, "1.6×")
    XCTAssertFalse(meaning.isThin)
    let reading = ItemHistory.Attempts(axis: "reading", wrong: 0, total: 21, average: 2.4)
    XCTAssertEqual([reading.ratio, reading.split], [0, 0])
    XCTAssertEqual(reading.splitText, "none wrong")

    let wild = ItemHistory.Attempts(axis: "reading", wrong: 5, total: 8, average: 0.4)
    XCTAssertEqual(wild.split, 1, "capped at 3×")
    XCTAssertEqual(wild.splitText, "12.5×", "the text says how far")
    XCTAssertTrue(wild.isThin, "under ten answers: faded")
    XCTAssertEqual(ItemHistory.Attempts(axis: "meaning", wrong: 2, total: 30).splitText,
                   "2 wrong", "no average to judge by")
    XCTAssertEqual(ItemHistory.Attempts(axis: "meaning", wrong: 2, total: 30).split, 0)
  }

  func testTheAttemptBars() throws {
    // Kanji of levels 21 to 25: 13.67% of meanings wrong, 30% of readings.
    let rates = WrongRates(items: [
      .init(type: "kanji", level: 21, meaning: .init(wrong: 1367, total: 10000),
            reading: .init(wrong: 30, total: 100)),
      .init(type: "kanji", level: 26, meaning: .init(wrong: 9, total: 10),
            reading: .init(wrong: 9, total: 10)),
    ])
    let rows = ItemHistory.attempts(subject: subject(), statistic: statistic(), rates: rates)
    XCTAssertEqual(rows.map { $0.countText },
                   ["13 of 87 wrong", "25 of 99 wrong"])
    XCTAssertEqual(rows.map { $0.spokenCount },
                   ["13 of 87 wrong, average 11.9", "25 of 99 wrong, average 29.7"])
    XCTAssertEqual(try XCTUnwrap(rows[0].average), 11.89, accuracy: 1e-9)
    XCTAssertEqual(rows.map { $0.splitText }, ["1.1×", "0.8×"])
    XCTAssertEqual(ItemHistory.Attempts(axis: "reading", wrong: 0, total: 21, average: 2.4)
      .countText, "0 of 21", "beside \"none wrong\"")
  }

  func testWithNoAveragesTheBarsAreNotJudged() {
    let rows = ItemHistory.attempts(subject: subject(), statistic: statistic(), rates: nil)
    XCTAssertEqual(rows.map { $0.countText }, ["13 of 87 wrong", "25 of 99 wrong"])
    XCTAssertTrue(rows.allSatisfy { $0.ratio == nil && $0.split == 0 })
  }

  func testNoBarForASideNeverAsked() {
    var radical = subject()
    radical.clearKanji()
    radical.radical = TKMRadical()
    XCTAssertEqual(ItemHistory.attempts(subject: radical, statistic: statistic(), rates: nil)
      .map { $0.axis }, ["meaning"])
    var kanaWord = subject()
    kanaWord.clearKanji()
    kanaWord.vocabulary = TKMVocabulary()
    XCTAssertEqual(ItemHistory.attempts(subject: kanaWord, statistic: statistic(), rates: nil)
      .map { $0.axis }, ["meaning"])
    XCTAssertTrue(ItemHistory.attempts(subject: subject(), statistic: nil, rates: nil).isEmpty)
    var hidden = statistic()
    hidden.hidden = true
    XCTAssertTrue(ItemHistory.attempts(subject: subject(), statistic: hidden, rates: nil).isEmpty)
  }

  // MARK: - Recovery

  private func custody(_ status: CustodyPlans.Status = .open, sessions: [String] = [],
                       entered: String = "2027-01-12T00:00:00.000Z") -> CustodyPlans.State {
    let plan = CustodyPlans.Plan(planId: "p", subjectId: 21510, enteredAt: entered,
                                 axes: ["meaning"], status: status)
    let at = sessions.map { LeechRules.parseInstant($0)! }
    return CustodyPlans.State(plan: plan, sessions: at,
                              clock: LeechRules.custodyClock(enteredAt: LeechRules
                                .parseInstant(entered)!, sessions: at),
                              idleSessionDays: 0, status: status, escalatedLast: [])
  }

  private let jan13 = LeechRules.date(LeechRules.parseInstant("2027-01-13T00:00:00.000Z")!)

  private func held(_ state: CustodyPlans.State?) -> ItemHistory.Hero? {
    ItemCustody.hero(state, level: 9, now: jan13, timeZone: utc)
  }

  func testTheRecoveryHero() {
    // The first session is open from entry.
    XCTAssertEqual(held(custody()),
                   .init(level: 9, label: "Recovery · 1 of 3", count: "Held",
                         when: "Next session ready now", bar: .sessions(done: 0, of: 3),
                         note: "Returns to review around 19 Jan"))
    // One done; the next opens two days after it.
    let one = held(custody(sessions: ["2027-01-12T09:00:00.000Z"]))
    XCTAssertEqual(one?.label, "Recovery · 2 of 3")
    XCTAssertEqual(one?.when, "Next session tomorrow, 9:00 AM")
    XCTAssertEqual(one?.bar, .sessions(done: 1, of: 3))
    XCTAssertEqual(one?.note, "Returns to review around 18 Jan")
    // All three done: the release is known.
    let three = held(custody(.releasing, sessions: [
      "2027-01-12T09:00:00.000Z", "2027-01-14T09:00:00.000Z", "2027-01-16T09:00:00.000Z",
    ]))
    XCTAssertEqual(three?.label, "Recovery · 3 of 3 done")
    XCTAssertEqual(three?.when, "Returns to review 18 Jan, 9:00 AM")
    XCTAssertEqual(three?.bar, .sessions(done: 3, of: 3))
    XCTAssertEqual(three?.note, "", "the release is in the line above")
  }

  func testNoRecoveryHeroOnceItEnds() {
    for status in [CustodyPlans.Status.released, .lapsed] {
      XCTAssertNil(held(custody(status)), status.rawValue)
    }
    XCTAssertNil(held(nil), "no plan: a control item, or none at all")
  }
}
