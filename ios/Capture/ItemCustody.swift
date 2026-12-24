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

// FORK-ONLY. What the item's Stats card says of an item Recovery holds (custody; Dave approved the
// display on 2026-12-21, and its place in the countdown on 2026-12-22). It reads only the phone's
// copy of the sink's plans (`CustodyPlans`), which holds the custody arm's items and nothing else:
// an item in the control arm has no plan here and looks like any other item, and no arm is ever
// read or shown.
//
// While it is held the card's countdown reads "Held", since WaniKani's next review time is not
// when it will be shown: "Recovery · 2 of 3", when the next session opens, a bar of the three
// sessions, and when the review comes back (about, until the third session is done; worked out
// offline from the plan and the sessions done on the phone). It goes once the item is released or
// has lapsed.
enum ItemCustody {
  /// The countdown for a held item, or nil when nothing holds it.
  static func hero(_ state: CustodyPlans.State?, level: Int, now: Date,
                   timeZone: TimeZone = .current) -> ItemHistory.Hero? {
    guard let state = state, state.hold else { return nil }
    let total = LeechRules.Custody.sessions
    let done = min(state.sessions.count, total)
    var hero = ItemHistory.Hero(level: level, label: "", count: "Held",
                                bar: .sessions(done: done, of: total))
    if let release = state.clock.releaseAt.map(LeechRules.date) {
      hero.label = "Recovery · \(total) of \(total) done"
      hero.when = "Returns to review " +
        inline(ItemHistory.when(release, now: now, timeZone: timeZone))
      return hero
    }
    let n = done + 1
    hero.label = "Recovery · \(n) of \(total)"
    let from = state.clock.nextSessionFrom.map(LeechRules.date) ?? now
    hero.when = state.sessionOpen(at: now) ? "Next session ready now"
      : "Next session " + inline(ItemHistory.when(from, now: now, timeZone: timeZone))
    // The soonest it can be: each session left takes it at least two days on, and release is two
    // days after the third.
    let gap = TimeInterval(LeechRules.Custody.minGapDays * 24 * 3600)
    let releaseGap = TimeInterval(LeechRules.Custody.releaseAfterDays * 24 * 3600)
    let release = max(from, now).addingTimeInterval(Double(total - n) * gap + releaseGap)
    hero.note = "Returns to review around " +
      inline(ItemHistory.endDay(release, now: now, timeZone: timeZone))
    return hero
  }

  /// "today" and "tomorrow" in the middle of a line.
  private static func inline(_ text: String) -> String {
    for word in ["Today", "Tomorrow"] where text.hasPrefix(word) {
      return word.lowercased() + text.dropFirst(word.count)
    }
    return text
  }
}
