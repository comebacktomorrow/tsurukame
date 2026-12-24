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

// FORK-ONLY. Custody on the phone (build step F4 of japanese-apps
// docs/CUSTODY-STACKS-QUESTIONS.md; D24, D25, D35, D61; practice-sink
// docs/specifications/CUSTODY-SERVICE.md).
//
// While the custody test runs, only the sink enters items and flips arms. The phone reads the
// custody-arm plans from `GET /v1/plan` with its push token, keeps the answer, and from that copy
// plus the sessions it has done itself:
//   - holds each plan's WaniKani review until release (or lapse);
//   - offers a custody session in the Fallen stack once the plan's next session is open, never
//     before;
//   - runs the session through F2's runner, its chosen step picked by the v1 family rule;
//   - writes a `plan-outcome` for each session done, and one when it first sees the plan released
//     or lapsed.
//
// So it all works offline. The sink's word wins only where it is final: a released or lapsed
// status. Everything here runs only with the Fallen stack on; off, there is no fetch, no hold and
// no session.
enum CustodyPlans {
  static let track = "custody"
  /// A queue build fetches the plans again when the last fetch is older than this.
  static let staleAfter: TimeInterval = 5 * 60
  /// A session the sink reports and one recorded here are the same session within this.
  static let sameSessionWithin: LeechRules.Millis = 1000

  enum Status: String, Equatable {
    case open, releasing, released, lapsed

    var ended: Bool { self == .released || self == .lapsed }
  }

  /// One custody plan as the sink serves it.
  struct Plan: Equatable {
    var planId: String
    var subjectId: Int64
    var track: String = CustodyPlans.track
    var enteredAt: String
    /// The failed sides: "meaning", "reading" or both.
    var axes: [String]
    var landedStage: Int?
    var sessionsDone: Int = 0
    /// The sessions the sink has counted, as ISO instants.
    var sessions: [String] = []
    var nextSessionFrom: String?
    var releaseAt: String?
    var hold: Bool = true
    var status: Status = .open
    var endedAt: String?
    var idleSessionDays: Int = 0
  }

  struct Response: Equatable {
    var rulesVersion: String?
    var generatedAt: String?
    var custodyOnFrom: String?
    var bound = false
    var entryClosed = false
    /// In queue order (a cluster's first entry, then entry number): the order sessions are offered.
    var plans: [Plan]
  }

  // MARK: - Parsing

  /// `{rules_version, generated_at, custody_on_from, bound, entry_closed, plans: [...]}`. A plan
  /// without an id, item, entry instant or a known status, or of another track, is skipped. Nil
  /// when the body is not that shape at all.
  static func parse(_ data: Data) -> Response? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let rows = json["plans"] as? [[String: Any]] else { return nil }
    var plans = [Plan]()
    for row in rows {
      guard let planId = row["plan_id"] as? String, !planId.isEmpty,
            let subjectId = (row["subject_id"] as? NSNumber)?.int64Value,
            let enteredAt = row["entered_at"] as? String,
            let status = (row["status"] as? String).flatMap(Status.init(rawValue:))
      else { continue }
      let rowTrack = row["track"] as? String ?? track
      guard rowTrack == track else { continue }
      var axes = (row["axes"] as? [String] ?? []).filter { $0 == "meaning" || $0 == "reading" }
      // The sink always names the sides; with none, both are worked, as the sink enters a fall
      // whose side it cannot tell.
      if axes.isEmpty { axes = ["meaning", "reading"] }
      plans.append(Plan(planId: planId, subjectId: subjectId, track: rowTrack,
                        enteredAt: enteredAt, axes: axes,
                        landedStage: (row["landed_stage"] as? NSNumber)?.intValue,
                        sessionsDone: (row["sessions_done"] as? NSNumber)?.intValue ?? 0,
                        sessions: row["sessions"] as? [String] ?? [],
                        nextSessionFrom: row["next_session_from"] as? String,
                        releaseAt: row["release_at"] as? String,
                        hold: row["hold"] as? Bool ?? false,
                        status: status,
                        endedAt: row["ended_at"] as? String,
                        idleSessionDays: (row["idle_session_days"] as? NSNumber)?.intValue ?? 0))
    }
    return Response(rulesVersion: json["rules_version"] as? String,
                    generatedAt: json["generated_at"] as? String,
                    custodyOnFrom: json["custody_on_from"] as? String,
                    bound: json["bound"] as? Bool ?? false,
                    entryClosed: json["entry_closed"] as? Bool ?? false,
                    plans: plans)
  }

  // MARK: - The cache and the fetch

  /// Application Support (not backed up), beside the kanji swaps.
  static var fileURL: URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("capture/custody-plans.json")
  }

  /// The plans as last fetched, or nil before the first fetch.
  static func load(from url: URL? = fileURL) -> Response? {
    guard let url = url, let data = try? Data(contentsOf: url) else { return nil }
    return parse(data)
  }

  /// Keeps a fetched body if it parses and is not older than the one kept (two fetches can
  /// overlap; the sink's `generated_at` says which is newer).
  @discardableResult
  static func save(_ data: Data, to url: URL) -> Bool {
    guard let fresh = parse(data) else { return false }
    if let kept = load(from: url), let old = kept.generatedAt, let new = fresh.generatedAt,
       LeechRules.parseInstant(new) ?? 0 < LeechRules.parseInstant(old) ?? 0 {
      return false
    }
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                             withIntermediateDirectories: true)
    var target = url
    guard (try? data.write(to: target, options: .atomic)) != nil else { return false }
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? target.setResourceValues(values)
    return true
  }

  private static let lock = NSLock()
  private static var lastFetch: Date?

  /// Whether to fetch now: only with the Fallen stack on; forced (after a custody outcome is
  /// pushed), or when the last fetch is more than 5 minutes old.
  static func shouldFetch(fallenOn: Bool, force: Bool, lastFetch: Date?, now: Date) -> Bool {
    guard fallenOn else { return false }
    if force { return true }
    guard let last = lastFetch else { return true }
    return now.timeIntervalSince(last) > staleAfter
  }

  /// Fetches the plans with the push token, through the pinned session the other sink calls use.
  /// Silent on any failure: the kept plans stay.
  static func refresh(force: Bool = false, now: Date = Date(),
                      fallenOn: Bool = CaptureSettings.recoveryOn) {
    lock.lock()
    guard shouldFetch(fallenOn: fallenOn, force: force, lastFetch: lastFetch, now: now) else {
      lock.unlock()
      return
    }
    lastFetch = now
    lock.unlock()
    guard CaptureSettings.pushEnabled, let token = PushToken.read(),
          let url = CapturePush.planURL(CaptureSettings.pushAddress),
          let target = fileURL else { return }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: 30)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    let pinned = CertificatePin.session()
    pinned.session.dataTask(with: request) { data, response, _ in
      pinned.session.finishTasksAndInvalidate()
      guard let http = response as? HTTPURLResponse, http.statusCode == 200,
            let data = data else { return }
      let before = load(from: target)?.plans
      if save(data, to: target), let kept = load(from: target) {
        DispatchQueue.main.async {
          CaptureSettings.recoveryLockFrom = lockFrom(kept)
          if kept.plans != before {
            NotificationCenter.default.post(name: .custodyCountsChanged, object: nil)
          }
        }
      }
    }.resume()
  }

  /// The day the custody test fixes where Recovery is served: the sink's switch-on day, until the
  /// test has stopped taking items and none is still held. Empty when there is nothing to fix.
  static func lockFrom(_ response: Response) -> String {
    guard let day = response.custodyOnFrom, !day.isEmpty else { return "" }
    return response.entryClosed && !response.plans.contains { !$0.status.ended } ? "" : day
  }

  // MARK: - Phone-side state

  /// The sink's sessions and this phone's, in order, one per session: two within a second are the
  /// same session (the sink keeps the plan-outcome's instant, the phone the same instant).
  static func mergedSessions(sink: [String],
                             local: [LeechRules.Millis]) -> [LeechRules.Millis] {
    var out = [LeechRules.Millis]()
    for at in (sink.compactMap(LeechRules.parseInstant) + local).sorted() {
      if let last = out.last, at - last <= sameSessionWithin { continue }
      out.append(at)
    }
    return out
  }

  /// A plan as the phone sees it now.
  struct State: Equatable {
    var plan: Plan
    /// The sessions, merged (`mergedSessions`).
    var sessions: [LeechRules.Millis]
    var clock: LeechRules.CustodyClock
    var idleSessionDays: Int
    var status: Status
    /// The sides the previous session escalated (more than 3 attempts), when this phone did it.
    var escalatedLast: Set<String>
    /// How each merged session went, in order (`SessionResult` raw values); empty where this
    /// phone didn't do it or did it before results were kept.
    var results: [String] = []

    var planId: String { plan.planId }
    var subjectId: Int64 { plan.subjectId }

    /// The review is held while custody is open or releasing.
    var hold: Bool { status == .open || status == .releasing }

    /// The next session can be worked now: open, and its time has come. Never early.
    func sessionOpen(at now: Date) -> Bool {
      guard status == .open, let from = clock.nextSessionFrom else { return false }
      return from <= LeechRules.millis(now)
    }
  }

  /// The state of one plan now, from the sink's copy and the sessions done here. nil when its
  /// entry instant does not parse (nothing is held for it).
  ///
  /// - The clock is `LeechRules.custodyClock` on the merged sessions.
  /// - Released or lapsed from the sink always wins.
  /// - Otherwise, as the sink decides it: released once the release time has passed, releasing
  ///   before that; with fewer than three sessions, lapsed by `LeechRules.custodyLapse` (from the
  ///   last session's local day, or entry's, over the days that had a review session up to
  ///   today); else open.
  static func state(_ plan: Plan, local: [CaptureStore.CustodySession], sessionDays: [String],
                    now: Date, timeZone: TimeZone = .current) -> State? {
    guard let entered = LeechRules.parseInstant(plan.enteredAt) else { return nil }
    let sessions = mergedSessions(sink: plan.sessions, local: local.map { $0.at })
    let counted = Array(sessions.prefix(LeechRules.Custody.sessions))
    let clock = LeechRules.custodyClock(enteredAt: entered, sessions: counted)
    let lastWorked = CaptureStore.day(for: LeechRules.date(counted.last ?? entered),
                                      timeZone: timeZone)
    let today = CaptureStore.day(for: now, timeZone: timeZone)
    let lapse = LeechRules.custodyLapse(lastWorkedDay: lastWorked,
                                        sessionDays: sessionDays.filter { $0 <= today })
    let status: Status
    if plan.status.ended {
      status = plan.status
    } else if let release = clock.releaseAt {
      status = LeechRules.millis(now) >= release ? .released : .releasing
    } else if lapse.lapsed {
      status = .lapsed
    } else {
      status = .open
    }
    let previous = sessions.last.flatMap { at in
      local.first { abs($0.at - at) <= sameSessionWithin }
    }
    let results = sessions.map { at in
      local.first { abs($0.at - at) <= sameSessionWithin }?.result ?? ""
    }
    return State(plan: plan, sessions: sessions, clock: clock,
                 idleSessionDays: lapse.idleSessionDays, status: status,
                 escalatedLast: Set(previous?.escalatedSides ?? []), results: results)
  }

  /// Every custody plan's state, in the sink's queue order. Empty with the Fallen stack off.
  static func states(_ response: Response?, store: CaptureStore, now: Date = Date(),
                     fallenOn: Bool = CaptureSettings.recoveryOn,
                     timeZone: TimeZone = .current) -> [State] {
    guard fallenOn, let response = response, !response.plans.isEmpty else { return [] }
    let local = store.custodySessions()
    let days = store.reviewSessionDays()
    return response.plans.compactMap {
      state($0, local: local[$0.planId] ?? [], sessionDays: days, now: now, timeZone: timeZone)
    }
  }

  static func states(store: CaptureStore, now: Date = Date(),
                     fallenOn: Bool = CaptureSettings.recoveryOn) -> [State] {
    guard fallenOn else { return [] }
    return states(load(), store: store, now: now, fallenOn: fallenOn)
  }

  /// The items whose WaniKani review is held.
  static func held(_ states: [State]) -> Set<Int64> {
    Set(states.filter { $0.hold }.map { $0.subjectId })
  }

  /// What stock recent mistakes leaves out while the Fallen stack is on: falls in the D26 test,
  /// both arms, until their next review (`Reinforcement.heldFromRecentMistakes`), and items custody
  /// holds now, so a held item gets no practice outside its plan (David, 2026-12-06). Only the
  /// custody arm's items reach the phone; the control arm's stay in recent mistakes as today.
  /// Empty with Fallen off. `states` is for tests; nil reads the kept copy of the plans.
  static func heldFromRecentMistakes(store: CaptureStore?,
                                     fallenOn: Bool = CaptureSettings.fallenStackOn,
                                     recoveryOn: Bool = CaptureSettings.recoveryOn,
                                     now: Date = Date(), states: [State]? = nil) -> Set<Int64> {
    guard let store = store else { return [] }
    let custody = recoveryOn
      ? held(states ?? self.states(store: store, now: now, fallenOn: true)) : []
    return Reinforcement.heldFromRecentMistakes(store: store, fallenOn: fallenOn).union(custody)
  }

  /// How a session went, for its ring segment (Dave, 2026-12-21): green, everything right first
  /// go; amber, a practice pick wrong; red, the typed recall (the step that counts) wrong at least
  /// once. Red wins over amber.
  enum SessionResult: String {
    case clean, practice, recall

    init(_ outcome: PracticeOutcome) {
      if outcome.attempts.values.contains(where: { $0 > 1 }) {
        self = .recall
      } else if outcome.chosenMissed {
        self = .practice
      } else {
        self = .clean
      }
    }
  }

  /// The Recovery items worked since the last review summary, for its Recovery block. Main
  /// thread only; the summary takes and clears it.
  static var sitting = [StackScreens.RecoveryWorked]()

  /// Sessions done for every item Recovery holds, as of the last queue build: the segmented ring
  /// around an item's stage badge in any list (D68). Main thread only.
  static var ring = [Int64: [String]]()

  /// Each held item's sessions, as their results (an empty string for a session done but not
  /// known here), at most three.
  static func ringSessions(_ states: [State]) -> [Int64: [String]] {
    var out = [Int64: [String]]()
    for state in states where state.hold {
      out[state.subjectId] = Array(state.results.prefix(LeechRules.Custody.sessions))
    }
    return out
  }

  /// The custody sessions open now, in plan order.
  static func openSessions(_ states: [State], now: Date = Date()) -> [State] {
    states.filter { $0.sessionOpen(at: now) }
  }

  // MARK: - The shared review count

  /// What custody changes in every review count outside the review session itself (the upcoming
  /// graph and page, the app badge, notifications, the watch, the sidebar): held reviews leave,
  /// or move to their release, and Recovery sessions join at the time they open. The Reviews card
  /// counts the same things from its own queue (`StackQueues`).
  struct CountChanges: Equatable {
    /// A session whose time is known: open now, or the next one.
    struct Session: Equatable {
      var subjectId: Int64
      var opensAt: Date
      var landedStage: Int?
    }

    /// Held items, with when custody lets the review go; nil while sessions are still to do.
    var held = [Int64: Date?]()
    var sessions = [Session]()

    /// When a review can be done: its own time, or a held one's release if that is later. nil when
    /// it is held with no release set yet: it is left out, never forecast.
    func availableAt(_ subjectId: Int64, due: Date) -> Date? {
      guard let release = held[subjectId] else { return due }
      return release.map { max(due, $0) }
    }
  }

  static func countChanges(_ states: [State], now: Date = Date()) -> CountChanges {
    var out = CountChanges()
    for state in states where state.hold {
      out.held[state.subjectId] = .some(state.clock.releaseAt.map { wholeHour($0, now: now) })
      if state.status == .open, let from = state.clock.nextSessionFrom {
        out.sessions.append(CountChanges.Session(subjectId: state.subjectId,
                                                 opensAt: wholeHour(from, now: now),
                                                 landedStage: state.plan.landedStage))
      }
    }
    return out
  }

  /// WaniKani's reviews come due on the hour, and the counts are kept, and notified, by the hour.
  /// A time still to come is rounded up to the hour, so nothing is announced before it can be done.
  private static func wholeHour(_ at: LeechRules.Millis, now: Date) -> Date {
    let date = LeechRules.date(at)
    guard date > now else { return date }
    return Date(timeIntervalSince1970: (date.timeIntervalSince1970 / 3600).rounded(.up) * 3600)
  }

  /// The changes now, or nil with Recovery off: then every count is WaniKani's own.
  static func countChanges(store: CaptureStore?, now: Date = Date()) -> CountChanges? {
    guard CaptureSettings.recoveryOn, let store = store else { return nil }
    return countChanges(states(store: store, now: now), now: now)
  }

  // MARK: - A session's steps (the v1 family rule)

  /// The chosen steps of a custody session, before the typed recall the runner adds to close it.
  ///
  /// - Meaning: a recorded confusion on meaning gives `what_does_it_mean`; otherwise a learnt
  ///   look-alike gives `which_kanji_means`; otherwise no chosen step. Where the first cannot be
  ///   built, the next is tried.
  /// - Escalation, when the previous session on the plan escalated the meaning side: that side's
  ///   step switches, to composition for an item with a look-alike, else to the other meaning
  ///   type. Where the switch cannot be built, the usual step stays.
  /// - Reading: `which_word_reads` if it can be built. Escalated, it switches to `which_reading`
  ///   (the item shown, its reading picked), where that can be built.
  static func steps(axes: [String], hasConfusion: Bool, hasLookAlike: Bool,
                    escalated: Set<String>,
                    canBuild: (PracticeQuestionType) -> Bool) -> [PracticeQuestionType] {
    var out = [PracticeQuestionType]()
    if axes.contains("meaning") {
      let usual = ((hasConfusion ? [PracticeQuestionType.whatDoesItMean] : [])
        + (hasLookAlike ? [.whichKanjiMeans] : [])).first(where: canBuild)
      var chosen = usual
      if escalated.contains("meaning") {
        var switches = [PracticeQuestionType]()
        if hasLookAlike { switches.append(.composition) }
        switch usual {
        case .whatDoesItMean?: switches.append(.whichKanjiMeans)
        case .whichKanjiMeans?: switches.append(.whatDoesItMean)
        default: break
        }
        chosen = switches.first(where: canBuild) ?? usual
      }
      if let chosen = chosen { out.append(chosen) }
    }
    if axes.contains("reading") {
      // Escalated: the reverse question, the item's form with readings to pick (D68), where it
      // can be built; otherwise the usual step stays.
      let usual: PracticeQuestionType? = canBuild(.whichWordReads) ? .whichWordReads : nil
      let chosen = escalated.contains("reading") && canBuild(.whichReading) ? .whichReading
        : usual
      if let chosen = chosen { out.append(chosen) }
    }
    return out
  }

  /// The plan F2's runner works for this custody session.
  static func practicePlan(_ state: State, index: PracticeIndex) -> PracticePlan {
    let id = state.subjectId
    let hasConfusion = !(index.confusions[NamedBeforeKey(id, .meaning)] ?? []).isEmpty
    let hasLookAlike = index.subject(id).map { item in
      index.lookAlikes(of: item).contains { index.learnt.contains($0) }
    } ?? false
    let steps = self.steps(axes: state.plan.axes, hasConfusion: hasConfusion,
                           hasLookAlike: hasLookAlike, escalated: state.escalatedLast) { type in
      var rng = PracticeRandom(seed: 0)
      return index.question(type, for: id, using: &rng) != nil
    }
    let sides = state.plan.axes.map { $0 == "reading" ? TaskType.reading : .meaning }
    return PracticePlan(planId: state.planId, subjectId: id, failedSides: sides, steps: steps)
  }

  // MARK: - Outcomes

  /// The sides whose typed recall took more than 3 attempts.
  static func escalatedSides(_ outcome: PracticeOutcome) -> [String] {
    [TaskType.meaning, .reading]
      .filter { (outcome.attempts[$0] ?? 0) > PracticeRunner.escalationAttempts }
      .map(PracticeRecorder.sideName)
  }

  /// A custody session has ended. Done: the session is kept here with its escalated sides, and a
  /// plan-outcome is written (its `session_index` the merged count, this one included); the
  /// caller pushes and then fetches the plans again. Not done: nothing is written. Returns the
  /// outcome written.
  @discardableResult
  static func sessionEnded(_ state: State, outcome: PracticeOutcome, sessionId: String,
                           store: CaptureStore, now: Date = Date(),
                           fallenOn: Bool = CaptureSettings.recoveryOn) -> PlanOutcomePayload? {
    guard fallenOn, outcome.done else { return nil }
    store.insertCustodySession(planId: state.planId,
                               CaptureStore.CustodySession(at: LeechRules.millis(now),
                                                           escalatedSides: escalatedSides(outcome),
                                                           result: SessionResult(outcome)
                                                             .rawValue))
    let local = (store.custodySessions()[state.planId] ?? []).map { $0.at }
    var attempts = [String: Int]()
    for (side, n) in outcome.attempts { attempts[PracticeRecorder.sideName(side)] = n }
    let payload = PlanOutcomePayload(planId: state.planId, subjectId: state.subjectId,
                                     track: track, sessionId: sessionId,
                                     sessionIndex: mergedSessions(sink: state.plan.sessions,
                                                                  local: local).count,
                                     steps: outcome.steps.map { $0.rawValue },
                                     attempts: attempts, escalated: outcome.escalated,
                                     outcome: "done")
    store.append(payload, at: now)
    NotificationCenter.default.post(name: .custodyCountsChanged, object: nil)
    return payload
  }

  /// The first time the phone sees a plan released or lapsed (the sink's status, the release
  /// time passed, or the local lapse): one plan-outcome saying so. Run at each queue build.
  /// Returns the outcomes written.
  @discardableResult
  static func sweep(_ states: [State], store: CaptureStore, now: Date = Date(),
                    fallenOn: Bool = CaptureSettings.recoveryOn) -> [PlanOutcomePayload] {
    guard fallenOn else { return [] }
    var written = [PlanOutcomePayload]()
    for state in states where state.status.ended {
      guard store.markCustodyEnd(planId: state.planId, outcome: state.status.rawValue,
                                 at: LeechRules.millis(now)) else { continue }
      let payload = PlanOutcomePayload(planId: state.planId, subjectId: state.subjectId,
                                       track: track, sessionId: nil,
                                       sessionIndex: state.sessions.count, steps: [],
                                       attempts: [:], escalated: false,
                                       outcome: state.status.rawValue)
      store.append(payload, at: now)
      written.append(payload)
    }
    return written
  }
}

extension Notification.Name {
  /// A Recovery session was done, the plans changed, or Recovery was switched: the review counts
  /// are out of date.
  static let custodyCountsChanged = Notification.Name("captureCustodyCountsChanged")
}

extension PracticeIndex {
  /// Every cached subject, what is learnt (a lesson started, or pending), the confusions this
  /// phone's accounts recorded and the kanji swaps as saved. Decodes every subject: run it off
  /// the main thread (about a second).
  static func learner(_ cache: LocalCachingClient, store: CaptureStore?) -> PracticeIndex {
    let subjects = cache.getAllSubjectsDecodedOffQueue()
    var learnt = Set(cache.getAllAssignments().filter { $0.hasStartedAt }.map { $0.subjectID })
    learnt.formUnion(cache.getAllPendingProgress().map { $0.assignment.subjectID })
    let reviews = cache.getAllAssignments().filter { $0.hasSrsStageNumber && $0.hasAvailableAt }
      .map { (subjectId: $0.subjectID, availableAt: $0.availableAtDate) }
    return PracticeIndex(subjects: subjects, learnt: learnt,
                         confusions: store?.namedBefore() ?? [:],
                         swaps: KanjiSwaps.load(),
                         wrongs: store?.reviewWrongs() ?? [:],
                         dueSoon: PracticeIndex.dueSoon(reviews))
  }
}
