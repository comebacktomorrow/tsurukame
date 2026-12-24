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

/// F4: custody on the phone. The plan route's body, the merged sessions, holds, lapse and release,
/// the Fallen row's order, a session's steps and its outcomes.
class CustodyPlansTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!

  /// 2026-09-21T13:46:40Z.
  private let t0 = Date(timeIntervalSince1970: 1_790_000_000)
  private let hour: TimeInterval = 3600
  private let day: TimeInterval = 24 * 3600
  private let utc = TimeZone(identifier: "UTC")!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("custody-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Helpers

  private func iso(_ date: Date) -> String { LeechRules.isoString(LeechRules.millis(date)) }

  private func days(_ date: Date, _ n: Int) -> [String] {
    (1 ... n)
      .map { CaptureStore.day(for: date.addingTimeInterval(Double($0) * day), timeZone: utc) }
  }

  private func plan(_ id: String = "p1", subject: Int64 = 104, entered: Date? = nil,
                    axes: [String] = ["meaning"], sessions: [Date] = [],
                    status: CustodyPlans.Status = .open) -> CustodyPlans.Plan {
    CustodyPlans.Plan(planId: id, subjectId: subject, enteredAt: iso(entered ?? t0), axes: axes,
                      landedStage: 2, sessionsDone: sessions.count, sessions: sessions.map(iso),
                      status: status)
  }

  private func state(_ plan: CustodyPlans.Plan, local: [Date] = [], sessionDays: [String] = [],
                     now: Date) throws -> CustodyPlans.State {
    try XCTUnwrap(CustodyPlans.state(plan,
                                     local: local.map {
                                       CaptureStore.CustodySession(at: LeechRules.millis($0))
                                     },
                                     sessionDays: sessionDays, now: now, timeZone: utc))
  }

  private func rows(_ kind: String) throws -> [[String: Any]] {
    let url = directory.appendingPathComponent("all.jsonl")
    _ = try store.writeEverything(to: url)
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
      try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
    }.filter { $0["kind"] as? String == kind }
  }

  private func reviewItem(_ id: Int64, stage: Int32, passed: Bool) -> ReviewItem {
    var a = TKMAssignment()
    a.id = id + 1000
    a.subjectID = id
    a.subjectType = .kanji
    a.srsStageNumber = stage
    a.availableAt = 1_789_990_000
    if passed { a.passedAt = 1_780_000_000 }
    var s = TKMSubject()
    s.id = id
    s.japanese = "字"
    s.kanji = TKMKanji()
    return ReviewItem(assignment: a, subject: s)
  }

  private func ids(_ items: [ReviewItem]) -> [Int64] { items.map { $0.assignment.subjectID } }

  private func outcome(done: Bool, meaning: Int = 1, reading: Int? = nil)
    -> PracticeOutcome {
    var attempts: [TaskType: Int] = [.meaning: meaning]
    if let reading = reading { attempts[.reading] = reading }
    return PracticeOutcome(steps: [.whatDoesItMean, .typedRecall], attempts: attempts,
                           escalated: attempts.values.contains { $0 > 3 }, done: done)
  }

  // MARK: - The plan route

  func testThePlanRouteIsParsedInItsOwnOrder() throws {
    let body = """
    {"rules_version":"leech_rules_v1","generated_at":"2027-01-12T00:00:00.000Z",
     "custody_on_from":"2027-01-11","bound":true,"entry_closed":false,
     "plans":[
      {"plan_id":"b","subject_id":440,"track":"custody","entered_at":"2027-01-11T09:00:00.000Z",
       "axes":["reading"],"landed_stage":1,"sessions_done":1,
       "sessions":["2027-01-11T10:00:00.000Z"],"next_session_from":"2027-01-13T10:00:00.000Z",
       "release_at":null,"hold":true,"status":"open","ended_at":null,"idle_session_days":0},
      {"plan_id":"a","subject_id":104,"track":"custody","entered_at":"2027-01-11T08:00:00.000Z",
       "axes":["meaning","reading"],"landed_stage":2,"sessions_done":0,"sessions":[],
       "next_session_from":null,"release_at":null,"hold":false,"status":"lapsed",
       "ended_at":"2027-01-12T00:00:00.000Z","idle_session_days":14},
      {"plan_id":"c","subject_id":5,"track":"reinforcement","entered_at":"2027-01-11T08:00:00Z",
       "status":"open"},
      {"plan_id":"d","subject_id":6,"entered_at":"2027-01-11T08:00:00Z","status":"weird"},
      {"subject_id":7,"entered_at":"2027-01-11T08:00:00Z","status":"open"},
      {"plan_id":"e","subject_id":8,"entered_at":"2027-01-11T08:00:00Z","status":"open",
       "axes":[]}
     ]}
    """
    let response = try XCTUnwrap(CustodyPlans.parse(Data(body.utf8)))
    XCTAssertEqual(response.rulesVersion, "leech_rules_v1")
    XCTAssertEqual(response.custodyOnFrom, "2027-01-11")
    XCTAssertTrue(response.bound)
    XCTAssertFalse(response.entryClosed)
    XCTAssertEqual(response.plans.map { $0.planId }, ["b", "a", "e"],
                   "the queue order kept; another track, an unknown status, no id: skipped")
    let b = response.plans[0]
    XCTAssertEqual(b.subjectId, 440)
    XCTAssertEqual(b.axes, ["reading"])
    XCTAssertEqual(b.landedStage, 1)
    XCTAssertEqual(b.sessionsDone, 1)
    XCTAssertEqual(b.sessions, ["2027-01-11T10:00:00.000Z"])
    XCTAssertEqual(b.nextSessionFrom, "2027-01-13T10:00:00.000Z")
    XCTAssertNil(b.releaseAt)
    XCTAssertTrue(b.hold)
    XCTAssertEqual(b.status, .open)
    let a = response.plans[1]
    XCTAssertEqual(a.status, .lapsed)
    XCTAssertFalse(a.hold)
    XCTAssertEqual(a.endedAt, "2027-01-12T00:00:00.000Z")
    XCTAssertEqual(a.idleSessionDays, 14)
    XCTAssertEqual(response.plans[2].axes, ["meaning", "reading"], "no sides named: both")

    XCTAssertNil(CustodyPlans.parse(Data("[]".utf8)))
    XCTAssertNil(CustodyPlans.parse(Data("not json".utf8)))
    XCTAssertEqual(CustodyPlans.parse(Data(#"{"plans":[]}"#.utf8))?.plans, [])
  }

  func testTheCacheKeepsTheNewestBodyAndIgnoresGarbage() throws {
    let url = directory.appendingPathComponent("capture/custody-plans.json")
    XCTAssertNil(CustodyPlans.load(from: url))
    let newer = #"{"generated_at":"2027-01-12T00:00:00.000Z","plans":[]}"#
    let older = #"{"generated_at":"2027-01-11T00:00:00.000Z","plans":[]}"#
    XCTAssertTrue(CustodyPlans.save(Data(newer.utf8), to: url))
    XCTAssertFalse(CustodyPlans.save(Data("<html>".utf8), to: url))
    XCTAssertFalse(CustodyPlans.save(Data(older.utf8), to: url), "an overlapping older fetch")
    XCTAssertEqual(CustodyPlans.load(from: url)?.generatedAt, "2027-01-12T00:00:00.000Z")
    let values = try url.resourceValues(forKeys: [.isExcludedFromBackupKey])
    XCTAssertEqual(values.isExcludedFromBackup, true)
  }

  func testAFetchIsDueWhenStaleOrForcedAndOnlyWithFallenOn() {
    XCTAssertTrue(CustodyPlans.shouldFetch(fallenOn: true, force: false, lastFetch: nil, now: t0))
    XCTAssertFalse(CustodyPlans.shouldFetch(fallenOn: true, force: false,
                                            lastFetch: t0.addingTimeInterval(-4 * 60), now: t0))
    XCTAssertTrue(CustodyPlans.shouldFetch(fallenOn: true, force: false,
                                           lastFetch: t0.addingTimeInterval(-6 * 60), now: t0))
    XCTAssertTrue(CustodyPlans.shouldFetch(fallenOn: true, force: true,
                                           lastFetch: t0.addingTimeInterval(-1), now: t0),
                  "right after a custody outcome is pushed")
    XCTAssertFalse(CustodyPlans.shouldFetch(fallenOn: false, force: true, lastFetch: nil, now: t0))
  }

  // MARK: - Merged sessions

  func testTheSinksSessionsAndThePhonesMergeOncePerSession() {
    let a = t0, b = t0.addingTimeInterval(2 * day + hour)
    let merged = CustodyPlans.mergedSessions(sink: [iso(a), "garbage"],
                                             local: [
                                               LeechRules.millis(a.addingTimeInterval(0.4)),
                                               LeechRules.millis(b),
                                             ])
    XCTAssertEqual(merged, [LeechRules.millis(a), LeechRules.millis(b)],
                   "the same session within a second is one; unparseable instants dropped")
    XCTAssertEqual(CustodyPlans.mergedSessions(sink: [iso(b)], local: [LeechRules.millis(a)]),
                   [LeechRules.millis(a), LeechRules.millis(b)], "in order, whoever saw it")
    XCTAssertEqual(CustodyPlans.mergedSessions(sink: [], local: [LeechRules.millis(a),
                                                                 LeechRules.millis(a + 2)]).count,
                   2, "two seconds apart are two")
  }

  func testCustodySessionsAndEndsAreKeptInTheStore() {
    store.insertCustodySession(planId: "p", CaptureStore.CustodySession(at: 20,
                                                                        escalatedSides: [
                                                                          "meaning",
                                                                        ]))
    store.insertCustodySession(planId: "p", CaptureStore.CustodySession(at: 10))
    store.insertCustodySession(planId: "p", CaptureStore.CustodySession(at: 10))
    XCTAssertEqual(store.custodySessions()["p"],
                   [CaptureStore.CustodySession(at: 10),
                    CaptureStore.CustodySession(at: 20, escalatedSides: ["meaning"])])
    XCTAssertTrue(store.markCustodyEnd(planId: "p", outcome: "released", at: 30))
    XCTAssertFalse(store.markCustodyEnd(planId: "p", outcome: "lapsed", at: 40), "once per plan")
    XCTAssertEqual(store.custodyEnds(), ["p": "released"])
  }

  // MARK: - Hold, lapse and release

  func testTheFirstSessionIsOpenFromEntryAndEachLaterOneTwoDaysOn() throws {
    var s = try state(plan(), now: t0)
    XCTAssertEqual(s.status, .open)
    XCTAssertTrue(s.hold)
    XCTAssertTrue(s.sessionOpen(at: t0))
    XCTAssertFalse(s.sessionOpen(at: t0.addingTimeInterval(-1)), "never before entry")

    // A session done here, offline: the sink hasn't seen it, the clock has.
    let first = t0.addingTimeInterval(hour)
    s = try state(plan(), local: [first], now: first.addingTimeInterval(day))
    XCTAssertEqual(s.sessions, [LeechRules.millis(first)])
    XCTAssertEqual(s.clock.nextSessionFrom, LeechRules.millis(first.addingTimeInterval(2 * day)))
    XCTAssertTrue(s.hold)
    XCTAssertFalse(s.sessionOpen(at: first.addingTimeInterval(2 * day - 1)), "not early")
    XCTAssertTrue(s.sessionOpen(at: first.addingTimeInterval(2 * day)))
  }

  func testReleaseComesTwoDaysAfterTheThirdSessionAndLiftsTheHold() throws {
    let s1 = t0, s2 = t0.addingTimeInterval(2 * day), s3 = t0.addingTimeInterval(4 * day)
    // Two the sink has counted, the third done here.
    let p = plan(sessions: [s1, s2])
    var s = try state(p, local: [s3], now: s3.addingTimeInterval(day))
    XCTAssertEqual(s.status, .releasing)
    XCTAssertTrue(s.hold, "held until release")
    XCTAssertFalse(s.sessionOpen(at: s3.addingTimeInterval(day)), "no fourth session")
    XCTAssertEqual(s.clock.releaseAt, LeechRules.millis(s3.addingTimeInterval(2 * day)))

    s = try state(p, local: [s3], now: s3.addingTimeInterval(2 * day))
    XCTAssertEqual(s.status, .released)
    XCTAssertFalse(s.hold)
  }

  func testAReleasedOrLapsedStatusFromTheSinkAlwaysWins() throws {
    for status in [CustodyPlans.Status.released, .lapsed] {
      let s = try state(plan(status: status), now: t0)
      XCTAssertEqual(s.status, status)
      XCTAssertFalse(s.hold)
      XCTAssertFalse(s.sessionOpen(at: t0))
    }
    // The sink's releasing or open is only a starting point: the phone's own sessions count.
    let s = try state(plan(sessions: [t0, t0.addingTimeInterval(2 * day)], status: .open),
                      local: [t0.addingTimeInterval(4 * day)], now: t0.addingTimeInterval(5 * day))
    XCTAssertEqual(s.status, .releasing)
  }

  func testCustodyLapsesAfter14SessionDaysWithNothingWorked() throws {
    let thirteen = days(t0, 13)
    var s = try state(plan(), sessionDays: thirteen, now: t0.addingTimeInterval(20 * day))
    XCTAssertEqual(s.status, .open)
    XCTAssertEqual(s.idleSessionDays, 13)

    let fourteen = days(t0, 14)
    s = try state(plan(), sessionDays: fourteen, now: t0.addingTimeInterval(20 * day))
    XCTAssertEqual(s.status, .lapsed)
    XCTAssertFalse(s.hold, "the review comes back")
    XCTAssertFalse(s.sessionOpen(at: t0.addingTimeInterval(20 * day)))

    // Days after today don't count (as the sink filters them), nor days before the last session.
    s = try state(plan(), sessionDays: fourteen, now: t0.addingTimeInterval(13 * day))
    XCTAssertEqual(s.status, .open)
    s = try state(plan(), local: [t0.addingTimeInterval(3 * day)], sessionDays: fourteen,
                  now: t0.addingTimeInterval(20 * day))
    XCTAssertEqual(s.status, .open, "a session resets the count")
    XCTAssertEqual(s.idleSessionDays, 11)
  }

  func testOnlyHeldPlansHoldTheirItemAndOnlyOpenOnesOffer() throws {
    let now = t0.addingTimeInterval(day)
    let states = try [
      state(plan("open", subject: 1), now: now),
      state(plan("waiting", subject: 2), local: [t0], now: now),
      state(plan("released", subject: 3, status: .released), now: now),
    ]
    XCTAssertEqual(CustodyPlans.held(states), [1, 2])
    XCTAssertEqual(CustodyPlans.openSessions(states, now: now).map { $0.planId }, ["open"])
  }

  // MARK: - Stock recent mistakes (2026-12-06)

  func testCustodyHoldsAreLeftOutOfRecentMistakesWithFallenOn() throws {
    let now = t0.addingTimeInterval(day)
    let states = try [
      state(plan("open", subject: 1), now: now),
      state(plan("waiting", subject: 2), local: [t0], now: now),
      state(plan("released", subject: 3, status: .released), now: now),
    ]
    XCTAssertEqual(CustodyPlans.heldFromRecentMistakes(store: store, fallenOn: true,
                                                       recoveryOn: true, now: now,
                                                       states: states), [1, 2],
                   "held items only; a released one is back")
    // With D26's holds as well.
    store.heldFalls = [7: CaptureStore.HeldFall(subjectId: 7, arm: "none", missAt: 0,
                                                nextReviewAt: nil)]
    XCTAssertEqual(CustodyPlans.heldFromRecentMistakes(store: store, fallenOn: true,
                                                       recoveryOn: true, now: now,
                                                       states: states), [1, 2, 7])
    // Each half follows its own switch (D68): Recovery's holds, D26's with Fallen.
    XCTAssertEqual(CustodyPlans.heldFromRecentMistakes(store: store, fallenOn: false,
                                                       recoveryOn: true, now: now,
                                                       states: states), [1, 2])
    XCTAssertEqual(CustodyPlans.heldFromRecentMistakes(store: store, fallenOn: true,
                                                       recoveryOn: false, now: now,
                                                       states: states), [7])
    XCTAssertEqual(CustodyPlans.heldFromRecentMistakes(store: store, fallenOn: false,
                                                       recoveryOn: false, now: now,
                                                       states: states), [])
    XCTAssertEqual(CustodyPlans.heldFromRecentMistakes(store: nil, fallenOn: true,
                                                       recoveryOn: true, now: now,
                                                       states: states), [])
  }

  func testRecentMistakesHoldsLiftWhenCustodyEnds() throws {
    let now = t0.addingTimeInterval(20 * day)
    let fourteen = days(t0, 14)
    let lapsed = try state(plan("lapsed", subject: 4), sessionDays: fourteen, now: now)
    XCTAssertEqual(lapsed.status, .lapsed)
    XCTAssertEqual(CustodyPlans.heldFromRecentMistakes(store: store, fallenOn: true,
                                                       recoveryOn: true, now: now,
                                                       states: [lapsed]), [])
  }

  // MARK: - The stack screens (F4 UI)

  func testTimesReadAsNowMinutesHoursOrADay() {
    XCTAssertEqual(StackScreens.when(t0, now: t0), "now")
    XCTAssertEqual(StackScreens.when(t0.addingTimeInterval(-hour), now: t0), "now")
    XCTAssertEqual(StackScreens.when(t0.addingTimeInterval(40 * 60), now: t0), "in 40 min")
    XCTAssertEqual(StackScreens.when(t0.addingTimeInterval(5 * hour), now: t0), "in 5 h")
    XCTAssertEqual(StackScreens.when(t0.addingTimeInterval(2 * day), now: t0, timeZone: utc),
                   "Wed 23 Sep")
    XCTAssertEqual(StackScreens.day(t0, timeZone: utc), "Mon 21 Sep")
    // The lists' notes are short: the weekday within the week, else the date.
    XCTAssertEqual(StackScreens.when(t0.addingTimeInterval(2 * day), now: t0, timeZone: utc,
                                     short: true), "Wed")
    XCTAssertEqual(StackScreens.when(t0.addingTimeInterval(8 * day), now: t0, timeZone: utc,
                                     short: true), "29 Sep")
    XCTAssertEqual(StackScreens.stageName(2), "Apprentice 2")
    XCTAssertEqual(StackScreens.stageName(6), "Guru 2")
  }

  func testTheFallenListIsReadyNowThenLater() throws {
    let now = t0.addingTimeInterval(3 * day)
    typealias I = StackScreens.Item
    typealias E = StackScreens.Entry
    let custody = try [
      // Ready now: entered, nothing done.
      state(plan("ready", subject: 1), now: now),
      // One session done today: the next opens in 2 days.
      state(plan("waiting", subject: 2), local: [now.addingTimeInterval(-hour)], now: now),
      // Three done: releasing, its review back at release.
      state(plan("releasing", subject: 3), local: [t0, t0.addingTimeInterval(2 * day),
                                                   now.addingTimeInterval(-hour)], now: now),
      // Released: not listed as recovery.
      state(plan("released", subject: 4, status: .released), now: now),
    ]
    let owed = [
      CaptureStore.Plan(planId: "r-open", subjectId: 5, track: Reinforcement.track,
                        axes: ["reading"], opensAt: LeechRules.millis(now) - 1000,
                        closesAt: LeechRules.millis(now.addingTimeInterval(5 * hour))),
      CaptureStore.Plan(planId: "r-later", subjectId: 6, track: Reinforcement.track,
                        axes: ["reading"],
                        opensAt: LeechRules.millis(now.addingTimeInterval(2 * hour)),
                        closesAt: LeechRules.millis(now.addingTimeInterval(4 * hour))),
      CaptureStore.Plan(planId: "r-closed", subjectId: 7, track: Reinforcement.track,
                        axes: ["reading"], opensAt: 0, closesAt: LeechRules.millis(now) - 1),
    ]
    let items = [
      I(subjectId: 1, stage: 2, passed: true, availableAt: now), // in recovery: listed once
      I(subjectId: 8, stage: 3, passed: true, availableAt: now.addingTimeInterval(3 * hour)),
      I(subjectId: 9, stage: 4, passed: true, availableAt: now.addingTimeInterval(-hour)),
      I(subjectId: 10, stage: 3, passed: false, availableAt: now), // never passed: not Fallen
      I(subjectId: 11, stage: 6, passed: true, availableAt: now), // Guru: not Fallen
    ]
    let list = StackScreens.fallenList(custody: custody, owed: owed, items: items, now: now,
                                       timeZone: utc)
    XCTAssertEqual(list.ready, [
      E(subjectId: 5, note: "Practice · 5 h left", now: true),
      E(subjectId: 1, note: "Recovery now", now: true, sessionsDone: 0),
      E(subjectId: 9, note: "Review now", now: true),
    ])
    XCTAssertEqual(list.later, [
      E(subjectId: 6, note: "Practice in 2 h"),
      E(subjectId: 8, note: "Review in 3 h"),
      E(subjectId: 2, note: "Recovery Sat", sessionsDone: 1),
      E(subjectId: 3, note: "Review back Sat", sessionsDone: 3),
    ])
    XCTAssertEqual(list.total, 7)
  }

  func testTheExtraStudyRowsCountWhatsReadyElseSayWhenNext() throws {
    let now = t0.addingTimeInterval(3 * day)
    let ready = try state(plan("ready", subject: 1), now: now)
    let waiting = try state(plan("waiting", subject: 2), local: [now.addingTimeInterval(-hour)],
                            now: now)
    var row = StackScreens.recoveryRow([ready, waiting], now: now)
    XCTAssertEqual(row, StackScreens.StudyRow(ready: 1, next: nil))
    XCTAssertEqual(row.detail(now: now), "1")
    row = StackScreens.recoveryRow([waiting], now: now)
    XCTAssertEqual(row.ready, 0)
    XCTAssertEqual(row.detail(now: now, timeZone: utc), "Next: Sat 26 Sep")
    XCTAssertEqual(StackScreens.recoveryRow([], now: now).detail(now: now), "None")

    let open = CaptureStore.Plan(planId: "o", subjectId: 5, track: Reinforcement.track,
                                 axes: ["reading"], opensAt: LeechRules.millis(now) - 1,
                                 closesAt: LeechRules.millis(now) + 1000)
    let later = CaptureStore.Plan(planId: "l", subjectId: 6, track: Reinforcement.track,
                                  axes: ["reading"],
                                  opensAt: LeechRules.millis(now.addingTimeInterval(2 * hour)),
                                  closesAt: LeechRules.millis(now.addingTimeInterval(3 * hour)))
    XCTAssertEqual(StackScreens.practiceRow([open, later], now: now).detail(now: now), "1")
    XCTAssertEqual(StackScreens.practiceRow([later], now: now).detail(now: now), "Next: in 2 h")
  }

  func testTheLeechesListIsMembersAtGuruOrAboveDueFirst() {
    let now = t0
    typealias I = StackScreens.Item
    let members: [Int64: ReviewStacks.Membership] = [
      1: .init(member: true, stage: 7), 2: .init(member: true, stage: 5),
      3: .init(member: false, stage: 6), 4: .init(member: true, stage: 9),
    ]
    let items = [
      I(subjectId: 1, stage: 7, passed: true, availableAt: now.addingTimeInterval(day)),
      I(subjectId: 2, stage: 5, passed: true, availableAt: now.addingTimeInterval(-hour)),
      I(subjectId: 3, stage: 6, passed: true, availableAt: now),
      I(subjectId: 4, stage: 9, passed: true, availableAt: nil),
    ]
    XCTAssertEqual(StackScreens.leechesList(members: members, items: items, now: now,
                                            timeZone: utc), [
        StackScreens.Entry(subjectId: 2, note: "Review now",
                           now: true),
        StackScreens.Entry(subjectId: 1,
                           note: "Review Tue"),
      ])
  }

  func testARecoveryItemsPageSaysCameInLastAndNext() throws {
    let done = t0.addingTimeInterval(day)
    let now = t0.addingTimeInterval(2 * day + hour)
    let open = try state(plan("p", subject: 1), local: [done], now: now)
    XCTAssertEqual(StackScreens.custodyLines(open, now: now, timeZone: utc), [
      .init(title: "Came in", detail: "Fell to Apprentice 2 · meaning, Mon 21 Sep"),
      .init(title: "Last", detail: "Session 1 done · Tue 22 Sep"),
      .init(title: "Next", detail: "Session 2 opens in 23 h"),
    ])
    let ready = try state(plan("p", subject: 1), now: t0)
    XCTAssertEqual(StackScreens.custodyLines(ready, now: t0, timeZone: utc).suffix(2), [
      .init(title: "Last", detail: "No session yet"),
      .init(title: "Next", detail: "Session 1 ready now"),
    ])
    let after = t0.addingTimeInterval(4 * day + hour)
    let releasing = try state(plan("p", subject: 1),
                              local: [t0, t0.addingTimeInterval(2 * day),
                                      t0.addingTimeInterval(4 * day)], now: after)
    XCTAssertEqual(StackScreens.custodyLines(releasing, now: after, timeZone: utc).last,
                   .init(title: "Next", detail: "Review returns Sun 27 Sep"))
    let ended = try state(plan("p", subject: 1, status: .released), now: now)
    XCTAssertEqual(StackScreens.custodyLines(ended, now: now), [], "nothing once it has ended")
  }

  func testARecoverySessionsHeaderAndEndScreen() throws {
    let first = t0.addingTimeInterval(hour)
    let s = try state(plan("p", subject: 1), local: [first], now: t0.addingTimeInterval(3 * day))
    XCTAssertEqual(StackScreens.sessionHeader(s), "Recovery · session 2 of 3")
    let at = t0.addingTimeInterval(3 * day)
    let done = StackScreens.doneSummary(s, done: true, at: at, timeZone: utc)
    XCTAssertEqual(done.title, "Session 2 of 3 done")
    XCTAssertEqual(done.cards, [.init(value: "2 of 3", caption: "Sessions done"),
                                .init(value: "Sat 26 Sep", caption: "Session 3 opens")])
    XCTAssertEqual(done.item, StackScreens.Entry(subjectId: 1, note: "Session 2 done",
                                                 sessionsDone: 2),
                   "the card says when; the note is short enough for the item card")
    let two = try state(plan("p", subject: 1), local: [first, t0.addingTimeInterval(2 * day)],
                        now: at)
    let last = StackScreens.doneSummary(two, done: true, at: at, timeZone: utc)
    XCTAssertEqual(last.cards.last, .init(value: "Sat 26 Sep", caption: "Review returns"))
    XCTAssertEqual(last.item.note, "Recovery done")
    let notDone = StackScreens.doneSummary(s, done: false, at: at)
    XCTAssertEqual(notDone.title, "Not finished")
    XCTAssertEqual(notDone.item.sessionsDone, 1, "a session not finished counts nothing")
  }

  // MARK: - The Fallen row

  func testFallenOpensReinforcementThenItsReviewsAndRecoveryIsServedApart() throws {
    let reinforcement = CaptureStore.Plan(planId: "r", subjectId: 9, track: Reinforcement.track,
                                          axes: ["reading"], opensAt: 0, closesAt: 10)
    let open = try [state(plan("c1", subject: 1), now: t0), state(plan("c2", subject: 2), now: t0)]
    var due = ReviewStacks.Partition<ReviewItem>()
    due.fallen = [reviewItem(5, stage: 1, passed: true)]

    var stacks = StackQueues(due: due, reinforcements: [reinforcement], custody: open)
    XCTAssertEqual(stacks.fallenOpening, .practice(planId: "r"))

    stacks = StackQueues(due: due, reinforcements: [], custody: open)
    XCTAssertEqual(stacks.fallenOpening, .reviews, "recovery sessions are not in Fallen")

    stacks = StackQueues(due: ReviewStacks.Partition(), reinforcements: [], custody: [open[1]])
    XCTAssertEqual(stacks.fallenOpening, .nothing)

    // Woven into the main flow: served with Reviews, in plan order; on its own: with nothing.
    stacks = StackQueues(due: due, reinforcements: [], custody: open)
    XCTAssertEqual(stacks.recoveryServed(with: .reviews, placement: .reviews).map { $0.planId },
                   ["c1", "c2"])
    XCTAssertTrue(stacks.recoveryServed(with: .fallen, placement: .reviews).isEmpty)
    XCTAssertTrue(stacks.recoveryServed(with: .reviews, placement: .own).isEmpty)
    XCTAssertTrue(stacks.recoveryServed(with: .reviews, placement: .off).isEmpty)
  }

  func testHeldReviewsAreRemovedFromEveryStack() {
    let queue = [
      reviewItem(1, stage: 2, passed: true), // fallen, held
      reviewItem(2, stage: 6, passed: true), // a leech, held
      reviewItem(3, stage: 3, passed: false), // reviews, held
      reviewItem(4, stage: 1, passed: true), // fallen
      reviewItem(5, stage: 6, passed: true), // a leech
      reviewItem(6, stage: 8, passed: true), // reviews
    ]
    let kept = StackQueues.withoutHeld(queue, held: [1, 2, 3]) { $0.assignment.subjectID }
    let split = ReviewStacks.partition(kept, switches: ReviewStacks.Switches(fallen: true,
                                                                             leeches: true)) {
      ReviewStacks.Placement(passed: $0.assignment.hasPassedAt,
                             stage: Int($0.assignment.srsStageNumber),
                             leechMember: [2, 5].contains($0.assignment.subjectID),
                             overflowed: false)
    }
    XCTAssertEqual(ids(split.fallen), [4])
    XCTAssertEqual(ids(split.leeches), [5])
    XCTAssertEqual(ids(split.reviews), [6])
    XCTAssertEqual(StackQueues.withoutHeld(queue, held: []) { $0.assignment.subjectID }.count, 6)
  }

  func testAQueueBuildHoldsOffersAndReleasesFromThePlans() throws {
    let queue = [reviewItem(1, stage: 2, passed: true), reviewItem(2, stage: 1, passed: true),
                 reviewItem(3, stage: 6, passed: true)]
    let response = CustodyPlans.Response(plans: [
      plan("held", subject: 1),
      plan("released", subject: 2, status: .released),
    ])
    let fallen = ReviewStacks.Switches(fallen: true, leeches: false, recovery: .reviews)
    let stacks = try XCTUnwrap(StackQueues.build(nil, store: store, switches: fallen,
                                                 items: queue, now: t0,
                                                 plans: { response }))
    XCTAssertEqual(ids(stacks.due.fallen), [2], "held is gone; released is back in Fallen")
    XCTAssertEqual(ids(stacks.due.reviews), [3])
    XCTAssertEqual(stacks.custody.map { $0.planId }, ["held"])
    XCTAssertEqual(stacks.fallenOpening, .reviews)
    XCTAssertEqual(CustodyPlans.ringSessions(stacks.custody), [1: []], "the ring: none done yet")
    // The released plan's outcome is written once, however many builds see it.
    _ = StackQueues.build(nil, store: store, switches: fallen, items: queue, now: t0,
                          plans: { response })
    let outcomes = try rows("plan-outcome")
    XCTAssertEqual(outcomes.count, 1)
    XCTAssertEqual(outcomes.first?["plan_id"] as? String, "released")
    XCTAssertEqual(outcomes.first?["outcome"] as? String, "released")
    XCTAssertEqual(outcomes.first?["track"] as? String, "custody")
  }

  // MARK: - The review summary's Recovery block (2026-12-21)

  func testTheRecoveryBlockCountsItemsAndColoursEachSession() {
    let block = StackScreens.recoveryBlock([
      .init(subjectId: 1, results: ["clean"]),
      .init(subjectId: 2, results: ["practice", "recall", "clean", "clean"]),
    ])
    XCTAssertEqual(block.header, "Recovery · 2", "no score: every session done counts")
    XCTAssertEqual(block.rows, [
      StackScreens.Entry(subjectId: 1, note: "", sessionsDone: 1, sessionResults: ["clean"]),
      StackScreens.Entry(subjectId: 2, note: "", sessionsDone: 3,
                         sessionResults: ["practice", "recall", "clean"]),
    ])
  }

  func testTheRecoveryFilterOffersWhatHasSomethingIn() {
    let worked: [StackScreens.RecoveryWorked] = [
      .init(subjectId: 1, results: ["clean"]),
      .init(subjectId: 2, results: ["clean", "clean", "practice"]),
      .init(subjectId: 3, results: ["recall"]),
    ]
    let filters = StackScreens.recoveryFilters(worked)
    XCTAssertEqual(filters.map { $0.0 }, [.all, .mistakes, .finished])
    XCTAssertEqual(filters.map { $0.1 }, [3, 2, 1])
    XCTAssertEqual(worked.filter(StackScreens.RecoveryFilter.mistakes.includes)
      .map { $0.subjectId },
      [2, 3], "this sitting's session had a mistake")
    XCTAssertTrue(StackScreens.recoveryFilters([.init(subjectId: 1, results: ["clean"])]).isEmpty,
                  "All alone: no selector")
  }

  func testASessionsResultIsRedForRecallAmberForPracticeElseGreen() {
    func outcome(_ attempts: Int, missed: Bool) -> PracticeOutcome {
      PracticeOutcome(steps: [], attempts: [.meaning: attempts], escalated: false, done: true,
                      chosenMissed: missed)
    }
    XCTAssertEqual(CustodyPlans.SessionResult(outcome(1, missed: false)), .clean)
    XCTAssertEqual(CustodyPlans.SessionResult(outcome(1, missed: true)), .practice)
    XCTAssertEqual(CustodyPlans.SessionResult(outcome(2, missed: false)), .recall)
    XCTAssertEqual(CustodyPlans.SessionResult(outcome(2, missed: true)), .recall, "red wins")
  }

  func testSessionResultsAreKeptAndReadBackInOrder() throws {
    let first = t0.addingTimeInterval(hour)
    store.insertCustodySession(planId: "p", CaptureStore.CustodySession(
      at: LeechRules.millis(first), result: "practice"))
    let s = try XCTUnwrap(CustodyPlans.state(plan("p"), local: store.custodySessions()["p"] ?? [],
                                             sessionDays: [], now: first.addingTimeInterval(day),
                                             timeZone: utc))
    XCTAssertEqual(s.results, ["practice"])
    XCTAssertEqual(CustodyPlans.ringSessions([s]), [s.subjectId: ["practice"]])
  }

  // MARK: - The test fixes where Recovery is served (2026-12-21)

  func testTheTestLocksRecoveryIntoReviewsUntilItsLastItemIsOut() throws {
    try needsPlan()
    func from(_ day: String?, closed: Bool = false, _ statuses: [CustodyPlans.Status] = [])
      -> String {
      CustodyPlans.lockFrom(CustodyPlans.Response(custodyOnFrom: day, entryClosed: closed,
                                                  plans: statuses.enumerated()
                                                    .map { plan("p\($0.offset)",
                                                                subject: Int64($0
                                                                  .offset +
                                                                  1),
                                                                status: $0
                                                                  .element)
                                                    }))
    }
    let day = "2027-01-11"
    XCTAssertEqual(from(nil), "", "the sink's switch is off")
    XCTAssertEqual(from(day), day, "from the first day, before anything has entered")
    XCTAssertEqual(from(day, closed: true, [.released, .releasing]), day, "one still held")
    XCTAssertEqual(from(day, closed: true, [.released, .lapsed]), "", "the last one is out")

    for stored in CaptureSettings.RecoveryPlacement.allCases {
      XCTAssertEqual(CaptureSettings.placement(stored: stored, lockFrom: "", today: day), stored)
      XCTAssertEqual(CaptureSettings.placement(stored: stored, lockFrom: day,
                                               today: "2027-01-10"), .off,
                     "off before its day, whatever is stored (TestPlan.swift)")
      XCTAssertEqual(CaptureSettings.placement(stored: stored, lockFrom: day, today: day),
                     .reviews)
    }
  }

  // MARK: - The Leeches list (D68)

  func testTheLeechesListIsEveryUnburnedLeechWorstFirst() {
    let now = t0
    let items = [
      StackScreens.Item(subjectId: 1, stage: 2, passed: false, availableAt: now),
      StackScreens.Item(subjectId: 2, stage: 6, passed: true,
                        availableAt: now.addingTimeInterval(3 * hour)),
      StackScreens.Item(subjectId: 3, stage: 9, passed: true, availableAt: nil),
      StackScreens.Item(subjectId: 4, stage: 7, passed: true, availableAt: now),
      StackScreens.Item(subjectId: 5, stage: 1, passed: true, availableAt: now),
    ]
    let scores: [Int64: Double] = [1: 1.5, 2: 3, 3: 9, 4: 0.5, 5: 2]
    let list = StackScreens.everyLeechList(scores: scores, items: items, now: now, held: [5],
                                           timeZone: utc)
    XCTAssertEqual(list.map { $0.subjectId }, [2, 5, 1],
                   "any stage, not burned, score 1 or more, worst first")
    XCTAssertEqual(list[0].note, "Review in 3 h")
    XCTAssertEqual(list[1], StackScreens.Entry(subjectId: 5, note: "In recovery"),
                   "a held review isn't due")
    XCTAssertEqual(list[2], StackScreens.Entry(subjectId: 1, note: ""), "no Review now")
  }

  // MARK: - Recovery off, all off

  func testWithRecoveryOffNothingCustodyRuns() throws {
    let response = CustodyPlans.Response(plans: [plan("held", subject: 1),
                                                 plan("gone", subject: 2, status: .lapsed)])
    XCTAssertTrue(CustodyPlans.states(response, store: store, now: t0, fallenOn: false).isEmpty)
    let on = CustodyPlans.states(response, store: store, now: t0, fallenOn: true, timeZone: utc)
    XCTAssertEqual(on.count, 2)
    XCTAssertTrue(CustodyPlans.sweep(on, store: store, now: t0, fallenOn: false).isEmpty)
    XCTAssertNil(CustodyPlans.sessionEnded(on[0], outcome: outcome(done: true), sessionId: "s",
                                           store: store, now: t0, fallenOn: false))
    XCTAssertFalse(CustodyPlans.shouldFetch(fallenOn: false, force: false, lastFetch: nil,
                                            now: t0))
    XCTAssertTrue(try rows("plan-outcome").isEmpty)
    XCTAssertTrue(store.custodySessions().isEmpty)

    // Fallen and Leeches on, Recovery off: a queue, but nothing held and no custody session.
    let queue = [reviewItem(1, stage: 2, passed: true), reviewItem(3, stage: 8, passed: true)]
    let stacks = try XCTUnwrap(StackQueues.build(nil, store: store,
                                                 switches: ReviewStacks.Switches(fallen: true,
                                                                                 leeches: true),
                                                 items: queue, now: t0, plans: { response }))
    XCTAssertEqual(ids(stacks.due.fallen), [1], "not held")
    XCTAssertTrue(stacks.custody.isEmpty)
    XCTAssertTrue(try rows("plan-outcome").isEmpty)

    // Recovery on, Fallen and Leeches off: held, and the rest stay in one queue.
    let only = try XCTUnwrap(StackQueues.build(nil, store: store,
                                               switches: ReviewStacks.Switches(fallen: false,
                                                                               leeches: false,
                                                                               recovery: .own),
                                               items: queue, now: t0, plans: { response }))
    XCTAssertEqual(ids(only.due.reviews), [3], "1 is held; nothing is partitioned")
    XCTAssertEqual(only.custody.map { $0.planId }, ["held"])
  }

  func testWithBothSwitchesOffABuildIsStillNil() throws {
    let response = CustodyPlans.Response(plans: [plan("held", subject: 1)])
    XCTAssertNil(StackQueues.build(nil, store: store, switches: .off,
                                   items: [reviewItem(1, stage: 2, passed: true)], now: t0,
                                   plans: { response }))
    XCTAssertTrue(try rows("plan-outcome").isEmpty)
  }

  // MARK: - Steps

  func testTheV1FamilyRulePicksEachSidesStep() {
    let all: (PracticeQuestionType) -> Bool = { _ in true }
    func steps(_ axes: [String], confusion: Bool = false, lookAlike: Bool = false,
               escalated: Set<String> = [],
               canBuild: @escaping (PracticeQuestionType) -> Bool = { _ in true })
      -> [PracticeQuestionType] {
      CustodyPlans.steps(axes: axes, hasConfusion: confusion, hasLookAlike: lookAlike,
                         escalated: escalated, canBuild: canBuild)
    }
    XCTAssertEqual(steps(["meaning"], confusion: true, lookAlike: true), [.whatDoesItMean],
                   "a recorded confusion first")
    XCTAssertEqual(steps(["meaning"], lookAlike: true), [.whichKanjiMeans])
    XCTAssertEqual(steps(["meaning"]), [], "neither: typed recall only")
    XCTAssertEqual(steps(["reading"], confusion: true, lookAlike: true), [.whichWordReads],
                   "meaning types never serve a reading")
    XCTAssertEqual(steps(["meaning", "reading"], lookAlike: true),
                   [.whichKanjiMeans, .whichWordReads])
    XCTAssertEqual(steps(["reading"], canBuild: { $0 != .whichWordReads }), [],
                   "which_word_reads only if it can be built")
    XCTAssertEqual(steps(["meaning"], confusion: true, lookAlike: true,
                         canBuild: { $0 != .whatDoesItMean }), [.whichKanjiMeans],
                   "a step that can't be built gives way to the next")
    XCTAssertFalse(steps(["meaning", "reading"], confusion: true, canBuild: all)
      .contains(.typedRecall), "typed recall is the runner's to add")
  }

  func testEscalationSwitchesTheMeaningSidesStep() {
    func steps(_ axes: [String] = ["meaning"], confusion: Bool = false, lookAlike: Bool = false,
               escalated: Set<String>,
               canBuild: @escaping (PracticeQuestionType) -> Bool = { _ in true })
      -> [PracticeQuestionType] {
      CustodyPlans.steps(axes: axes, hasConfusion: confusion, hasLookAlike: lookAlike,
                         escalated: escalated, canBuild: canBuild)
    }
    XCTAssertEqual(steps(lookAlike: true, escalated: ["meaning"]), [.composition],
                   "composition for look-alikes")
    XCTAssertEqual(steps(confusion: true, lookAlike: true, escalated: ["meaning"]),
                   [.composition])
    XCTAssertEqual(steps(confusion: true, escalated: ["meaning"]), [.whichKanjiMeans],
                   "otherwise the other meaning type")
    XCTAssertEqual(steps(lookAlike: true, escalated: ["meaning"],
                         canBuild: { $0 != .composition }), [.whatDoesItMean],
                   "no composition for this kanji: the other meaning type")
    XCTAssertEqual(steps(confusion: true, escalated: ["meaning"],
                         canBuild: { $0 != .whichKanjiMeans }), [.whatDoesItMean],
                   "no switch can be built: the usual step stays")
    XCTAssertEqual(steps(escalated: ["meaning"]), [], "nothing to switch from")
    XCTAssertEqual(steps(["reading"], escalated: ["reading"]), [.whichReading],
                   "the reading side switches to the reverse question (D68)")
    XCTAssertEqual(steps(["reading"], escalated: ["reading"],
                         canBuild: { $0 != .whichReading }), [.whichWordReads],
                   "no which_reading: the usual step stays")
    XCTAssertEqual(steps(lookAlike: true, escalated: ["reading"]), [.whichKanjiMeans],
                   "only the escalated side switches")
  }

  func testEscalationIsReadFromThePreviousSessionDoneHere() throws {
    let first = t0.addingTimeInterval(hour)
    let local = [CaptureStore.CustodySession(at: LeechRules.millis(first),
                                             escalatedSides: ["meaning"])]
    var s = try XCTUnwrap(CustodyPlans.state(plan(), local: local, sessionDays: [],
                                             now: first.addingTimeInterval(3 * day),
                                             timeZone: utc))
    XCTAssertEqual(s.escalatedLast, ["meaning"])
    // The sink's copy of the same session (within a second) still finds the phone's record.
    s = try XCTUnwrap(CustodyPlans.state(plan(sessions: [first.addingTimeInterval(0.5)]),
                                         local: local, sessionDays: [],
                                         now: first.addingTimeInterval(3 * day), timeZone: utc))
    XCTAssertEqual(s.escalatedLast, ["meaning"])
    // A later session the sink knows of and the phone doesn't: no escalation known.
    s = try XCTUnwrap(CustodyPlans.state(plan(sessions: [first.addingTimeInterval(2 * day)]),
                                         local: local, sessionDays: [],
                                         now: first.addingTimeInterval(3 * day), timeZone: utc))
    XCTAssertEqual(s.escalatedLast, [])
  }

  func testAPracticePlanUsesTheItemsLookAlikesAndConfusions() throws {
    let index = PracticeWorld.index()
    func practice(_ subject: Int64, axes: [String] = ["meaning"],
                  escalated: [String] = []) throws -> PracticePlan {
      let first = t0.addingTimeInterval(hour)
      let local = escalated
        .isEmpty ? [] : [CaptureStore.CustodySession(at: LeechRules.millis(first),
                                                     escalatedSides: escalated)]
      let s = try XCTUnwrap(CustodyPlans.state(plan(subject: subject, axes: axes), local: local,
                                               sessionDays: [],
                                               now: first.addingTimeInterval(3 * day),
                                               timeZone: utc))
      return CustodyPlans.practicePlan(s, index: index)
    }
    // 提 has a learnt look-alike (堤) and no recorded confusion.
    var worked = try practice(100)
    XCTAssertEqual(worked.planId, "p1")
    XCTAssertEqual(worked.subjectId, 100)
    XCTAssertEqual(worked.failedSides, [.meaning])
    XCTAssertEqual(worked.steps, [.whichKanjiMeans])
    worked = try practice(100, escalated: ["meaning"])
    XCTAssertEqual(worked.steps, [.composition], "escalated: which radical turns 堤 into it")
    // 非 was confused with 罪.
    XCTAssertEqual(try practice(103).steps, [.whatDoesItMean])
    // Both sides of 提: the meaning step, then the reading step (homophones are never options).
    worked = try practice(100, axes: ["meaning", "reading"])
    XCTAssertEqual(worked.failedSides, [.meaning, .reading])
    XCTAssertEqual(worked.steps.first, .whichKanjiMeans)
    // A word with no look-alike or confusion: typed recall only.
    XCTAssertEqual(try practice(208).steps, [])
  }

  // MARK: - Outcomes

  func testASessionDoneIsKeptAndSentAsAPlanOutcome() throws {
    let p = plan(sessions: [t0])
    let s = try state(p, now: t0.addingTimeInterval(2 * day))
    let at = t0.addingTimeInterval(2 * day + hour)
    let written = try XCTUnwrap(CustodyPlans.sessionEnded(s, outcome: outcome(done: true,
                                                                              meaning: 5,
                                                                              reading: 1),
                                                          sessionId: "sess", store: store,
                                                          now: at, fallenOn: true))
    XCTAssertEqual(written.sessionIndex, 2, "the merged count, this one included")
    XCTAssertEqual(store.custodySessions()["p1"],
                   [CaptureStore.CustodySession(at: LeechRules.millis(at),
                                                escalatedSides: ["meaning"], result: "recall")],
                   "five tries at the meaning: red")
    let row = try XCTUnwrap(rows("plan-outcome").first)
    XCTAssertEqual(row["plan_id"] as? String, "p1")
    XCTAssertEqual(row["subject_id"] as? Int, 104)
    XCTAssertEqual(row["track"] as? String, "custody")
    XCTAssertEqual(row["session_id"] as? String, "sess")
    XCTAssertEqual(row["session_index"] as? Int, 2)
    XCTAssertEqual(row["steps"] as? [String], ["what_does_it_mean", "typed_recall"])
    XCTAssertEqual(row["attempts"] as? [String: Int], ["meaning": 5, "reading": 1])
    XCTAssertEqual(row["escalated"] as? Bool, true)
    XCTAssertEqual(row["outcome"] as? String, "done")

    // The next state counts it, though the sink hasn't seen it yet.
    let next = try XCTUnwrap(CustodyPlans.states(CustodyPlans.Response(plans: [p]), store: store,
                                                 now: at, fallenOn: true, timeZone: utc).first)
    XCTAssertEqual(next.sessions.count, 2)
    XCTAssertEqual(next.escalatedLast, ["meaning"])
    XCTAssertFalse(next.sessionOpen(at: at))
  }

  func testASessionNotDoneWritesNothing() throws {
    let s = try state(plan(), now: t0)
    XCTAssertNil(CustodyPlans.sessionEnded(s, outcome: outcome(done: false), sessionId: "s",
                                           store: store, now: t0, fallenOn: true))
    XCTAssertTrue(store.custodySessions().isEmpty)
    XCTAssertTrue(try rows("plan-outcome").isEmpty)
  }

  func testAnEndSeenFirstWritesOneOutcome() throws {
    let lapsedHere = try state(plan("local", subject: 1), sessionDays: days(t0, 14),
                               now: t0.addingTimeInterval(20 * day))
    let releasedBySink = try state(plan("sink", subject: 2, status: .released),
                                   now: t0.addingTimeInterval(20 * day))
    let open = try state(plan("open", subject: 3), now: t0)
    let states = [lapsedHere, releasedBySink, open]
    let now = t0.addingTimeInterval(20 * day)
    XCTAssertEqual(CustodyPlans.sweep(states, store: store, now: now, fallenOn: true)
      .map { "\($0.planId):\($0.outcome)" }, ["local:lapsed", "sink:released"])
    XCTAssertTrue(CustodyPlans.sweep(states, store: store, now: now, fallenOn: true).isEmpty,
                  "once per plan")
    XCTAssertEqual(try rows("plan-outcome").count, 2)
    XCTAssertEqual(store.custodyEnds(), ["local": "lapsed", "sink": "released"])
  }

  // MARK: - The shared review count

  func testCountChangesKnowWhatIsHeldAndWhenSessionsOpen() throws {
    let entered = Date(timeIntervalSince1970: 1_789_999_200) // on the hour
    let open = try state(plan("open", subject: 1, entered: entered), now: t0)
    let done = [entered, entered.addingTimeInterval(2 * day), entered.addingTimeInterval(4 * day)]
    let later = try state(plan("later", subject: 2, entered: entered, sessions: [t0]), now: t0)
    let now = entered.addingTimeInterval(5 * day)
    let releasing = try state(plan("releasing", subject: 3, entered: entered, sessions: done),
                              now: now)
    let released = try state(plan("released", subject: 4, status: .released), now: t0)

    let changes = CustodyPlans.countChanges([open, later, released], now: t0)
    XCTAssertEqual(Set(changes.held.keys), [1, 2])
    XCTAssertNil(changes.availableAt(1, due: t0), "held, no release set: left out")
    XCTAssertEqual(changes.availableAt(4, due: t0), t0, "released: its own time")
    XCTAssertEqual(changes.availableAt(9, due: t0), t0, "not in custody: its own time")
    XCTAssertEqual(changes.sessions.map(\.subjectId), [1, 2])
    XCTAssertEqual(changes.sessions[0].opensAt, entered)
    // t0 is 13:46:40, so its next session, two days on, is counted from 14:00: never early.
    XCTAssertEqual(changes.sessions[1].opensAt,
                   Date(timeIntervalSince1970: 1_790_002_800).addingTimeInterval(2 * day))

    let release = CustodyPlans.countChanges([releasing], now: now)
    XCTAssertTrue(release.sessions.isEmpty)
    let free = entered.addingTimeInterval(6 * day)
    XCTAssertEqual(release.availableAt(3, due: t0), free, "due already: waits for the release")
    XCTAssertEqual(release.availableAt(3, due: free.addingTimeInterval(day)),
                   free.addingTimeInterval(day), "due after the release: its own time")
  }

  func testEveryCountLeavesOutHeldReviewsAndCountsRecovery() throws {
    let client = FakeLocalCachingClient()
    let now = Date(timeIntervalSince1970: 1_790_002_800)
    let ids = client.getAllSubjects().prefix(4).map(\.id)
    XCTAssertEqual(ids.count, 4)
    client.assignments = ids.map { id in
      var a = TKMAssignment()
      a.id = id + 1000
      a.subjectID = id
      a.subjectType = client.getSubject(id: id)!.subjectType
      a.level = client.getSubject(id: id)!.level
      a.srsStageNumber = 2
      a.startedAt = 1_780_000_000
      a.availableAt = Int32(now.timeIntervalSince1970) - 60
      return a
    }
    func counts(_ custody: CustodyPlans.CountChanges?) -> [Int] {
      client.countAvailableSubjects(now: now, custody: custody).1.prefix(4).map(\.availableReviews)
    }
    XCTAssertEqual(counts(nil), [4, 0, 0, 0], "Recovery off: WaniKani's own")
    XCTAssertEqual(counts(CustodyPlans.CountChanges()), [4, 0, 0, 0], "nothing in custody")

    var changes = CustodyPlans.CountChanges()
    changes.held[ids[0]] = .some(nil) // a session open now
    changes.held[ids[1]] = .some(nil) // its next session in 2 hours
    changes.held[ids[2]] = .some(now.addingTimeInterval(3 * hour)) // released in 3
    changes.sessions = [.init(subjectId: ids[0], opensAt: now.addingTimeInterval(-60),
                              landedStage: 2),
                        .init(subjectId: ids[1], opensAt: now.addingTimeInterval(2 * hour),
                              landedStage: 1)]
    XCTAssertEqual(counts(changes), [2, 0, 1, 1])
    let nowCount = client.countAvailableSubjects(now: now, custody: changes).1[0]
    XCTAssertEqual(nowCount.countByCategory[.apprentice], 2, "in its own level's colour")
  }

  func testTheReviewsCardShowsRecoveryBesideTheReviews() {
    XCTAssertEqual(StackScreens.countText(reviews: 30, recovery: 4), "26+4")
    XCTAssertEqual(StackScreens.countText(reviews: 30, recovery: 0), "30")
  }
}
