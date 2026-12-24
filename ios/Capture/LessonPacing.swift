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

// FORK-ONLY. Lessons recommended today (D67, japanese-apps docs/LESSON-PACING.md): the phone's
// side of the pacing rules. It gathers the state (the capture log's reviews and lessons, the
// cache's assignments and review statistics), works the day's number out with `PacingRules` off
// the main thread, holds it still for the day, writes a `pacing` event, and gives the Lessons card
// its headline.
//
// The switch is the Daily review target (`CaptureSettings.dailyReviewTarget`): Off (0), and
// nothing here runs and the card is as it always was. The Apprentice limit is the other limit, and
// counts only when it is set.
enum LessonPacing {
  /// How far ahead the forecast looks, in days: 12 weeks (D67 decision 1). The 30 Dec back-test may
  /// move it to 26 weeks (182); it is an input to the rules, so that needs no new rules version.
  static let lookAheadDays = 84

  /// What the Lessons card shows: the headline, and how many lessons are unlocked (its title).
  struct Card: Equatable {
    var headline: PacingRules.Headline
    var ready: Int
    var apprenticeLimit: Int?
  }

  private static let lock = NSLock()
  private static var cached: (key: String, pace: PacingRules.Pace, source: String,
                              reviewsInWindow: Int)?
  private static var running = false
  private static let queue = DispatchQueue(label: "LessonPacing", qos: .utility)

  private static let fixedDayKey = "pacingFixedDay"
  private static let fixedNKey = "pacingFixedN"

  static var on: Bool { CaptureSettings.dailyReviewTarget > 0 }

  static var apprenticeLimit: Int? {
    Settings.apprenticeLessonsLimit == Int.max ? nil : Settings.apprenticeLessonsLimit
  }

  /// The card for now. With pacing off, `.off`. Otherwise from the last number worked out (and
  /// held still for the day); while the first is still being worked out, also `.off`, and
  /// `changed` is called on the main queue once it is ready. With no capture store, `.off` too.
  static func card(client: LocalCachingClient, store: CaptureStore?, unlocked: Int,
                   apprentice: Int, now: Date = Date(),
                   changed: @escaping () -> Void) -> Card {
    let limit = apprenticeLimit
    guard on, let store = store else {
      return Card(headline: .off, ready: unlocked, apprenticeLimit: limit)
    }
    let day = CaptureStore.day(for: now)
    // Lessons started today, from each assignment's start time, so lessons done on the website
    // count once synced; the capture log's count covers the time before the sync.
    let started = client.getAllRecentLessonAssignments().filter {
      $0.hasStartedAt && CaptureStore.day(for: $0.startedAtDate) == day
    }.count
    let done = max(started, store.lessonsStarted(day: day))
    let target = CaptureSettings.dailyReviewTarget
    // Worked out again when any of these change, and at most once an hour otherwise (the reviews
    // done move the items). Meanwhile the day's last number stands: it only ever goes down.
    let hourIndex = Int(now.timeIntervalSince1970 / 3600)
    let key = "\(day)|\(done)|\(limit ?? -1)|\(target)|\(lookAheadDays)|\(hourIndex)"
    lock.lock()
    let last = cached
    lock.unlock()
    if last?.key != key { recompute(key: key, client: client, store: store, now: now, day: day,
                                    done: done, limit: limit, target: target, changed: changed) }
    let sameDay = last.map { $0.key.hasPrefix("\(day)|") } ?? false
    let n = sameDay ? last.flatMap { fixed(day: day, computed: $0.pace.n) } : nil
    return Card(headline: n == nil ? .off :
      PacingRules.headline(n: n, done: done, unlocked: unlocked, apprentice: apprentice,
                           apprenticeLimit: limit),
      ready: unlocked, apprenticeLimit: limit)
  }

  /// The day's number as shown: the day's first, replaced only by a lower one (decision 6).
  private static func fixed(day: String, computed: Int?) -> Int? {
    let defaults = UserDefaults.standard
    let stored = defaults.string(forKey: fixedDayKey)
      .map { ($0, defaults.integer(forKey: fixedNKey)) }
    return PacingRules.fixedToday(stored: stored.map { (day: $0.0, n: $0.1) }, day: day,
                                  computed: computed)
  }

  private static func recompute(key: String, client: LocalCachingClient, store: CaptureStore,
                                now: Date, day: String, done: Int, limit: Int?, target: Int,
                                changed: @escaping () -> Void) {
    lock.lock()
    if running {
      lock.unlock()
      return
    }
    running = true
    lock.unlock()
    // The cache is read here, on the caller's queue, as the rest of the home screen reads it.
    let assignments = client.getNonExcludedAssignments()
    let stats = client.getAllReviewStatistics()
    let custody = custodySessions(store: store, now: now)
    queue.async {
      let state = inputs(assignments: assignments, stats: stats, results: store.pacingResults(),
                         now: now, custody: custody)
      // A thin log with no sink copy to fall back on: no line (LESSON-PACING.md §4).
      let pace = state.usable
        ? PacingRules.solve(state.input, apprenticeLimit: limit, reviewTarget: target, done: done)
        : PacingRules.Pace(n: nil, pApprentice: nil, pReviews: nil, binding: nil,
                           bindingDay: nil, days: lookAheadDays)
      DispatchQueue.main.async {
        lock.lock()
        cached = (key, pace, state.source, state.reviewsInWindow)
        running = false
        lock.unlock()
        record(pace: pace, day: day, done: done, limit: limit, target: target,
               source: state.source, reviewsInWindow: state.reviewsInWindow, store: store)
        PacingFallback.refresh(thin: state.reviewsInWindow < PacingRules.thinLogReviews)
        changed()
      }
    }
  }

  /// Stores the day's number when it is first fixed or goes down, with a `pacing` event.
  private static func record(pace: PacingRules.Pace, day: String, done: Int, limit: Int?,
                             target: Int, source: String, reviewsInWindow: Int,
                             store: CaptureStore) {
    guard let computed = pace.n else { return }
    let defaults = UserDefaults.standard
    let storedDay = defaults.string(forKey: fixedDayKey)
    let storedN = defaults.integer(forKey: fixedNKey)
    guard storedDay != day || computed < storedN else { return }
    defaults.set(day, forKey: fixedDayKey)
    defaults.set(computed, forKey: fixedNKey)
    store.append(PacingPayload(rulesVersion: PacingRules.rulesVersion, day: day, n: computed,
                               pApprentice: pace.pApprentice, pReviews: pace.pReviews,
                               binding: pace.binding, bindingDay: pace.bindingDay, done: done,
                               days: pace.days, apprenticeLimit: limit, reviewTarget: target,
                               reviewsInWindow: reviewsInWindow, ratesSource: source))
  }

  // MARK: - The state

  struct State {
    var input: PacingRules.Input
    var source: String
    var reviewsInWindow: Int
    /// False for a thin log with no sink copy: then there is no line.
    var usable: Bool
  }

  /// The forecast's input, built as practice-sink's `pacing.js` `pacingState` builds it, but from
  /// the phone's own cache: the items are every started, unburned, not-excluded assignment.
  static func inputs(assignments: [TKMAssignment], stats: [Int64: TKMReviewStatistic],
                     results: [CaptureStore.PacingResult], now: Date,
                     custody: (from: LeechRules.Millis?, sessions: [LeechRules.Millis]),
                     fallback: PacingRules.Rates? = PacingFallback.load(),
                     timeZone: TimeZone = .current) -> State {
    let nowMs = LeechRules.millis(now)
    var passed = [Int64: LeechRules.Millis]()
    for a in assignments where a.hasPassedAt {
      passed[a.subjectID] = LeechRules.millis(a.passedAtDate)
    }
    let leech = Set(stats.compactMap { id, s in
      (ReviewStacks.enhancedScore(s) ?? 0) >= PacingRules.leechScore ? id : nil
    })
    var last = [Int64: LeechRules.Millis]()
    var reviews = [PacingRules.Review]()
    var lessons = [LeechRules.Millis]()
    for r in results where r.at < nowMs {
      if r.isLesson {
        lessons.append(r.at)
      } else {
        reviews.append(PacingRules.Review(at: r.at, stageBefore: r.stageBefore,
                                          stageAfter: r.stageAfter,
                                          passedAt: passed[r.subjectId],
                                          leech: leech.contains(r.subjectId),
                                          dueBefore: last[r.subjectId]))
      }
      if let available = r.availableAt { last[r.subjectId] = available }
    }
    var rates = PacingRules.rates(now: nowMs, reviews: reviews, lessons: lessons)
    var source = "phone"
    let inWindow = rates.reviewsInWindow
    if rates.thin, let fallback = fallback {
      rates = fallback
      source = "sink"
    }
    let items = assignments.compactMap { a -> PacingRules.Item? in
      guard a.hasSrsStageNumber, a.isReviewStage, a.srsStageNumber >= 1, a.srsStageNumber <= 8
      else { return nil }
      return PacingRules.Item(stage: Int(a.srsStageNumber),
                              due: LeechRules.millis(a.availableAtDate),
                              group: PacingRules.group(passedAt: passed[a.subjectID],
                                                       leech: leech.contains(a.subjectID),
                                                       at: nowMs))
    }
    return State(input: PacingRules.Input(now: nowMs,
                                          nextMidnight: nextMidnight(now, timeZone: timeZone),
                                          days: lookAheadDays, items: items,
                                          rates: rates.rates, delays: rates.delays,
                                          lessonHourUTC: rates.lessonHourUTC,
                                          custodyFrom: custody.from, sessions: custody.sessions),
                 source: source, reviewsInWindow: inWindow,
                 usable: inWindow >= PacingRules.thinLogReviews || source == "sink")
  }

  static func nextMidnight(_ now: Date, timeZone: TimeZone = .current) -> LeechRules.Millis {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let start = calendar.startOfDay(for: now)
    return LeechRules.millis(calendar.date(byAdding: .day, value: 1, to: start)!)
  }

  /// Custody's part, once custody is on (11 January 2027, with Recovery on): from when expected
  /// entries count, and the custody sessions already known (each open plan's next).
  static func custodySessions(store: CaptureStore, now: Date)
    -> (from: LeechRules.Millis?, sessions: [LeechRules.Millis]) {
    guard CaptureSettings.recoveryOn else { return (nil, []) }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = .current
    let parts = HealthHold.custodyFrom.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3,
          let from = calendar.date(from: DateComponents(year: parts[0], month: parts[1],
                                                        day: parts[2])) else { return (nil, []) }
    let states = CustodyPlans.states(CustodyPlans.load(), store: store, now: now, fallenOn: true)
    let sessions = CustodyPlans.countChanges(states, now: now).sessions
      .map { LeechRules.millis($0.opensAt) }
    return (LeechRules.millis(from), sessions)
  }
}

/// FORK-ONLY. The sink's pacing rates (`GET /v1/pacing`), for a capture log with fewer than
/// `PacingRules.thinLogReviews` reviews in the window (D67, §5 of LESSON-PACING.md). Kept in
/// Application Support as the sink sent it, with its ETag, fetched at most once a run, only with
/// sending on and pacing on. Without it a thin log's own rates are used.
enum PacingFallback {
  static var fileURL: URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("capture/pacing.json")
  }

  private static let etagKey = "pacingFallbackETag"
  private static let lock = NSLock()
  private static var fetchedThisRun = false

  static func load(from url: URL? = fileURL) -> PacingRules.Rates? {
    guard let url = url, let data = try? Data(contentsOf: url) else { return nil }
    return parse(data)
  }

  /// `{version, computed_at, window_days, rates, delays, lesson_hour_utc, reviews_in_window}`;
  /// nil when it is not that, or is for another rules version.
  static func parse(_ data: Data) -> PacingRules.Rates? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          json["version"] as? String == PacingRules.rulesVersion,
          let rows = json["rates"] as? [String: [String: NSNumber]],
          let delays = json["delays"] as? [String: [[NSNumber]]],
          let apprentice = delays["apprentice"].flatMap(histogram),
          let guruUp = delays["guru_up"].flatMap(histogram) else { return nil }
    var rates = [Int: [String: Double]]()
    for (stage, row) in rows {
      guard let s = Int(stage) else { return nil }
      rates[s] = row.mapValues { $0.doubleValue }
    }
    guard (1 ... 8).allSatisfy({ s in
      PacingRules.groups.allSatisfy { rates[s]?[$0] != nil }
    }) else { return nil }
    return PacingRules.Rates(rates: rates,
                             delays: PacingRules.Delays(apprentice: apprentice, guruUp: guruUp),
                             lessonHourUTC: (json["lesson_hour_utc"] as? NSNumber)?.intValue,
                             reviewsInWindow: (json["reviews_in_window"] as? NSNumber)?
                               .intValue ?? 0)
  }

  static func histogram(_ pairs: [[NSNumber]]) -> PacingRules.Histogram? {
    let out = pairs.compactMap { p in p.count == 2 ? (p[0].intValue, p[1].doubleValue) : nil }
    return out.isEmpty || out.count != pairs.count ? nil : out
  }

  /// Asks the sink for its rates, once per run, with the ETag held. Silent on any failure.
  static func refresh(thin: Bool) {
    guard thin, LessonPacing.on else { return }
    lock.lock()
    if fetchedThisRun {
      lock.unlock()
      return
    }
    fetchedThisRun = true
    lock.unlock()
    guard CaptureSettings.pushEnabled, let token = PushToken.read(),
          let url = CapturePush.pacingURL(CaptureSettings.pushAddress),
          let target = fileURL else { return }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: 30)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if FileManager.default.fileExists(atPath: target.path),
       let etag = UserDefaults.standard.string(forKey: etagKey) {
      request.setValue(etag, forHTTPHeaderField: "If-None-Match")
    }
    let pinned = CertificatePin.session()
    pinned.session.dataTask(with: request) { data, response, _ in
      pinned.session.finishTasksAndInvalidate()
      guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data = data,
            parse(data) != nil else { return }
      try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
      var url = target
      guard (try? data.write(to: url, options: .atomic)) != nil else { return }
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? url.setResourceValues(values)
      UserDefaults.standard.set(http.value(forHTTPHeaderField: "Etag"), forKey: etagKey)
    }.resume()
  }
}

// MARK: - The Lessons card's words

extension LessonPacing.Card {
  /// The card's title: "LESSONS · 10", or "LESSONS" when none are ready (the headline says
  /// so).
  var caption: String { ready > 0 ? "LESSONS · \(ready)" : "LESSONS" }

  /// The big text: "6", "4", "Done", "Limit", "0".
  var big: String {
    switch headline {
    case .done: return "Done"
    case .limit: return "Limit"
    default: return "\(headline.number ?? ready)"
    }
  }

  /// The words beside it: "today", "remain", "75 / 75", "ready"; nil for Done.
  var detail: String? {
    switch headline {
    case .off: return "ready"
    case .today, .zero: return "today"
    case .remain: return "remain"
    case .done: return nil
    case .ready: return "ready"
    case let .limit(apprentice): return "\(apprentice) / \(apprenticeLimit ?? apprentice)"
    }
  }

  /// Whether Pick and Start show: not while the Apprentice limit holds lessons back.
  var showsButtons: Bool {
    if case .limit = headline { return false }
    return true
  }

  var buttonsEnabled: Bool { ready > 0 }

  /// Start is the strong button while lessons are recommended; quiet once today's are done, or
  /// none are recommended (lessons are still allowed: this is advice).
  var startProminent: Bool {
    switch headline {
    case .done, .zero: return false
    default: return true
    }
  }

  var accessibilityLabel: String {
    switch headline {
    case .off: return "Lessons: \(ready), ready"
    case let .today(n): return "Lessons: \(n) recommended today, \(ready) ready"
    case let .remain(n): return "Lessons: \(n) more recommended today, \(ready) ready"
    case .done: return "Lessons: today's recommended lessons done, \(ready) ready"
    case .zero: return "Lessons: no lessons recommended today, \(ready) ready"
    case .ready: return "Lessons: none ready"
    case let .limit(apprentice):
      return "Lessons paused by the Apprentice limit: \(apprentice) of " +
        "\(apprenticeLimit ?? apprentice) Apprentice items, \(ready) ready"
    }
  }
}
