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
import WaniKaniAPI

// FORK-ONLY. When an item's health must not be shown, so that seeing it can't steer the study of an
// item a running test is measuring (Dave, 2026-12-21: "Yes, all of it"). Two tests:
//
//   - **Custody** (practice-sink docs/proposals/CUSTODY-RELEASE-TEST.md), which starts on 11
//   January
//     2027. An item that falls as custody's trigger has it (an ordinary review of a passed item,
//     missed, leaving it at Apprentice 1 or 2: `LeechRules.custodyTrigger`) is hidden until the
//     later of its first Guru 2 review after that fall, which settles the test's outcome, and ten
//     weeks. It doesn't matter whether the item is in the test or in which arm: the phone never
//     knows a control item, and hiding only the others would show it.
//   - **Shaky climbs** (SHAKY-CLIMB-TEST.md), which reads the reviews of 242 items to the end of 31
//     January 2027. Those items are hidden until then.
//
// The home screen's totals are not per item and don't use this. Health is also never shown on a
// review or answer screen, whatever the date (`ItemHistory.init`, `showsHealth`).
enum HealthHold {
  // MARK: - Custody

  // The dates are the test plan's (TestPlan.swift). Without a plan every item is hidden
  // (`healthHidden`), and these hold back whatever else uses them.

  /// The first local day a fall counts from: the day custody switches on. Never, with no tests.
  static var custodyFrom: String {
    if TestPlan.hasNoTests { return TestPlan.never }
    return TestPlan.current?.tests["custody"]?.from ?? TestPlan.always
  }

  /// How long a fall hides its item, at least.
  static var custodyFloor: TimeInterval {
    TimeInterval(TestPlan.current?.tests["custody"]?.floorDays ?? 36500) * 24 * 3600
  }

  private static let guru2 = 6

  /// Whether a fall since `custodyFrom` still hides the item. `syncedFalls`: falls only a sync
  /// showed. `stage`: where WaniKani has the item now.
  static func custodyHides(reviews: [LoggedReview], syncedFalls: [Date], stage: Int?, now: Date,
                           timeZone: TimeZone = .current) -> Bool {
    falls(reviews: reviews, syncedFalls: syncedFalls, timeZone: timeZone).contains { fall in
      if now < fall.addingTimeInterval(custodyFloor) { return true }
      return !guru2Answered(after: fall, reviews: reviews, stage: stage)
    }
  }

  /// Whether the test may still be reading the item: a fall since `custodyFrom` whose first Guru 2
  /// review has not been answered. What keeps it out of the Leeches stack (`ReviewBoxes`).
  static func awaitsGuru2(reviews: [LoggedReview], syncedFalls: [Date], stage: Int?,
                          timeZone: TimeZone = .current) -> Bool {
    falls(reviews: reviews, syncedFalls: syncedFalls, timeZone: timeZone).contains {
      !guru2Answered(after: $0, reviews: reviews, stage: stage)
    }
  }

  /// The item's falls since `custodyFrom`: the ones logged, by custody's own trigger, and the ones
  /// only a sync showed.
  private static func falls(reviews: [LoggedReview], syncedFalls: [Date],
                            timeZone: TimeZone) -> [Date] {
    let logged = reviews.filter { review in
      !review.isLesson && review.stageAfter.map {
        LeechRules.custodyTrigger(passed: review.passed, correct: !review.missed, stageAfter: $0)
      } ?? false
    }.map { $0.at }
    return (logged + syncedFalls).filter {
      CaptureStore.day(for: $0, timeZone: timeZone) >= custodyFrom
    }
  }

  /// Whether the item's first Guru 2 review after `fall` has been answered, right or wrong. One
  /// done
  /// outside the app is known by the item having got past Guru 2.
  private static func guru2Answered(after fall: Date, reviews: [LoggedReview],
                                    stage: Int?) -> Bool {
    if let stage = stage, stage > guru2 { return true }
    var found: Int?
    for review in reviews where review.at > fall {
      if let before = review.stageBefore ?? found, before >= guru2 { return true }
      if let after = review.stageAfter, after > guru2 { return true }
      found = review.stageAfter
    }
    return false
  }

  /// A fall the log doesn't have, seen in what WaniKani's sync says of the item now: passed, not
  /// burned, at Apprentice 1 or 2, and not where its last logged review left it. When it happened
  /// is
  /// worked back from its next review (4 hours after a fall to Apprentice 1, 8 after 2).
  static func syncedFall(assignment a: TKMAssignment, lastLoggedStage: Int?, now: Date) -> Date? {
    guard a.hasPassedAt, !a.hasBurnedAt, a.hasSrsStageNumber, (1 ... 2).contains(a.srsStageNumber),
          lastLoggedStage != Int(a.srsStageNumber),
          lastLoggedStage != LeechRules.burned else { return nil } // brought back from burned
    guard a.hasAvailableAt else { return now }
    let interval: TimeInterval = a.srsStageNumber == 1 ? 4 * 3600 : 8 * 3600
    return min(now, a.availableAtDate.addingTimeInterval(-interval))
  }

  private static let queue = DispatchQueue(label: "capture.health-hold", qos: .utility)
  private static var lastLooked = Date.distantPast

  /// Writes down falls that only a sync showed, before the item climbs away from them. Asked for
  /// whenever the main screen is drawn; looks at most every half hour (an item stays where it fell
  /// for hours), off the main thread, and not at all before custody starts.
  static func noteSyncedFalls(_ client: LocalCachingClient, store: CaptureStore,
                              now: Date = Date()) {
    guard CaptureStore.day(for: now) >= custodyFrom else { return }
    queue.async {
      guard now.timeIntervalSince(lastLooked) > 1800 else { return }
      lastLooked = now
      record(client.getAllAssignments(), store: store, now: now)
    }
  }

  static func record(_ assignments: [TKMAssignment], store: CaptureStore, now: Date) {
    let last = store.lastLoggedStages()
    let known = store.syncedFalls
    var falls = known
    for a in assignments {
      guard let fall = syncedFall(assignment: a, lastLoggedStage: last[a.subjectID], now: now),
            CaptureStore.day(for: fall) >= custodyFrom else { continue }
      let at = fall.timeIntervalSince1970
      // The same fall, seen again: its worked-back time moves by the hour WaniKani rounds to.
      if (falls[a.subjectID] ?? []).contains(where: { abs($0 - at) < 12 * 3600 }) { continue }
      falls[a.subjectID, default: []].append(at)
    }
    if falls != known { store.syncedFalls = falls }
  }

  // MARK: - Shaky climbs

  /// The last local day the test reads. Items it reads are hidden to the end of it.
  static var shakyClimbLastDay: String {
    if TestPlan.hasNoTests { return TestPlan.always }
    return TestPlan.current?.tests["shaky_climb"]?.to ?? TestPlan.never
  }

  /// The cut the test's items were taken at (SHAKY-CLIMB-TEST.md §6): the last review in its
  /// snapshot.
  static var shakyClimbCut: Date {
    TestPlan.current?.tests["shaky_climb"]?.cut.flatMap { LeechRules.parseInstant($0) }
      .map { LeechRules.date($0) } ?? .distantFuture
  }

  /// Whether the item is one of the test's 242: at the cut, its last review was right and left it
  /// at Guru 1, Guru 2 or Master (§3; a climb score needs a review since the latest miss). Worked
  /// out
  /// from the phone's own log, which gives exactly the frozen cut file's items (checked 2026-12-21
  /// against the 20 December snapshot), so no list is kept.
  static func isShakyClimbItem(reviews: [LoggedReview]) -> Bool {
    let cut = shakyClimbCut
    let before = reviews.filter {
      !$0.isLesson && $0.stageAfter != nil && $0.at <= cut
    }
    guard let last = before.max(by: { $0.at < $1.at }), let stage = last.stageAfter else {
      return false
    }
    return !last.missed && (5 ... 7).contains(stage)
  }

  // MARK: - One item

  /// Whether the item's health must be left out: the grade, and the Health card with its bars. Also
  /// true when the log is too thin to know, or too short to rule out a fall since custody began,
  /// and for every item when the test plan can't be read.
  static func healthHidden(subject: Int64, assignment: TKMAssignment, store: CaptureStore?,
                           now: Date = Date(), timeZone: TimeZone = .current) -> Bool {
    guard TestPlan.current != nil else { return true }
    // No tests: nothing to hide. Too little log to grade from says so itself (`ItemHealth`).
    if TestPlan.hasNoTests { return store == nil }
    let today = CaptureStore.day(for: now, timeZone: timeZone)
    guard let store = store, let span = store.answerSpan(), !span.isThin(today: today) else {
      return true
    }
    if today >= custodyFrom, span.firstDay > custodyFrom,
       let first = ItemHealth.dayNumber(span.firstDay), let day = ItemHealth.dayNumber(today),
       day - first < Int(custodyFloor / 86400) {
      return true
    }
    let reviews = store.loggedReviews(subjectId: subject)
    if today <= shakyClimbLastDay, isShakyClimbItem(reviews: reviews) { return true }
    guard today >= custodyFrom else { return false }
    let seen = syncedFall(assignment: assignment,
                          lastLoggedStage: reviews.last { $0.stageAfter != nil }?.stageAfter,
                          now: now)
    let synced = (store.syncedFalls[subject] ?? []).map(Date.init(timeIntervalSince1970:))
    return custodyHides(reviews: reviews, syncedFalls: synced + [seen].compactMap { $0 },
                        stage: assignment.hasSrsStageNumber ? Int(assignment.srsStageNumber) : nil,
                        now: now, timeZone: timeZone)
  }
}
