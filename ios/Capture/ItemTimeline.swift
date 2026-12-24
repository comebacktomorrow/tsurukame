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

// FORK-ONLY. The item's timeline on the History page (docs/ITEM-HISTORY.md, step 2): one column per
// review day in the stage the day left it at, the day's wrong answers as one number, and what it
// was
// taken for at the column's edges. The columns are a port of practice-sink
// web/landscape/views/minitime.js `timeLayout`, held to the sink's own vectors
// (Tests/Fixtures/item-timeline.json, `ItemTimelineTest`): a changed rule is made in the sink
// first.
// What it reads from the log is `ItemTimeline.Reader` (ItemTimelineReader.swift); the view is
// ItemTimelineView.swift.
enum ItemTimeline {
  static let rulesVersion = "item_timeline_v1"

  /// One day's answers on one side, in one context: "normal", "retry", "primed", "practice",
  /// "lesson_quiz" and the rest, as the sink's `answer_day` keeps them.
  struct Answer: Equatable {
    enum Outcome: String { case ok, wrong, skip }

    var day: String
    var axis: String
    var context: String
    var outcome: Outcome
    var count: Int = 1
  }

  /// A wrong answer and what it was taken for. `asked`: this item was asked and the answer was
  /// another item's (`target`); otherwise another item was asked and the answer was this one's.
  struct Mixup: Equatable {
    var asked: Bool
    var day: String
    var axis: String
    var target: Int64?
    var typed: String
    /// Named in an account, as against an exact match of the typed text.
    var accounted: Bool
    /// "acc", "match", "lab", "route" or "ambiguous", as the sink's `resolve` gives them.
    var provenance: String
    /// The item asked, and the encounter (History's "Mixed up with" counts encounters).
    var subject: Int64 = 0
    var encounter: String = ""
  }

  struct Input {
    var startedAt: Date?
    var passedAt: Date?
    var burnedAt: Date?
    /// Where WaniKani has it now.
    var stage: Int?
    var timeZone: TimeZone
    /// The capture's first and last days: what came before the first is only WaniKani's dates.
    var firstDay: String?
    var lastDay: String?
    /// The lowest stage each day's reviews left it at, oldest first.
    var stages: [(day: String, stage: Int)]
    var answers: [Answer]
    var mixups: [Mixup]
  }

  struct Counts: Equatable {
    var ok = 0
    var wrong = 0
    /// Wrong in a normal review or a lesson quiz, not a retry or practice.
    var wrongClean = 0
    var skip = 0
  }

  struct Column: Equatable {
    var day: String
    var stage: Int
    /// Before the capture: only WaniKani's lesson, passed or burned date.
    var coarse = false
    /// "lesson", "passed", "burned".
    var marks = [String]()
    var meaning = Counts()
    var reading = Counts()
    /// What it was taken for that day.
    var mixups = [Mixup]()
    /// How often another item was taken for it that day.
    var taken = 0
    /// The items taken for it that day, one entry each time (the day card's "域 → 減 ×2").
    var takenBy = [Int64]()

    /// The day's one number: its wrong answers, both sides together.
    var wrong: Int { meaning.wrong + reading.wrong }
  }

  /// A column's height as a share of the strip's: 72% at Apprentice 1 rising evenly to 100% at
  /// Burned (Dave, 22 Dec: "so it also reads a bit like a graph"), or always 100% with the
  /// setting off.
  static func heightShare(stage: Int,
                          byStage: Bool = CaptureSettings.timelineHeightByStage) -> CGFloat {
    guard byStage else { return 1 }
    let s = CGFloat(min(9, max(1, stage)))
    return 0.72 + 0.28 * (s - 1) / 8
  }

  /// Which way a day moved the item, for the day card's arrow (Dave, 22 Dec).
  enum Change: Equatable {
    /// The stage went down: a fail.
    case down
    /// The stage went up, or held on a day with answers and none wrong: a pass.
    case up
  }

  /// The change column `i` made from the one before it; nil for the first column and a day that
  /// left the stage as it was with something wrong or nothing answered.
  static func change(_ layout: Layout, at i: Int) -> Change? {
    guard layout.columns.indices.contains(i), i > 0 else { return nil }
    let c = layout.columns[i], before = layout.columns[i - 1].stage
    if c.stage < before { return .down }
    if c.stage > before { return .up }
    return c.wrong == 0 && c.meaning.ok + c.reading.ok > 0 ? .up : nil
  }

  struct Layout: Equatable {
    var columns: [Column]
    /// The first column at Guru or above; the columns before it are drawn hatched.
    var passedAt: Int
    /// The span of the date bar, in milliseconds since 1970: the first column's day to the day
    /// after the last.
    var t0: Double
    var t1: Double
    /// The capture's first day, marked on the date bar.
    var capture: String?
  }

  private static let dayMillis = 86_400_000.0

  /// The columns, as `timeLayout` makes them.
  static func layout(_ input: Input) -> Layout {
    let capture = input.firstDay
    var byDay = [String: Column]()
    var order = [String]()
    func column(_ day: String) -> Column {
      if let c = byDay[day] { return c }
      order.append(day)
      let c = Column(day: day, stage: -1)
      byDay[day] = c
      return c
    }
    func set(_ c: Column) { byDay[c.day] = c }

    for (key, date, stage) in [("lesson", input.startedAt, 1), ("passed", input.passedAt, 5),
                               ("burned", input.burnedAt, 9)] {
      guard let date = date else { continue }
      let day = localDay(date, input.timeZone)
      var c = column(day)
      c.marks.append(key)
      if capture == nil || day < capture! {
        c.coarse = true
        c.stage = max(c.stage, stage)
      }
      set(c)
    }
    for s in input.stages {
      var c = column(s.day)
      c.stage = s.stage
      set(c)
    }
    for a in input.answers {
      var c = column(a.day)
      guard a.axis == "meaning" || a.axis == "reading" else { continue }
      var b = a.axis == "meaning" ? c.meaning : c.reading
      switch a.outcome {
      case .ok: b.ok += a.count
      case .wrong:
        b.wrong += a.count
        if a.context == "normal" || a.context.hasPrefix("lesson_quiz") { b.wrongClean += a.count }
      case .skip: b.skip += a.count
      }
      if a.axis == "meaning" { c.meaning = b } else { c.reading = b }
      set(c)
    }
    for m in input.mixups {
      guard var c = byDay[m.day] else { continue }
      if m.asked { c.mixups.append(m) } else {
        c.taken += 1
        c.takenBy.append(m.subject)
      }
      set(c)
    }
    var columns = order.sorted().compactMap { byDay[$0] }
    // A day whose stage was not recorded keeps the one before it (or, first of all, the item's
    // now).
    var last: Int?
    for i in columns.indices {
      if columns[i].stage < 0 { columns[i].stage = last ?? input.stage ?? 1 }
      last = columns[i].stage
    }
    let passedAt = columns.firstIndex { $0.stage >= 5 } ?? columns.count
    let t0 = columns.first.map { dayMillis($0.day) } ?? 0
    let lastDay = [input.lastDay, columns.last?.day].compactMap { $0 }.max()
    let t1 = lastDay.map { dayMillis($0) + dayMillis } ?? t0 + dayMillis
    return Layout(columns: columns, passedAt: passedAt, t0: t0, t1: t1, capture: capture)
  }

  /// "YYYY-MM-DD" in `timeZone`.
  static func localDay(_ date: Date, _ timeZone: TimeZone) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year ?? 0, c.month ?? 0, c.day ?? 0)
  }

  /// Midnight UTC of "YYYY-MM-DD", in milliseconds since 1970, as the sink's `dayMs`.
  static func dayMillis(_ day: String) -> Double {
    let parts = day.split(separator: "-").compactMap { Int($0) }
    guard parts.count == 3 else { return 0 }
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    let date = calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    return (date?.timeIntervalSince1970 ?? 0) * 1000
  }

  /// What a held item's Recovery adds: its span and its sessions (ItemCustody.swift reads the
  /// plan).
  struct Recovery: Equatable {
    struct Session: Equatable {
      var number: Int
      var day: String
      var at: Date
      var result: String
      var right = 0
      var wrong = 0
    }

    var entryDay: String
    /// The release, or when it ended; nil while it holds the item.
    var endDay: String?
    var sessions: [Session]
  }

  /// A drawn column: a review day, or one of Recovery's sessions.
  enum Slot: Equatable {
    case day(Int)
    case session(Int)
  }

  /// The columns in drawing order: each session after the review day it shares, if any.
  static func slots(_ layout: Layout, recovery: Recovery?) -> [Slot] {
    var out = [Slot]()
    let sessions = recovery?.sessions ?? []
    var s = 0
    for (i, c) in layout.columns.enumerated() {
      while s < sessions.count, sessions[s].day < c.day {
        out.append(.session(s))
        s += 1
      }
      out.append(.day(i))
      while s < sessions.count, sessions[s].day == c.day {
        out.append(.session(s))
        s += 1
      }
    }
    while s < sessions.count {
      out.append(.session(s))
      s += 1
    }
    return out
  }

  // MARK: - The window

  /// The share of the strip the window takes (minitime.js `WINDOW_SHARE`).
  static let windowShare = 0.7

  /// Column widths for `n` columns in `span`, the window centred at `focus` (a fractional column),
  /// as the sink's `windowWidths`. When every column fits at `target` all are span / n. Otherwise
  /// the k that fit in 70% of the span keep `target`; outside, a column's weight falls with its
  /// distance d from the window as 1 / (1 + d / 3), scaled to fill the span; a column half in the
  /// window blends the two.
  static func windowWidths(_ n: Int, span: Double, target: Double, focus: Double) -> [Double] {
    guard n > 0 else { return [] }
    if Double(n) * target <= span { return Array(repeating: span / Double(n), count: n) }
    let k = max(1, (span * windowShare / target).rounded(.down))
    let start = max(0, min(Double(n) - k, focus - k / 2))
    let end = start + k
    let parts = (0 ..< n).map { i -> (a: Double, b: Double) in
      let x = Double(i)
      let out = max(0, min(1, max(start - x, x + 1 - end)))
      let d = max(0, start - (x + 1), x - end) + out
      return (1 - out, out / (1 + d / 3))
    }
    let a = parts.reduce(0) { $0 + $1.a }, b = parts.reduce(0) { $0 + $1.b }
    let c = max(0, min(1, (span / target - a) / (b == 0 ? 1 : b)))
    let w = parts.map { ($0.a + c * $0.b) * target }
    let sum = w.reduce(0, +)
    return w.map { $0 * span / sum }
  }

  /// The window's first column (fractional) and its size, for `focus` (minitime.js `windowSpan`).
  static func windowSpan(_ n: Int, span: Double, target: Double,
                         focus: Double) -> (start: Double, count: Int) {
    let k = max(1, (span * windowShare / target).rounded(.down))
    return (max(0, min(Double(n) - k, focus - k / 2)), min(Int(k), n))
  }
}
