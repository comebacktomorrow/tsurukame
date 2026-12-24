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

// FORK-ONLY. D26's first-failure reinforcement on the phone (build step F3 of japanese-apps
// docs/CUSTODY-STACKS-QUESTIONS.md, "Layer 2: the track"; LEECH-RULES.md §3 to §5 and §7).
//
// When WaniKani's answer to a missed review is final, the miss is routed by `LeechRules.missTrack`:
// custody's trigger first (the sink's, F4), then the trough's first failure, which D26's hash
// splits. The reinforce half gets one plan item: a typed-recall session of the failed sides,
// offered by the Fallen stack inside the sliding window. Its outcome is `done` when a session
// recalls every failed side, `missed` when the window closes first, `superseded` when the item
// fails again while it is still owed. The item's next ordinary review is then marked `primed`.
//
// A later failure in the trough makes nothing here: its rung is the sink's to elect, once the
// diagnosis exists. And all of it runs only with the Fallen stack on. Off, there is no hash, no
// plan item and no event: the review is today's.
enum Reinforcement {
  static let track = "reinforcement"

  /// A finished review as D26 reads it.
  struct Review: Equatable {
    var subjectId: Int64
    /// With `createdAt`, what joins the review to its encounter.
    var assignmentId: Int64 = 0
    var createdAt: Date?
    /// Whether the item had passed Guru 1 before this review, and the assignment's dates then.
    var passed: Bool
    var stageBefore: Int
    var passedAt: Date?
    /// When this review was due.
    var availableAt: Date?
    /// WaniKani's answer: the stage the review left the item at, and its next review.
    var stageAfter: Int
    var nextReviewAt: Date?
    var meaningWrong: Bool
    var readingWrong: Bool
    /// The review's own instant (its `created_at`).
    var at: Date

    var correct: Bool { !meaningWrong && !readingWrong }
    /// The failed sides, in the order the session asks them.
    var axes: [String] {
      (meaningWrong ? ["meaning"] : []) + (readingWrong ? ["reading"] : [])
    }
  }

  struct Decision: Equatable {
    var track: LeechRules.Track?
    /// Set for a first failure only: D26 hashes nothing else.
    var holdout: LeechRules.Holdout?
    /// Set for the reinforce arm, when the stage has a share and the next review is later.
    var window: LeechRules.Window?

    var makesPlan: Bool { window != nil }
  }

  /// What D26 makes of a review; nil when the trough before it cannot be told (`troughBefore`).
  static func decide(_ r: Review) -> Decision? {
    guard let trough = ReviewStacks.troughBefore(passed: r.passed, stage: r.stageBefore,
                                                 passedAt: r.passedAt,
                                                 availableAt: r.availableAt) else { return nil }
    let routed = LeechRules.missTrack(trough, LeechRules.Review(passed: r.passed,
                                                                stageBefore: r.stageBefore,
                                                                stageAfter: r.stageAfter,
                                                                correct: r.correct))
    guard routed.track == .firstFailure else { return Decision(track: routed.track) }
    if TestPlan.hasNoTests {
      // No test, so no half goes without: every first failure gets its practice.
      return Decision(track: routed.track, window: r.nextReviewAt.flatMap {
        LeechRules.reinforcementWindow(missAt: r.at, nextReviewAt: $0, landed: r.stageAfter)
      })
    }
    let holdout = LeechRules.holdoutArm(subjectId: Int(r.subjectId), missAt: r.at)
    guard holdout.arm == .reinforce, let next = r.nextReviewAt else {
      return Decision(track: routed.track, holdout: holdout)
    }
    return Decision(track: routed.track, holdout: holdout,
                    window: LeechRules.reinforcementWindow(missAt: r.at, nextReviewAt: next,
                                                           landed: r.stageAfter))
  }

  /// The review a queued progress and WaniKani's answer describe; nil for a lesson, or when the
  /// answer did not carry the stage after or the assignment lacks its stage before.
  static func review(_ progress: TKMProgress, updated: TKMAssignment?, now: Date) -> Review? {
    let a = progress.assignment
    guard !progress.isLesson, let updated = updated, updated.hasSrsStageNumber,
          a.hasSrsStageNumber else { return nil }
    return Review(subjectId: a.subjectID,
                  assignmentId: a.id,
                  createdAt: progress.hasCreatedAt ? progress.createdAtDate : nil,
                  passed: a.hasPassedAt,
                  stageBefore: Int(a.srsStageNumber),
                  passedAt: a.hasPassedAt ? a.passedAtDate : nil,
                  availableAt: a.hasAvailableAt ? a.availableAtDate : nil,
                  stageAfter: Int(updated.srsStageNumber),
                  nextReviewAt: updated.hasAvailableAt ? updated.availableAtDate : nil,
                  meaningWrong: progress.meaningWrong,
                  readingWrong: progress.readingWrong,
                  at: progress.hasCreatedAt ? progress.createdAtDate : now)
  }

  /// A review's result is final (`CaptureSubmissions.record`). With the Fallen stack on: a miss
  /// closes what the item still owes (missed if its window had closed, else superseded), then a
  /// first failure in the reinforce arm makes a plan item. Returns the plan made, if any.
  @discardableResult
  static func reviewFinished(_ review: Review, store: CaptureStore, now: Date = Date(),
                             fallenOn: Bool = CaptureSettings.fallenStackOn) -> CaptureStore.Plan? {
    guard fallenOn else { return nil }
    if !review.correct {
      let missAt = LeechRules.millis(review.at)
      for plan in store.owedPlans(subjectId: review.subjectId) {
        close(plan, outcome: plan.closesAt <= missAt ? "missed" : "superseded", store: store,
              now: now)
      }
    }
    let decision = decide(review)
    updateHeldFalls(review, decision: decision, store: store)
    guard let decision, let window = decision.window else { return nil }

    let cause = store.encounter(assignmentId: review.assignmentId, createdAt: review.createdAt)
    let plan = CaptureStore.Plan(planId: UUID().captureString, subjectId: review.subjectId,
                                 track: track, axes: review.axes, opensAt: window.opensAt,
                                 closesAt: window.closesAt)
    store.insertPlan(plan)
    store.append(PlanItemPayload(planId: plan.planId, subjectId: plan.subjectId, track: track,
                                 arm: LeechRules.Arm.reinforce.rawValue, axes: plan.axes,
                                 causeEncounterId: cause?.encounterId,
                                 sessionId: cause?.sessionId, landedStage: review.stageAfter,
                                 opensAt: LeechRules.isoString(window.opensAt),
                                 closesAt: LeechRules.isoString(window.closesAt),
                                 madeBy: "phone", rulesVersion: LeechRules.rulesVersion),
                 at: now)
    return plan
  }

  // MARK: - Stock recent mistakes (David, 2026-12-06)

  /// While the Fallen stack is on, stock recent mistakes leaves out every fall in the D26 test,
  /// in both arms, until the item's next ordinary WaniKani review after the miss is answered. So
  /// the holdout gets no practice and the reinforce arm only its plan's session. With Fallen off,
  /// nothing is held and recent mistakes is exactly as before.
  static func heldFromRecentMistakes(store: CaptureStore?,
                                     fallenOn: Bool = CaptureSettings.fallenStackOn)
    -> Set<Int64> {
    guard fallenOn, let store = store else { return [] }
    return Set(store.heldFalls.keys)
  }

  /// A hold is older than this and still there only if its next review was never recorded
  /// (capture switched off meanwhile). Recent mistakes looks back 24 hours, so it no longer
  /// matters; it is dropped to keep the record small.
  static let heldFallLimit: LeechRules.Millis = 30 * 24 * 3600 * 1000

  /// Folds one finished ordinary review into the holds: any later review of a held item lifts
  /// its hold; a D26 first failure (either arm) then starts one.
  static func updateHeldFalls(_ review: Review, decision: Decision?, store: CaptureStore) {
    let at = LeechRules.millis(review.at)
    let before = store.heldFalls
    var held = before.filter { at - $0.value.missAt < heldFallLimit }
    if let hold = held[review.subjectId], hold.missAt < at { held[review.subjectId] = nil }
    if let holdout = decision?.holdout {
      held[review.subjectId] = CaptureStore.HeldFall(subjectId: review.subjectId,
                                                     arm: holdout.arm.rawValue, missAt: at,
                                                     nextReviewAt: review.nextReviewAt
                                                       .map(LeechRules.millis))
    }
    if held != before { store.heldFalls = held }
  }

  /// Plans whose window has closed with nothing done: `missed`. Run at each queue build.
  static func sweep(store: CaptureStore, now: Date = Date()) {
    let at = LeechRules.millis(now)
    for plan in store.owedPlans() where plan.closesAt <= at {
      close(plan, outcome: "missed", store: store, now: now)
    }
  }

  /// Plans the Fallen stack offers now: owed, inside the window, soonest-closing first.
  static func offered(store: CaptureStore, now: Date = Date()) -> [CaptureStore.Plan] {
    let at = LeechRules.millis(now)
    return store.owedPlans().filter { $0.opensAt <= at && at < $0.closesAt }
  }

  /// A practice session on a plan has ended. Counts the session, primes the next review if
  /// anything was answered, and writes `done` once every failed side was recalled. A session
  /// closed before that writes nothing: the plan stays owed until its window closes.
  static func sessionEnded(_ plan: CaptureStore.Plan, outcome: PracticeOutcome, sessionId: String,
                           answered: Bool, store: CaptureStore, now: Date = Date()) {
    let index = store.recordPlanSession(plan.planId, answered: answered)
    guard outcome.done, store.closePlan(plan.planId, outcome: "done") else { return }
    var attempts = [String: Int]()
    for (side, n) in outcome.attempts { attempts[PracticeRecorder.sideName(side)] = n }
    store.append(PlanOutcomePayload(planId: plan.planId, subjectId: plan.subjectId,
                                    track: plan.track, sessionId: sessionId,
                                    sessionIndex: index,
                                    steps: outcome.steps.map { $0.rawValue },
                                    attempts: attempts, escalated: outcome.escalated,
                                    outcome: "done"),
                 at: now)
  }

  private static func close(_ plan: CaptureStore.Plan, outcome: String, store: CaptureStore,
                            now: Date) {
    guard store.closePlan(plan.planId, outcome: outcome) else { return }
    store.append(PlanOutcomePayload(planId: plan.planId, subjectId: plan.subjectId,
                                    track: plan.track, sessionId: nil,
                                    sessionIndex: plan.sessions, steps: [], attempts: [:],
                                    escalated: false, outcome: outcome),
                 at: now)
  }
}
