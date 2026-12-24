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

// FORK-ONLY. The boxes in the Reviews card, and Start all (step 6 of the spec "Home screen counts,
// health and pacing"; Dave, 2026-12-21). From 1 February 2027 the card's number is every due
// review, whichever stack shows it, and a box per stack sits inside the card: Standard (the main
// stack, stored as `reviews`), Leeches, Fallen. Start all serves everything the number counts; a
// box serves its own stack.
//
// - The Leeches stack is on for as long as the boxes are (its own switch, before that). Fallen
//   keeps its switch, which also runs D26's practice.
// - Owed Fallen practice is served, and counted nowhere (D26).
// - Every answer records the stack its item is in, however it was started.
// - Off, by date or by the switch in Capture settings, the home screen is as it was: a Start for
//   the main stack and a row per other stack.
enum ReviewBoxes {
  /// The first local day they show: the day after the shaky-climb test's last (D56;
  /// TestPlan.swift).
  static var firstDay: String { TestPlan.current?.showsFrom.reviewBoxes ?? TestPlan.never }

  static func isOn(today: String = CaptureStore.day(for: Date()),
                   enabled: Bool = CaptureSettings.reviewBoxesOn) -> Bool {
    enabled && today >= firstDay
  }

  /// How many due leeches one Start all serves; 0 is all of them, so that it empties the number on
  /// the card. The Leeches box keeps its own batch.
  static let startAllLeeches = 0

  struct Box: Equatable {
    var stack: LeechRules.Stack
    var name: String
    /// "19+4", or nothing when the Leeches count is hidden.
    var count: String
    var spoken: String
  }

  static func name(_ stack: LeechRules.Stack) -> String {
    switch stack {
    case .reviews: return "Standard"
    case .leeches: return "Leeches"
    case .fallen: return "Fallen"
    }
  }

  /// The boxes, a stack with nothing due having none. None at all when only Standard has anything:
  /// the card's own number and Start say it already.
  static func boxes(reviews: Int, leeches: Int, fallen: Int, recovery: Int,
                    showLeeches: Bool = CaptureSettings.showLeechesCount) -> [Box] {
    let due: [(LeechRules.Stack, Int)] = [(.reviews, reviews + recovery), (.leeches, leeches),
                                          (.fallen, fallen)]
    let shown = due.filter { $0.1 > 0 }
    guard shown.contains(where: { $0.0 != .reviews }) else { return [] }
    return shown.map { stack, count in
      let recovery = stack == .reviews ? recovery : 0
      let hidden = stack == .leeches && !showLeeches
      let spoken = hidden ? "Start \(name(stack))"
        : "Start \(name(stack)), \(count - recovery) reviews" +
        (recovery > 0 ? " and \(recovery) recovery" : "")
      return Box(stack: stack, name: name(stack),
                 count: hidden ? "" : StackScreens.countText(reviews: count, recovery: recovery),
                 spoken: spoken)
    }
  }

  /// What Start all's reviews are: every due one of every stack, in the queue's own order
  /// (`sorted`,
  /// with those custody holds left out), and the stack of each for its answer's record.
  static func startAll(_ due: ReviewStacks.Partition<ReviewItem>, sorted: [ReviewItem],
                       leeches limit: Int = startAllLeeches)
    -> (items: [ReviewItem], stacks: [Int64: LeechRules.Stack]) {
    var stacks = [Int64: LeechRules.Stack]()
    for stack in [LeechRules.Stack.reviews, .fallen] {
      for item in due[stack] { stacks[item.assignment.subjectID] = stack }
    }
    let oldest = due.leeches.sorted {
      ($0.assignment.availableAt, $0.assignment.subjectID)
        < ($1.assignment.availableAt, $1.assignment.subjectID)
    }
    for item in ReviewStacks.batch(oldest, size: limit) {
      stacks[item.assignment.subjectID] = .leeches
    }
    return (StackQueues.limited(sorted.filter { stacks[$0.assignment.subjectID] != nil }), stacks)
  }

  // MARK: - The custody test (CUSTODY-RELEASE-TEST.md §8, 2026-12-21, item 2)

  /// Which of `candidates` (due leeches) stay in the main stack because custody's test may be
  /// reading them: an item that fell as custody's trigger has it since the test began, until its
  /// first Guru 2 review after that fall has been answered. The Leeches stack can delay a review,
  /// and who gets into it could differ by arm. Worked out from this phone's log, so no arm shows.
  static func keptFromLeeches(_ candidates: [Int64: Int], store: CaptureStore,
                              now: Date) -> Set<Int64> {
    guard CaptureStore.day(for: now) >= HealthHold.custodyFrom, !candidates.isEmpty else {
      return []
    }
    // A log that starts after the test did can't rule a fall out: its first day stands for one.
    let logStart = store.answerSpan()?.firstDay ?? CaptureStore.day(for: now)
    let unseen = logStart > HealthHold.custodyFrom
      ? [startOfDay(logStart) ?? now] : []
    let reviews = store.loggedReviews(since: HealthHold.custodyFrom)
    let synced = store.syncedFalls
    return Set(candidates.filter { id, stage in
      let falls = (synced[id] ?? []).map(Date.init(timeIntervalSince1970:)) + unseen
      return HealthHold.awaitsGuru2(reviews: reviews[id] ?? [], syncedFalls: falls, stage: stage)
    }.keys)
  }

  /// When a local day (`CaptureStore.day`) began.
  private static func startOfDay(_ day: String) -> Date? {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return nil }
    return Calendar(identifier: .gregorian)
      .date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
  }
}
