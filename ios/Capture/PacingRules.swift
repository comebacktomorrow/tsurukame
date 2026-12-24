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

// FORK-ONLY. The pacing rules the phone and the sink share: how many lessons to recommend today
// (japanese-apps docs/LESSON-PACING.md, D67; the specification is practice-sink's
// docs/specifications/PACING-RULES.md).
//
// The phone works the day's number out itself, offline, from its own capture log (D54). The other
// copy is practice-sink's src/pacingrules.js, which serves its rates to a phone whose log is thin
// (`GET /v1/pacing`) and recomputes the number the phone showed (`sink pacing`). Both copies are
// held to the hand-written vectors in practice-sink's test/fixtures/pacing-rules.json (here a
// byte-identical copy, Tests/Fixtures/pacing-rules.json, run by PacingRulesTest). This file is a
// line-for-line port of the JS: change a rule or a constant only as a new `rulesVersion`, on both
// sides, with new vectors. The look-ahead and the two limits are inputs, so changing them needs
// no new version.
enum PacingRules {
  static let rulesVersion = "pacing_rules_v1"

  typealias Millis = Int64
  static let hour: Millis = 3_600_000
  static let day: Millis = 24 * hour

  /// Hours to the next review, by the stage an item moves to (stages 1 to 8).
  static let intervalHours: [Int: Int] = [1: 4, 2: 8, 3: 23, 4: 47, 5: 167, 6: 335, 7: 719,
                                          8: 2879]
  static let groups = ["new", "leech", "other"]
  static let ratesWindowDays = 90
  static let pseudoReviews = 4.0
  static let delayCapHours = 504
  static let thinLogReviews = 300
  static let leechScore = 1.0
  static let defaultDays = 84
  static let reviewAverageDays = 7
  static let custodyShare = 0.5
  static let custodySessionHours = [0, 48, 96]

  private static let guru1 = 5
  private static let burned = 9

  /// Where a missed review lands in the forecast: down 1 below Guru 1, down 2 from Guru 1 up.
  static func missStage(_ stage: Int) -> Int {
    max(1, stage - (stage >= guru1 ? 2 : 1))
  }

  /// The group of an item at `at`: new until it has passed, then leech if its enhanced score now
  /// is at the threshold or more, else other.
  static func group(passedAt: Millis?, leech: Bool, at: Millis) -> String {
    guard let passedAt = passedAt, passedAt <= at else { return "new" }
    return leech ? "leech" : "other"
  }

  // MARK: - The rates

  struct Review: Equatable {
    var at: Millis
    var stageBefore: Int?
    var stageAfter: Int
    var passedAt: Millis?
    /// Whether the item is a leech now (PACING-RULES §2).
    var leech: Bool
    /// The item's due time before this review, if known.
    var dueBefore: Millis?
  }

  /// `[hours, share]` pairs, in bin order, shares summing to 1.
  typealias Histogram = [(Int, Double)]

  struct Delays {
    var apprentice: Histogram
    var guruUp: Histogram
  }

  struct Rates {
    /// Pass rate by stage (1 to 8) and group.
    var rates: [Int: [String: Double]]
    var delays: Delays
    var lessonHourUTC: Int?
    var reviewsInWindow: Int
    var thin: Bool { reviewsInWindow < PacingRules.thinLogReviews }
  }

  private static func histogram(_ bins: [Int]) -> Histogram {
    var counts = [Int: Int]()
    for b in bins { counts[b, default: 0] += 1 }
    let n = Double(bins.count)
    return counts.keys.sorted().map { ($0, Double(counts[$0]!) / n) }
  }

  static func utcHour(_ t: Millis) -> Int {
    Int(((t / hour) % 24 + 24) % 24)
  }

  /// The rates the forecast runs on, from the learner's own reviews and lesson starts.
  static func rates(now: Millis, reviews: [Review], lessons: [Millis]) -> Rates {
    let from = now - Millis(ratesWindowDays) * day
    var all = [Int: (Int, Int)]()
    var byGroup = [Int: [String: (Int, Int)]]()
    var apprenticeBins = [Int]()
    var guruBins = [Int]()
    var inWindow = 0
    for r in reviews {
      guard r.at >= from, r.at < now, let before = r.stageBefore, before >= 1, before <= 8
      else { continue }
      inWindow += 1
      let pass = r.stageAfter > before ? 1 : 0
      let g = group(passedAt: r.passedAt, leech: r.leech, at: r.at)
      let a = all[before] ?? (0, 0)
      all[before] = (a.0 + pass, a.1 + 1)
      let t = byGroup[before]?[g] ?? (0, 0)
      byGroup[before, default: [:]][g] = (t.0 + pass, t.1 + 1)
      if let due = r.dueBefore {
        let hours = Double(max(0, r.at - due)) / Double(hour)
        let bin = min(delayCapHours, Int(floor(hours + 0.5)))
        if before <= 4 { apprenticeBins.append(bin) } else { guruBins.append(bin) }
      }
    }
    var rates = [Int: [String: Double]]()
    for s in 1 ... 8 {
      let a = all[s] ?? (0, 0)
      let pooled = Double(a.0 + 1) / Double(a.1 + 2)
      var row = [String: Double]()
      for g in groups {
        let t = byGroup[s]?[g] ?? (0, 0)
        row[g] = (Double(t.0) + pseudoReviews * pooled) / (Double(t.1) + pseudoReviews)
      }
      rates[s] = row
    }
    var apprentice = histogram(apprenticeBins)
    var guruUp = histogram(guruBins)
    if apprentice.isEmpty { apprentice = guruUp }
    if guruUp.isEmpty { guruUp = apprentice }
    if apprentice.isEmpty {
      apprentice = [(0, 1)]
      guruUp = [(0, 1)]
    }
    let hours = lessons.filter { $0 >= from && $0 < now }.map(utcHour).sorted()
    return Rates(rates: rates, delays: Delays(apprentice: apprentice, guruUp: guruUp),
                 lessonHourUTC: hours.isEmpty ? nil : hours[(hours.count - 1) / 2],
                 reviewsInWindow: inWindow)
  }

  // MARK: - The forecast

  struct Item: Equatable {
    var stage: Int
    var due: Millis
    var group: String
  }

  struct Input {
    var now: Millis
    /// The learner's next local midnight.
    var nextMidnight: Millis
    var days: Int = PacingRules.defaultDays
    var items: [Item] = []
    var lessonsNow: Double = 0
    var lessonsPerDay: Double = 0
    var rates: [Int: [String: Double]]
    var delays: Delays
    var lessonHourUTC: Int?
    /// From when custody's expected sessions count (nil while custody is off).
    var custodyFrom: Millis?
    /// Custody sessions already scheduled.
    var sessions: [Millis] = []
  }

  struct Forecast: Equatable {
    /// Expected Apprentice at the end of days 0 (the rest of today) to `days`.
    var apprentice: [Double]
    /// Expected reviews done in each of those days.
    var reviews: [Double]
  }

  static func forecast(_ input: Input) -> Forecast {
    let now = input.now
    let midnight = input.nextMidnight
    let days = input.days
    let h0 = now / hour
    func dayOf(_ h: Millis) -> Int {
      h * hour < midnight ? 0 : Int((h * hour - midnight) / day) + 1
    }
    let end = midnight + Millis(days) * day
    let endHour = (end + hour - 1) / hour
    let span = Int(endHour - h0)
    // Expected mass due, by stage and group, hour by hour from h0. Mass due after the look-ahead
    // is dropped: it can no longer change anything the forecast reports.
    // One flat array, row (stage × groups + group), for speed.
    var queue = [Double](repeating: 0, count: 9 * groups.count * span)
    func row(_ stage: Int, _ g: Int) -> Int { (stage * groups.count + g) * span }
    func place(_ h: Millis, _ stage: Int, _ g: Int, _ mass: Double, _ withInterval: Bool) {
      if mass == 0 { return }
      let hist = stage <= 4 ? input.delays.apprentice : input.delays.guruUp
      let base = Int(h - h0) + (withInterval ? intervalHours[stage]! : 0)
      let start = row(stage, g)
      for (k, p) in hist {
        let at = base + k
        if at >= span { break }
        queue[start + at] += mass * p
      }
    }
    let newIndex = 0
    let otherIndex = 2
    func groupIndex(_ g: String) -> Int { groups.firstIndex(of: g) ?? otherIndex }

    var apprentice = [Double](repeating: 0, count: days + 1)
    var reviews = [Double](repeating: 0, count: days + 1)
    var a = 0.0
    for it in input.items {
      place(max(it.due / hour, h0), it.stage, groupIndex(it.group),
            1, false)
      if it.stage <= 4 { a += 1 }
    }
    var lessonsAt = [Millis: Double]()
    if input.lessonsNow != 0 { lessonsAt[h0, default: 0] += input.lessonsNow }
    let lessonHour = input.lessonHourUTC ?? utcHour(now)
    if input.lessonsPerDay != 0, days >= 1 {
      for d in 1 ... days {
        var h = (midnight + Millis(d - 1) * day + hour - 1) / hour
        while Int((h % 24 + 24) % 24) != lessonHour { h += 1 }
        lessonsAt[h, default: 0] += input.lessonsPerDay
      }
    }
    for (h, n) in lessonsAt { place(h, 1, newIndex, n, true) }
    for t in input.sessions {
      let h = max(t / hour, h0)
      if h * hour < end { reviews[dayOf(h)] += 1 }
    }

    for i in 0 ..< span {
      let h = h0 + Millis(i)
      a += lessonsAt[h] ?? 0
      let di = dayOf(h)
      for stage in 1 ... 8 {
        for g in 0 ..< groups.count {
          let m = queue[row(stage, g) + i]
          if m == 0 { continue }
          let p = input.rates[stage]?[groups[g]] ?? 0
          reviews[di] += m
          let up = stage + 1
          if stage == 4 { a -= m * p }
          if up <
            burned { place(h, up, up == guru1 && g == newIndex ? otherIndex : g, m * p, true) }
          let down = missStage(stage)
          if stage >= guru1, down <= 4 { a += m * (1 - p) }
          place(h, down, g, m * (1 - p), true)
          if let from = input.custodyFrom, h * hour >= from, stage == 3, g != newIndex {
            let entries = custodyShare * m * (1 - p)
            for off in custodySessionHours where (h + Millis(off)) * hour < end {
              reviews[dayOf(h + Millis(off))] += entries
            }
          }
        }
      }
      if i == span - 1 || dayOf(h + 1) != di { apprentice[di] = a }
    }
    return Forecast(apprentice: apprentice, reviews: reviews)
  }

  // MARK: - The pace

  struct Pace: Equatable {
    /// Lessons recommended today; nil when both limits are off.
    var n: Int?
    var pApprentice: Int?
    var pReviews: Int?
    /// `apprentice` or `reviews`: the limit that gave the smaller pace.
    var binding: String?
    var bindingDay: Int?
    var days: Int
  }

  private static func bound(_ limit: Double?, _ base: [Double], _ today: [Double],
                            _ later: [Double], _ done: Double, from: Int) -> (Double, Int)? {
    guard let limit = limit else { return nil }
    var best: (Double, Int)?
    for i in from ..< base.count {
      let c = today[i] + later[i]
      if c <= 0 { continue }
      let v = (limit - base[i] + done * today[i]) / c
      if best == nil || v < best!.0 { best = (v, i) }
    }
    return best
  }

  private static func weekly(_ xs: [Double]) -> [Double] {
    let w = reviewAverageDays
    return xs.indices.map { i in
      i < w ? 0 : xs[(i - w + 1) ... i].reduce(0, +) / Double(w)
    }
  }

  /// The day's pace: the largest steady number of lessons a day that keeps expected Apprentice at
  /// or under `apprenticeLimit` at every day's end, and the 7-day average of expected reviews at
  /// or under `reviewTarget`, over the look-ahead. `done` lessons already started today are in
  /// the items. A limit that is nil is off.
  static func solve(_ input: Input, apprenticeLimit: Int?, reviewTarget: Int?,
                    done: Int) -> Pace {
    guard apprenticeLimit != nil || reviewTarget != nil else {
      return Pace(n: nil, pApprentice: nil, pReviews: nil, binding: nil, bindingDay: nil,
                  days: input.days)
    }
    var common = input
    common.lessonsNow = 0
    common.lessonsPerDay = 0
    let base = forecast(common)
    // Custody's expected sessions grow with the lessons too, so the unit runs keep custodyFrom;
    // the sessions already scheduled are the base's alone.
    var unit = common
    unit.items = []
    unit.sessions = []
    var todayInput = unit
    todayInput.lessonsNow = 1
    var laterInput = unit
    laterInput.lessonsPerDay = 1
    let today = forecast(todayInput)
    let later = forecast(laterInput)
    let d = Double(done)
    let ba = bound(apprenticeLimit.map(Double.init), base.apprentice, today.apprentice,
                   later.apprentice, d, from: 0)
    let br = bound(reviewTarget.map(Double.init), weekly(base.reviews), weekly(today.reviews),
                   weekly(later.reviews), d, from: reviewAverageDays)
    func fl(_ b: (Double, Int)?) -> Int? { b.map { Int(floor($0.0 + 1e-9)) } }
    let pa = fl(ba)
    let pr = fl(br)
    var binding: String?
    var bindingDay: Int?
    if let ba = ba, br == nil || ba.0 <= br!.0 {
      binding = "apprentice"
      bindingDay = ba.1
    } else if let br = br {
      binding = "reviews"
      bindingDay = br.1
    }
    let ps = [pa, pr].compactMap { $0 }
    return Pace(n: ps.isEmpty ? nil : max(0, ps.min()!), pApprentice: pa, pReviews: pr,
                binding: binding, bindingDay: bindingDay, days: input.days)
  }

  /// The day's number holds still: the day's first, replaced only by a lower one until midnight.
  static func fixedToday(stored: (day: String, n: Int)?, day: String, computed: Int?) -> Int? {
    guard let computed = computed else { return nil }
    if let stored = stored, stored.day == day { return min(stored.n, computed) }
    return computed
  }

  // MARK: - The headline

  enum Headline: Equatable {
    /// No pace: the card as it was.
    case off
    /// "Limit 75 / 75".
    case limit(apprentice: Int)
    /// "0 ready": nothing unlocked.
    case ready
    /// "0 today": none recommended.
    case zero
    /// "6 today".
    case today(Int)
    /// "Done".
    case done
    /// "4 remain".
    case remain(Int)

    var kind: String {
      switch self {
      case .off: return "off"
      case .limit: return "limit"
      case .ready: return "ready"
      case .zero: return "zero"
      case .today: return "today"
      case .done: return "done"
      case .remain: return "remain"
      }
    }

    var number: Int? {
      switch self {
      case let .limit(apprentice): return apprentice
      case .ready, .zero: return 0
      case let .today(n), let .remain(n): return n
      case .off, .done: return nil
      }
    }
  }

  static func headline(n: Int?, done: Int, unlocked: Int, apprentice: Int,
                       apprenticeLimit: Int?) -> Headline {
    guard let n = n else { return .off }
    if let limit = apprenticeLimit, apprentice >= limit { return .limit(apprentice: apprentice) }
    if unlocked == 0 { return .ready }
    if done == 0, n == 0 { return .zero }
    if done == 0 { return .today(min(n, unlocked)) }
    if n - done <= 0 { return .done }
    return .remain(min(n - done, unlocked))
  }
}
