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

// FORK-ONLY. What the item page's Stats card and the Item History page say (docs/ITEM-HISTORY.md,
// step 1), and when they may show. The views that draw it are ItemStatsCard.swift, and what counts
// as
// browsing is `ItemHistory.isBrowsing(under:)`, beside the page it opens
// (ItemHistoryViewController.swift). Nothing here touches a view, so `ItemHistoryTest` holds it.
//
// The card is a port of the sink's (practice-sink web/landscape/views/card.js).
struct ItemHistory {
  // MARK: - When it may show

  /// Two tests read David's reviews: terrain-fit's round 7 to 10 January 2027, and the shaky-climb
  /// test to the end of 31 January. Until both are over nothing new may be shown during or straight
  /// after an answer, so the card and the History page appear only when browsing; from this local
  /// day they appear wherever the item page does. The date is in the test plan (TestPlan.swift).
  /// Health is stricter: never outside browsing, and see HealthHold.swift.
  static var everywhereFrom: String {
    TestPlan.current?.showsFrom.historyEverywhere ?? TestPlan.never
  }

  static func mayShow(browsing: Bool,
                      today: String = CaptureStore.day(for: Date())) -> Bool {
    browsing || today >= everywhereFrom
  }

  // MARK: - The steps

  /// One dotted step: Started, Passed, where it is now.
  struct Step: Equatable {
    var title: String
    var date: String
    /// The stage whose colour its dot takes: Apprentice for Started, Guru for Passed, its own for
    /// where it is now. nil for a step not reached.
    var stage: Int?
  }

  /// Always three dotted steps with dates only (Dave, 2026-12-22): Started, Passed, and where it
  /// is now, named in full ("Apprentice 3", "Enlightened", "Burned"). A step that hasn't happened
  /// has no stage: a hollow ring. `reached`: when it got to its stage (or fell to it), where the
  /// capture log knows.
  static func steps(assignment: TKMAssignment, reached: Date?, now: Date = Date(),
                    timeZone: TimeZone = .current) -> [Step] {
    guard assignment.hasStartedAt else {
      return [Step(title: "Started", date: "—", stage: nil),
              Step(title: "Passed", date: "—", stage: nil),
              Step(title: "Apprentice", date: "—", stage: nil)]
    }
    let date: (Date?) -> String = { $0.map { day($0, now: now, timeZone: timeZone) } ?? "" }
    var out = [Step(title: "Started", date: date(assignment.startedAtDate), stage: 1)]
    out.append(assignment.hasPassedAt
      ? Step(title: "Passed", date: date(assignment.passedAtDate), stage: 5)
      : Step(title: "Passed", date: "Not yet", stage: nil))
    if assignment.hasBurnedAt {
      out.append(Step(title: "Burned", date: date(assignment.burnedAtDate),
                      stage: LeechRules.burned))
      return out
    }
    let stage = Int(assignment.srsStageNumber)
    // When it got there, with no "since" (Dave, 2026-12-22).
    out.append(Step(title: StackScreens.stageName(stage), date: date(reached), stage: stage))
    return out
  }

  // MARK: - The countdown

  /// The top of the Stats card (Dave, 2026-12-22): a label in the item type's colour, the level, a
  /// big countdown to the next review (or Recovery while it holds the item, or Burned), and a bar.
  struct Hero: Equatable {
    enum Bar: Equatable {
      case none
      /// How far, 0 to 1, from reaching the stage to the next review.
      case through(Double)
      /// Recovery's sessions: done, of how many.
      case sessions(done: Int, of: Int)
    }

    var level: Int
    /// Small caps: "Next review", "Recovery · 2 of 3", "Lesson", "Locked", "Burned".
    var label: String
    /// The big text: "13", "Now", "Held", "1 Aug".
    var count: String
    /// Beside it: "days", "hours", "min", or nothing.
    var unit: String = ""
    /// "4 Jan 2027, 9:00 PM", "Today, 4:50 PM", "Next session …".
    var when: String = ""
    var bar: Bar = .none
    /// Under the bar: "Returns to review around 18 Jan".
    var note: String = ""
    /// The label in grey, not the item type's colour: Locked and Burned.
    var isGrey = false
    /// Locked drops the level pill: the big text already says it.
    var showsLevel = true
    /// A word or a date, not a number: drawn smaller.
    var isWord = false
  }

  /// The top of the card in every state: Locked (`locked`: not unlocked yet), Lesson waiting,
  /// Burned, Due now, or the countdown to the next review. nil only for a started item with no
  /// review time.
  static func hero(assignment: TKMAssignment, reached: Date?, level: Int, locked: Bool = false,
                   now: Date = Date(), timeZone: TimeZone = .current) -> Hero? {
    if locked {
      return Hero(level: level, label: "Locked", count: "Level \(level)",
                  when: "Unlocks at level \(level)", isGrey: true, showsLevel: false,
                  isWord: true)
    }
    guard assignment.hasStartedAt else {
      return Hero(level: level, label: "Lesson", count: "Ready", when: "In your lessons",
                  isWord: true)
    }
    if assignment.hasBurnedAt {
      return Hero(level: level, label: "Burned",
                  count: day(assignment.burnedAtDate, now: now, timeZone: timeZone),
                  when: "No more reviews", isGrey: true, isWord: true)
    }
    guard assignment.hasAvailableAt else { return nil }
    let next = assignment.availableAtDate
    if next <= now {
      return Hero(level: level, label: "Next review", count: "Now",
                  when: "In your reviews", bar: .through(1))
    }
    let (count, unit) = countdown(to: next, now: now, timeZone: timeZone)
    var hero = Hero(level: level, label: "Next review", count: count, unit: unit,
                    when: when(next, now: now, timeZone: timeZone))
    // The bar needs the start of the stage, which only the capture log knows.
    if let reached = reached, reached < next {
      let share = now.timeIntervalSince(reached) / next.timeIntervalSince(reached)
      hero.bar = .through(min(1, max(0, share)))
    }
    return hero
  }

  /// The big countdown: days by the calendar, then hours under a day, minutes under an hour, then
  /// "Now" once it's due.
  static func countdown(to date: Date, now: Date,
                        timeZone: TimeZone = .current) -> (String, String) {
    let seconds = date.timeIntervalSince(now)
    if seconds <= 0 { return ("Now", "") }
    if seconds < 3600 {
      let minutes = max(1, Int((seconds / 60).rounded(.up)))
      return ("\(minutes)", "min")
    }
    if seconds < 24 * 3600 {
      let hours = Int(seconds / 3600)
      return ("\(hours)", hours == 1 ? "hour" : "hours")
    }
    let days = max(1, calendarDays(from: now, to: date, timeZone: timeZone))
    return ("\(days)", days == 1 ? "day" : "days")
  }

  /// "Today, 4:50 PM", "Tomorrow, 9:00 AM", "4 Jan 2027, 9:00 PM".
  static func when(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
    endDay(date, now: now, timeZone: timeZone) + ", " + time(date, timeZone: timeZone)
  }

  /// "Today", "Tomorrow", or the day.
  static func endDay(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
    switch calendarDays(from: now, to: date, timeZone: timeZone) {
    case 0: return "Today"
    case 1: return "Tomorrow"
    default: return day(date, now: now, timeZone: timeZone)
    }
  }

  private static func calendarDays(from: Date, to: Date, timeZone: TimeZone) -> Int {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    return calendar.dateComponents([.day], from: calendar.startOfDay(for: from),
                                   to: calendar.startOfDay(for: to)).day ?? 0
  }

  /// "29 Mar", with the year when it isn't this one.
  static func day(_ date: Date, now: Date, timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let sameYear = calendar.component(.year, from: date) == calendar.component(.year, from: now)
    return format(date, sameYear ? "d MMM" : "d MMM yyyy", timeZone)
  }

  /// "10:32 AM".
  static func time(_ date: Date, timeZone: TimeZone = .current) -> String {
    format(date, "h:mm a", timeZone)
  }

  private static func format(_ date: Date, _ pattern: String, _ timeZone: TimeZone) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = pattern
    return formatter.string(from: date)
  }

  // MARK: - Lifetime attempts

  /// One side's lifetime answers, from WaniKani's review statistics, against the average for its
  /// type and level (`WrongRates`).
  struct Attempts: Equatable {
    var axis: String
    var wrong: Int
    var total: Int
    /// The wrong answers its type and level predict, to two places as the sink rounds them.
    var average: Double?

    /// Wrong answers as a multiple of the average: the card's split bar. nil with no average.
    var ratio: Double? {
      guard let average = average else { return nil }
      if average > 0 { return Double(wrong) / average }
      return wrong == 0 ? 0 : .infinity
    }

    /// The split bar's side, 0 to 1: the ratio, up to three times the average.
    var split: Double { min(1, (ratio ?? 0) / 3) }
    /// Under ten answers one mistake moves the ratio too far to trust: drawn faded.
    var isThin: Bool { total < 10 }

    /// "1.6×", "none wrong", or the count with no average to judge it by.
    var splitText: String {
      if wrong == 0 { return "none wrong" }
      guard let ratio = ratio, ratio.isFinite else { return "\(wrong) wrong" }
      return String(format: "%.1f×", ratio)
    }

    /// The counts under the History page's split bar: "5 of 26 wrong", or "0 of 21" beside "none
    /// wrong". The average isn't written (Dave, 22 Dec): the tick shows it.
    var countText: String { "\(wrong) of \(total)" + (wrong > 0 ? " wrong" : "") }

    /// For VoiceOver, which has no tick: the counts and the average.
    var spokenCount: String {
      countText + (average.map { String(format: ", average %.1f", $0) } ?? "")
    }
  }

  static func attempts(subject: TKMSubject, statistic: TKMReviewStatistic?,
                       rates: WrongRates?) -> [Attempts] {
    guard let s = statistic, !s.hidden else { return [] }
    let type = rateType(subject)
    let sides = [("meaning", Int(s.meaningIncorrect), Int(s.meaningCorrect)),
                 ("reading", Int(s.readingIncorrect), Int(s.readingCorrect))]
    return sides.compactMap { axis, wrong, right in
      let total = wrong + right
      // Radicals and kana-only words are never asked for a reading.
      guard total > 0, axis == "meaning" || WrongRates.hasReading(type) else { return nil }
      return Attempts(axis: axis, wrong: wrong, total: total,
                      average: rates?.expected(type: type, level: Int(subject.level), axis: axis,
                                               total: total))
    }
  }

  /// The subject's type as the sink's table names it.
  private static func rateType(_ subject: TKMSubject) -> String {
    if subject.hasRadical { return "radical" }
    if subject.hasKanji { return "kanji" }
    return subject.readings.isEmpty ? "kana_vocabulary" : "vocabulary"
  }

  // MARK: - One item

  enum Kind { case radical, kanji, vocabulary }

  var steps: [Step]
  /// Its colour is the label's and the bar's.
  var kind: Kind
  /// The card's top in every state; Recovery's while it holds the item (ItemCustody.swift). nil
  /// only for a started item with no review time.
  var hero: Hero?
  /// "42 · Kanji", for an item with no countdown to carry it.
  var level: String
  /// nil when it can't be worked out, or must not be shown.
  var grade: ItemHealth.Grade?
  /// Passed, with under ten answers on a side: "Too early" (item_health_v2).
  var isTooEarly = false
  /// In place of a grade, in grey: "Not passed yet", "Not graded once burned". nil when the
  /// Health row goes altogether (before the lesson, or hidden by the test rules).
  var healthNote: String?
  /// For the card's split bar and the History page's Health card; empty when health must not be
  /// shown.
  var attempts = [Attempts]()
  /// Whether there is anything for the History page to show.
  var isStarted: Bool
  /// The timeline follows health's rules (HealthHold.swift): only when browsing, and never for an
  /// item a running test hides.
  var showsTimeline = false
  /// Browsing, with health and the timeline left out for a running test: the title says so
  /// (`HiddenMark`). Never set on a page reached from a review, where they are always left out.
  var isHeldForTest = false

  /// - Parameters:
  ///   - browsing: whether the page was reached by browsing. Health never shows on a page that
  ///     wasn't, whatever the date: not on the answer card, the summary, or anything opened from
  ///     them.
  init(subject: TKMSubject, assignment: TKMAssignment?, client: LocalCachingClient,
       browsing: Bool, store: CaptureStore? = CaptureStore.shared, now: Date = Date()) {
    // No assignment, or one with no stage, is an item whose level isn't reached yet.
    let locked = assignment.map { $0.isLocked } ?? true
    let assignment = assignment ?? TKMAssignment()
    isStarted = assignment.hasStartedAt
    kind = subject.hasRadical ? .radical : subject.hasKanji ? .kanji : .vocabulary
    level = "\(subject.level) · \(Self.typeName(subject))"
    let reached = isStarted ? store?.loggedReviews(subjectId: subject.id)
      .reached(stage: Int(assignment.srsStageNumber)) : nil
    steps = Self.steps(assignment: assignment, reached: reached, now: now)
    hero = Self.hero(assignment: assignment, reached: reached, level: Int(subject.level),
                     locked: locked, now: now)
    if isStarted, !assignment.hasBurnedAt, let store = store {
      let state = CustodyPlans.states(store: store, now: now)
        .first { $0.subjectId == subject.id && $0.hold }
      if let held = ItemCustody.hero(state, level: Int(subject.level), now: now) {
        hero = held
      }
    }
    guard isStarted, Self.showsHealth(subject: subject.id, assignment: assignment,
                                      browsing: browsing, store: store, now: now) else {
      // A thin log hides health too (HealthHold), but for want of data, not for a test: say so.
      // The words carry nothing about the item, so they are safe while the tests run.
      if isStarted, browsing {
        if Self.logIsThin(store, now: now) {
          healthNote = Self.healthNote(assignment, graded: false)
        } else {
          isHeldForTest = store != nil
        }
      }
      return
    }
    showsTimeline = true
    let statistics = client.getAllReviewStatistics()
    let statistic = statistics[subject.id]
    var verdict: ItemHealth.Verdict?
    if Self.healthNote(assignment) == nil {
      verdict = ItemHealth.verdict(assignment: assignment, statistic: statistic, store: store,
                                   now: now)
    }
    grade = verdict?.grade
    isTooEarly = verdict == .tooEarly
    healthNote = Self.healthNote(assignment, graded: verdict != nil)
    attempts = Self.attempts(subject: subject, statistic: statistic,
                             rates: Self.rates(client, statistics: statistics, now: now))
  }

  /// The averages over every item, worked out at most every ten minutes: each item page needs them
  /// now, for the split bar. Main thread only, as the pages are.
  private static var cachedRates: (at: Date, rates: WrongRates)?

  private static func rates(_ client: LocalCachingClient,
                            statistics: [Int64: TKMReviewStatistic], now: Date) -> WrongRates {
    if let c = cachedRates, abs(now.timeIntervalSince(c.at)) < 600 { return c.rates }
    let rates = WrongRates(assignments: client.getAllAssignments(), statistics: statistics)
    cachedRates = (now, rates)
    return rates
  }

  /// Health grades a passed item that is still being reviewed; anything else says why not. A
  /// passed item with no grade had too little to grade from: a thin capture log, as after a
  /// reinstall, or no WaniKani statistics (`ItemHealth.grade`). It says so rather than leaving the
  /// row out (Dave, 2026-12-22).
  static func healthNote(_ assignment: TKMAssignment, graded: Bool = true) -> String? {
    if assignment.hasBurnedAt { return "Not graded once burned" }
    if !assignment.hasPassedAt { return "Not passed yet" }
    return graded ? nil : "Not enough data yet"
  }

  /// Too little log to grade any item from (`LogSpan.isThin`: under 300 answers or 28 days). Not
  /// the ten weeks a log begun after 11 January needs: that guards the custody test, so a fall
  /// from before a reinstall can't show, and like the test's other holds it leaves the row out.
  static func logIsThin(_ store: CaptureStore?, now: Date) -> Bool {
    guard let store = store else { return false }
    return store.answerSpan()?.isThin(today: CaptureStore.day(for: now)) ?? true
  }

  static func showsHealth(subject: Int64, assignment: TKMAssignment, browsing: Bool,
                          store: CaptureStore?, now: Date = Date()) -> Bool {
    browsing && !HealthHold.healthHidden(subject: subject, assignment: assignment, store: store,
                                         now: now)
  }

  private static func typeName(_ subject: TKMSubject) -> String {
    if subject.hasRadical { return "Radical" }
    return subject.hasKanji ? "Kanji" : "Vocabulary"
  }
}
