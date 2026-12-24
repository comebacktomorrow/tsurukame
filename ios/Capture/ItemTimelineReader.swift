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

// FORK-ONLY. What the timeline reads of the phone (ItemTimeline.swift): WaniKani's dates for the
// item, and from the capture log its answers by day, the stage each day left it at, and its
// mix-ups. A mix-up is resolved as the sink's landscape resolves one (practice-sink
// web/landscape/lib/model.js `resolve`, provenance "lab"):
//   - an account that names another item: that item ("acc");
//   - an account that names only a route, or only the item itself: no item ("route");
//   - otherwise the one other learnt item whose answer is exactly the typed text ("match"), or no
//     item when there are several ("ambiguous");
//   - with no exact match, the first item the reading split's label names, when the label names a
//     source ("lab"; ReadingSplit.swift). Only with split data in the meaning bundle.
// An answer of one character, or one forgiven or undone, is no mix-up.
extension ItemTimeline {
  /// The learnt items' answers, to find an exact match: built once from the subjects, and again
  /// only when the learnt items change.
  struct Index {
    var meaning = [String: [Int64]]()
    var reading = [String: [Int64]]()
    /// The local day each item's lesson was done: a match must be learnt by the day of the answer.
    var learntDay = [Int64: String]()
    /// The items the phone knows: an account naming any other is read as naming none, as the sink
    /// reads one naming an item outside its terrain.
    var known = Set<Int64>()

    init(subjects: [TKMSubject], assignments: [TKMAssignment], timeZone: TimeZone) {
      for a in assignments where a.hasStartedAt {
        learntDay[a.subjectID] = ItemTimeline.localDay(a.startedAtDate, timeZone)
      }
      known = Set(subjects.map { $0.id })
      for s in subjects where learntDay[s.id] != nil {
        for m in s.meanings where m.type != .blacklist {
          meaning[ItemTimeline.meaningKey(m.meaning), default: []].append(s.id)
        }
        for r in s.readings {
          reading[ItemTimeline.readingKey(r.reading), default: []].append(s.id)
        }
      }
    }

    func matches(_ w: CaptureStore.TimelineWrong) -> [Int64] {
      let key = w.axis == "meaning" ? ItemTimeline.meaningKey(w.text)
        : ItemTimeline.readingKey(w.text)
      let ids = (w.axis == "meaning" ? meaning[key] : reading[key]) ?? []
      var seen = Set<Int64>()
      return ids.filter { id in
        guard id != w.subjectId, let day = learntDay[id], day <= w.day else { return false }
        return seen.insert(id).inserted
      }
    }
  }

  /// The mix-ups resolved for every wrong answer in the log, built once per History page. `split`
  /// is the reading split's label for a wrong reading; nil, there are none.
  struct Mixups {
    /// Asked item → its mix-ups; target item → the answers it was taken for.
    var asked = [Int64: [Mixup]]()
    var takenFor = [Int64: [Mixup]]()
    /// Asked item → every wrong answer but a forgiven one, with what it was taken for: History's
    /// "Mistakes by type" (ItemMistakes.swift), which also counts the one-character answers.
    var wrongs = [Int64: [ItemMistakes.Wrong]]()

    init(wrongs: [CaptureStore.TimelineWrong],
         accounts: [String: (chosen: [Int64], route: String?)],
         forgiven: Set<String>, index: Index,
         split: ((CaptureStore.TimelineWrong) -> ReadingSplit.Label?)? = nil) {
      for w in wrongs {
        if forgiven.contains(w.id) { continue }
        let axisKey = w.axis == "meaning" ? ItemTimeline.meaningKey(w.text)
          : ItemTimeline.readingKey(w.text)
        let oneCharacter = axisKey.count < 2
        var target: Int64?
        var provenance = ""
        var accounted = false
        var route: String?
        var splitName: String?
        if let acc = accounts[w.id] {
          let others = acc.chosen.filter { $0 != w.subjectId && index.known.contains($0) }
          if let first = others.first {
            target = first
            provenance = "acc"
            accounted = true
          } else {
            provenance = "route"
            route = acc.route
          }
        } else if !oneCharacter {
          let found = index.matches(w)
          if found.count == 1 {
            target = found[0]
            provenance = "match"
          } else if found.count > 1 {
            provenance = "ambiguous"
          }
          if found.count != 1, w.axis == "reading", let label = split?(w) {
            splitName = ReadingSplit.name(label)
            if found.isEmpty, label.sourced, let first = label.subjects.first(where: {
              $0 != w.subjectId && index.known.contains($0)
            }) {
              target = first
              provenance = "lab"
            }
          }
        }
        let encounter = w.encounter.isEmpty ? w.id : w.encounter
        self.wrongs[w.subjectId, default: []]
          .append(ItemMistakes.Wrong(encounter: encounter, axis: w.axis, typed: w.text,
                                     accepted: w.accepted, target: target,
                                     route: route?.isEmpty == true ? nil : route,
                                     split: splitName))
        if oneCharacter { continue }
        let m = Mixup(asked: true, day: w.day, axis: w.axis, target: target, typed: axisKey,
                      accounted: accounted, provenance: provenance, subject: w.subjectId,
                      encounter: encounter)
        asked[w.subjectId, default: []].append(m)
        if let t = target, t != w.subjectId {
          var other = m
          other.asked = false
          takenFor[t, default: []].append(other)
        }
      }
    }

    /// The same for `id`'s page, without what names another item that `hidden` says a running test
    /// hides. Such an item's own page shows no mistakes, so no other page may name it for one. It
    /// can still be drawn as a plain neighbour: that says nothing of its answers.
    func leavingOut(for id: Int64, hidden: (Int64) -> Bool) -> (mixups: Mixups, left: LeftOut) {
      var known = [Int64: Bool]()
      func hides(_ other: Int64?) -> Bool {
        guard let other = other, other != id else { return false }
        if let k = known[other] { return k }
        let h = hidden(other)
        known[other] = h
        return h
      }
      var out = self
      out.asked[id] = asked[id]?.filter { !hides($0.target) }
      out.takenFor[id] = takenFor[id]?.filter { !hides($0.subject) }
      out.wrongs[id] = wrongs[id]?.filter { !hides($0.target) }
      let left = LeftOut(mixups: out.asked[id]?.count != asked[id]?.count ||
        out.takenFor[id]?.count != takenFor[id]?.count,
        types: out.wrongs[id]?.count != wrongs[id]?.count)
      return (out, left)
    }
  }

  /// What an item's page leaves out because it names another item a running test hides
  /// (HealthHold.swift). Each History section that lost something says so in its title.
  struct LeftOut: Equatable {
    /// A mix-up, either way: the timeline, the lens and "Mixed up with".
    var mixups = false
    /// A wrong answer that was the other item's: "Mistakes by type".
    var types = false
  }

  /// The timeline's input for one item.
  static func input(subjectId: Int64, assignment: TKMAssignment, store: CaptureStore,
                    mixups: Mixups, timeZone: TimeZone = .current) -> Input {
    let span = store.timelineSpan()
    return Input(startedAt: assignment.hasStartedAt ? assignment.startedAtDate : nil,
                 passedAt: assignment.hasPassedAt ? assignment.passedAtDate : nil,
                 burnedAt: assignment.hasBurnedAt ? assignment.burnedAtDate : nil,
                 stage: assignment.hasSrsStageNumber ? Int(assignment.srsStageNumber) : nil,
                 timeZone: timeZone, firstDay: span?.first, lastDay: span?.last,
                 stages: store.timelineStages(subjectId: subjectId),
                 answers: store.timelineAnswers(subjectId: subjectId),
                 mixups: (mixups.asked[subjectId] ?? []) + (mixups.takenFor[subjectId] ?? []))
  }

  /// The typed meaning as the checker compares it (the sink's rollups.js `meaningKey`).
  static func meaningKey(_ text: String) -> String {
    let space: (Character) -> Bool = { c in
      c == "\t" || c.unicodeScalars.allSatisfy { $0.properties.generalCategory == .spaceSeparator }
    }
    var chars = Array(text)
    while let f = chars.first, space(f) { chars.removeFirst() }
    while let l = chars.last, space(l) { chars.removeLast() }
    return String(chars).lowercased().replacingOccurrences(of: "-", with: " ")
      .replacingOccurrences(of: ".", with: "").replacingOccurrences(of: "'", with: "")
      .replacingOccurrences(of: "/", with: "")
  }

  /// The typed reading as the checker compares it (the sink's kanadiff.js `normalise`): katakana
  /// as hiragana.
  static func readingKey(_ text: String) -> String {
    let trimmed = text.precomposedStringWithCanonicalMapping
      .trimmingCharacters(in: .whitespacesAndNewlines)
    return String(String.UnicodeScalarView(trimmed.unicodeScalars.map { s in
      (0x30A1 ... 0x30F6).contains(s.value) ? Unicode.Scalar(s.value - 0x60)! : s
    }))
  }
}

extension ItemTimeline {
  /// Recovery's span and sessions for an item it holds or has held; nil for any other item, a
  /// control item included (the phone never knows one).
  static func recovery(subjectId: Int64, store: CaptureStore, now: Date = Date(),
                       timeZone: TimeZone = .current) -> Recovery? {
    guard let state = CustodyPlans.states(store: store, now: now)
      .last(where: { $0.subjectId == subjectId }),
      let entered = LeechRules.parseInstant(state.plan.enteredAt) else { return nil }
    let day = { (d: Date) in CaptureStore.day(for: d, timeZone: timeZone) }
    var end: String?
    if state.status.ended {
      end = state.clock.releaseAt.map { day(LeechRules.date($0)) }
        ?? state.plan.endedAt.flatMap(LeechRules.parseInstant).map { day(LeechRules.date($0)) }
        ?? day(now)
    }
    let answers = store.timelineSessionAnswers(planId: state.planId)
    let sessions = state.sessions.prefix(LeechRules.Custody.sessions).enumerated().map { i, at in
      let d = day(LeechRules.date(at))
      return Recovery.Session(number: i + 1, day: d, at: LeechRules.date(at),
                              result: state.results.indices.contains(i) ? state.results[i] : "",
                              right: answers[d]?.right ?? 0, wrong: answers[d]?.wrong ?? 0)
    }
    return Recovery(entryDay: day(LeechRules.date(entered)), endDay: end, sessions: sessions)
  }

  /// The learnt items' answers, kept for ten minutes after they are worked out. Main thread only.
  private static var cachedIndex: (at: Date, index: Index)?

  static func freshIndex(now: Date = Date()) -> Index? {
    guard let c = cachedIndex, abs(now.timeIntervalSince(c.at)) < 600 else { return nil }
    return c.index
  }

  static func keep(_ index: Index, now: Date = Date()) { cachedIndex = (now, index) }
}

extension ItemMistakes {
  /// The item's mix-ups with a named item, both ways, from the timeline's resolution.
  static func confusions(_ mixups: ItemTimeline.Mixups, id: Int64) -> [Confusion] {
    let asked = (mixups.asked[id] ?? []).compactMap { m in
      m.target.map { Confusion(subject: id, target: $0, axis: m.axis, day: m.day,
                               encounter: m.encounter, provenance: m.provenance) }
    }
    let taken = (mixups.takenFor[id] ?? []).map {
      Confusion(subject: $0.subject, target: id, axis: $0.axis, day: $0.day,
                encounter: $0.encounter, provenance: $0.provenance)
    }
    return asked + taken
  }

  /// Every reading of the item, and every reading of its own kanji (a word's), for `kinds`.
  static func context(_ subject: TKMSubject,
                      lookup: (Int64) -> TKMSubject?) -> (readings: [String], own: [String]) {
    let own = subject.componentSubjectIds.compactMap(lookup)
      .filter { $0.subjectType == .kanji }
      .flatMap { $0.readings.map(\.reading) }
    return (subject.readings.map(\.reading), own)
  }
}
