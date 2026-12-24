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

// FORK-ONLY. The post-review flag rule (spec "Post-review that asks only when it should",
// 2026-11-22, David). After a review the summary marks each wrong answer: `warn` (no account was
// given), `look` (the account given in the review is worth a second look) or `none`; a Capture
// setting decides which rows "Review n" walks through.
//
// The same rule runs on the sink (practice-sink src/postreview.js), which recomputes every mark the
// phone showed (`report postreview`). Both copies run the hand-written vectors in practice-sink's
// test/fixtures/postreview-flag.json (PostReviewFlagTest). A change is a new version with new
// vectors; the phone never retunes itself. Everything the rule reads is on the phone, so it gives
// the same answer offline.
enum PostReviewFlag {
  static let version = "postreview_flag_v1"
  /// Similarity at or above this is close; under `far` is far (the spec's first cut).
  static let close = 0.7
  static let far = 0.5
  /// A first key later than this, in ms from the question appearing, is hesitant.
  static let hesitantMs = 6000

  enum Mark: String { case none, warn, look }
  enum Gap: String { case closer, further }

  struct Input {
    var axis: TaskType
    /// The text as checked (`submitted_text`).
    var typed: String
    /// A reading's primary and alternate readings; a meaning's meanings and synonyms.
    var accepted: [String]
    var firstInputMs: Int?
    /// The edit trail's texts, in order.
    var trail: [String]
    /// The in-review account's route; empty for none.
    var route: [String]
    /// Nil when this wrong answer was never typed in an earlier encounter; otherwise the route
    /// of the last time it was (empty when that time had no account).
    var repeatRoute: [String]?
    var overridden = false
  }

  struct Result: Equatable {
    var mark: Mark
    var gap: Gap?
    var similarity: Double
    var why: [String]
  }

  /// Under Flagged or Only ⚠️, one attempt in five is walked all the same, so the sink can see
  /// how often an unflagged row would have been changed. Byte 0 is the unlabelled sample and
  /// byte 1 the tile shuffle; this is byte 2.
  static func isInAuditShare(_ attemptId: UUID) -> Bool {
    attemptId.uuid.2 % 5 == 0
  }

  /// The typed text as compared: kana folded to hiragana for a reading (the kana diff's own
  /// normalising), the checker's key for a meaning (practice-sink `meaningKey`).
  static func compareKey(_ axis: TaskType, _ text: String) -> String {
    axis == .reading ? KanaDiff.normalise(text) : meaningKey(text)
  }

  /// Trimmed of tabs and space separators, lower-cased, hyphens as spaces, full stops,
  /// apostrophes and slashes removed: practice-sink's `meaningKey`, scalar for scalar.
  static func meaningKey(_ text: String) -> String {
    let scalars = Array(text.unicodeScalars)
    let isSpace = { (s: Unicode.Scalar) in
      s == "\t" || s.properties.generalCategory == .spaceSeparator
    }
    var start = 0
    var end = scalars.count
    while start < end, isSpace(scalars[start]) { start += 1 }
    while end > start, isSpace(scalars[end - 1]) { end -= 1 }
    var view = String.UnicodeScalarView()
    view.append(contentsOf: scalars[start ..< end])
    return String(view).lowercased()
      .replacingOccurrences(of: "-", with: " ")
      .replacingOccurrences(of: ".", with: "")
      .replacingOccurrences(of: "'", with: "")
      .replacingOccurrences(of: "/", with: "")
  }

  /// Edit distance over Unicode scalars (the JS copy walks code points).
  static func editDistance(_ a: String, _ b: String) -> Int {
    let x = Array(a.unicodeScalars)
    let y = Array(b.unicodeScalars)
    var prev = Array(0 ... y.count)
    for i in stride(from: 1, through: x.count, by: 1) {
      var row = [i]
      for j in stride(from: 1, through: y.count, by: 1) {
        row.append(min(prev[j] + 1, row[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)))
      }
      prev = row
    }
    return prev[y.count]
  }

  /// 1 - distance / longer length against the nearest accepted answer, to 3 places.
  static func similarity(_ axis: TaskType, typed: String, accepted: [String]) -> Double {
    let key = compareKey(axis, typed)
    var best: Double?
    for answer in accepted {
      let target = compareKey(axis, answer)
      guard !target.isEmpty else { continue }
      let longer = max(key.unicodeScalars.count, target.unicodeScalars.count)
      let value = longer == 0 ? 1 : 1 - Double(editDistance(key, target)) / Double(longer)
      if best == nil || value > best! { best = value }
    }
    return ((best ?? 0) * 1000).rounded() / 1000
  }

  static func flag(_ input: Input) -> Result {
    let near = similarity(input.axis, typed: input.typed, accepted: input.accepted)
    func out(_ mark: Mark, _ why: [String], _ gap: Gap? = nil) -> Result {
      Result(mark: mark, gap: mark == .look ? gap : nil, similarity: near, why: why)
    }
    let route = input.route
    if input.overridden { return out(.none, ["overridden"]) }
    if route.isEmpty { return out(.warn, ["no_account"]) }
    if route.contains("another_character") { return out(.none, ["item_named"]) }
    if let last = input.repeatRoute, last == route { return out(.none, ["same_as_last_time"]) }
    let giveUp = compareKey(input.axis, input.typed).unicodeScalars.count <= 1
    let isClose = near >= close
    let isFar = near < far
    let trail = input.trail
    // Erasing: a step that is the step before with its end taken off. A step that is merely
    // shorter is not: the kana keyboard turns "とts" into "とつ".
    let erased = trail.indices.contains { i in
      i > 0 && trail[i].unicodeScalars.count < trail[i - 1].unicodeScalars.count
        && trail[i - 1].unicodeScalars.starts(with: trail[i].unicodeScalars)
    }
    let slow = (input.firstInputMs ?? 0) > hesitantMs
    switch route[0] {
    case "near_miss":
      if giveUp { return out(.look, ["give_up"], .further) }
      if input.repeatRoute != nil { return out(.none, ["repeat"]) }
      let why = [slow ? "slow_start" : nil, erased ? "erased" : nil, isFar ? "far" : nil]
        .compactMap { $0 }
      return why.isEmpty ? out(.none, ["first_time"])
        : out(.look, ["first_time"] + why, isFar ? .further : nil)
    case "drew_a_blank":
      if giveUp { return out(.look, ["give_up"]) }
      return isClose ? out(.look, ["close"], .closer) : out(.none, [])
    case "typo":
      return isFar ? out(.look, ["far"], .further) : out(.none, [])
    default:
      return out(.none, [])
    }
  }
}
