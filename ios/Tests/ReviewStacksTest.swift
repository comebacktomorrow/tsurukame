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

/// F3: the review stacks, D26's reinforcement and its outcomes.
class ReviewStacksTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!
  private var saved: (enabled: Bool, fallen: Bool, leeches: Bool, fallenBatch: Int,
                      leechesBatch: Int, limitOn: Bool, limit: Int)!

  /// 2026-09-21T13:46:40Z.
  private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
  private let hour: TimeInterval = 3600
  private let day: TimeInterval = 24 * 3600

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("review-stacks-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
    saved = (CaptureSettings.enabled, CaptureSettings.fallenStackStored,
             CaptureSettings.leechesStackStored, CaptureSettings.fallenBatchSize,
             CaptureSettings.leechesBatchSize, Settings.reviewItemsLimitEnabled,
             Settings.reviewItemsLimit)
    CaptureSettings.enabled = true
  }

  override func tearDownWithError() throws {
    CaptureSettings.enabled = saved.enabled
    CaptureSettings.fallenStackStored = saved.fallen
    CaptureSettings.leechesStackStored = saved.leeches
    CaptureSettings.fallenBatchSize = saved.fallenBatch
    CaptureSettings.leechesBatchSize = saved.leechesBatch
    Settings.reviewItemsLimitEnabled = saved.limitOn
    Settings.reviewItemsLimit = saved.limit
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Helpers

  private func rows() throws -> [[String: Any]] {
    let url = directory.appendingPathComponent("all.jsonl")
    _ = try store.writeEverything(to: url)
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
      try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
    }
  }

  private func rows(_ kind: String) throws -> [[String: Any]] {
    try rows().filter { $0["kind"] as? String == kind }
  }

  private func reviewItem(_ id: Int64, stage: Int32, passed: Bool,
                          availableAt: Int32 = 1_789_990_000) -> ReviewItem {
    var a = TKMAssignment()
    a.id = id + 1000
    a.subjectID = id
    a.subjectType = .kanji
    a.srsStageNumber = stage
    a.availableAt = availableAt
    if passed { a.passedAt = 1_780_000_000 }
    var s = TKMSubject()
    s.id = id
    s.japanese = "字"
    s.kanji = TKMKanji()
    return ReviewItem(assignment: a, subject: s)
  }

  /// A subject whose first failure on `t0`'s UTC day falls in D26's arm.
  private func subject(in arm: LeechRules.Arm, from start: Int64 = 1) -> Int64 {
    var id = start
    while LeechRules.holdoutArm(subjectId: Int(id), missAt: t0).arm != arm { id += 1 }
    return id
  }

  /// A passed item missed at Guru 2 (stage 6), landing at Apprentice 4: the trough's first
  /// failure, not custody's trigger. Next review 2 days on, as WaniKani gives Apprentice 4.
  private func fall(_ id: Int64, at: Date? = nil, reading: Bool = true,
                    meaning: Bool = false) -> Reinforcement.Review {
    let at = at ?? t0
    return Reinforcement.Review(subjectId: id, assignmentId: id + 1000, createdAt: at,
                                passed: true, stageBefore: 6,
                                passedAt: at.addingTimeInterval(-60 * day),
                                availableAt: at.addingTimeInterval(-hour), stageAfter: 4,
                                nextReviewAt: at.addingTimeInterval(2 * day),
                                meaningWrong: meaning, readingWrong: reading, at: at)
  }

  // MARK: - Off is today's single queue

  func testBothStacksAreOffByDefault() {
    XCTAssertFalse(CaptureSettings.$fallenStackStored.defaultValue)
    XCTAssertFalse(CaptureSettings.$leechesStackStored.defaultValue)
    XCTAssertEqual(CaptureSettings.$leechesBatchSize.defaultValue, 10)
    XCTAssertEqual(CaptureSettings.$fallenBatchSize.defaultValue, 0, "all")
    XCTAssertTrue(CaptureSettings.$showLeechesCount.defaultValue)
    XCTAssertFalse(ReviewStacks.Switches.off.anyOn)
  }

  /// A fixture queue with something for every stack: with both switches off it all stays in
  /// Reviews, the same objects in the same order, whatever the membership and overflow say.
  func testWithBothSwitchesOffTheQueueIsTodaysSingleQueue() {
    let queue = [
      reviewItem(1, stage: 3, passed: true), // fallen
      reviewItem(2, stage: 6, passed: true), // a leech
      reviewItem(3, stage: 2, passed: false), // a new item
      reviewItem(4, stage: 7, passed: true), // a leech, overflowed
      reviewItem(5, stage: 1, passed: true), // fallen
      reviewItem(6, stage: 8, passed: true),
    ]
    var asked = 0
    let split = ReviewStacks.partition(queue, switches: .off) { item -> ReviewStacks.Placement in
      asked += 1
      let id = item.assignment.subjectID
      return ReviewStacks.Placement(passed: item.assignment.hasPassedAt,
                                    stage: Int(item.assignment.srsStageNumber),
                                    leechMember: id == 2 || id == 4, overflowed: id == 4)
    }
    XCTAssertEqual(split.reviews.map { ObjectIdentifier($0) }, queue.map { ObjectIdentifier($0) })
    XCTAssertTrue(split.fallen.isEmpty)
    XCTAssertTrue(split.leeches.isEmpty)
    XCTAssertEqual(asked, 0, "off, nothing about an item is even looked at")

    // And Reviews' one opening is today's: the app's own Limit session size, or everything.
    Settings.reviewItemsLimitEnabled = false
    XCTAssertEqual(StackQueues.opening(.reviews, of: queue).count, 6)
    Settings.reviewItemsLimitEnabled = true
    Settings.reviewItemsLimit = 4
    XCTAssertEqual(StackQueues.opening(.reviews, of: queue).map { $0.assignment.subjectID },
                   [1, 2, 3, 4])
  }

  func testOnTheStacksSplitTheQueueKeepingItsOrder() {
    let queue = [
      reviewItem(1, stage: 3, passed: true),
      reviewItem(2, stage: 6, passed: true),
      reviewItem(3, stage: 2, passed: false),
      reviewItem(4, stage: 7, passed: true),
      reviewItem(5, stage: 1, passed: true),
      reviewItem(6, stage: 5, passed: true),
      reviewItem(7, stage: 8, passed: true),
    ]
    let members: Set<Int64> = [2, 4, 6, 7]
    func split(_ switches: ReviewStacks.Switches) -> ReviewStacks.Partition<ReviewItem> {
      ReviewStacks.partition(queue, switches: switches) { item in
        let id = item.assignment.subjectID
        return ReviewStacks.Placement(passed: item.assignment.hasPassedAt,
                                      stage: Int(item.assignment.srsStageNumber),
                                      leechMember: members.contains(id), overflowed: id == 4)
      }
    }
    func ids(_ items: [ReviewItem]) -> [Int64] { items.map { $0.assignment.subjectID } }

    let both = split(ReviewStacks.Switches(fallen: true, leeches: true))
    XCTAssertEqual(ids(both.fallen), [1, 5])
    XCTAssertEqual(ids(both.leeches), [2, 6, 7])
    XCTAssertEqual(ids(both.reviews), [3, 4], "an overflowed leech review is back in Reviews")

    let fallenOnly = split(ReviewStacks.Switches(fallen: true, leeches: false))
    XCTAssertEqual(ids(fallenOnly.fallen), [1, 5])
    XCTAssertEqual(ids(fallenOnly.reviews), [2, 3, 4, 6, 7])

    let leechesOnly = split(ReviewStacks.Switches(fallen: false, leeches: true))
    XCTAssertEqual(ids(leechesOnly.leeches), [2, 6, 7])
    XCTAssertEqual(ids(leechesOnly.reviews), [1, 3, 4, 5])
  }

  func testEachStackOpensInItsOwnOrderAndBatch() {
    let queue = (1 ... 14).map { i in
      reviewItem(Int64(i), stage: 6, passed: true, availableAt: Int32(1_789_990_000 - i * 60))
    }
    CaptureSettings.leechesBatchSize = 10
    let leeches = StackQueues.opening(.leeches, of: queue)
    XCTAssertEqual(leeches.count, 10)
    XCTAssertEqual(leeches.first?.assignment.subjectID, 14,
                   "as WaniKani has them due, oldest first")
    CaptureSettings.leechesBatchSize = 0
    XCTAssertEqual(StackQueues.opening(.leeches, of: queue).count, 14, "0 is all")

    CaptureSettings.fallenBatchSize = 0
    XCTAssertEqual(StackQueues.opening(.fallen, of: queue).map { $0.assignment.subjectID },
                   Array(1 ... 14), "the app's own order")
    CaptureSettings.fallenBatchSize = 5
    XCTAssertEqual(StackQueues.opening(.fallen, of: queue).count, 5)
  }

  // MARK: - The enhanced leech score

  func testTheEnhancedScoreIsTheSinksEnhancedLeech() throws {
    typealias A = ReviewStacks.AxisStats
    // The worse axis: meaning's streak softened to a quarter of its best run (8 → 2): 4 / 2^1.5.
    let score = try XCTUnwrap(ReviewStacks.enhancedScore(meaning: A(correct: 10, incorrect: 4,
                                                                    currentStreak: 1, maxStreak: 8),
                                                         reading: A(correct: 9, incorrect: 3,
                                                                    currentStreak: 3,
                                                                    maxStreak: 3)))
    XCTAssertEqual(score, 4 / pow(2, 1.5), accuracy: 1e-12)
    // A radical: no reading asked, so only meaning counts.
    XCTAssertEqual(try XCTUnwrap(ReviewStacks.enhancedScore(meaning: A(correct: 4, incorrect: 2,
                                                                       currentStreak: 1,
                                                                       maxStreak: 1),
      reading: A(correct: 0, incorrect: 0,
                 currentStreak: 0,
                 maxStreak: 0))), 2,
                   accuracy: 1e-12)
    // A streak of 0 on an asked axis has no score; nothing asked, none at all.
    XCTAssertNil(ReviewStacks.enhancedScore(meaning: A(correct: 0, incorrect: 3, currentStreak: 0,
                                                       maxStreak: 0),
                                            reading: A(correct: 0, incorrect: 0, currentStreak: 0,
                                                       maxStreak: 0)))
    XCTAssertNil(ReviewStacks.enhancedScore(meaning: A(correct: 0, incorrect: 0, currentStreak: 0,
                                                       maxStreak: 0),
                                            reading: A(correct: 0, incorrect: 0,
                                                       currentStreak: 0, maxStreak: 0)))

    var stat = TKMReviewStatistic()
    stat.meaningCorrect = 10
    stat.meaningIncorrect = 4
    stat.meaningCurrentStreak = 1
    stat.meaningMaxStreak = 8
    XCTAssertEqual(try XCTUnwrap(ReviewStacks.enhancedScore(stat)), 4 / pow(2, 1.5),
                   accuracy: 1e-12)
  }

  // MARK: - Leech membership

  func testMembershipIsSeededOnceThenStickyUntilBurnedOrBelowGuru() {
    typealias O = ReviewStacks.Observed
    let first = ReviewStacks.updatedMembership([:], observed: [
      O(subjectId: 1, stage: 6, passed: true, enhanced: 1.5), // a leech
      O(subjectId: 2, stage: 6, passed: true, enhanced: 0.5),
      O(subjectId: 3, stage: 4, passed: true, enhanced: 3), // below Guru 1
      O(subjectId: 4, stage: 9, passed: true, enhanced: 3), // burned
      O(subjectId: 5, stage: 4, passed: false, enhanced: 2),
    ], seeded: false)
    XCTAssertEqual(first.filter { $0.value.member }.keys.sorted(), [1])

    let second = ReviewStacks.updatedMembership(first, observed: [
      O(subjectId: 1, stage: 7, passed: true, enhanced: 0.2), // sticky through a better score
      O(subjectId: 2, stage: 7, passed: true, enhanced: 4), // decided at Guru 1, not after
      O(subjectId: 3, stage: 5, passed: true, enhanced: 3), // reaches Guru 1 a leech
      O(subjectId: 5, stage: 5, passed: true, enhanced: 0.9), // reaches Guru 1 clean
      O(subjectId: 6, stage: 1, passed: false, enhanced: nil), // a new lesson
    ], seeded: true)
    XCTAssertEqual(second.filter { $0.value.member }.keys.sorted(), [1, 3])
    XCTAssertEqual(second[6], ReviewStacks.Membership(member: false, stage: 1))

    let third = ReviewStacks.updatedMembership(second, observed: [
      O(subjectId: 1, stage: 4, passed: true, enhanced: 5), // falls below Guru 1: out
      O(subjectId: 3, stage: 9, passed: true, enhanced: 5), // burns: out
    ], seeded: true)
    XCTAssertTrue(third.values.allSatisfy { !$0.member })
    let back = ReviewStacks.updatedMembership(third, observed: [
      O(subjectId: 1, stage: 5, passed: true, enhanced: 2), // back at Guru 1: decided again
    ], seeded: true)
    XCTAssertEqual(back[1]?.member, true)
  }

  // MARK: - The Leeches stack's threshold

  func testOneLeechThresholdFixedWhileTheTestsRun() throws {
    try needsPlan()
    XCTAssertEqual(LeechRules.sharedLeechThreshold, 1.0)
    XCTAssertTrue(CaptureSettings.leechThresholdLocked)
    XCTAssertEqual(CaptureSettings.leechThreshold, 1.0, "the stack: always the shared 1.0")
    let saved = Settings.leechThreshold
    defer { Settings.leechThreshold = saved }
    Settings.leechThreshold = 2.5
    XCTAssertEqual(CaptureSettings.leechThreshold, 1.0, "upstream's setting never feeds the stack")
    XCTAssertEqual(CaptureSettings.reviewAllLeechesThreshold, 1.0,
                   "locked: Review all leeches ignores it too")
  }

  func testMembershipFollowsAnExplicitThreshold() {
    typealias O = ReviewStacks.Observed
    let items = [
      O(subjectId: 1, stage: 6, passed: true, enhanced: 0.6),
      O(subjectId: 2, stage: 6, passed: true, enhanced: 1.0),
      O(subjectId: 3, stage: 6, passed: true, enhanced: 1.8),
      O(subjectId: 4, stage: 6, passed: true, enhanced: nil),
    ]
    func members(_ m: [Int64: ReviewStacks.Membership]) -> [Int64] {
      m.filter { $0.value.member }.keys.sorted()
    }
    // Seeding: the default is the shared 1.0, inclusive.
    XCTAssertEqual(members(ReviewStacks.updatedMembership([:], observed: items, seeded: false)),
                   [2, 3])
    XCTAssertEqual(members(ReviewStacks.updatedMembership([:], observed: items, seeded: false,
                                                          threshold: 1.0)), [2, 3])
    XCTAssertEqual(members(ReviewStacks.updatedMembership([:], observed: items, seeded: false,
                                                          threshold: 0.5)), [1, 2, 3])
    XCTAssertEqual(members(ReviewStacks.updatedMembership([:], observed: items, seeded: false,
                                                          threshold: 1.5)), [3])

    // Reaching Guru 1 is decided at the threshold; staying is sticky whatever it is.
    let below = Dictionary(uniqueKeysWithValues: items.map {
      ($0.subjectId, ReviewStacks.Membership(member: false, stage: 4))
    })
    let up = items.map { O(subjectId: $0.subjectId, stage: 5, passed: true, enhanced: $0.enhanced) }
    let atTwo = ReviewStacks.updatedMembership(below, observed: up, seeded: true, threshold: 2)
    XCTAssertEqual(members(atTwo), [])
    let atHalf = ReviewStacks.updatedMembership(below, observed: up, seeded: true, threshold: 0.5)
    XCTAssertEqual(members(atHalf), [1, 2, 3])
    let later = up.map { O(subjectId: $0.subjectId, stage: 6, passed: true, enhanced: 0.1) }
    XCTAssertEqual(members(ReviewStacks.updatedMembership(atHalf, observed: later, seeded: true,
                                                          threshold: 5)), [1, 2, 3])

    // The rule itself: the default argument is the shared 1.0.
    XCTAssertTrue(LeechRules.leechSeed(stage: 6, passed: true, enhanced: 1.0))
    XCTAssertFalse(LeechRules.leechSeed(stage: 6, passed: true, enhanced: 1.0, threshold: 1.01))
    XCTAssertTrue(LeechRules.leechStep(member: false, stageBefore: 4, stageAfter: 5,
                                       enhanced: 0.7, threshold: 0.7))
    XCTAssertFalse(LeechRules.leechStep(member: false, stageBefore: 4, stageAfter: 5,
                                        enhanced: 0.7))
  }

  func testMembershipAndWaitsAreKeptInTheStore() {
    XCTAssertFalse(store.leechesSeeded)
    store.recordLeeches([1: .init(member: true, stage: 6), 2: .init(member: false, stage: 3)],
                        threshold: 1)
    XCTAssertTrue(store.leechesSeeded)
    XCTAssertEqual(store.leechMembership()[1], ReviewStacks.Membership(member: true, stage: 6))
    XCTAssertEqual(store.leechMembership().count, 2)
    store.setLeechWaits([1: .init(availableAt: 5, firstDay: "2026-12-01")])
    XCTAssertEqual(store.leechWaits(), [1: .init(availableAt: 5, firstDay: "2026-12-01")])
    store.setLeechWaits([:])
    XCTAssertTrue(store.leechWaits().isEmpty)
  }

  // MARK: - Overflow

  func testALeechReviewOverflowsAfter14SessionDaysUnworked() {
    let days = (2 ... 15).map { String(format: "2026-12-%02d", $0) }
    XCTAssertFalse(ReviewStacks.overflowed(firstDay: "2026-12-01", sessionDays: Array(days
        .prefix(13))))
    XCTAssertTrue(ReviewStacks.overflowed(firstDay: "2026-12-01", sessionDays: days))
    // The day it was first shown, earlier days and repeats don't count: only review days after.
    XCTAssertFalse(ReviewStacks.overflowed(firstDay: "2026-12-01",
                                           sessionDays: ["2026-11-20", "2026-12-01"] +
                                             Array(days.prefix(13)) + Array(days.prefix(13))))
  }

  func testReviewSessionDaysAreTheDaysWithAReviewNotALesson() {
    func encounter(lesson: Bool, at: Date) {
      store.append(EncounterPayload(subjectId: 1, assignmentId: 1, encounterId: "e",
                                    sessionId: "s", status: "queued", isLesson: lesson,
                                    srsStageBefore: 1, meaningWrong: false, readingWrong: false,
                                    meaningWrongCount: 0, readingWrongCount: 0, createdAt: at),
                   at: at)
    }
    encounter(lesson: false, at: t0)
    encounter(lesson: false, at: t0.addingTimeInterval(60))
    encounter(lesson: true, at: t0.addingTimeInterval(3 * day))
    encounter(lesson: false, at: t0.addingTimeInterval(5 * day))
    XCTAssertEqual(store.reviewSessionDays().sorted(),
                   [CaptureStore.day(for: t0),
                    CaptureStore.day(for: t0.addingTimeInterval(5 * day))])
  }

  // MARK: - The trough before a review

  func testTheTroughIsReadFromTheAssignment() {
    typealias T = LeechRules.TroughState
    let passedAt = t0.addingTimeInterval(-30 * day)
    XCTAssertEqual(ReviewStacks.troughBefore(passed: false, stage: 3, passedAt: nil,
                                             availableAt: nil), T())
    XCTAssertEqual(ReviewStacks.troughBefore(passed: true, stage: 6, passedAt: passedAt,
                                             availableAt: t0), T())
    XCTAssertEqual(ReviewStacks.troughBefore(passed: true, stage: 3, passedAt: passedAt,
                                             availableAt: t0), T(inTrough: true, failures: 1))
    // Guru 1 a week after passed_at, less WaniKani's rounding to the hour: the first arrival.
    let firstArrival = passedAt.addingTimeInterval(7 * day - 40 * 60)
    XCTAssertEqual(ReviewStacks.troughBefore(passed: true, stage: 5, passedAt: passedAt,
                                             availableAt: firstArrival), T())
    // Guru 1 long after passed_at: climbed back from the trough.
    XCTAssertEqual(ReviewStacks.troughBefore(passed: true, stage: 5, passedAt: passedAt,
                                             availableAt: t0), T(inTrough: true, failures: 1))
    XCTAssertNil(ReviewStacks.troughBefore(passed: true, stage: 5, passedAt: nil,
                                           availableAt: t0))
  }

  // MARK: - D26: which track, which arm, which window

  func testAFirstFailureIsHashedAndTheReinforceHalfGetsAWindow() throws {
    try needsPlan(anyPlan: true)
    let reinforce = subject(in: .reinforce)
    let decision = try XCTUnwrap(Reinforcement.decide(fall(reinforce)))
    XCTAssertEqual(decision.track, .firstFailure)
    XCTAssertEqual(decision.holdout?.arm, .reinforce)
    XCTAssertEqual(decision.window,
                   LeechRules.reinforcementWindow(missAt: t0,
                                                  nextReviewAt: t0.addingTimeInterval(2 * day),
                                                  landed: 4))
    XCTAssertTrue(decision.makesPlan)

    let none = subject(in: .none)
    let held = try XCTUnwrap(Reinforcement.decide(fall(none)))
    XCTAssertEqual(held.track, .firstFailure)
    XCTAssertEqual(held.holdout?.arm, LeechRules.Arm.none)
    XCTAssertNil(held.window)
    XCTAssertFalse(held.makesPlan)
  }

  func testCustodyLaterFailuresAndCorrectReviewsAreNotHashed() throws {
    let id = subject(in: .reinforce)
    var custody = fall(id)
    custody.stageAfter = 2 // landing at Apprentice 2 meets custody's trigger: custody wins (D62)
    let c = try XCTUnwrap(Reinforcement.decide(custody))
    XCTAssertEqual(c.track, .custody)
    XCTAssertNil(c.holdout)

    var later = fall(id)
    later.stageBefore = 4 // already in the trough: the second rung, the sink's to elect
    later.stageAfter = 3
    let l = try XCTUnwrap(Reinforcement.decide(later))
    XCTAssertEqual(l.track, .laterFailure)
    XCTAssertNil(l.holdout)

    var correct = fall(id)
    correct.readingWrong = false
    correct.stageAfter = 7
    XCTAssertEqual(try XCTUnwrap(Reinforcement.decide(correct)).track, nil)

    var unpassed = fall(id)
    unpassed.passed = false
    unpassed.stageBefore = 4
    unpassed.stageAfter = 3
    XCTAssertEqual(try XCTUnwrap(Reinforcement.decide(unpassed)).track, nil)
  }

  // MARK: - Plan items and their outcomes

  func testWithFallenOffAMissMakesNothing() throws {
    let review = fall(subject(in: .reinforce))
    XCTAssertNil(Reinforcement.reviewFinished(review, store: store, now: t0, fallenOn: false))
    XCTAssertTrue(store.owedPlans().isEmpty)
    XCTAssertTrue(try rows().isEmpty, "no hash, no plan item, no event")

    // And through the recorder WaniKani's answers go through: only the result is written.
    var progress = TKMProgress()
    progress.assignment.id = review.assignmentId
    progress.assignment.subjectID = review.subjectId
    progress.assignment.srsStageNumber = 6
    progress.assignment.passedAt = Int32(t0.timeIntervalSince1970 - 60 * day)
    progress.assignment.availableAt = Int32(t0.timeIntervalSince1970 - hour)
    progress.readingWrong = true
    progress.readingWrongCount = 1
    progress.createdAt = Int32(t0.timeIntervalSince1970)
    var updated = TKMAssignment()
    updated.srsStageNumber = 4
    updated.availableAt = Int32(t0.timeIntervalSince1970 + 2 * day)
    CaptureSubmissions.record(progress, updated: updated, rejected: false, store: store, now: t0,
                              fallenOn: false)
    XCTAssertEqual(try rows().map { $0["kind"] as? String }, ["encounter-result"])
    CaptureSubmissions.record(progress, updated: updated, rejected: false, store: store, now: t0,
                              fallenOn: true)
    XCTAssertEqual(try rows("plan-item").count, 1, "the same review, with Fallen on")
  }

  func testTheReinforceArmMakesAPlanItemJoinedToItsEncounter() throws {
    try needsPlan(anyPlan: true)
    let id = subject(in: .reinforce)
    let review = fall(id, meaning: true)
    store.append(EncounterPayload(subjectId: id, assignmentId: review.assignmentId,
                                  encounterId: "enc-1", sessionId: "review-session",
                                  status: "queued", isLesson: false, srsStageBefore: 6,
                                  meaningWrong: true, readingWrong: true, meaningWrongCount: 1,
                                  readingWrongCount: 1, createdAt: t0, reviewStack: "reviews"),
                 at: t0)
    let plan = try XCTUnwrap(Reinforcement.reviewFinished(review, store: store, now: t0,
                                                          fallenOn: true))
    XCTAssertEqual(store.owedPlans(), [plan])
    XCTAssertEqual(plan.axes, ["meaning", "reading"])

    let row = try XCTUnwrap(rows("plan-item").first)
    let window = try XCTUnwrap(LeechRules.reinforcementWindow(missAt: t0,
                                                              nextReviewAt: t0
                                                                .addingTimeInterval(2 * day),
                                                              landed: 4))
    XCTAssertEqual(row["plan_id"] as? String, plan.planId)
    XCTAssertEqual(row["subject_id"] as? Int, Int(id))
    XCTAssertEqual(row["track"] as? String, "reinforcement")
    XCTAssertEqual(row["arm"] as? String, "reinforce")
    XCTAssertEqual(row["axes"] as? [String], ["meaning", "reading"])
    XCTAssertEqual(row["cause_encounter_id"] as? String, "enc-1")
    XCTAssertEqual(row["session_id"] as? String, "review-session")
    XCTAssertEqual(row["landed_stage"] as? Int, 4)
    XCTAssertEqual(row["opens_at"] as? String, LeechRules.isoString(window.opensAt))
    XCTAssertEqual(row["closes_at"] as? String, LeechRules.isoString(window.closesAt))
    XCTAssertEqual(row["made_by"] as? String, "phone")
    XCTAssertEqual(row["rules_version"] as? String, "leech_rules_v1")

    // The none arm makes nothing.
    XCTAssertNil(Reinforcement.reviewFinished(fall(subject(in: .none)), store: store, now: t0,
                                              fallenOn: true))
    XCTAssertEqual(try rows("plan-item").count, 1)
  }

  // MARK: - Stock recent mistakes leaves out D26 falls while Fallen is on (2026-12-06)

  /// The item's next ordinary review after `fall`, two days on, answered correctly.
  private func nextReview(_ id: Int64, at: Date? = nil) -> Reinforcement.Review {
    let at = at ?? t0.addingTimeInterval(2 * day)
    return Reinforcement.Review(subjectId: id, assignmentId: id + 1000, createdAt: at,
                                passed: true, stageBefore: 4,
                                passedAt: t0.addingTimeInterval(-60 * day),
                                availableAt: at, stageAfter: 5,
                                nextReviewAt: at.addingTimeInterval(7 * day),
                                meaningWrong: false, readingWrong: false, at: at)
  }

  func testBothArmsAreHeldFromRecentMistakesUntilTheirNextReview() throws {
    try needsPlan(anyPlan: true)
    let holdout = subject(in: .none), reinforce = subject(in: .reinforce)
    Reinforcement.reviewFinished(fall(holdout), store: store, now: t0, fallenOn: true)
    Reinforcement.reviewFinished(fall(reinforce), store: store, now: t0, fallenOn: true)
    XCTAssertEqual(Reinforcement.heldFromRecentMistakes(store: store, fallenOn: true),
                   [holdout, reinforce])
    let held = store.heldFalls
    XCTAssertEqual(held[holdout]?.arm, "none")
    XCTAssertEqual(held[reinforce]?.arm, "reinforce")
    XCTAssertEqual(held[holdout]?.missAt, LeechRules.millis(t0))
    XCTAssertEqual(held[holdout]?.nextReviewAt, LeechRules.millis(t0.addingTimeInterval(2 * day)))

    // The holdout's next review lifts its hold; the other stays held.
    Reinforcement.reviewFinished(nextReview(holdout), store: store,
                                 now: t0.addingTimeInterval(2 * day), fallenOn: true)
    XCTAssertEqual(Reinforcement.heldFromRecentMistakes(store: store, fallenOn: true), [reinforce])
    // So does the reinforce arm's, failed or not.
    var again = nextReview(reinforce)
    again.readingWrong = true
    again.stageAfter = 3
    Reinforcement.reviewFinished(again, store: store, now: again.at, fallenOn: true)
    XCTAssertEqual(Reinforcement.heldFromRecentMistakes(store: store, fallenOn: true), [],
                   "a later failure in the trough is not a D26 first failure")
  }

  func testNothingIsHeldWithFallenOff() throws {
    try needsPlan(anyPlan: true)
    let holdout = subject(in: .none), reinforce = subject(in: .reinforce)
    Reinforcement.reviewFinished(fall(holdout), store: store, now: t0, fallenOn: false)
    Reinforcement.reviewFinished(fall(reinforce), store: store, now: t0, fallenOn: false)
    XCTAssertTrue(store.heldFalls.isEmpty, "Fallen off records nothing")
    XCTAssertEqual(Reinforcement.heldFromRecentMistakes(store: store, fallenOn: false), [])

    // Held with Fallen on, then Fallen switched off: recent mistakes is as before.
    Reinforcement.reviewFinished(fall(holdout), store: store, now: t0, fallenOn: true)
    XCTAssertEqual(Reinforcement.heldFromRecentMistakes(store: store, fallenOn: true), [holdout])
    XCTAssertEqual(Reinforcement.heldFromRecentMistakes(store: store, fallenOn: false), [])
    XCTAssertEqual(Reinforcement.heldFromRecentMistakes(store: nil, fallenOn: true), [])
  }

  func testAHoldWhoseReviewWasNeverRecordedIsDroppedAfterThirtyDays() throws {
    try needsPlan(anyPlan: true)
    let first = subject(in: .none)
    let second = subject(in: .none, from: first + 1)
    Reinforcement.reviewFinished(fall(first), store: store, now: t0, fallenOn: true)
    let later = t0.addingTimeInterval(31 * day)
    Reinforcement.reviewFinished(fall(second, at: later), store: store, now: later,
                                 fallenOn: true)
    XCTAssertEqual(Set(store.heldFalls.keys), [second])
  }

  func testTheFallenStackOffersAPlanOnlyInsideItsWindow() throws {
    let plan = try XCTUnwrap(Reinforcement.reviewFinished(fall(subject(in: .reinforce)),
                                                          store: store, now: t0, fallenOn: true))
    let opens = LeechRules.date(plan.opensAt), closes = LeechRules.date(plan.closesAt)
    XCTAssertTrue(Reinforcement.offered(store: store, now: t0).isEmpty, "not open yet")
    XCTAssertEqual(Reinforcement.offered(store: store, now: opens), [plan])
    XCTAssertEqual(Reinforcement.offered(store: store, now: closes.addingTimeInterval(-1)), [plan])
    XCTAssertTrue(Reinforcement.offered(store: store, now: closes).isEmpty)
  }

  func testFallenOffersOwedPracticeFirstThenItsReviews() {
    func plan(_ id: String, closes: LeechRules.Millis) -> CaptureStore.Plan {
      CaptureStore.Plan(planId: id, subjectId: 9, track: Reinforcement.track, axes: ["reading"],
                        opensAt: 0, closesAt: closes)
    }
    var due = ReviewStacks.Partition<ReviewItem>()
    var stacks = StackQueues(due: due, reinforcements: [])
    XCTAssertEqual(stacks.fallenOpening, .nothing)

    due.fallen = [reviewItem(5, stage: 1, passed: true), reviewItem(7, stage: 2, passed: true)]
    stacks = StackQueues(due: due, reinforcements: [])
    XCTAssertEqual(stacks.fallenOpening, .reviews)

    // Offered plans come soonest-closing first (`Reinforcement.offered`); the first one opens.
    stacks = StackQueues(due: due, reinforcements: [plan("a", closes: 10), plan("b", closes: 20)])
    XCTAssertEqual(stacks.fallenOpening, .practice(planId: "a"))

    stacks = StackQueues(due: ReviewStacks.Partition(), reinforcements: [plan("b", closes: 20)])
    XCTAssertEqual(stacks.fallenOpening, .practice(planId: "b"), "practice with no reviews due")
  }

  func testOfferedPlansAreSoonestClosingFirst() throws {
    for (id, closes) in [("late", 3000), ("soon", 2000), ("mid", 2500)] {
      store.insertPlan(CaptureStore.Plan(planId: id, subjectId: 9, track: Reinforcement.track,
                                         axes: ["meaning"], opensAt: 1000,
                                         closesAt: LeechRules.Millis(closes)))
    }
    XCTAssertEqual(Reinforcement.offered(store: store, now: Date(timeIntervalSince1970: 1.5))
      .map { $0.planId }, ["soon", "mid", "late"])
  }

  func testAWindowThatClosesUnworkedIsMissed() throws {
    let plan = try XCTUnwrap(Reinforcement.reviewFinished(fall(subject(in: .reinforce)),
                                                          store: store, now: t0, fallenOn: true))
    let closes = LeechRules.date(plan.closesAt)
    Reinforcement.sweep(store: store, now: closes.addingTimeInterval(-1))
    XCTAssertEqual(store.owedPlans().count, 1)
    Reinforcement.sweep(store: store, now: closes)
    Reinforcement.sweep(store: store, now: closes.addingTimeInterval(60)) // once only
    XCTAssertTrue(store.owedPlans().isEmpty)
    let outcomes = try rows("plan-outcome")
    XCTAssertEqual(outcomes.count, 1)
    XCTAssertEqual(outcomes[0]["outcome"] as? String, "missed")
    XCTAssertEqual(outcomes[0]["plan_id"] as? String, plan.planId)
    XCTAssertTrue(outcomes[0]["session_id"] is NSNull, "no session did it")
    XCTAssertEqual(outcomes[0]["session_index"] as? Int, 0)
    XCTAssertEqual(outcomes[0]["steps"] as? [String], [])
  }

  func testAMissWhileOwedSupersedesTheReinforcement() throws {
    let id = subject(in: .reinforce)
    let plan = try XCTUnwrap(Reinforcement.reviewFinished(fall(id), store: store, now: t0,
                                                          fallenOn: true))
    // Failing again while it is still owed (here, inside the window): superseded, and being a
    // later failure in the trough, nothing new on the phone.
    var again = fall(id, at: LeechRules.date(plan.opensAt))
    again.stageBefore = 4
    again.stageAfter = 3
    XCTAssertNil(Reinforcement.reviewFinished(again, store: store, now: again.at, fallenOn: true))
    let outcome = try XCTUnwrap(rows("plan-outcome").first)
    XCTAssertEqual(outcome["outcome"] as? String, "superseded")
    XCTAssertTrue(store.owedPlans().isEmpty)
  }

  func testASessionThatRecallsEverySideIsDoneAndPrimesTheNextReview() throws {
    let id = subject(in: .reinforce)
    let plan = try XCTUnwrap(Reinforcement.reviewFinished(fall(id, meaning: true), store: store,
                                                          now: t0, fallenOn: true))
    let runner = PracticeRunner(plan: PracticePlan(planId: plan.planId, subjectId: id,
                                                   failedSides: [.meaning, .reading], steps: []))
    { _ in nil }
    XCTAssertEqual(runner.steps, [.typed(.meaning), .typed(.reading)], "typed recall only")

    // Closed after one side: counted and primed, but not done, so still owed.
    runner.answerTyped(correct: true, marked: true)
    Reinforcement.sessionEnded(plan, outcome: runner.outcome, sessionId: "practice-1",
                               answered: true, store: store, now: t0)
    XCTAssertEqual(store.owedPlans().map { $0.sessions }, [1])
    XCTAssertTrue(try rows("plan-outcome").isEmpty)
    XCTAssertEqual(store.primedSubjects(), [id])

    let second = PracticeRunner(plan: runner.plan) { _ in nil }
    second.answerTyped(correct: false, marked: true)
    second.answerTyped(correct: true, marked: true)
    second.answerTyped(correct: true, marked: true)
    Reinforcement.sessionEnded(plan, outcome: second.outcome, sessionId: "practice-2",
                               answered: true, store: store, now: t0)
    XCTAssertTrue(store.owedPlans().isEmpty)
    let row = try XCTUnwrap(rows("plan-outcome").first)
    XCTAssertEqual(row["outcome"] as? String, "done")
    XCTAssertEqual(row["session_id"] as? String, "practice-2")
    XCTAssertEqual(row["session_index"] as? Int, 2)
    XCTAssertEqual(row["steps"] as? [String], ["typed_recall", "typed_recall"])
    XCTAssertEqual(row["attempts"] as? [String: Int], ["meaning": 2, "reading": 1])
    XCTAssertEqual(row["escalated"] as? Bool, false)
    // A done plan is not closed again by the sweep.
    Reinforcement.sweep(store: store, now: t0.addingTimeInterval(30 * day))
    XCTAssertEqual(try rows("plan-outcome").count, 1)
  }

  func testTheNextOrdinaryReviewIsPrimedOnceAndCarriesItsStack() throws {
    let id = subject(in: .reinforce)
    let plan = try XCTUnwrap(Reinforcement.reviewFinished(fall(id), store: store, now: t0,
                                                          fallenOn: true))
    store.recordPlanSession(plan.planId, answered: true)

    var subject = TKMSubject()
    subject.id = id
    subject.kanji = TKMKanji()
    var a = TKMAssignment()
    a.id = id + 1000
    a.subjectID = id
    a.subjectType = .kanji
    a.srsStageNumber = 4
    let item = ReviewItem(assignment: a, subject: subject)

    let capture = CaptureSession(isPracticeSession: false, reviewStack: .fallen, store: store)
    capture.taskPresented(item: item, taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise,
                            subject: subject, studyMaterials: nil, now: t0)
    var progress = TKMProgress()
    progress.assignment = a
    capture.recordEncounterQueued(progress, now: t0)

    let trial = try XCTUnwrap(rows("trial").first)
    XCTAssertEqual(trial["context"] as? String, "primed")
    let encounter = try XCTUnwrap(rows("encounter").first)
    XCTAssertEqual(encounter["review_stack"] as? String, "fallen")
    XCTAssertTrue(store.primedSubjects().isEmpty, "spent by that review")

    let next = CaptureSession(isPracticeSession: false, store: store)
    next.taskPresented(item: item, taskType: .reading, now: t0)
    next.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise,
                         subject: subject, studyMaterials: nil, now: t0)
    XCTAssertEqual(try rows("trial").last?["context"] as? String, "normal")
  }

  func testEveryEncounterSaysItsStackALessonSaysReviews() throws {
    var subject = TKMSubject()
    subject.id = 3
    subject.kanji = TKMKanji()
    var a = TKMAssignment()
    a.subjectID = 3
    a.subjectType = .kanji
    let item = ReviewItem(assignment: a, subject: subject)
    for (stack, lesson) in [(LeechRules.Stack.reviews, false), (.leeches, false), (.leeches,
                                                                                   true)] {
      let capture = CaptureSession(isPracticeSession: false, reviewStack: stack, store: store)
      capture.taskPresented(item: item, taskType: .meaning, now: t0)
      var progress = TKMProgress()
      progress.assignment = a
      progress.isLesson = lesson
      capture.recordEncounterQueued(progress, now: t0)
    }
    XCTAssertEqual(try rows("encounter").map { $0["review_stack"] as? String },
                   ["reviews", "leeches", "reviews"])
  }
}

/// A tap can reach a row after its table's model has been replaced and before the table has laid
/// out the new one (the home screen redrawing after a sync). The row must still have its item, or
/// `TypedModelItem`'s cast crashes the app, as it did on Dave's phone on 2026-12-20.
class StaleCellTest: XCTestCase {
  private final class Item: TableModelItem {
    var taps = 0
    var cellFactory: TableModelCellFactory { .fromDefaultConstructor(cellClass: Cell.self) }
  }

  private final class Cell: TableModelCell {
    @TypedModelItem var item: Item

    override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
      super.init(style: style, reuseIdentifier: reuseIdentifier)
    }

    @available(*, unavailable) required init?(coder _: NSCoder) { fatalError() }
  }

  func testACellKeepsItsItemAfterTheModelIsReplaced() {
    let cell = Cell(style: .default, reuseIdentifier: nil)
    var model: [Item] = [Item()]
    cell.baseItem = model[0]
    model = [Item()]
    guard cell.baseItem != nil else { return XCTFail("the item went with the old model") }
    cell.item.taps += 1
    XCTAssertEqual(cell.item.taps, 1)
    XCTAssertEqual(model[0].taps, 0)
  }

  func testACellAndItsItemAreFreedTogether() {
    weak var freed: Item?
    autoreleasepool {
      let cell = Cell(style: .default, reuseIdentifier: nil)
      let item = Item()
      cell.baseItem = item
      freed = item
    }
    XCTAssertNil(freed)
  }
}
