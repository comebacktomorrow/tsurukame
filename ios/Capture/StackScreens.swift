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

// FORK-ONLY. What the stack screens say (F4's UI, Dave 2026-12-06), kept pure so the tests can
// hold it: the Extra study rows, the Fallen and Leeches lists, a custody item's section on its
// page, a custody session's header and the screen when a session is over. Custody is called
// "Recovery" wherever it shows (Dave, 2026-12-06). The screens themselves are
// `MainWaniKaniTabViewController`, `StackListViewController`, `SubjectDetailsView` (its Recovery
// section), `PracticeSessionViewController` and `PracticeDoneViewController`. Nothing here runs
// with both stacks off.
enum StackScreens {
  /// "26+4", reviews and the Recovery sessions served with them; "30" with none.
  static func countText(reviews: Int, recovery: Int) -> String {
    recovery > 0 ? "\(reviews - recovery)+\(recovery)" : "\(reviews)"
  }

  // MARK: - Times

  /// "now", "in 40 min", "in 5 h", else a day: "Tue 8 Dec". `short` is for the lists' notes, which
  /// share a row with the item's meaning: "Tue" within the week, else "8 Dec".
  static func when(_ date: Date, now: Date, timeZone: TimeZone = .current,
                   short: Bool = false) -> String {
    let seconds = date.timeIntervalSince(now)
    if seconds <= 0 { return "now" }
    if seconds < 3600 { return "in \(max(1, Int((seconds / 60).rounded(.up)))) min" }
    if seconds < 24 * 3600 { return "in \(Int((seconds / 3600).rounded())) h" }
    guard short else { return day(date, timeZone: timeZone) }
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = seconds < 6 * 24 * 3600 ? "EEE" : "d MMM"
    return formatter.string(from: date)
  }

  /// "Tue 8 Dec".
  static func day(_ date: Date, timeZone: TimeZone = .current) -> String {
    let formatter = DateFormatter()
    formatter.locale = Locale(identifier: "en_US_POSIX")
    formatter.timeZone = timeZone
    formatter.dateFormat = "EEE d MMM"
    return formatter.string(from: date)
  }

  static func stageName(_ stage: Int) -> String {
    switch stage {
    case 1 ... 4: return "Apprentice \(stage)"
    case 5, 6: return "Guru \(stage - 4)"
    case 7: return "Master"
    case 8: return "Enlightened"
    case 9: return "Burned"
    default: return "Lesson"
    }
  }

  // MARK: - Extra study

  /// An Extra study row that starts a session: how many can be started now, and when the next
  /// opens if none can.
  struct StudyRow: Equatable {
    var ready: Int
    var next: Date?

    /// The row's detail: the count, else "Next: Tue 8 Dec" (greyed out), else "None".
    func detail(now: Date, timeZone: TimeZone = .current) -> String {
      if ready > 0 { return "\(ready)" }
      guard let next = next else { return "None" }
      return "Next: " + StackScreens.when(next, now: now, timeZone: timeZone)
    }
  }

  /// "Recovery": custody sessions open now, else when the soonest opens.
  static func recoveryRow(_ custody: [CustodyPlans.State], now: Date) -> StudyRow {
    let held = custody.filter { $0.hold && $0.status == .open }
    let ready = held.filter { $0.sessionOpen(at: now) }.count
    let next = held.compactMap { $0.clock.nextSessionFrom }.map(LeechRules.date)
      .filter { $0 > now }.min()
    return StudyRow(ready: ready, next: ready > 0 ? nil : next)
  }

  /// "Recent mistakes" with Fallen on: reinforcement open now, else when the soonest opens.
  static func practiceRow(_ owed: [CaptureStore.Plan], now: Date) -> StudyRow {
    let at = LeechRules.millis(now)
    let live = owed.filter { $0.closesAt > at }
    let ready = Set(live.filter { $0.opensAt <= at }.map { $0.subjectId }).count
    let next = live.filter { $0.opensAt > at }.map { LeechRules.date($0.opensAt) }.min()
    return StudyRow(ready: ready, next: ready > 0 ? nil : next)
  }

  // MARK: - The lists

  /// One row of a stack's list: the item, what it says under its stage, whether that is
  /// something to do now (drawn in the accent colour), and a custody item's sessions done.
  struct Entry: Equatable {
    var subjectId: Int64
    var note: String
    var now: Bool = false
    /// Recovery sessions done, out of three; nil for anything else.
    var sessionsDone: Int?
    /// How each of them went, where known (`CustodyPlans.SessionResult`): the ring's colours.
    var sessionResults: [String]? = nil
  }

  /// An item's assignment as the lists read it.
  struct Item: Equatable {
    var subjectId: Int64
    var stage: Int
    var passed: Bool
    var availableAt: Date?
  }

  struct FallenList: Equatable {
    /// What can be done now: reinforcement (soonest closing), recovery sessions (plan order),
    /// then due reviews. Each note says which: "Practice · 5 h left", "Recovery now",
    /// "Review now".
    var ready: [Entry]
    /// Everything else, soonest first, with when: "Practice in 2 h", "Recovery Tue 8 Dec",
    /// "Review back Tue 8 Dec" (recovery done, waiting for release), "Review in 3 h".
    var later: [Entry]

    /// The item count the Fallen list shows.
    var total: Int { Set((ready + later).map { $0.subjectId }).count }
  }

  /// The Fallen list. `custody`: every custody plan's state (only the custody arm reaches the
  /// phone); `owed`: reinforcement plans not yet closed; `items`: every assignment.
  static func fallenList(custody: [CustodyPlans.State], owed: [CaptureStore.Plan],
                         items: [Item], now: Date,
                         timeZone: TimeZone = .current) -> FallenList {
    let at = LeechRules.millis(now)
    var practice = [(order: LeechRules.Millis, entry: Entry)]()
    var recovery = [Entry]()
    var reviews = [Entry]()
    var later = [(at: Date, entry: Entry)]()
    var listed = Set<Int64>()
    func whenText(_ date: Date) -> String {
      when(date, now: now, timeZone: timeZone, short: true)
    }

    for plan in owed.sorted(by: { $0.closesAt < $1.closesAt }) where plan.closesAt > at {
      guard !listed.contains(plan.subjectId) else { continue }
      listed.insert(plan.subjectId)
      if plan.opensAt <= at {
        let left = whenText(LeechRules.date(plan.closesAt)).replacingOccurrences(of: "in ",
                                                                                 with: "")
        practice.append((plan.closesAt, Entry(subjectId: plan.subjectId,
                                              note: "Practice · \(left) left", now: true)))
      } else {
        let opens = LeechRules.date(plan.opensAt)
        later.append((opens, Entry(subjectId: plan.subjectId, note: "Practice \(whenText(opens))")))
      }
    }
    // Recovery in plan order (the sink's queue order) among those open now.
    for state in custody where state.hold {
      guard !listed.contains(state.subjectId) else { continue }
      listed.insert(state.subjectId)
      let done = min(state.sessions.count, LeechRules.Custody.sessions)
      if state.status == .releasing, let release = state.clock.releaseAt {
        let back = LeechRules.date(release)
        later.append((back, Entry(subjectId: state.subjectId,
                                  note: "Review back \(whenText(back))", sessionsDone: done)))
      } else if state.sessionOpen(at: now) {
        recovery.append(Entry(subjectId: state.subjectId, note: "Recovery now", now: true,
                              sessionsDone: done))
      } else if let from = state.clock.nextSessionFrom {
        let opens = LeechRules.date(from)
        later.append((opens, Entry(subjectId: state.subjectId,
                                   note: "Recovery \(whenText(opens))", sessionsDone: done)))
      }
    }

    let fallen = items.filter { $0.passed && (1 ... 4).contains($0.stage) &&
      !listed.contains($0.subjectId)
    }
    for item in fallen {
      guard let due = item.availableAt else { continue }
      if due <= now {
        reviews.append(Entry(subjectId: item.subjectId, note: "Review now", now: true))
      } else {
        later.append((due, Entry(subjectId: item.subjectId, note: "Review \(whenText(due))")))
      }
    }
    let ready = practice.sorted { $0.order < $1.order }.map { $0.entry } + recovery + reviews
    let rest = later.enumerated().sorted {
      ($0.element.at, $0.offset) < ($1.element.at, $1.offset)
    }.map { $0.element.entry }
    return FallenList(ready: ready, later: rest)
  }

  /// The Leeches list: members at Guru 1 to Enlightened, due first.
  static func leechesList(members: [Int64: ReviewStacks.Membership], items: [Item], now: Date,
                          timeZone: TimeZone = .current) -> [Entry] {
    let leeches = items.filter {
      members[$0.subjectId]?.member == true && $0.stage >= LeechRules.guru1 &&
        $0.stage < LeechRules.burned
    }
    return leeches.sorted {
      ($0.availableAt ?? .distantFuture, $0.subjectId) <
        ($1.availableAt ?? .distantFuture, $1.subjectId)
    }.map { item in
      guard let due = item.availableAt else {
        return Entry(subjectId: item.subjectId, note: stageName(item.stage))
      }
      if due <= now { return Entry(subjectId: item.subjectId, note: "Review now", now: true) }
      return Entry(subjectId: item.subjectId,
                   note: "Review \(when(due, now: now, timeZone: timeZone, short: true))")
    }
  }

  /// The Leeches list at the bottom of the main screen (D68): every unburned item the leech
  /// score marks (enhanced score at or above `threshold`), whatever its stage and whether or not
  /// it is in the Leeches stack. Worst first, then due first. A browsing list: one due now says
  /// nothing (Dave, 2026-12-20: nothing else offers "Review now" from a list).
  static func everyLeechList(scores: [Int64: Double], items: [Item], now: Date,
                             held: Set<Int64> = [],
                             threshold: Double = LeechRules.sharedLeechThreshold,
                             timeZone: TimeZone = .current) -> [Entry] {
    let leeches = items.filter {
      $0.stage >= 1 && $0.stage < LeechRules.burned && (scores[$0.subjectId] ?? 0) >= threshold
    }
    return leeches.sorted {
      (-(scores[$0.subjectId] ?? 0), $0.availableAt ?? .distantFuture, $0.subjectId) <
        (-(scores[$1.subjectId] ?? 0), $1.availableAt ?? .distantFuture, $1.subjectId)
    }.map { item in
      // Recovery holds its review: the ring says how far it has come.
      if held.contains(item.subjectId) {
        return Entry(subjectId: item.subjectId, note: "In recovery")
      }
      guard let due = item.availableAt else {
        return Entry(subjectId: item.subjectId, note: stageName(item.stage))
      }
      if due <= now { return Entry(subjectId: item.subjectId, note: "") }
      return Entry(subjectId: item.subjectId,
                   note: "Review \(when(due, now: now, timeZone: timeZone, short: true))")
    }
  }

  // MARK: - The review summary's Recovery block (Dave, 2026-12-21)

  /// One Recovery item worked in a sitting: how each of its sessions went, this one last.
  struct RecoveryWorked: Equatable {
    var subjectId: Int64
    var results: [String]
  }

  /// The Recovery block's filter (Dave, 2026-12-21): everything worked, the items whose session
  /// this sitting had a mistake (amber or red), or the items that have just finished.
  enum RecoveryFilter: String, CaseIterable {
    case all, mistakes, finished

    var title: String {
      switch self {
      case .all: return "All"
      case .mistakes: return "Mistakes"
      case .finished: return "Finished"
      }
    }

    func includes(_ w: RecoveryWorked) -> Bool {
      switch self {
      case .all: return true
      case .mistakes:
        return w.results.last.map { $0 == "practice" || $0 == "recall" } ?? false
      case .finished: return w.results.count >= LeechRules.Custody.sessions
      }
    }
  }

  /// The filters worth offering, with how many each shows: All, then any other with something in
  /// it. Empty when All is the only one, so no selector is drawn.
  static func recoveryFilters(_ worked: [RecoveryWorked]) -> [(RecoveryFilter, Int)] {
    let counts = RecoveryFilter.allCases.map { f in (f, worked.filter(f.includes).count) }
    let offered = counts.filter { $0.0 == .all || $0.1 > 0 }
    return offered.count > 1 ? offered : []
  }

  /// "Recovery · 2": the items worked, with no score, since every session done counts (Dave,
  /// 2026-12-21). One row each, in the order worked; its ring says how each session went
  /// (green, amber, red), and nothing else is written.
  static func recoveryBlock(_ worked: [RecoveryWorked]) -> (header: String, rows: [Entry]) {
    let rows = worked.map { w -> Entry in
      let results = Array(w.results.prefix(LeechRules.Custody.sessions))
      return Entry(subjectId: w.subjectId, note: "", sessionsDone: results.count,
                   sessionResults: results)
    }
    return ("Recovery · \(worked.count)", rows)
  }

  // MARK: - A custody item's page

  /// One line of the Recovery section: a title and what it says under it.
  struct Line: Equatable {
    var title: String
    var detail: String
  }

  /// The Recovery section of an item's page, below its stats: when and how it came in, what
  /// happened last, and what happens next (Dave, 2026-12-06: not the whole chronology). Empty
  /// once custody has ended: the item is back in WaniKani's schedule and its page is as it was.
  /// The stage it fell from isn't sent by the sink, so "came in" gives the stage it fell to.
  /// How many times it has been in recovery waits for the sink to send the count.
  static func custodyLines(_ state: CustodyPlans.State, now: Date,
                           timeZone: TimeZone = .current) -> [Line] {
    guard state.hold, let entered = LeechRules.parseInstant(state.plan.enteredAt) else {
      return []
    }
    let sides = state.plan.axes.joined(separator: " and ")
    var came = state.plan.landedStage.map { "Fell to \(stageName($0))" } ?? "Fell"
    if !sides.isEmpty { came += " · \(sides)" }
    came += ", " + day(LeechRules.date(entered), timeZone: timeZone)
    var lines = [Line(title: "Came in", detail: came)]

    let done = Array(state.sessions.prefix(LeechRules.Custody.sessions))
    if let last = done.last {
      lines.append(Line(title: "Last", detail: "Session \(done.count) done · " +
          day(LeechRules.date(last), timeZone: timeZone)))
    } else {
      lines.append(Line(title: "Last", detail: "No session yet"))
    }

    let n = done.count + 1
    if let release = state.clock.releaseAt {
      lines.append(Line(title: "Next", detail: "Review returns " +
          when(LeechRules.date(release), now: now, timeZone: timeZone)))
    } else if state.sessionOpen(at: now) {
      lines.append(Line(title: "Next", detail: "Session \(n) ready now"))
    } else if let from = state.clock.nextSessionFrom {
      lines.append(Line(title: "Next", detail: "Session \(n) opens " +
          when(LeechRules.date(from), now: now, timeZone: timeZone)))
    }
    return lines
  }

  static let custodyFooter = "Its WaniKani review is held while it's in recovery. Only typed " +
    "recall counts. If 14 days with reviews go by with no session, recovery lapses and the " +
    "review comes back."

  // MARK: - A custody session

  /// "Recovery · session 2 of 3", where reviews show their progress.
  static func sessionHeader(_ state: CustodyPlans.State) -> String {
    let n = min(state.sessions.count + 1, LeechRules.Custody.sessions)
    return "Recovery · session \(n) of \(LeechRules.Custody.sessions)"
  }

  /// Under the answer field on a typed step, and under the tiles on a chosen one.
  static let typedNote = "Typed recall: this is the step that counts."
  static let chosenNote = "Practice only. Typed recall comes after, and is what counts."

  /// The screen at the end of a session, built like the end-of-review summary: a title, two stat
  /// cards, and the item's card with what's next for it.
  struct Done: Equatable {
    struct Card: Equatable {
      var value: String
      var caption: String
    }

    var title: String
    var cards: [Card]
    var item: Entry
    var footer: String?
  }

  /// The end of a recovery session done (or not) at `at`. A session not finished counts nothing.
  static func doneSummary(_ state: CustodyPlans.State, done: Bool, at: Date,
                          timeZone: TimeZone = .current) -> Done {
    let total = LeechRules.Custody.sessions
    let before = Array(state.sessions.prefix(total))
    guard done, let entered = LeechRules.parseInstant(state.plan.enteredAt) else {
      return Done(title: "Not finished",
                  cards: [.init(value: "\(before.count) of \(total)", caption: "Sessions done"),
                          .init(value: "Still open", caption: "This session")],
                  item: Entry(subjectId: state.subjectId, note: "Recovery now", now: true,
                              sessionsDone: before.count),
                  footer: "A session counts once every typed recall is right. It's still open " +
                    "from Recovery in Extra study.")
    }
    let sessions = before + [LeechRules.millis(at)]
    let n = sessions.count
    let clock = LeechRules.custodyClock(enteredAt: entered, sessions: sessions)
    if let from = clock.nextSessionFrom {
      let opens = LeechRules.date(from)
      return Done(title: "Session \(n) of \(total) done",
                  cards: [.init(value: "\(n) of \(total)", caption: "Sessions done"),
                          .init(value: day(opens, timeZone: timeZone),
                                caption: "Session \(n + 1) opens")],
                  item: Entry(subjectId: state.subjectId,
                              note: "Session \(n) done", sessionsDone: n),
                  footer: "The WaniKani review comes back 2 days after session \(total).")
    }
    let release = clock.releaseAt.map(LeechRules.date) ?? at
    return Done(title: "Session \(n) of \(total) done",
                cards: [.init(value: "\(n) of \(total)", caption: "Sessions done"),
                        .init(value: day(release, timeZone: timeZone), caption: "Review returns")],
                item: Entry(subjectId: state.subjectId,
                            note: "Recovery done", sessionsDone: n),
                footer: "Recovery is done. The WaniKani review comes back 2 days after this " +
                  "session, in Fallen.")
  }
}
