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
import UIKit
import WaniKaniAPI

// FORK-ONLY. An item's health (docs/ITEM-HISTORY.md): one grade from how often it has failed over
// its whole history and whether it is failing now. A port of practice-sink
// web/landscape/lib/health.js, with the part of lib/weather.js it calls (`weigher`, at the SRS
// pace), held to the sink's own vectors (Tests/Fixtures/item-health.json, `ItemHealthTest`): a
// changed rule is made in the sink first.
//
//   established and active    leech
//   established, quiet now    dormant
//   active only               slipping
//   neither                   healthy
//
// "Established": the enhanced leech score is 1 or more, the item passed and not burned. "Active":
// its recent mistakes, each worn down by the right answers since and by time, come to 0.5 or more.
//
// Everything it reads is on the phone:
//   - the enhanced score: WaniKani's review statistics (`review_stats`), by `ReviewStacks`;
//   - passed, burned and the current stage: the assignment;
//   - the mistakes, the right answers since, and the stage each review left the item at: the
//     capture log (`CaptureStore.healthAnswers`, `loggedReviews`).
// An item WaniKani has no statistics for, or a phone whose log is too thin (`LogSpan.isThin`), gets
// no verdict rather than a guess. When health must not be shown at all is HealthHold.swift.
//
// Too early (item_health_v2, Dave 2026-12-22): a passed item, not burned, with fewer than 10
// answers on any side it has (WaniKani's lifetime counts, as the card's split bar uses) is not
// graded. Its verdict is `.tooEarly`, outside the four grades and with no colour. Meaning and
// reading count for kanji and words, meaning only for radicals and kana-only words; hidden
// statistics have no counts to go by and are graded as before.
enum ItemHealth {
  static let rulesVersion = "item_health_v2"
  static let minimumAnswers = 10

  /// What the rule says of an item: one of the four grades, or too early to grade.
  enum Verdict: Hashable {
    case graded(Grade)
    case tooEarly

    /// In place of a grade's name. Not "Learning": these items have all been passed.
    static let tooEarlyName = "Too early"
    var name: String { grade?.name ?? Self.tooEarlyName }

    /// The sink's key: a grade's, or "too_early".
    var rawValue: String {
      switch self {
      case let .graded(g): return g.rawValue
      case .tooEarly: return "too_early"
      }
    }

    var grade: Grade? {
      if case let .graded(g) = self { return g }
      return nil
    }
  }

  /// The four grades, in the order the bar shows them. The names were shortened to fit the
  /// home graph's key on one line (Dave, 2026-12-24; D70 had Dormant leech and Active leech); the
  /// cases keep the sink's keys, which the shared vectors use. This is the only place the names and
  /// their colours are written.
  enum Grade: String, CaseIterable {
    case healthy
    case trouble
    case recovering
    case chronic

    var name: String {
      switch self {
      case .healthy: return "Healthy"
      case .trouble: return "Slipping"
      case .recovering: return "Dormant"
      case .chronic: return "Leech"
      }
    }

    /// On the History page's four-part bar.
    var shortName: String {
      switch self {
      case .healthy: return "healthy"
      case .trouble: return "slipping"
      case .recovering: return "dormant"
      case .chronic: return "leech"
      }
    }

    /// With white text on them. Slipping is amber and Dormant blue (Dave, 2026-12-22): the
    /// sink's orange (web/landscape/style.css, `h-trouble`) is too close to Leech's red.
    var color: UIColor {
      switch self {
      case .healthy: return UIColor(red: 0x2B / 255, green: 0x8A / 255, blue: 0x3E / 255, alpha: 1)
      case .trouble: return UIColor(red: 0xA1 / 255, green: 0x62 / 255, blue: 0x07 / 255, alpha: 1)
      case .recovering:
        return UIColor(red: 0x25 / 255, green: 0x63 / 255, blue: 0xEB / 255, alpha: 1)
      case .chronic: return UIColor(red: 0xC9 / 255, green: 0x2A / 255, blue: 0x2A / 255, alpha: 1)
      }
    }
  }

  /// How far back the capture log goes, which decides whether it can be graded from.
  struct LogSpan: Equatable {
    var firstDay: String
    var lastDay: String
    var answers: Int

    /// Fewer answers than this is a thin log: the number LESSON-PACING.md uses for its own rates.
    static let enoughAnswers = 300
    /// A mistake leaves an item at Guru 2 at best, where it halves every 14 days; so in a log of
    /// 28 days, what came before it weighs a quarter or less per mistake.
    static let enoughDays = 28

    /// Too little history to grade from, as after a reinstall or on a new phone: mistakes from
    /// before the log began would be missing, and a failing item would look healthy.
    func isThin(today: String) -> Bool {
      guard let first = ItemHealth.dayNumber(firstDay),
            let now = ItemHealth.dayNumber(today) else { return true }
      return answers < Self.enoughAnswers || now - first < Self.enoughDays
    }
  }

  static let activeThreshold = 0.5
  static let leechThreshold = 1.0
  /// Each stage's interval in days, 0 to 9 (weather.js `SRS_DAYS`).
  static let intervalDays = [1, 0.17, 0.33, 1, 2, 7, 14, 30, 120, 120]
  private static let shortestInterval = 0.17

  /// Answers of one outcome on one day. Days are the log's local ones, `YYYY-MM-DD`.
  struct Answers: Equatable {
    var day: String
    var axis: String
    var correct: Bool
    var count: Int = 1
  }

  /// The lowest stage WaniKani left the item at on one day.
  struct StageAfter: Equatable {
    var day: String
    var stage: Int
  }

  struct Input: Equatable {
    var stage: Int?
    var passed: Bool
    var burned: Bool
    /// The enhanced leech score (`ReviewStacks.enhancedScore`).
    var enhanced: Double?
    /// The last day anything was answered: the day the mistakes are aged to.
    var lastDay: String
    /// Answers in normal reviews only, any order.
    var answers: [Answers]
    /// Oldest first.
    var stages: [StageAfter]
    /// The lifetime answers on each side the item has (meaning, then reading for kanji and words),
    /// or nil with no counts to go by: hidden statistics, or none.
    var sideAnswers: [Int]? = nil

    var isTooEarly: Bool {
      passed && !burned && (sideAnswers?.contains { $0 < minimumAnswers } ?? false)
    }
  }

  /// How much the item's mistakes still weigh. Each starts at 1; every right answer on the same
  /// side on a later day leaves 1 / (1 + n)^1.5 of it, and time halves it over the interval of the
  /// stage its review left the item at.
  static func active(_ input: Input) -> Double {
    guard let last = dayNumber(input.lastDay) else { return 0 }
    return input.answers.filter { !$0.correct && $0.day <= input.lastDay }.reduce(0) { sum, miss in
      guard let day = dayNumber(miss.day) else { return sum }
      let later = input.answers.filter {
        $0.correct && $0.axis == miss.axis && $0.day > miss.day && $0.day <= input.lastDay
      }.reduce(0) { $0 + $1.count }
      let stage = input.stages.first { $0.day >= miss.day }?.stage ?? input.stage ?? 0
      let interval = intervalDays.indices.contains(stage) ? intervalDays[stage] : 7
      let kept = pow(1 + Double(later), -1.5) *
        pow(0.5, Double(last - day) / max(shortestInterval, interval))
      return sum + kept * Double(miss.count)
    }
  }

  static func verdict(_ input: Input) -> Verdict {
    input.isTooEarly ? .tooEarly : .graded(grade(input))
  }

  /// One of the four, leaving the minimum aside: `verdict` is what to show.
  static func grade(_ input: Input) -> Grade {
    // The sink reads the score to three places, so 0.9996 is a leech there and here.
    let score = input.enhanced.map { ($0 * 1000).rounded() / 1000 }
    let established = (score ?? 0) >= leechThreshold && input.passed && !input.burned
    let isActive = active(input) >= activeThreshold
    switch (established, isActive) {
    case (true, true): return .chronic
    case (true, false): return .recovering
    case (false, true): return .trouble
    case (false, false): return .healthy
    }
  }

  /// The verdict on an item on this phone, or nil where something it reads is missing: a lesson
  /// not started, no review statistics from WaniKani yet, or too thin a log.
  static func verdict(assignment: TKMAssignment, statistic: TKMReviewStatistic?,
                      store: CaptureStore?, now: Date = Date()) -> Verdict? {
    guard assignment.hasStartedAt, let statistic = statistic, let store = store,
          let span = store.answerSpan(),
          !span.isThin(today: CaptureStore.day(for: now)) else { return nil }
    return verdict(Input(assignment: assignment, statistic: statistic, lastDay: span.lastDay,
                         answers: store.healthAnswers(subjectId: assignment.subjectID),
                         stages: store.loggedReviews(subjectId: assignment.subjectID)
                           .healthStages))
  }

  /// Radicals and kana-only words are never asked their reading.
  static func hasReading(_ assignment: TKMAssignment) -> Bool {
    assignment.subjectType != .radical && !assignment.isKanaOnlyVocab
  }

  /// The lifetime answers on each side the item has, or nil for hidden statistics.
  static func sideAnswers(_ s: TKMReviewStatistic, hasReading: Bool) -> [Int]? {
    guard !s.hidden else { return nil }
    let meaning = Int(s.meaningCorrect + s.meaningIncorrect)
    return hasReading ? [meaning, Int(s.readingCorrect + s.readingIncorrect)] : [meaning]
  }

  /// Days since 1970 of `YYYY-MM-DD`, with no time zone in it.
  static func dayNumber(_ day: String) -> Int? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
      .map { Int(($0.timeIntervalSince1970 / 86400).rounded()) }
  }
}

extension ItemHealth.Input {
  init(assignment a: TKMAssignment, statistic: TKMReviewStatistic?, lastDay: String,
       answers: [ItemHealth.Answers], stages: [ItemHealth.StageAfter]) {
    self.init(stage: a.hasSrsStageNumber ? Int(a.srsStageNumber) : nil, passed: a.hasPassedAt,
              burned: a.hasBurnedAt, enhanced: statistic.flatMap(ReviewStacks.enhancedScore),
              lastDay: lastDay, answers: answers, stages: stages,
              sideAnswers: statistic.flatMap {
                ItemHealth.sideAnswers($0, hasReading: ItemHealth.hasReading(a))
              })
  }
}

/// A review (or a lesson's quiz) WaniKani took, as the capture log has it.
struct LoggedReview: Equatable {
  /// When it was done, which for one sent later is not when WaniKani answered.
  var at: Date
  /// The local day WaniKani answered.
  var day: String
  /// The stage it found the item at, where the log has its encounter.
  var stageBefore: Int?
  /// The stage WaniKani left the item at, where the answer said.
  var stageAfter: Int?
  /// Whether the item had passed (reached Guru) by the end of it.
  var passed: Bool
  /// Either side wrong.
  var missed: Bool
  var isLesson: Bool
}

extension Array where Element == LoggedReview {
  /// The lowest stage of each day, oldest first (landscape.js `stages`): a mistake drops the stage,
  /// so the day's lowest is the one after it.
  var healthStages: [ItemHealth.StageAfter] {
    Dictionary(grouping: filter { $0.stageAfter != nil }) { $0.day }
      .map { ItemHealth.StageAfter(day: $0.key, stage: $0.value.compactMap { $0.stageAfter }.min()!)
      }
      .sorted { $0.day < $1.day }
  }

  /// When the item reached the stage it is at now, or nil when the log can't say: it holds no
  /// review of the item, the last one left it somewhere else (so it has been reviewed outside this
  /// app since), or the log opens with a review that may have found it at Apprentice 1 already. (A
  /// review always changes the stage, except a miss at Apprentice 1.)
  func reached(stage: Int) -> Date? {
    let staged = filter { $0.stageAfter != nil }
    guard staged.last?.stageAfter == stage else { return nil }
    let before = staged.lastIndex { $0.stageAfter != stage }
    let arrival = staged[before.map { $0 + 1 } ?? 0]
    guard before != nil || stage != 1 || arrival.isLesson else { return nil }
    return arrival.at
  }
}
