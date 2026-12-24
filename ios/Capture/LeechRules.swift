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

import CryptoKit
import Foundation

// FORK-ONLY. The leech rules the phone and the sink share (japanese-apps
// docs/CUSTODY-STACKS-QUESTIONS.md, settled 2026-12-04 as D55 to D65, build step F1; the
// specification is practice-sink's docs/specifications/LEECH-RULES.md).
//
// The phone decides these things itself, offline, so that its review stacks, reinforcement and
// custody work with no sink (D54). The other copy is practice-sink's src/leechrules.js, which
// recomputes every decision the phone reports and logs a disagreement. Both copies are held to the
// hand-written vectors in practice-sink's test/fixtures/leech-rules.json (here a byte-identical
// copy,
// Tests/Fixtures/leech-rules.json, run by LeechRulesTest). This file is a line-for-line port of the
// JS: change a rule or a parameter only as a new `rulesVersion`, on both sides, with new vectors.
// The phone never retunes itself.
//
// What is here:
//   - where a missed review lands (WaniKani's rule);
//   - the trough: the failures of a passed item fallen to Guru 1 or below, counted until it passes
//     Guru 1 again;
//   - the reinforcement window, on the sliding scale;
//   - D26's first-failure holdout: a pinned hash of the item and the UTC day of the miss;
//   - the custody trigger (D25) and custody's clock and lapse;
//   - which track a missed review starts: custody's trigger first, then D26's first failure (D62);
//   - which review stack an item is in: Reviews, Fallen or Leeches (D64), with the leech rule's
//     sticky membership (D57).
// What is not: the custody coin flip and its clusters, which only the sink makes while the custody
// test runs (D24, D35, D54).
//
// Instants. The JS works in whole epoch milliseconds (`Date.parse`, `toISOString`), so this file
// does too: `Millis`, with `parseInstant` and `isoString` matching the JS on the ISO forms the
// capture writes (`2026-11-20T09:00:00.000Z`). The `Date` overloads take an instant as the capture
// line records it (`CaptureJSON.wholeMilliseconds`), so the phone decides on the very instant the
// sink will read back.
//
// Nothing calls this yet: F1 adds the rules and their tests only, with no change on the phone.
enum LeechRules {
  static let rulesVersion = "leech_rules_v1"

  /// SRS stages: Apprentice 1-4, Guru 1 = 5, Guru 2 = 6, Master 7, Enlightened 8, Burned 9.
  static let guru1 = 5
  static let burned = 9

  /// Whole milliseconds since 1970-01-01T00:00:00Z, like a JS time value.
  typealias Millis = Int64

  private static let hour: Millis = 3_600_000
  private static let day: Millis = 24 * hour

  // MARK: - Landing

  /// Where a missed review leaves the item (WaniKani's "SRS stages"): stage − ceil(wrong ÷ 2) ×
  /// (2 at Guru or above, else 1), never below 1. `wrong` counts the wrong answers in the review
  /// across both halves (at least 1 for a miss); no wrong answers, no move.
  static func landingStage(stageBefore: Int, wrong: Int) -> Int {
    if wrong == 0 { return stageBefore }
    // Math.ceil on the real quotient, so a (nonsensical) negative count rounds as the JS does.
    let halves = Int((Double(wrong) / 2).rounded(.up))
    let step = halves * (stageBefore >= guru1 ? 2 : 1)
    return max(1, stageBefore - step)
  }

  // MARK: - The trough

  struct TroughState: Equatable {
    var inTrough = false
    var failures = 0
  }

  /// One review of an item, as WaniKani recorded it.
  struct Review: Equatable {
    /// Whether the item had passed (reached Guru 1) before this review.
    let passed: Bool
    let stageBefore: Int
    let stageAfter: Int
    let correct: Bool
  }

  struct TroughStep: Equatable {
    let state: TroughState
    /// nil, or the failure's number in the trough (1 = the fall, D26's first failure; 2 = ...).
    let failure: Int?
  }

  /// One review folded into the item's trough state (start: `TroughState()`).
  ///
  /// A passed item's failed review that leaves it at Guru 1 or below is a failure in the trough;
  /// the first one is the fall. The item leaves the trough when a review at Guru 1 passes. Only
  /// passed items have a trough: an unpassed item's state never changes.
  static func troughStep(_ state: TroughState?, _ review: Review) -> TroughStep {
    let s = state ?? TroughState()
    if !review.passed { return TroughStep(state: s, failure: nil) }
    if !review.correct, review.stageAfter <= guru1 {
      let failures = s.inTrough ? s.failures + 1 : 1
      return TroughStep(state: TroughState(inTrough: true, failures: failures), failure: failures)
    }
    if review.correct, s.inTrough, review.stageBefore == guru1 {
      return TroughStep(state: TroughState(inTrough: false, failures: 0), failure: nil)
    }
    return TroughStep(state: s, failure: nil)
  }

  // MARK: - The reinforcement window

  /// The sliding scale (LEECH-CUSTODY §2d, David 2026-10-08): the gap from the miss to the
  /// reinforcement as a share r of the time left before WaniKani's next review, by the stage the
  /// miss landed at. A written-down parameter, not a finding: every reinforcement logs its real
  /// gap.
  static let windowShare: [Int: Double] = [1: 0.40, 2: 0.37, 3: 0.33, 4: 0.30, 5: 0.25, 6: 0.20]
  /// The window stays open until this many times its opening offset.
  static let windowClose = 1.5

  struct Window: Equatable {
    let share: Double
    let opensAt: Millis
    let closesAt: Millis
  }

  /// The reinforcement window for a miss at `missAt` that landed at `landed`, WaniKani's next
  /// review being at `nextReviewAt`. Opens T·r/(1 + r) after the miss, T being the time to the
  /// next review; closes at 1.5× that; both rounded to the millisecond as JS `Math.round` does.
  /// nil when the stage has no share or the next review is not after the miss.
  static func reinforcementWindow(missAt: Millis, nextReviewAt: Millis, landed: Int) -> Window? {
    guard let share = windowShare[landed] else { return nil }
    let miss = Double(missAt)
    let span = Double(nextReviewAt) - miss
    guard span > 0 else { return nil }
    // The JS's own order of operations, in doubles: (span × share) / (1 + share).
    let offset = (span * share) / (1 + share)
    return Window(share: share,
                  opensAt: jsRound(miss + offset),
                  closesAt: jsRound(miss + windowClose * offset))
  }

  /// The same, on ISO instants as the JS takes them; nil also when either does not parse (where
  /// `Date.parse` gives NaN and the JS returns null).
  static func reinforcementWindow(missAt: String, nextReviewAt: String, landed: Int) -> Window? {
    guard windowShare[landed] != nil,
          let miss = parseInstant(missAt), let next = parseInstant(nextReviewAt) else { return nil }
    return reinforcementWindow(missAt: miss, nextReviewAt: next, landed: landed)
  }

  static func reinforcementWindow(missAt: Date, nextReviewAt: Date, landed: Int) -> Window? {
    reinforcementWindow(missAt: millis(missAt), nextReviewAt: millis(nextReviewAt), landed: landed)
  }

  // MARK: - D26: the first-failure holdout

  /// Pinned 2026-12-04, before any assignment was made. Never change it within `rulesVersion`.
  static let holdoutSalt = "d26-first-failure-holdout-v1-acc0489bcf035fe4"

  enum Arm: String, Equatable {
    case reinforce
    case none
  }

  struct Holdout: Equatable {
    /// The UTC calendar date of the miss, `YYYY-MM-DD`.
    let day: String
    let byte: UInt8
    let arm: Arm
  }

  /// D26's arm for a first failure in the trough: SHA-256 of `salt|subject_id|day`, the day being
  /// the UTC calendar date of the miss; the first byte under 128 gives reinforcement, else none.
  static func holdoutArm(subjectId: Int, missAt: Millis) -> Holdout {
    let day = String(isoString(missAt).prefix(10))
    let digest = SHA256.hash(data: Data("\(holdoutSalt)|\(subjectId)|\(day)".utf8))
    let byte = Array(digest)[0]
    return Holdout(day: day, byte: byte, arm: byte < 128 ? .reinforce : .none)
  }

  /// nil when `missAt` does not parse (the JS throws a RangeError there).
  static func holdoutArm(subjectId: Int, missAt: String) -> Holdout? {
    parseInstant(missAt).map { holdoutArm(subjectId: subjectId, missAt: $0) }
  }

  static func holdoutArm(subjectId: Int, missAt: Date) -> Holdout {
    holdoutArm(subjectId: subjectId, missAt: millis(missAt))
  }

  // MARK: - Custody

  /// D25's trigger: an ordinary review of a passed item that fails and leaves it at Apprentice 1
  /// or 2. Entry itself (once per item, after binding, before entry closes) is the sink's to decide
  /// while the test runs; this is only whether the review meets the trigger.
  static func custodyTrigger(passed: Bool, correct: Bool, stageAfter: Int) -> Bool {
    passed && !correct && stageAfter <= 2
  }

  static func custodyTrigger(_ review: Review) -> Bool {
    custodyTrigger(passed: review.passed, correct: review.correct, stageAfter: review.stageAfter)
  }

  /// CUSTODY-RELEASE-TEST §4: three sessions at least 2 days apart, release 2 days after the
  /// third; lapse after 14 idle session days (D35 A5).
  enum Custody {
    static let sessions = 3
    static let minGapDays = 2
    static let releaseAfterDays = 2
    static let lapseSessionDays = 14
  }

  struct CustodyClock: Equatable {
    /// When the next session opens; nil once three are done.
    let nextSessionFrom: Millis?
    /// Set once three are done.
    let releaseAt: Millis?
  }

  /// Custody's clock for one entered item, `sessions` being the instants of the sessions worked
  /// so far, in order. The first session is open from entry; each later one from 2 days after the
  /// one before; release 2 days after the third.
  static func custodyClock(enteredAt: Millis, sessions: [Millis] = []) -> CustodyClock {
    let done = sessions.count
    if done >= Custody.sessions {
      let last = sessions[Custody.sessions - 1]
      return CustodyClock(nextSessionFrom: nil,
                          releaseAt: last + Millis(Custody.releaseAfterDays) * day)
    }
    let from = done == 0 ? enteredAt : sessions[done - 1] + Millis(Custody.minGapDays) * day
    return CustodyClock(nextSessionFrom: from, releaseAt: nil)
  }

  /// On ISO instants; nil when an instant the clock needs does not parse (where the JS throws).
  static func custodyClock(enteredAt: String, sessions: [String] = []) -> CustodyClock? {
    let done = sessions.count
    if done >= Custody.sessions {
      guard let last = parseInstant(sessions[Custody.sessions - 1]) else { return nil }
      return CustodyClock(nextSessionFrom: nil,
                          releaseAt: last + Millis(Custody.releaseAfterDays) * day)
    }
    if done == 0 {
      return parseInstant(enteredAt).map { CustodyClock(nextSessionFrom: $0, releaseAt: nil) }
    }
    guard let previous = parseInstant(sessions[done - 1]) else { return nil }
    return CustodyClock(nextSessionFrom: previous + Millis(Custody.minGapDays) * day,
                        releaseAt: nil)
  }

  static func custodyClock(enteredAt: Date, sessions: [Date] = []) -> CustodyClock {
    custodyClock(enteredAt: millis(enteredAt), sessions: sessions.map(millis))
  }

  struct CustodyLapse: Equatable {
    let idleSessionDays: Int
    let lapsed: Bool
  }

  /// Whether custody has lapsed (D35, A5): 14 days that had a review session in the fork, after the
  /// last day anything was worked on the item (or its entry day), with nothing worked.
  ///
  /// `lastWorkedDay`: the local day (`YYYY-MM-DD`) of entry or of the last session.
  /// `sessionDays`: the local days that had a review session, any order, repeats allowed.
  /// Days compare as strings, as in the JS: fine for `YYYY-MM-DD`.
  static func custodyLapse(lastWorkedDay: String, sessionDays: [String] = []) -> CustodyLapse {
    let idle = Set(sessionDays.filter { utf16Greater($0, lastWorkedDay) }).count
    return CustodyLapse(idleSessionDays: idle, lapsed: idle >= Custody.lapseSessionDays)
  }

  // MARK: - Which track a miss starts

  enum Track: String, Equatable {
    case custody
    case firstFailure = "first_failure"
    case laterFailure = "later_failure"
  }

  struct MissTrack: Equatable {
    let state: TroughState
    let failure: Int?
    let track: Track?
  }

  /// The precedence between custody and D26 (D62): a review that meets the custody trigger is
  /// never also a D26 first failure, whatever its arm and whether or not the sink enters it.
  /// Otherwise the trough's failure number decides: 1 is D26's first failure (hashed), 2 or more a
  /// later failure (the second rung). Correct reviews and unpassed items start nothing.
  static func missTrack(_ state: TroughState?, _ review: Review) -> MissTrack {
    let step = troughStep(state, review)
    var track: Track?
    if custodyTrigger(review) {
      track = .custody
    } else if step.failure == 1 {
      track = .firstFailure
    } else if let failure = step.failure, failure >= 2 {
      track = .laterFailure
    }
    return MissTrack(state: step.state, failure: step.failure, track: track)
  }

  // MARK: - The review stacks

  enum Stack: String, CaseIterable, Equatable {
    case reviews
    case fallen
    case leeches
  }

  /// The leech threshold the shared rule is written for: an enhanced score of 1 or more. The
  /// shared vectors hold this value, and so must every caller but one: only the Leeches stack's
  /// membership may pass another (`CaptureSettings.leechThreshold`, locked at 1.0 for now).
  /// Master-month practice, when it is built, uses this fixed value and never that setting.
  static let sharedLeechThreshold = 1.0

  /// The leech rule (LEECH-STREAM §3; D57): enhanced score 1 or more, passed, not burned, decided
  /// when the item reaches Guru 1 and kept until it burns or falls below Guru 1. One review folded
  /// into membership; `enhanced` is the enhanced score after the review, nil when there is none.
  /// `threshold` is for the Leeches stack only (see `sharedLeechThreshold`).
  static func leechStep(member: Bool, stageBefore: Int, stageAfter: Int,
                        enhanced: Double?, threshold: Double = sharedLeechThreshold) -> Bool {
    if stageAfter < guru1 || stageAfter >= burned { return false }
    if stageBefore < guru1, stageAfter >= guru1 {
      guard let enhanced else { return false }
      return enhanced >= threshold
    }
    return member
  }

  /// Membership for an item already at Guru 1 or above when the Leeches stack is first switched on.
  /// `threshold` is for the Leeches stack only (see `sharedLeechThreshold`).
  static func leechSeed(stage: Int, passed: Bool, enhanced: Double?,
                        threshold: Double = sharedLeechThreshold) -> Bool {
    guard passed, stage >= guru1, stage < burned, let enhanced else { return false }
    return enhanced >= threshold
  }

  /// Which stack shows an item's due review. Fallen: a passed item back at Apprentice (1 to 4).
  /// Each stack is a switch, and off means the review stays in Reviews, so with every switch off
  /// the app has its one queue.
  static func stackOf(passed: Bool, stage: Int, leechMember: Bool, fallenOn: Bool,
                      leechesOn: Bool) -> Stack {
    if fallenOn, passed, stage >= 1, stage < guru1 { return .fallen }
    if leechesOn, leechMember, stage >= guru1, stage < burned { return .leeches }
    return .reviews
  }

  // MARK: - Instants, as the JS reads and writes them

  /// The instant as the capture line records it: what the sink will recompute from.
  static func millis(_ date: Date) -> Millis {
    Millis((CaptureJSON.wholeMilliseconds(date) * 1000).rounded())
  }

  static func date(_ millis: Millis) -> Date {
    Date(timeIntervalSince1970: Double(millis) / 1000)
  }

  /// JS `Math.round`: the nearest integer, a half going up (towards +∞).
  static func jsRound(_ x: Double) -> Millis {
    let floor = x.rounded(.down)
    return Millis(x - floor >= 0.5 ? floor + 1 : floor)
  }

  /// JS `Date.prototype.toISOString`: `YYYY-MM-DDTHH:mm:ss.sssZ`, UTC, with the expanded
  /// `±YYYYYY` year outside 0 to 9999.
  static func isoString(_ millis: Millis) -> String {
    var days = millis / day
    var rest = millis % day
    if rest < 0 {
      rest += day
      days -= 1
    }
    let (y, m, d) = civil(fromDays: days)
    let year: String
    if (0 ... 9999).contains(y) {
      year = pad(y, 4)
    } else {
      year = (y < 0 ? "-" : "+") + pad(abs(y), 6)
    }
    let h = rest / hour, mi = rest % hour / 60000, s = rest % 60000 / 1000, ms = rest % 1000
    return "\(year)-\(pad(m, 2))-\(pad(d, 2))T\(pad(h, 2)):\(pad(mi, 2)):\(pad(s, 2)).\(pad(ms, 3))Z"
  }

  /// JS `Date.parse` (V8) on the ISO date-time format with an offset (`Z` or `±HH:mm`) and on the
  /// date-only forms (UTC), seconds and the fraction optional, the fraction cut to milliseconds,
  /// with V8's leniencies: a lower-case `t` or `z`, an offset without its colon, and any day up to
  /// 31 rolling into the next month (`2026-02-30` is 2 March). A date-time with no offset (local
  /// time in JS) and anything else gives nil: the capture never writes them.
  static func parseInstant(_ text: String) -> Millis? {
    var s = Substring(text)

    func digits(_ n: Int) -> Int64? {
      guard s.count >= n else { return nil }
      let head = s.prefix(n)
      guard head.allSatisfy({ $0.isASCII && $0.isNumber }), let v = Int64(head) else { return nil }
      s = s.dropFirst(n)
      return v
    }
    func take(_ c: Character) -> Bool {
      guard s.first == c else { return false }
      s = s.dropFirst()
      return true
    }

    var year: Int64
    if s.first == "+" || s.first == "-" {
      let negative = s.first == "-"
      s = s.dropFirst()
      guard let y = digits(6), !(negative && y == 0) else { return nil }
      year = negative ? -y : y
    } else {
      guard let y = digits(4) else { return nil }
      year = y
    }
    var month: Int64 = 1, dayOfMonth: Int64 = 1
    if take("-") {
      guard let m = digits(2) else { return nil }
      month = m
      if take("-") {
        guard let d = digits(2) else { return nil }
        dayOfMonth = d
      }
    }
    var h: Int64 = 0, mi: Int64 = 0, sec: Int64 = 0, ms: Int64 = 0
    var offset: Int64 = 0
    if take("T") || take("t") {
      guard let hh = digits(2), take(":"), let mm = digits(2) else { return nil }
      h = hh
      mi = mm
      if take(":") {
        guard let ss = digits(2) else { return nil }
        sec = ss
        if take(".") {
          let fraction = s.prefix { $0.isASCII && $0.isNumber }
          guard !fraction.isEmpty else { return nil }
          s = s.dropFirst(fraction.count)
          ms = Int64(String(fraction.prefix(3)).padding(toLength: 3, withPad: "0", startingAt: 0))!
        }
      }
      if take("Z") || take("z") {
        offset = 0
      } else if s.first == "+" || s.first == "-" {
        let sign: Int64 = s.first == "-" ? -1 : 1
        s = s.dropFirst()
        guard let oh = digits(2) else { return nil }
        _ = take(":")
        guard let om = digits(2), oh <= 23, om <= 59 else {
          return nil
        }
        offset = sign * (oh * hour + om * 60000)
      } else {
        return nil
      }
    }
    guard s.isEmpty, (1 ... 12).contains(month), (1 ... 31).contains(dayOfMonth), sec <= 59,
          mi <= 59,
          h <= 23 || (h == 24 && mi == 0 && sec == 0 && ms == 0) else { return nil }
    let days = days(fromCivil: year, month, dayOfMonth)
    return days * day + h * hour + mi * 60000 + sec * 1000 + ms - offset
  }

  // MARK: - Private helpers

  /// JS string `>`: UTF-16 code unit order.
  private static func utf16Greater(_ a: String, _ b: String) -> Bool {
    b.utf16.lexicographicallyPrecedes(a.utf16)
  }

  private static func pad<T: BinaryInteger>(_ n: T, _ width: Int) -> String {
    let s = String(n)
    return s.count >= width ? s : String(repeating: "0", count: width - s.count) + s
  }

  /// Days since 1970-01-01 for a proleptic Gregorian date (Howard Hinnant's `days_from_civil`).
  private static func days(fromCivil y0: Int64, _ m: Int64, _ d: Int64) -> Int64 {
    let y = m <= 2 ? y0 - 1 : y0
    let era = (y >= 0 ? y : y - 399) / 400
    let yoe = y - era * 400
    let doy = (153 * (m > 2 ? m - 3 : m + 9) + 2) / 5 + d - 1
    let doe = yoe * 365 + yoe / 4 - yoe / 100 + doy
    return era * 146_097 + doe - 719_468
  }

  /// The proleptic Gregorian date of a day count since 1970-01-01 (`civil_from_days`).
  private static func civil(fromDays z0: Int64) -> (Int64, Int64, Int64) {
    let z = z0 + 719_468
    let era = (z >= 0 ? z : z - 146_096) / 146_097
    let doe = z - era * 146_097
    let yoe = (doe - doe / 1460 + doe / 36524 - doe / 146_096) / 365
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100)
    let mp = (5 * doy + 2) / 153
    let d = doy - (153 * mp + 2) / 5 + 1
    let m = mp < 10 ? mp + 3 : mp - 9
    return (yoe + era * 400 + (m <= 2 ? 1 : 0), m, d)
  }
}
