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

import CoreGraphics
import Foundation
import UIKit
import WaniKaniAPI

// FORK-ONLY. The home screen's upcoming graph by health (step 5 of the spec "Home screen counts,
// health and pacing"; Dave, 2026-12-21). The graph shows the same reviews by level or by health,
// the bar under it sums up the other view for the next 24 hours, and tapping the bar flips them.
//
// - The reviews are the ones the level view counts, hour by hour (`ReviewComposition.subjectIds`),
//   Recovery sessions included, so the two views always add up to the same total.
// - The grades are `ItemHealth`'s, worked out for all of them at once (`CaptureStore.healthLog`)
//   off the main thread.
// - It shows totals, not items, so `HealthHold` does not apply: every item keeps its own grade.
// - It is off before 11 January 2027: terrain-fit round 7 reads answers to the end of the 10th.
//   Until then, and with too thin a log to grade from, the graph is upstream's own.
enum HomeHealth {
  /// The order the graph and the bar draw them in: the four grades, then the items it is too early
  /// to grade.
  static let order = ItemHealth.Grade.allCases.map(ItemHealth.Verdict.graded) + [.tooEarly]

  /// The first local day it shows (TestPlan.swift).
  static var firstDay: String { TestPlan.current?.showsFrom.homeHealth ?? TestPlan.never }
  /// The graph's own hours: now and the 23 after it.
  static let hours = 24

  static func isOn(today: String = CaptureStore.day(for: Date()),
                   enabled: Bool = CaptureSettings.homeHealthOn) -> Bool {
    enabled && today >= firstDay
  }

  enum View: String { case level, health }

  typealias Counts = [ItemHealth.Verdict: Int]

  /// The verdict on each of `subjects`: a grade, or too early for one. nil when health can't be
  /// told: too thin a log, or no review
  /// statistics at all. A single item without statistics (a lesson just done) has no leech score,
  /// so it is graded on its answers alone.
  static func grades(_ subjects: Set<Int64>, assignments: [TKMAssignment],
                     statistics: [Int64: TKMReviewStatistic], log: CaptureStore.HealthLog,
                     span: ItemHealth.LogSpan?, today: String) -> [Int64: ItemHealth.Verdict]? {
    guard let span = span, !span.isThin(today: today), !statistics.isEmpty else { return nil }
    var out = [Int64: ItemHealth.Verdict]()
    for a in assignments where subjects.contains(a.subjectID) {
      out[a.subjectID] = ItemHealth
        .verdict(ItemHealth.Input(assignment: a, statistic: statistics[a.subjectID],
                                  lastDay: span.lastDay, answers: log.answers[a.subjectID] ?? [],
                                  stages: log.stages[a.subjectID] ?? []))
    }
    return out
  }

  /// Each hour's reviews by grade, or nil while any of them has none, so that the graph never
  /// shows fewer reviews by health than by level.
  static func counts(_ hours: [ReviewComposition],
                     grades: [Int64: ItemHealth.Verdict]) -> [Counts]? {
    var out = [Counts]()
    for hour in hours {
      let found = hour.subjectIds.compactMap { grades[$0] }
      guard found.count == hour.availableReviews else { return nil }
      out.append(Dictionary(found.map { ($0, 1) }, uniquingKeysWith: +))
    }
    return out
  }

  static func subjects(_ hours: [ReviewComposition]) -> Set<Int64> {
    Set(hours.prefix(self.hours).flatMap { $0.subjectIds })
  }

  /// How the health view's colour key is laid out (HomeHealthViews.swift): every name on one line
  /// where they fit, else "Too early" on a second. Its text is a fixed size, as the graph's is.
  enum Key {
    static let line: CGFloat = 16
    static let lineGap: CGFloat = 4
    static let dot: CGFloat = 9
    static let dotGap: CGFloat = 4
    static let font = UIFont.systemFont(ofSize: 11)
    /// Between two names: as wide as there is room for.
    static let gaps: ClosedRange<CGFloat> = 6 ... 10
    /// From each edge of a phone's screen to the card's content.
    static let inset: CGFloat = 36.5

    static func height(for hours: [Counts], width: CGFloat) -> CGFloat {
      hasTooEarly(hours) && gap(in: width) == nil ? 2 * line + lineGap : line
    }

    /// The gap that puts all five names on one line of `width`, or nil when they don't fit.
    static func gap(in width: CGFloat) -> CGFloat? {
      let names = order.reduce(CGFloat(0)) {
        $0 + dot + dotGap + ceil(($1.name as NSString).size(withAttributes: [.font: font]).width)
      }
      let gap = ((width - names) / CGFloat(order.count - 1)).rounded(.down)
      return gap < gaps.lowerBound ? nil : min(gap, gaps.upperBound)
    }

    static func hasTooEarly(_ hours: [Counts]) -> Bool {
      hours.contains { ($0[.tooEarly] ?? 0) > 0 }
    }
  }

  /// The bar's parts: widths in proportion to the counts, none narrower than its `minimum` (its
  /// number's width).
  static func widths(_ counts: [Int], minimums: [CGFloat], total width: CGFloat) -> [CGFloat] {
    var out = [CGFloat](repeating: 0, count: counts.count)
    var free = Set(counts.indices), left = width
    while !free.isEmpty {
      let sum = CGFloat(free.reduce(0) { $0 + counts[$1] })
      let short = free.filter { left * CGFloat(counts[$0]) / max(sum, 1) < minimums[$0] }
      if short.isEmpty || short.count == free.count {
        for i in free { out[i] = left * CGFloat(counts[i]) / max(sum, 1) }
        break
      }
      for i in short {
        out[i] = minimums[i]
        left -= minimums[i]
        free.remove(i)
      }
    }
    return out
  }

  /// What the graph can show now.
  enum State: Equatable {
    /// Upstream's graph, with no bar.
    case off
    /// The grades are being worked out: the bar's place is kept.
    case pending
    case ready([Counts])
  }

  // MARK: - Kept between draws (main thread only)

  private static var kept = [Int64: ItemHealth.Verdict]()
  private static var run = 0
  private static let queue = DispatchQueue(label: "capture.home-health", qos: .userInitiated)

  static func state(_ hours: [ReviewComposition]) -> State {
    guard isOn() else { return .off }
    if let counts = counts(Array(hours.prefix(self.hours)), grades: kept) { return .ready(counts) }
    return CaptureSettings.homeHealthKnown ? .pending : .off
  }

  /// Grades the reviews of the next 24 hours again. `changed` is called on the main thread, only
  /// when the graph would look different and nothing newer has been asked for.
  static func refresh(_ hours: [ReviewComposition], client: LocalCachingClient,
                      store: CaptureStore?, changed: @escaping () -> Void) {
    guard isOn(), let store = store else { return }
    let wanted = subjects(hours)
    run += 1
    let mine = run
    queue.async {
      let found = grades(wanted, assignments: client.getAllAssignments(),
                         statistics: client.getAllReviewStatistics(), log: store.healthLog(),
                         span: store.answerSpan(), today: CaptureStore.day(for: Date()))
      DispatchQueue.main.async {
        guard mine == run else { return }
        let new = found ?? [:]
        guard new != kept || CaptureSettings.homeHealthKnown != (found != nil) else { return }
        kept = new
        CaptureSettings.homeHealthKnown = found != nil
        changed()
      }
    }
  }
}
