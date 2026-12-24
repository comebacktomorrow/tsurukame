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

import WaniKaniAPI
import XCTest

// FORK-ONLY. The second line of each Mixed up with row (ItemMistakesPage.swift): what links the
// two,
// in the same terms as the lens above it. Every item, reading and link here is made up.
class ItemMixedUpTest: XCTestCase {
  // MARK: - Made-up items

  private var items = [Int64: TKMSubject]()
  private var links: [Set<Int64>: Set<String>]? = [:]
  private var close: [Set<Int64>: Float]? = [:]
  private var learnt = Set<Int64>()

  override func setUp() {
    super.setUp()
    items = [:]
    links = [:]
    close = [:]
    learnt = []
  }

  @discardableResult
  private func item(_ id: Int64, _ characters: String, level: Int32 = 1, _ readings: [String] = [],
                    of parts: [Int64] = []) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.japanese = characters
    s.level = level
    s.componentSubjectIds = parts
    s.readings = readings.map {
      var r = TKMReading()
      r.reading = $0
      r.isPrimary = true
      return r
    }
    // 1 to 99 are kanji, 100 to 199 radicals, the rest words.
    if id < 100 { s.kanji = TKMKanji() } else if id < 200 { s.radical = TKMRadical() } else {
      s.vocabulary = TKMVocabulary()
    }
    items[id] = s
    for p in parts { items[p]?.amalgamationSubjectIds.append(id) }
    return s
  }

  private func source() -> LensVia.Source {
    let items = self.items, links = self.links, close = self.close
    return LensVia.Source(item: { items[$0].map { LensVia.Item($0, lookup: { items[$0] }) } },
                          kanjiNamed: { c in
                            items.values.filter { $0.subjectType == .kanji && $0.japanese == c }
                              .map(\.id)
                          }, links: links.map { l in { l[[$0, $1]] ?? [] } },
                          closeness: close.map { c in { c[[$0, $1]] } })
  }

  private struct Links: ItemLensSource {
    let name = "made up"
    let available = Set(ItemLens.kindKeys)
    let partial = Set<String>()
    var linked: [Int64: Set<String>]
    func neighbours(of _: Int64) -> [Int64: Set<String>] { linked }
  }

  private func neighbours(_ id: Int64) -> [Int64: Set<String>] {
    var out = [Int64: Set<String>]()
    for (pair, types) in links ?? [:] where pair.contains(id) {
      if let o = pair.first(where: { $0 != id }) { out[o] = types }
    }
    return out
  }

  private func mixups(_ id: Int64, _ others: [Int64]) -> ItemTimeline.Mixups {
    var m = ItemTimeline.Mixups(wrongs: [], accounts: [:], forgiven: [],
                                index: ItemTimeline.Index(subjects: [], assignments: [],
                                                          timeZone: .current))
    m.asked[id] = others.map {
      ItemTimeline.Mixup(asked: true, day: "2026-12-01", axis: "meaning", target: $0, typed: "x",
                         accounted: true, provenance: "acc", subject: id, encounter: "1-\($0)")
    }
    return m
  }

  /// `id`'s page after mixing it up with each of `others`; how often the lens's data was read.
  private func page(_ id: Int64, _ others: [Int64], hidden: Set<Int64> = [])
    -> (page: ItemMistakesPage, neighbours: Int, via: Int) {
    var n = 0, v = 0
    let page = ItemMistakesPage
      .make(subject: items[id]!,
            mixups: mixups(id, others).leavingOut(for: id) { hidden.contains($0) }
              .mixups,
            hasSplit: false, lookup: { self.items[$0] },
            learnt: { self.learnt.contains($0) },
            neighbours: { n += 1
              return self.neighbours(id)
            }, via: { v += 1
              return self.source()
            })
    return (page, n, v)
  }

  private func line(_ id: Int64, _ other: Int64) -> String? {
    page(id, [other]).page.others[other]?.link
  }

  // MARK: - 1. What it said already

  func testARowThatSaidSomethingIsUnchanged() {
    item(100, "口")
    item(1, "甲", of: [100])
    item(2, "乙", of: [100])
    item(3, "丙")
    items[1]!.kanji.visuallySimilarKanjiIds = [3]
    item(200, "甲乙", of: [1, 2])
    learnt = [200]
    // The lens has more to say of each, and a rule fits: neither is asked.
    links = [[1, 2]: ["antonym"], [1, 3]: ["shared_reading"], [1, 200]: ["see_also"]]
    let p = page(1, [2, 3, 200])
    XCTAssertEqual(p.page.others[2]?.link, "both have 口 · both in 甲乙")
    XCTAssertEqual(p.page.others[3]?.link, "looks alike")
    XCTAssertEqual(p.page.others[200]?.link, "甲 is in 甲乙")
    XCTAssertEqual([p.neighbours, p.via], [0, 0], "nothing more is read")
  }

  func testTheBundlesStrongestLinkInItsOldWords() {
    let a = item(1, "甲"), b = item(2, "乙")
    let said = { (r: String?) in
      ItemMistakesPage.links(a, b, lookup: { self.items[$0] }, learnt: { _ in true }, bundle: r)
    }
    XCTAssertEqual(MeaningLabels.relationOrder.map(said),
                   ["transitive pair", "same characters", "share a part", "one is in the other",
                    "share a part", "share a part", "looks alike", "similar shape",
                    "close meaning", "share a meaning", "near synonyms"])
    XCTAssertNil(said(nil))
  }

  // MARK: - 2. The lens's links

  func testEveryLinkOfTheLensHasWords() {
    let types = ItemLens.kinds.flatMap(\.types)
    XCTAssertEqual(Set(types), Set(ItemMistakesPage.directWords.map(\.type)))
    for (type, words) in [
      "visually_similar": "looks alike", "shape_neighbour": "similar shape",
      "close_meaning": "close meaning", "shared_meaning": "share a meaning",
      "near_synonym": "near synonyms", "shared_component": "share a part",
      "twin": "same characters", "transitivity_pair": "transitive pair",
      "shared_reading": "share a reading", "sounds_alike": "sound alike",
      "phonetic_series": "same sound part",
      "antonym": "opposites", "same_word": "same word", "alternative_kanji": "alternative kanji",
      "see_also": "related words", "part_of_speech_pair": "related words",
      "anticipated_confusion": "WaniKani expects this mix-up",
    ] {
      XCTAssertEqual(ItemMistakesPage.direct([type]), words)
    }
    XCTAssertNil(ItemMistakesPage.direct([]))
    XCTAssertNil(ItemMistakesPage.direct(["a_type_added_later"]))
  }

  func testAtMostTwoLinksAndNoneTwice() {
    XCTAssertEqual(ItemMistakesPage.direct(["phonetic_series", "shared_reading", "antonym"]),
                   "opposites · share a reading")
    XCTAssertEqual(ItemMistakesPage.direct(["phonetic_series", "sounds_alike", "shared_reading"]),
                   "share a reading · sound alike")
    XCTAssertEqual(ItemMistakesPage.direct(["see_also", "part_of_speech_pair"]), "related words")
  }

  func testALinkComesBeforeAReason() {
    item(1, "甲", ["しょう"])
    item(2, "乙", ["ひょう"])
    XCTAssertEqual(line(1, 2), "similar reading")
    links = [[1, 2]: ["antonym"]]
    XCTAssertEqual(line(1, 2), "opposites")
    XCTAssertEqual(page(1, [2]).via, 0, "a linked pair needs no reason")
  }

  // MARK: - 3. LensVia's reasons

  func testLookNamesTheTwoKanji() {
    item(1, "甲")
    item(2, "乙")
    item(3, "丙")
    item(4, "丁")
    item(200, "甲まる", of: [1])
    item(201, "乙る", of: [2])
    links = [[1, 2]: ["visually_similar"]]
    XCTAssertEqual(line(200, 2), "甲 looks like 乙")
    XCTAssertEqual(line(2, 200), "乙 looks like 甲", "this page's own first")
    XCTAssertEqual(line(200, 201), "甲 looks like 乙")
    // A radical stands for its kanji.
    item(100, "乙")
    XCTAssertEqual(line(1, 100), "甲 looks like 乙")
    // As written, not by id: 丙 is first in 丙甲.
    item(202, "丙甲", of: [1, 3])
    item(203, "丁乙", of: [2, 4])
    links = [[1, 2]: ["shape_neighbour", "same_slot_part"],
             [3, 4]: ["shape_neighbour", "same_slot_part"]]
    XCTAssertEqual(line(202, 203), "丙 looks like 丁")
    // But WaniKani's own look-alikes come before that.
    links?[[1, 2]] = ["visually_similar"]
    XCTAssertEqual(line(202, 203), "甲 looks like 乙")
  }

  func testSameNamesTheSharedKanji() {
    item(1, "甲")
    item(2, "乙")
    item(100, "甲")
    item(200, "乙甲", of: [1, 2])
    XCTAssertEqual(line(100, 200), "both have 甲")
    XCTAssertEqual(line(200, 100), "both have 甲")
  }

  func testWordNamesTheBestWord() {
    item(1, "甲")
    item(2, "乙")
    item(200, "甲る", of: [1])
    item(210, "甲乙丙丁", level: 1, of: [1, 2])
    XCTAssertEqual(line(200, 2), "both in 甲乙丙丁")
    item(211, "甲乙丙", level: 9, of: [1, 2])
    XCTAssertEqual(line(200, 2), "both in 甲乙丙", "the shortest")
    item(213, "乙甲丙", level: 5, of: [1, 2])
    XCTAssertEqual(line(200, 2), "both in 乙甲丙", "then the lowest level")
    item(212, "丙甲乙", level: 5, of: [1, 2])
    XCTAssertEqual(line(200, 2), "both in 丙甲乙", "then the lowest id")
    learnt = [210]
    XCTAssertEqual(line(200, 2), "both in 甲乙丙丁", "one he has learnt before any other")
  }

  func testTheOtherReasons() {
    item(1, "甲")
    item(2, "乙")
    item(200, "甲れる", ["あばれる"], of: [1])
    item(201, "乙れる", ["やぶれる"], of: [2])
    XCTAssertEqual(LensVia.reason(200, 201, source()), .ending)
    XCTAssertEqual(line(200, 201), "similar reading")
    item(3, "丙", ["しょう"])
    item(4, "丁", ["ひょう"])
    XCTAssertEqual(LensVia.reason(3, 4, source()), .sound)
    XCTAssertEqual(line(3, 4), "similar reading")
    close = [[1, 2]: 0.8]
    XCTAssertEqual(line(1, 2), "close meaning")
  }

  // MARK: - 4. None, or can't tell

  func testNoLinkOnlyWhenThePhoneCanTell() {
    item(1, "甲", ["こう"])
    item(2, "乙", ["おつ"])
    XCTAssertEqual(line(1, 2), "No link")
    links = nil
    XCTAssertEqual(line(1, 2), "Link unknown", "no link table")
    links = [:]
    close = nil
    XCTAssertEqual(line(1, 2), "Link unknown", "no vectors")
    // What it can still tell, it says.
    links = nil
    item(3, "丙", ["しょう"])
    item(4, "丁", ["ひょう"])
    XCTAssertEqual(line(3, 4), "similar reading")
  }

  // MARK: - With the lens

  /// The lens for the same mix-ups and the same data.
  private func lens(_ id: Int64, _ others: [Int64]) -> ItemLens.PieLayout {
    var started = TKMAssignment()
    started.startedAt = 1
    let source = Links(linked: neighbours(id))
    let input = ItemLens.input(subject: items[id]!, source: source, mixups: mixups(id, others),
                               lookup: { self.items[$0] }, assignment: { _ in started })
    return ItemLens.pie(input, available: source.available) {
      LensVia.wedges(for: $0, on: id, self.source())
    }
  }

  func testItAgreesWithTheLens() {
    item(1, "甲", ["しょう"])
    for (i, t) in ItemLens.kinds.flatMap(\.types).enumerated() {
      item(Int64(20 + i), "字\(i)")
      links?[[1, Int64(20 + i)]] = [t]
    }
    item(2, "乙")
    item(3, "丙", ["ひょう"])
    item(4, "丁")
    item(5, "戊")
    item(6, "己", ["まつ"])
    item(100, "甲")
    item(200, "甲乙", of: [1, 2])
    item(201, "丁る", of: [4])
    links?[[1, 4]] = ["visually_similar"]
    close = [[1, 5]: 0.9]
    let others = items.keys.filter { $0 != 1 }.sorted()
    let pie = lens(1, others), page = page(1, others).page
    let silent = Set(pie.nodes.filter { $0.kind == "silent" }.map(\.id))
    XCTAssertEqual(silent, [6])
    let none = [ItemMistakesPage.noLink, ItemMistakesPage.unknownLink]
    for o in others {
      let said = page.others[o]?.link ?? ""
      XCTAssertFalse(said.isEmpty)
      if silent.contains(o) {
        XCTAssertEqual(said, "No link")
      } else {
        XCTAssertFalse(none.contains(said), "\(o) is in a wedge")
      }
    }
  }

  func testEachReasonTheLensPlacesIsSaid() {
    // On 甲る's page, one of each reason.
    item(1, "甲")
    item(2, "乙")
    item(3, "丙")
    item(4, "丁")
    item(100, "甲")
    item(200, "甲れる", ["あばれる"], of: [1])
    item(201, "乙れる", ["やぶれる"], of: [2])
    item(202, "丁つ", ["あばれ"], of: [4])
    item(203, "甲丙", of: [1, 3])
    links = [[1, 4]: ["visually_similar"]]
    item(5, "戊", ["あばれろ"])
    item(6, "己")
    close = [[200, 6]: 0.7]
    let expect: [Int64: (LensVia.Reason, String)] = [
      202: (.look, "甲 looks like 丁"), 100: (.same, "both have 甲"), 3: (.word, "both in 甲丙"),
      201: (.ending, "similar reading"), 5: (.sound, "similar reading"),
      6: (.meaning, "close meaning"),
    ]
    let others = expect.keys.sorted()
    let pie = lens(200, others), p = page(200, others)
    XCTAssertEqual(Set(expect.values.map(\.0)), Set(LensVia.Reason.allCases))
    for (o, e) in expect {
      XCTAssertEqual(LensVia.reason(200, o, source()), e.0)
      XCTAssertEqual(pie.nodes.first { $0.id == o }?.kind, e.0.wedge)
      XCTAssertEqual(p.page.others[o]?.link, e.1)
    }
  }

  func testAMixupATestHidesIsNowhere() {
    item(1, "甲")
    item(2, "乙")
    item(3, "丙")
    let p = page(1, [2, 3], hidden: [2]).page
    XCTAssertEqual(p.pairs.map(\.other), [3])
    XCTAssertEqual(Set(p.others.keys), [3])
    XCTAssertEqual(page(1, [2], hidden: [2]).via, 0)
  }

  /// Only the lens and this line may read LensVia: not the labels, the tiles, custody, the leech
  /// rules or the counts by type.
  func testNothingElseReadsTheReasons() throws {
    let capture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Capture")
    let readers = try FileManager.default.contentsOfDirectory(atPath: capture.path)
      .filter { $0.hasSuffix(".swift") }
      .filter { try String(contentsOf: capture.appendingPathComponent($0), encoding: .utf8)
        .contains("LensVia")
      }
    XCTAssertEqual(Set(readers), ["ItemLensVia.swift", "ItemLensReader.swift", "ItemLensPie.swift",
                                  "ItemLensView.swift", "ItemHistoryViewController.swift",
                                  "ItemMistakesPage.swift"])
  }
}
