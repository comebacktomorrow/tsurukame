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

// FORK-ONLY. Which kanji may be drawn (the Draw button, DrawViewController). Drawing a kanji is
// study, so it must not reach an item a running test is measuring, nor one another part of the app
// is already treating. Asked of both kanji of a pair.
//
// The dates are the test plan's (TestPlan.swift), never written here. Without a plan only burned
// kanji may be drawn.
enum DrawEligibility {
  /// What is known of one kanji.
  struct Item {
    var started = false
    /// WaniKani's SRS stage; nil when it doesn't say. A burned item brought back is below 9 again.
    var stage: Int?
    var passed = false
    /// The enhanced leech score; nil when there is none to judge by.
    var leechScore: Double?
    var leechMember = false
    /// Another part of the app is practising it, or keeping practice away from it.
    var held = false
    /// Its next review is due, or will be soon: drawing it now would remind you of the answer
    /// just before a review that counts. Practice's own rule, `PracticeIndex.dueSoon`. Also
    /// true when WaniKani doesn't say when the review is.
    var dueSoon = true
    /// `HealthHold.healthHidden`. Asked last, since it reads the item's log.
    var healthHidden: () -> Bool = { true }
  }

  static let burned = 9
  static let firstGuru = 5

  static func mayDraw(_ item: Item, today: String, plan: TestPlan?,
                      leechThreshold: Double = LeechRules.sharedLeechThreshold) -> Bool {
    guard item.started, let stage = item.stage, stage >= 1 else { return false }
    if stage >= burned { return true }
    guard let lastDay = plan?.tests["round_7"]?.to, today > lastDay else { return false }
    // Fallen, and still in Fallen.
    if item.passed, stage < firstGuru { return false }
    // No score at all is an item never answered right, or one not known: neither is drawn.
    guard let score = item.leechScore, score < leechThreshold, !item.leechMember else {
      return false
    }
    return !item.held && !item.dueSoon && !item.healthHidden()
  }

  /// The same, asked of the app's cache and log. What only an item that isn't burned needs is read
  /// the first time one is asked about. Not for the main thread.
  final class Reader {
    private let client: LocalCachingClient
    private let store: CaptureStore?
    private let now: Date
    private lazy var statistics = client.getAllReviewStatistics()
    private lazy var members = store?.leechMembership() ?? [:]
    private lazy var held: Set<Int64> = {
      guard let store = store else { return [] }
      // The kept plans are read whether or not Recovery is on, so switching it off frees nothing.
      return Set(store.owedPlans().map(\.subjectId)).union(store.heldFalls.keys)
        .union(CustodyPlans.held(CustodyPlans.states(store: store, now: now, fallenOn: true)))
    }()

    init(client: LocalCachingClient, store: CaptureStore?, now: Date = Date()) {
      self.client = client
      self.store = store
      self.now = now
    }

    func mayDraw(_ subjectId: Int64) -> Bool {
      guard let assignment = client.getAssignment(subjectId: subjectId) else { return false }
      let plan = TestPlan.current
      let today = CaptureStore.day(for: now)
      var item = Item(started: assignment.hasStartedAt,
                      stage: assignment.hasSrsStageNumber ? Int(assignment.srsStageNumber) : nil,
                      passed: assignment.hasPassedAt)
      if DrawEligibility.mayDraw(item, today: today, plan: plan) { return true } // burned
      // Nothing more can let it through before then.
      guard let lastDay = plan?.tests["round_7"]?.to, today > lastDay, store != nil else {
        return false
      }
      item.leechScore = statistics[subjectId].flatMap(ReviewStacks.enhancedScore)
      item.leechMember = members[subjectId]?.member ?? false
      item.held = held.contains(subjectId)
      item.dueSoon = !assignment.hasAvailableAt || !PracticeIndex
        .dueSoon([(subjectId: subjectId, availableAt: assignment.availableAtDate)], now: now)
        .isEmpty
      item.healthHidden = { [store, now] in
        HealthHold.healthHidden(subject: subjectId, assignment: assignment, store: store, now: now)
      }
      return DrawEligibility.mayDraw(item, today: today, plan: plan)
    }
  }
}
