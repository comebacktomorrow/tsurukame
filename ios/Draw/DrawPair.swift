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

// FORK-ONLY. The two kanji a drawing session is about: the one whose page is open, and a look-alike
// chosen for it.
struct DrawPair: Equatable {
  struct Kanji: Equatable {
    var subjectId: Int64
    var character: String
    /// The primary meaning, from the app's cache: the only prompt for a drawing from memory.
    var meaning: String
  }

  var kanji: Kanji
  var partner: Kanji

  var both: [Kanji] { [kanji, partner] }

  func other(than one: Kanji) -> Kanji { one == kanji ? partner : kanji }

  /// Which look-alike. `known`: the kanji the look-alike table sets against this one, best first.
  /// `similar`: WaniKani's visually similar kanji. `usable`: may be drawn and can be. The table's
  /// come first, the one most often confused with this kanji ahead of the rest.
  static func choose(known: [String], similar: [String], usable: (String) -> Bool,
                     confusions: ([String]) -> [String: Int]) -> String? {
    let choices = known.filter(usable)
    guard let first = choices.first else { return similar.first(where: usable) }
    guard choices.count > 1 else { return first }
    let counts = confusions(choices)
    // The first of the largest.
    return choices.reduce(first) { (counts[$1] ?? 0) > (counts[$0] ?? 0) ? $1 : $0 }
  }

  /// The table's look-alikes, best first: those with something to tell them apart, then those
  /// WaniKani also calls similar, then those that differ by enough to see at any size.
  static func ranked(_ entries: [DrawData.LookAlike], similar: Set<String>) -> [String] {
    func rank(_ e: DrawData.LookAlike) -> Int {
      (e.tells.isEmpty ? 4 : 0) + (similar.contains(e.c) ? 0 : 2) + (e.at == "check" ? 0 : 1)
    }
    return entries.enumerated().sorted { (rank($0.element), $0.offset) < (rank($1.element),
                                                                          $1.offset) }
      .map(\.element.c)
  }

  /// The pair for a kanji's page, or nil when there is nothing to draw: the kanji may not be, or no
  /// look-alike may. Reads the cache and the log, so not for the main thread.
  static func find(for subject: TKMSubject, client: LocalCachingClient, store: CaptureStore?,
                   data: DrawData, now: Date = Date()) -> DrawPair? {
    guard subject.subjectType == .kanji, data.strokes[subject.japanese] != nil,
          !subject.primaryMeaning.isEmpty else { return nil }
    let reader = DrawEligibility.Reader(client: client, store: store, now: now)
    guard reader.mayDraw(subject.id) else { return nil }

    var found = [String: TKMSubject]()
    func look(up character: String) -> TKMSubject? {
      if let subject = found[character] { return subject }
      let subject = client.getSubject(japanese: character, type: .kanji)
      found[character] = subject
      return subject
    }
    var similar = [String]()
    for id in subject.kanji.visuallySimilarKanjiIds {
      guard let other = client.getSubject(id: id), other.subjectType == .kanji else { continue }
      found[other.japanese] = other
      similar.append(other.japanese)
    }
    similar += subject.kanji.visuallySimilarKanji.map(String.init).filter { !similar.contains($0) }

    let usable = { (character: String) -> Bool in
      guard character != subject.japanese, data.strokes[character] != nil,
            let other = look(up: character), !other.primaryMeaning.isEmpty,
            // The prompt is the meaning alone, so it has to say which of the two.
            other.primaryMeaning.lowercased() != subject.primaryMeaning.lowercased()
      else { return false }
      return reader.mayDraw(other.id)
    }
    let known = ranked(data.lookAlikes[subject.japanese] ?? [], similar: Set(similar))
    let chosen = choose(known: known, similar: similar, usable: usable) { characters in
      confusions(of: subject, with: characters.compactMap(look), store: store)
    }
    guard let other = chosen.flatMap(look) else { return nil }
    return DrawPair(kanji: Kanji(subjectId: subject.id, character: subject.japanese,
                                 meaning: subject.primaryMeaning),
                    partner: Kanji(subjectId: other.id, character: other.japanese,
                                   meaning: other.primaryMeaning))
  }

  /// How often the log has each of `others` taken for `subject`, either way round: a wrong answer
  /// that is exactly the other's meaning or reading, or the other named when asked what happened.
  static func confusions(of subject: TKMSubject, with others: [TKMSubject],
                         store: CaptureStore?) -> [String: Int] {
    guard let store = store, !others.isEmpty else { return [:] }
    func meanings(_ s: TKMSubject) -> Set<String> {
      Set(s.meanings.filter { $0.type != .blacklist }
        .map { ItemTimeline.meaningKey($0.meaning) })
    }
    func readings(_ s: TKMSubject) -> Set<String> {
      Set(s.readings.map { ItemTimeline.readingKey($0.reading) })
    }
    func isAnswer(_ wrong: CaptureStore.WrongAnswer, to other: TKMSubject,
                  asked: TKMSubject) -> Bool {
      if wrong.axis == "reading" {
        let typed = ItemTimeline.readingKey(wrong.submittedText)
        return readings(other).contains(typed) && !readings(asked).contains(typed)
      }
      let typed = ItemTimeline.meaningKey(wrong.submittedText)
      return meanings(other).contains(typed) && !meanings(asked).contains(typed)
    }
    let wrongs = Dictionary(grouping: store.wrongAnswers(subjectIds: [subject.id] +
        others.map(\.id)), by: \.subjectId)
    let named = store.namedBefore()
    var out = [String: Int]()
    for other in others {
      var count = (wrongs[subject.id] ?? []).filter { isAnswer($0, to: other, asked: subject) }
        .count
      count += (wrongs[other.id] ?? []).filter { isAnswer($0, to: subject, asked: other) }.count
      for axis in [TaskType.meaning, .reading] {
        if named[NamedBeforeKey(subject.id, axis)]?.contains(other.id) == true { count += 1 }
        if named[NamedBeforeKey(other.id, axis)]?.contains(subject.id) == true { count += 1 }
      }
      if count > 0 { out[other.japanese] = count }
    }
    return out
  }
}
