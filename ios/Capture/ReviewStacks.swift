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

// FORK-ONLY. The three review stacks (build step F3 of japanese-apps
// docs/CUSTODY-STACKS-QUESTIONS.md, "Layer 1: the review stack"; LEECH-RULES.md §8; D57, D64).
//
// The stack decides only where an item's WaniKani review is shown: Reviews, Fallen or Leeches.
// Nothing is moved in time and every review is submitted to WaniKani as it always was. Fallen and
// Leeches are switches, both off by default, and off means the review stays in Reviews: with both
// off the main screen and its queue are exactly what they were before this file existed, and none
// of the code here runs.
//
// What is decided here, all of it pure so the tests can hold it:
//   - the enhanced leech score, ported from practice-sink's src/leech.js (`enhancedLeech`), from
//     WaniKani's review statistics, which the phone already holds (`review_stats`): no sink route;
//   - leech membership, folded from the stages the phone sees at each queue build
//     (`LeechRules.leechSeed`, `LeechRules.leechStep`);
//   - the partition of the due queue into the three stacks (`LeechRules.stackOf`), in the queue's
//     own order;
//   - overflow: a leech review left unworked for 14 session days goes back to Reviews (D57, the
//     fork's display rule, not membership, so not in the shared vectors);
//   - the trough an item is in just before a review, inferred from the assignment, for D26.
enum ReviewStacks {
  // MARK: - The enhanced leech score

  /// LEECH-SCORE.md's softening: the streak used is the current one or this share of the axis's
  /// best run, whichever is longer.
  static let damp = 0.25

  /// One axis of WaniKani's review statistics.
  struct AxisStats: Equatable {
    var correct: Int
    var incorrect: Int
    var currentStreak: Int
    var maxStreak: Int
  }

  /// The enhanced score: per axis asked (correct + incorrect > 0), incorrect over
  /// max(current streak, 0.25 × max streak)^1.5, null where that streak is 0; the item's score the
  /// worst axis's. nil when no axis has a score. A line-for-line port of `enhancedLeech`.
  static func enhancedScore(meaning: AxisStats, reading: AxisStats) -> Double? {
    let scores = [meaning, reading].filter { $0.correct + $0.incorrect > 0 }.compactMap {
      axis -> Double? in
      let streak = max(Double(axis.currentStreak), damp * Double(axis.maxStreak))
      return streak > 0 ? Double(axis.incorrect) / pow(streak, 1.5) : nil
    }
    return scores.max()
  }

  static func enhancedScore(_ s: TKMReviewStatistic) -> Double? {
    enhancedScore(meaning: AxisStats(correct: Int(s.meaningCorrect),
                                     incorrect: Int(s.meaningIncorrect),
                                     currentStreak: Int(s.meaningCurrentStreak),
                                     maxStreak: Int(s.meaningMaxStreak)),
                  reading: AxisStats(correct: Int(s.readingCorrect),
                                     incorrect: Int(s.readingIncorrect),
                                     currentStreak: Int(s.readingCurrentStreak),
                                     maxStreak: Int(s.readingMaxStreak)))
  }

  // MARK: - Leech membership

  /// What the phone keeps per item: whether it is a leech, and the stage it was last seen at, so
  /// the next queue build can tell a move to Guru 1 from a stay there.
  struct Membership: Equatable {
    var member: Bool
    var stage: Int
  }

  /// An item as a queue build sees it.
  struct Observed: Equatable {
    var subjectId: Int64
    var stage: Int
    var passed: Bool
    var enhanced: Double?
  }

  /// Membership after a queue build. The first build with the Leeches stack on (`seeded` false)
  /// seeds every item with `leechSeed`; later builds fold each item's change of stage since the
  /// last build with `leechStep`, the enhanced score being today's. An item never seen before (a
  /// new lesson) is seeded, which for anything below Guru 1 is "not a member". Several reviews
  /// between two builds are folded as one move, from the stage last seen to today's.
  ///
  /// `fromLog`: the previous membership was just worked out from an imported log
  /// (`CaptureStore.leechesFromLog`), so an item it doesn't have is not a leech.
  ///
  /// `threshold` is the Leeches stack's own leech threshold (`CaptureSettings.leechThreshold`,
  /// locked at 1.0 for now). It decides only which items this stack shows; membership is sticky,
  /// so a changed threshold reaches an item when it is next seeded or next reaches Guru 1.
  static func updatedMembership(_ previous: [Int64: Membership], observed: [Observed],
                                seeded: Bool, fromLog: Bool = false,
                                threshold: Double = LeechRules.sharedLeechThreshold)
    -> [Int64: Membership] {
    var next = [Int64: Membership]()
    for item in observed {
      if seeded, let before = previous[item.subjectId] {
        let member = before.stage == item.stage ? before.member
          : LeechRules.leechStep(member: before.member, stageBefore: before.stage,
                                 stageAfter: item.stage, enhanced: item.enhanced,
                                 threshold: threshold)
        next[item.subjectId] = Membership(member: member, stage: item.stage)
      } else if fromLog {
        next[item.subjectId] = Membership(member: false, stage: item.stage)
      } else {
        next[item.subjectId] = Membership(member: LeechRules.leechSeed(stage: item.stage,
                                                                       passed: item.passed,
                                                                       enhanced: item.enhanced,
                                                                       threshold: threshold),
                                          stage: item.stage)
      }
    }
    return next
  }

  // MARK: - The stacks

  struct Switches: Equatable {
    var fallen: Bool
    var leeches: Bool
    /// Where Recovery's sessions are served (D68). Not a partition of the due reviews: custody
    /// holds its items' reviews out of every stack, and serves its sessions in the main flow or
    /// its own stack.
    var recovery: CaptureSettings.RecoveryPlacement = .off

    static let off = Switches(fallen: false, leeches: false)
    var anyOn: Bool { fallen || leeches || recovery != .off }
    /// Whether the due reviews are split at all; with only Recovery on they all stay in Reviews.
    var partitions: Bool { fallen || leeches }

    static var current: Switches {
      Switches(fallen: CaptureSettings.fallenStackOn, leeches: CaptureSettings.leechesOn,
               recovery: CaptureSettings.recoveryPlacement)
    }
  }

  /// A due review's place in the stacks.
  struct Placement: Equatable {
    var passed: Bool
    var stage: Int
    var leechMember: Bool
    /// A leech review unworked for 14 session days: shown in Reviews.
    var overflowed: Bool
  }

  /// Where one due review is shown: `LeechRules.stackOf`, with overflowed leech reviews in
  /// Reviews.
  static func stack(of p: Placement, switches: Switches) -> LeechRules.Stack {
    let stack = LeechRules.stackOf(passed: p.passed, stage: p.stage, leechMember: p.leechMember,
                                   fallenOn: switches.fallen, leechesOn: switches.leeches)
    return stack == .leeches && p.overflowed ? .reviews : stack
  }

  struct Partition<T> {
    var reviews = [T]()
    var fallen = [T]()
    var leeches = [T]()

    subscript(stack: LeechRules.Stack) -> [T] {
      switch stack {
      case .reviews: return reviews
      case .fallen: return fallen
      case .leeches: return leeches
      }
    }
  }

  /// The due queue split into the stacks, each keeping the queue's order. With both switches off
  /// everything is in Reviews, in the order given: today's single queue.
  static func partition<T>(_ items: [T], switches: Switches,
                           placement: (T) -> Placement) -> Partition<T> {
    var out = Partition<T>()
    guard switches.partitions else {
      out.reviews = items
      return out
    }
    for item in items {
      switch stack(of: placement(item), switches: switches) {
      case .reviews: out.reviews.append(item)
      case .fallen: out.fallen.append(item)
      case .leeches: out.leeches.append(item)
      }
    }
    return out
  }

  /// How many of a stack's due reviews one opening hands over: a pacing unit, not a ration
  /// (LEECH-CUSTODY: "the learner may work several in a row"). 0 or less means all of them.
  static func batch<T>(_ items: [T], size: Int) -> [T] {
    size > 0 && items.count > size ? Array(items.prefix(size)) : items
  }

  // MARK: - Overflow

  /// Overflow (D57, LEECH-STREAM §3): a leech review shown in the Leeches stack since `firstDay`
  /// and not worked for 14 local days that had a review session goes back to Reviews. Counted as
  /// custody's lapse counts (D35 A5), so days with no reviews at all never count.
  static func overflowed(firstDay: String, sessionDays: [String]) -> Bool {
    LeechRules.custodyLapse(lastWorkedDay: firstDay, sessionDays: sessionDays).lapsed
  }

  // MARK: - The trough before a review (D26)

  /// WaniKani's Guru 1 interval: an item that first reaches Guru 1 is next due a week later.
  static let guru1Interval: TimeInterval = 7 * 24 * 3600

  /// The trough an item is in just before a review, read from the assignment as the review found
  /// it. The phone keeps no history of stages, and `LeechRules.missTrack` needs only whether the
  /// item is in the trough (a first failure or a later one), so:
  ///
  ///   - not passed: no trough;
  ///   - passed, at Guru 2 or above: not in the trough (it ends when a review at Guru 1 passes, and
  ///     that review is the only way up from Guru 1);
  ///   - passed, at Apprentice: in the trough, since only a failure brings a passed item there;
  ///     the number of failures so far is unknown, so it is 1 (any number decides the same);
  ///   - passed, at Guru 1: either the item has just reached Guru 1 for the first time (not in the
  ///     trough) or climbed back to it (in the trough). The first is the case when this review is
  ///     due a Guru 1 interval after `passed_at`, which WaniKani sets on that first arrival; give
  ///     or take a day for its rounding of `available_at` to the hour. nil, no decision, when
  ///     either date is missing.
  static func troughBefore(passed: Bool, stage: Int, passedAt: Date?,
                           availableAt: Date?) -> LeechRules.TroughState? {
    guard passed else { return LeechRules.TroughState() }
    if stage > LeechRules.guru1 { return LeechRules.TroughState() }
    if stage < LeechRules.guru1 { return LeechRules.TroughState(inTrough: true, failures: 1) }
    guard let passedAt = passedAt, let availableAt = availableAt else { return nil }
    let firstArrival = abs(availableAt.timeIntervalSince(passedAt) - guru1Interval) < 24 * 3600
    return firstArrival ? LeechRules.TroughState()
      : LeechRules.TroughState(inTrough: true, failures: 1)
  }
}

/// FORK-ONLY. The stacks as the main screen and the review session see them, built from the cache
/// and the capture store at each queue build. Never built with both switches off: then the main
/// screen and `prepare(for:)` run exactly as they did before F3.
struct StackQueues {
  /// The due reviews, each stack in the order given (the caller's sort).
  var due: ReviewStacks.Partition<ReviewItem>
  /// Reinforcement the Fallen stack offers now: inside its window, soonest-closing first.
  var reinforcements: [CaptureStore.Plan]
  /// Custody sessions open now (F4), in the sink's plan order. Never one before its time.
  var custody: [CustodyPlans.State] = []

  /// What the Fallen row opens, in this order: owed practice whose window closes soonest; then
  /// Fallen's due reviews. One tap opens one of them. Recovery's sessions are no longer here
  /// (D68): they are served in the main flow or in their own stack.
  enum FallenOpening: Equatable {
    case practice(planId: String)
    case reviews
    case nothing
  }

  var fallenOpening: FallenOpening {
    if let plan = reinforcements.first { return .practice(planId: plan.planId) }
    return due.fallen.isEmpty ? .nothing : .reviews
  }

  /// The Recovery sessions served with an opening of this stack, in plan order: all of them
  /// with Reviews when Recovery is woven into the main flow, else none.
  func recoveryServed(with stack: LeechRules.Stack,
                      placement: CaptureSettings.RecoveryPlacement) -> [CustodyPlans.State] {
    placement == .reviews && stack == .reviews ? custody : []
  }

  /// Due reviews without those custody holds (F4), in every stack, before they are partitioned.
  static func withoutHeld<T>(_ items: [T], held: Set<Int64>, subjectId: (T) -> Int64) -> [T] {
    held.isEmpty ? items : items.filter { !held.contains(subjectId($0)) }
  }

  /// Leech membership and overflow are folded and saved; owed plans whose window has closed are
  /// written off as missed. With Fallen on, custody's plans are fetched again when stale, held
  /// reviews are dropped, and ended custody plans get their outcome. nil with both switches off.
  ///
  /// - Parameters:
  ///   - client: the cache; needed for the due queue when `items` is not given, and for leech
  ///     membership.
  ///   - plans: custody's plans, for tests; nil (the app) fetches them when stale and reads the
  ///     kept copy, and pushes an ended plan's outcome straight away.
  static func build(_ client: LocalCachingClient?, store: CaptureStore?,
                    switches: ReviewStacks.Switches = .current,
                    items: [ReviewItem]? = nil, now: Date = Date(),
                    plans: (() -> CustodyPlans.Response?)? = nil) -> StackQueues? {
    // Not the stacks' own: the main screen passes here whenever it is drawn, whatever is switched
    // on.
    if let client = client, let store = store {
      HealthHold.noteSyncedFalls(client, store: store, now: now)
    }
    guard switches.anyOn else { return nil }
    var items = items ?? client.map {
      ReviewItem.readyForReview(assignments: $0.getNonExcludedAssignments(),
                                localCachingClient: $0)
    } ?? []
    var custody = [CustodyPlans.State]()
    if switches.recovery == .off, plans == nil { CustodyPlans.ring = [:] }
    if switches.recovery != .off, let store = store {
      let live = plans == nil
      if live { CustodyPlans.refresh(now: now, fallenOn: true) }
      let states = CustodyPlans.states((plans ?? { CustodyPlans.load() })(), store: store,
                                       now: now, fallenOn: true)
      if !CustodyPlans.sweep(states, store: store, now: now, fallenOn: true).isEmpty, live {
        CapturePush.pushIfEnabled(store: store) { _ in
          CustodyPlans.refresh(force: true, fallenOn: true)
        }
      }
      items = withoutHeld(items, held: CustodyPlans.held(states)) { $0.assignment.subjectID }
      custody = CustodyPlans.openSessions(states, now: now)
      if live { CustodyPlans.ring = CustodyPlans.ringSessions(states) }
    }
    var members = [Int64: ReviewStacks.Membership]()
    var waits = [Int64: CaptureStore.LeechWait]()
    var sessionDays = [String]()
    if switches.leeches, let store = store, let client = client {
      let stats = client.getAllReviewStatistics()
      let observed = client.getAllAssignments().filter { $0.hasSrsStageNumber }.map {
        ReviewStacks.Observed(subjectId: $0.subjectID, stage: Int($0.srsStageNumber),
                              passed: $0.hasPassedAt,
                              enhanced: stats[$0.subjectID].flatMap(ReviewStacks.enhancedScore))
      }
      let previous = store.leechMembership()
      members = ReviewStacks.updatedMembership(previous, observed: observed,
                                               seeded: store.leechesSeeded,
                                               fromLog: store.leechesFromLog,
                                               threshold: CaptureSettings.leechThreshold)
      store.recordLeeches(members, threshold: CaptureSettings.leechThreshold, at: now)
      sessionDays = store.reviewSessionDays()
    }

    // Leeches custody's test may be reading stay in the main stack, and wait for nothing there.
    var kept = Set<Int64>()
    if switches.leeches, let store = store {
      let candidates = items.map { $0.assignment }.filter { members[$0.subjectID]?.member ?? false }
      kept = ReviewBoxes.keptFromLeeches(Dictionary(candidates.map {
        ($0.subjectID, Int($0.srsStageNumber))
      }, uniquingKeysWith: { first, _ in first }), store: store, now: now)
    }

    func placement(_ item: ReviewItem, overflow: Set<Int64>) -> ReviewStacks.Placement {
      let a = item.assignment
      return ReviewStacks.Placement(passed: a.hasPassedAt, stage: Int(a.srsStageNumber),
                                    leechMember: (members[a.subjectID]?.member ?? false) &&
                                      !kept.contains(a.subjectID),
                                    overflowed: overflow.contains(a.subjectID))
    }

    var overflow = Set<Int64>()
    if switches.leeches, let store = store {
      // A leech review's wait starts the day it is first shown in the stack, and a new review of
      // the same item (another due time) starts a new wait.
      let shown = ReviewStacks.partition(items, switches: switches) { placement($0, overflow: []) }
      let previous = store.leechWaits()
      let today = CaptureStore.day(for: now)
      for item in shown.leeches {
        let id = item.assignment.subjectID, at = Double(item.assignment.availableAt)
        if let wait = previous[id], wait.availableAt == at {
          waits[id] = wait
        } else {
          waits[id] = CaptureStore.LeechWait(availableAt: at, firstDay: today)
        }
      }
      if waits != previous { store.setLeechWaits(waits) }
      overflow = Set(waits.filter {
        ReviewStacks.overflowed(firstDay: $0.value.firstDay, sessionDays: sessionDays)
      }.keys)
    }

    var reinforcements = [CaptureStore.Plan]()
    if switches.fallen, let store = store {
      Reinforcement.sweep(store: store, now: now)
      reinforcements = Reinforcement.offered(store: store, now: now)
    }
    return StackQueues(due: ReviewStacks.partition(items, switches: switches) {
      placement($0, overflow: overflow)
    }, reinforcements: reinforcements, custody: custody)
  }

  /// The app's own "Limit session size".
  static func limited(_ items: [ReviewItem]) -> [ReviewItem] {
    guard Settings.reviewItemsLimitEnabled, items.count > Settings.reviewItemsLimit else {
      return items
    }
    return Array(items[0 ..< Int(Settings.reviewItemsLimit)])
  }

  /// One opening of a stack: its reviews in the order it shows them, cut to its batch.
  /// - Reviews: the app's own order and "Limit session size", exactly as before.
  /// - Fallen: the app's order; its batch (0, the default, is all).
  /// - Leeches: as WaniKani has them due, oldest first; its batch (10).
  static func opening(_ stack: LeechRules.Stack, of sorted: [ReviewItem]) -> [ReviewItem] {
    switch stack {
    case .reviews:
      return limited(sorted)
    case .fallen:
      return ReviewStacks.batch(sorted, size: CaptureSettings.fallenBatchSize)
    case .leeches:
      let due = sorted.sorted {
        ($0.assignment.availableAt, $0.assignment.subjectID)
          < ($1.assignment.availableAt, $1.assignment.subjectID)
      }
      return ReviewStacks.batch(due, size: CaptureSettings.leechesBatchSize)
    }
  }
}
