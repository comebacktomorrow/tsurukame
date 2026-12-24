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

// FORK-ONLY. Made-up subjects for the worked example in CAPTURE.md section 4.1 (外れ / 晴れ / 外す,
// and 未 / 末), for CandidateProviderTest.
//
// Shaped like WaniKani's, but none of it is WaniKani's: the ids are this file's own (the same as
// kanji-terrain's tests/fixture_subjects.py for the words both have), the radicals carry our names,
// and the meanings are plain dictionary English. A whitelist or blacklist entry is here only
// because a test needs one. The words, their readings and the parts of their kanji are what any
// dictionary gives.
enum MadeUpSubjects {
  private static func subject(_ id: Int64, _ japanese: String,
                              _ meanings: [(String, TKMMeaning.TypeEnum)],
                              _ readings: [(String, TKMReading.TypeEnum?)] = [],
                              components: [Int64] = [],
                              amalgamations: [Int64] = []) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.japanese = japanese
    s.meanings = meanings.map { text, type in
      var m = TKMMeaning()
      m.meaning = text
      m.type = type
      return m
    }
    // The first is the primary one.
    s.readings = readings.enumerated().map { index, reading in
      var r = TKMReading()
      r.reading = reading.0
      r.isPrimary = index == 0
      if let type = reading.1 { r.type = type }
      return r
    }
    s.componentSubjectIds = components
    s.amalgamationSubjectIds = amalgamations
    return s
  }

  /// 外, kanji: in all three of the words below, and two more that aren't here.
  static var gai: TKMSubject {
    var s = subject(20580, "外", [("Outside", .primary)],
                    [("がい", .onyomi), ("そと", .kunyomi), ("はず", .kunyomi), ("ほか", .kunyomi),
                     ("と", .kunyomi), ("げ", .onyomi)],
                    components: [20150, 20070],
                    amalgamations: [21850, 21870, 21880, 21950, 22910])
    s.kanji = TKMKanji()
    return s
  }

  /// 外れ, asked for its reading and answered はれ (attempt 1).
  static var hazure: TKMSubject {
    var s = subject(21870, "外れ",
                    [("Miss", .primary), ("Edge Of Town", .secondary), ("Failure", .secondary)],
                    [("はずれ", nil)], components: [20580])
    s.vocabulary = TKMVocabulary()
    return s
  }

  /// 外れる, whose main meaning 外す refuses.
  static var hazureru: TKMSubject {
    var s = subject(21880, "外れる", [("To Come Off", .primary), ("To Miss", .secondary),
                                   ("To Be Off", .secondary)],
                    [("はずれる", nil)], components: [20580])
    s.vocabulary = TKMVocabulary()
    return s
  }

  /// 外す, which accepts "To Disconnect" without showing it (attempt 2, "disconnect") and refuses
  /// "To Come Off", 外れる's main meaning.
  static var hazusu: TKMSubject {
    var s = subject(22910, "外す",
                    [("To Remove", .primary), ("To Miss", .secondary),
                     ("To Disconnect", .auxiliaryWhitelist), ("To Come Off", .blacklist)],
                    [("はずす", nil)], components: [20580])
    s.vocabulary = TKMVocabulary()
    return s
  }

  /// 晴, kanji: 晴れ's part.
  static var sei: TKMSubject {
    var s = subject(23010, "晴", [("Clear Weather", .primary)],
                    [("せい", .onyomi), ("は", .kunyomi)], amalgamations: [23020])
    s.kanji = TKMKanji()
    return s
  }

  /// 晴れ, read はれ: attempt 1's answer.
  static var hare: TKMSubject {
    var s = subject(23020, "晴れ", [("Clear Weather", .primary)], [("はれ", nil)],
                    components: [23010])
    s.vocabulary = TKMVocabulary()
    return s
  }

  /// 未, radical: the part 未 and 末 share.
  static var notYetGrown: TKMSubject {
    var s = subject(20310, "未", [("Not Yet Grown", .primary)], amalgamations: [20760, 20770])
    s.radical = TKMRadical()
    return s
  }

  /// 未, kanji.
  static var mi: TKMSubject {
    var s = subject(20760, "未", [("Not Yet", .primary)],
                    [("み", .onyomi), ("ま", .kunyomi), ("いま", .kunyomi), ("ひつじ", .kunyomi)],
                    components: [20310])
    s.kanji = TKMKanji()
    return s
  }

  /// 末, kanji.
  static var matsuKanji: TKMSubject {
    var s = subject(20770, "末", [("End", .primary)], [("まつ", .onyomi), ("すえ", .kunyomi)],
                    components: [20310])
    s.kanji = TKMKanji()
    return s
  }

  static var all: [TKMSubject] {
    [gai, hazure, hazureru, hazusu, sei, hare, notYetGrown, mi, matsuKanji]
  }
}
