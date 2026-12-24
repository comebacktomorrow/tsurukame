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

/// A small world for the practice tests: radicals, kanji and words with look-alikes, a recorded
/// confusion, a kanji swap, homophones and a shared meaning. Ids are this file's own.
enum PracticeWorld {
  static func meaning(_ text: String, _ type: TKMMeaning.TypeEnum = .primary) -> TKMMeaning {
    var m = TKMMeaning()
    m.meaning = text
    m.type = type
    return m
  }

  static func reading(_ text: String, primary: Bool = true) -> TKMReading {
    var r = TKMReading()
    r.reading = text
    r.isPrimary = primary
    return r
  }

  static func radical(_ id: Int64, _ japanese: String, _ name: String) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.japanese = japanese
    s.level = 1
    s.radical = TKMRadical()
    s.meanings = [meaning(name)]
    return s
  }

  static func kanji(_ id: Int64, _ japanese: String, _ name: String, _ kana: String,
                    radicals: [Int64], alike: [Int64] = [], extra: [String] = []) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.japanese = japanese
    s.level = 5
    s.kanji = TKMKanji()
    s.kanji.visuallySimilarKanjiIds = alike
    s.meanings = [meaning(name)] + extra.map { meaning($0, .secondary) }
    s.readings = [reading(kana)]
    s.componentSubjectIds = radicals
    return s
  }

  static func word(_ id: Int64, _ japanese: String, _ name: String, _ kana: String) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.japanese = japanese
    s.level = 8
    s.vocabulary = TKMVocabulary()
    s.meanings = [meaning(name)]
    s.readings = kana.isEmpty ? [] : [reading(kana)]
    return s
  }

  static let subjects: [TKMSubject] = [
    radical(1, "扌", "Hand"), radical(2, "土", "Earth"), radical(3, "是", "This"),
    radical(4, "頁", "Page"), radical(5, "木", "Tree"), radical(6, "口", "Mouth"),
    radical(7, "", "Pillar"), radical(8, "目", "Eye"), radical(9, "日", "Sun"),
    kanji(100, "提", "Present", "てい", radicals: [1, 3], alike: [101]),
    kanji(101, "堤", "Dike", "てい", radicals: [2, 3]),
    kanji(102, "題", "Topic", "だい", radicals: [3, 4]),
    kanji(103, "非", "Fault", "ひ", radicals: [7]),
    kanji(104, "罪", "Guilt", "ざい", radicals: [8, 7]),
    kanji(105, "木", "Tree", "もく", radicals: [5]),
    kanji(106, "日", "Sun", "にち", radicals: [9]),
    kanji(107, "口", "Mouth", "こう", radicals: [6]),
    kanji(108, "出", "Exit", "しゅつ", radicals: [6]),
    // Means "present" too: never an option when the meaning asked is "Present".
    kanji(109, "呈", "Offer", "てい", radicals: [6], extra: ["Present"]),
    kanji(110, "未", "Not Yet", "み", radicals: [5]),
    word(200, "提出", "Submission", "ていしゅつ"),
    word(202, "誕生", "Birth", "たんじょう"),
    word(203, "単称", "Singular", "たんしょう"), // voicing: one edit
    word(204, "炭床", "Charcoal Bed", "たんじょ"), // length: one edit
    word(205, "天井", "Ceiling", "てんじょう"), // one edit, but not learnt
    word(206, "誕辰", "Birthday", "たんしん"), // more than one edit
    word(207, "誕日", "Birth Day", "たんじょう"), // a homophone: never an option
    word(208, "一つ", "One Thing", "ひとつ"),
    word(209, "木曜日", "Thursday", "もくようび"),
    word(210, "ござる", "To Be", ""), // kana only
  ]

  static let learnt = Set(subjects.map { $0.id }).subtracting([205])

  static func index(learnt: Set<Int64> = learnt) -> PracticeIndex {
    PracticeIndex(subjects: subjects, learnt: learnt,
                  confusions: [NamedBeforeKey(103, .meaning): [104]],
                  swaps: [100: [KanjiSwaps.Swap(meant: 100, given: 101, word: 200, named: false)]])
  }
}

class PracticeQuestionsTest: XCTestCase {
  private let index = PracticeWorld.index()

  private func question(_ type: PracticeQuestionType, _ id: Int64,
                        seed: UInt64 = 1) -> PracticeQuestion? {
    var rng = PracticeRandom(seed: seed)
    return index.question(type, for: id, using: &rng)
  }

  /// What every question must be, whatever the seed: the answer present, nothing twice, every
  /// distractor learnt and of the item's kind, exactly one control, the floor and padding as said.
  private func checkInvariants(_ q: PracticeQuestion, file: StaticString = #filePath,
                               line: UInt = #line) {
    let ids = q.options.map { $0.subjectId }
    XCTAssertEqual(Set(ids).count, ids.count, "no option twice", file: file, line: line)
    XCTAssertTrue(q.answers.isSubset(of: Set(ids)), "the answer is an option", file: file,
                  line: line)
    XCTAssertEqual(Set(q.options.filter { $0.rule == .answer }.map { $0.subjectId }), q.answers,
                   file: file, line: line)
    let distractors = q.options.filter { $0.rule != .answer }
    XCTAssertFalse(distractors.isEmpty, file: file, line: line)
    XCTAssertLessThanOrEqual(distractors.count, PracticeIndex.optionCount - 1, file: file,
                             line: line)
    XCTAssertEqual(distractors.filter { $0.rule == .control }.count, 1, "one control",
                   file: file, line: line)
    XCTAssertEqual(distractors.filter { $0.rule == .padding }.count, q.padded, file: file,
                   line: line)
    for d in distractors where d.isSubject {
      XCTAssertTrue(index.learnt.contains(d.subjectId), "\(d) is learnt", file: file, line: line)
      XCTAssertFalse(q.answers.contains(d.subjectId), file: file, line: line)
    }
    if q.mode == .chosen {
      XCTAssertEqual(q.answers.count, 1, file: file, line: line)
      XCTAssertEqual(q.floor, 1 / Double(q.options.count), file: file, line: line)
      let kinds = Set(q.options.compactMap { index.subject($0.subjectId) }
        .map(PracticeIndex.kind))
      XCTAssertEqual(kinds.count, 1, "every option is of one kind", file: file, line: line)
    } else {
      XCTAssertEqual(q.floor, 1 / Double(PracticeIndex.choose(q.options.count, q.answers.count)),
                     file: file, line: line)
    }
    XCTAssertTrue(q.isCorrect(Array(q.answers)), file: file, line: line)
    if let wrong = distractors.first {
      XCTAssertFalse(q.isCorrect([wrong.subjectId]), file: file, line: line)
    }
  }

  // MARK: - Which kanji means X

  func testWhichKanjiMeansOffersTheLookAlikeAControlAndAFourth() throws {
    for seed in UInt64(0) ..< 40 {
      let q = try XCTUnwrap(question(.whichKanjiMeans, 100, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(q.options.count, 4, "always four (Dave, 2026-12-20)")
      XCTAssertEqual(q.prompt, "Present")
      XCTAssertEqual(q.link, "meaning")
      XCTAssertTrue(q.options.contains(PracticeOption(subjectId: 101, rule: .lookAlike)))
      XCTAssertEqual(q.options.filter { $0.rule == .related || $0.rule == .padding }.count, 1,
                     "one neighbour: the fourth is related if the finder has one, else padding")
      XCTAssertEqual(q.ruleName, "which_kanji_means_v1")
      XCTAssertFalse(q.options.contains { $0.subjectId == 109 }, "呈 also means present")
      XCTAssertEqual(q.cue, TrialFacet(subjectId: 100, facet: "meaning"))
      XCTAssertEqual(q.target, TrialFacet(subjectId: 100, facet: "form"))
    }
  }

  func testWhichKanjiMeansTakesTheRecordedConfusion() throws {
    let q = try XCTUnwrap(question(.whichKanjiMeans, 103))
    checkInvariants(q)
    XCTAssertTrue(q.options.contains(PracticeOption(subjectId: 104, rule: .confusion)))
    XCTAssertEqual(q.ask, "Which kanji means “Fault”?")
  }

  func testAWordIsAskedAmongWords() throws {
    let q = try XCTUnwrap(question(.whichKanjiMeans, 202))
    checkInvariants(q)
    XCTAssertEqual(q.options.count, 4)
    XCTAssertEqual(q.options.filter { $0.rule == .related || $0.rule == .padding }.count, 2,
                   "no look-alikes and no confusion here: related items, else padding")
    XCTAssertEqual(q.ask, "Which word means “Birth”?")
  }

  // MARK: - Missing kanji in a word

  func testMissingKanjiBlanksTheSwappedKanjiAndOffersTheSwap() throws {
    for seed in UInt64(0) ..< 40 {
      let q = try XCTUnwrap(question(.missingKanji, 200, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(q.prompt, "＿出")
      XCTAssertEqual(q.detail, "Submission")
      XCTAssertEqual(q.answers, [100])
      XCTAssertTrue(q.options.contains(PracticeOption(subjectId: 101, rule: .kanjiSwap)))
      XCTAssertFalse(q.options.contains { $0.subjectId == 108 }, "the word's other kanji")
      XCTAssertEqual(q.target, TrialFacet(subjectId: 100, facet: "form"))
      XCTAssertEqual(q.cue, TrialFacet(subjectId: 200, facet: "meaning"))
    }
  }

  func testMissingKanjiNeedsAWordWithKanji() {
    XCTAssertNil(question(.missingKanji, 100), "a kanji")
    XCTAssertNil(question(.missingKanji, 210), "kana only")
  }

  // MARK: - Which word reads X

  func testWhichWordReadsOffersOneEditAwayAndNeverAHomophone() throws {
    var seenNeighbours = Set<Int64>()
    for seed in UInt64(0) ..< 40 {
      let q = try XCTUnwrap(question(.whichWordReads, 202, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(q.prompt, "たんじょう")
      XCTAssertEqual(q.link, "reading")
      XCTAssertEqual(q.padded, 0)
      let near = q.options.filter { $0.rule == .kanaEdit }.map { $0.subjectId }
      XCTAssertEqual(near.count, 2)
      XCTAssertTrue(Set(near).isSubset(of: [203, 204]), "\(near)")
      seenNeighbours.formUnion(near)
      XCTAssertFalse(q.options.contains { $0.subjectId == 207 }, "誕日 reads たんじょう too")
      XCTAssertFalse(q.options.contains { $0.subjectId == 205 }, "天井 is not learnt")
      XCTAssertFalse(q.options.contains { $0.subjectId == 206 && $0.rule == .kanaEdit })
    }
    XCTAssertEqual(seenNeighbours, [203, 204])
  }

  func testWhichReadingOffersNearMissesOfItsOwnReading() throws {
    var seen = Set<String>()
    for seed in UInt64(0) ..< 40 {
      let q = try XCTUnwrap(question(.whichReading, 202, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(q.prompt, "誕生", "the form is shown")
      XCTAssertTrue(q.showsReadings)
      XCTAssertEqual(q.direction, "from-form")
      XCTAssertEqual(q.link, "reading")
      XCTAssertEqual(q.type.side, .reading)
      XCTAssertEqual(q.ruleName, "which_reading_v3")
      XCTAssertEqual(q.cue, TrialFacet(subjectId: 202, facet: "form"))
      XCTAssertEqual(q.target, TrialFacet(subjectId: 202, facet: "reading"))
      let slips = q.options.filter { $0.rule == .nearMiss }
      XCTAssertEqual(slips.count, 2)
      XCTAssertTrue(slips.allSatisfy { !$0.isSubject && $0.text != nil })
      for slip in slips {
        XCTAssertTrue(KanaSlips.slips(of: "たんじょう").map { $0.text }.contains(slip.text!))
        XCTAssertNotEqual(slip.text, "たんじょう")
      }
      seen.formUnion(slips.compactMap { $0.text })
      XCTAssertFalse(q.options.contains { $0.subjectId == 207 },
                     "誕日 reads たんじょう too: a second right answer")
      let texts = q.options.map { $0.text ?? PracticeIndex.reading(index.subject($0.subjectId)!)! }
      XCTAssertEqual(Set(texts).count, texts.count, "no two options read the same")
    }
    XCTAssertTrue(seen.contains("たんしょう"), "the dropped ten-ten: \(seen)")
    XCTAssertTrue(seen.contains("たんじょ"), "the short vowel: \(seen)")
  }

  func testKanaSlipsAreTheSlipsALearnerMakes() {
    func texts(_ r: String, _ k: KanaSlips.Kind) -> Set<String> {
      Set(KanaSlips.slips(of: r).filter { $0.kind == k }.map { $0.text })
    }
    XCTAssertTrue(texts("たんじょう", .voicing).isSuperset(of: ["たんしょう", "だんじょう"]))
    XCTAssertTrue(texts("たんじょう", .length).contains("たんじょ"))
    XCTAssertTrue(texts("たんじょう", .smallKana).contains("たんじよう"))
    XCTAssertTrue(texts("がっこう", .smallTsu).contains("がこう"))
    XCTAssertTrue(texts("がっこう", .length).contains("がっこ"))
    XCTAssertTrue(texts("そと", .length).contains("そとう"))
    XCTAssertTrue(texts("はいく", .voicing).contains("ぱいく"))
    XCTAssertTrue(texts("かた", .smallTsu).contains("かった"))
    XCTAssertFalse(KanaSlips.slips(of: "たんじょう").contains { $0.text == "たんじょう" })
    XCTAssertFalse(texts("たんじょう", .length).contains("たんじょうう"), "already long")
    XCTAssertFalse(texts("こうこう", .length).contains("こうこうう"))
  }

  // MARK: - Your own answers (EVIDENCE-DISTRACTORS.md)

  private func evidenceIndex(_ wrongs: [NamedBeforeKey: [PracticeIndex.Wrong]],
                             extra: [TKMSubject] = []) -> PracticeIndex {
    PracticeIndex(subjects: PracticeWorld.subjects + extra,
                  learnt: PracticeWorld.learnt.union(extra.map { $0.id }),
                  confusions: [NamedBeforeKey(103, .meaning): [104]], wrongs: wrongs)
  }

  private func ask(_ index: PracticeIndex, _ type: PracticeQuestionType, _ id: Int64,
                   seed: UInt64 = 1) -> PracticeQuestion? {
    var rng = PracticeRandom(seed: seed)
    return index.question(type, for: id, using: &rng)
  }

  private func texts(_ q: PracticeQuestion) -> [PracticeOption.Rule: [String]] {
    var out = [PracticeOption.Rule: [String]]()
    for o in q.options { if let t = o.text { out[o.rule, default: []].append(t) } }
    return out
  }

  func testWhichReadingStartsFromYourOwnWrongReadings() throws {
    let wrongs = [NamedBeforeKey(202, .reading): [
      PracticeIndex.Wrong(text: "たんじょ", at: 4), PracticeIndex.Wrong(text: "たんしょう", at: 3),
      PracticeIndex.Wrong(text: "あ", at: 2), PracticeIndex.Wrong(text: "たんしょう", at: 1),
    ]]
    let idx = evidenceIndex(wrongs)
    for seed in UInt64(0) ..< 10 {
      let q = try XCTUnwrap(ask(idx, .whichReading, 202, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(texts(q)[.fallAnswer], ["たんじょ"], "the latest wrong reading first")
      XCTAssertEqual(texts(q)[.pastWrong], ["たんしょう"])
      XCTAssertEqual(q.options.filter { $0.rule == .control }.count, 1)
    }
  }

  func testThenASlipOfTheKindYouMakeOnThisItem() throws {
    let idx = evidenceIndex([NamedBeforeKey(202, .reading): [
      PracticeIndex.Wrong(text: "だんじょう", at: 1),
    ]])
    for seed in UInt64(0) ..< 10 {
      let q = try XCTUnwrap(ask(idx, .whichReading, 202, seed: seed))
      XCTAssertEqual(texts(q)[.fallAnswer], ["だんじょう"])
      let slip = try XCTUnwrap(texts(q)[.slipItem]?.first)
      XCTAssertEqual(KanaSlips.kind(of: slip, right: "たんじょう"), .voicing)
    }
  }

  func testWithNoHistoryOnTheItemYourOverallHabitComesBeforeTheGeneralSlips() throws {
    // A long vowel cut short, on another item: 口 こう typed こ.
    let idx = evidenceIndex([NamedBeforeKey(107, .reading): [
      PracticeIndex.Wrong(text: "こ", at: Date().timeIntervalSince1970),
    ]])
    let q = try XCTUnwrap(ask(idx, .whichReading, 202))
    XCTAssertEqual(texts(q)[.slipLearner], ["たんじょ"], "the only length slip of たんじょう")
    XCTAssertEqual(texts(q).values.joined().count, 2)
  }

  func testComponentReadingsUseEachKanjisOtherReadings() {
    var sue = PracticeWorld.kanji(300, "末", "End", "すえ", radicals: [5])
    sue.readings.append(PracticeWorld.reading("まつ", primary: false))
    var hi = PracticeWorld.kanji(301, "曜", "Weekday", "よう", radicals: [9])
    hi.readings.append(PracticeWorld.reading("じつ", primary: false))
    let word = PracticeWorld.word(302, "末曜", "Test Word", "まつよう")
    let idx = evidenceIndex([:], extra: [sue, hi, word])
    let out = idx.componentReadings(word, asked: "まつよう")
    XCTAssertTrue(out.contains("すえよう"), "\(out)")
    XCTAssertTrue(out.contains("まつじつ"), "\(out)")
    XCTAssertFalse(out.contains("まつよう"))
    XCTAssertEqual(idx.componentReadings(sue, asked: "すえ"), [], "kanji items have none")
  }

  func testWhatDoesItMeanOffersYourWrongMeaningsAsText() throws {
    let idx = evidenceIndex([NamedBeforeKey(100, .meaning): [
      PracticeIndex.Wrong(text: "Propose", at: 3), PracticeIndex.Wrong(text: "present", at: 2),
      PracticeIndex.Wrong(text: "?", at: 1),
    ]])
    for seed in UInt64(0) ..< 10 {
      let q = try XCTUnwrap(ask(idx, .whatDoesItMean, 100, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(texts(q)[.fallAnswer], ["Propose"])
      XCTAssertTrue(q.options.allSatisfy { $0.text.map { $0 == $0.capitalized } ?? true })
      XCTAssertFalse(q.options.contains { $0.text?.lowercased() == "present" },
                     "a meaning the item accepts is never offered")
      XCTAssertEqual(q.ruleName, "what_does_it_mean_v2")
    }
  }

  func testAWrongMeaningThatNamesALearntItemJoinsTheConfusions() throws {
    let idx = evidenceIndex([NamedBeforeKey(100, .meaning): [
      PracticeIndex.Wrong(text: "topic", at: 1),
    ]])
    let q = try XCTUnwrap(ask(idx, .whichKanjiMeans, 100))
    XCTAssertTrue(q.options.contains(PracticeOption(subjectId: 102, rule: .pastWrong)))
  }

  func testAWrongReadingThatIsALearntWordsComesFirstInWhichWordReads() throws {
    let idx = evidenceIndex([NamedBeforeKey(202, .reading): [
      PracticeIndex.Wrong(text: "たんしん", at: 1),
    ]])
    let q = try XCTUnwrap(ask(idx, .whichWordReads, 202))
    XCTAssertTrue(q.options.contains(PracticeOption(subjectId: 206, rule: .pastWrong)),
                  "誕辰 is two edits away, but you typed its reading")
  }

  func testAnItemWithAReviewDueSoonIsNeverAWrongOption() throws {
    let now = Date(timeIntervalSince1970: 1_790_000_000), hour = 3600.0
    XCTAssertEqual(PracticeIndex.dueSoon([(1, now.addingTimeInterval(-hour)),
                                          (2, now.addingTimeInterval(48 * hour)),
                                          (3, now.addingTimeInterval(49 * hour))], now: now),
                   [1, 2], "overdue, and up to two days ahead")
    // The look-alike, the recorded confusion, two one-kana neighbours and others are due.
    let due: Set<Int64> = [101, 104, 107, 108, 203, 206]
    let idx = PracticeIndex(subjects: PracticeWorld.subjects, learnt: PracticeWorld.learnt,
                            confusions: [NamedBeforeKey(103, .meaning): [104]], dueSoon: due)
    var asked = Set<PracticeQuestionType>()
    for subject in PracticeWorld.subjects {
      for type in PracticeQuestionType.allCases where type != .typedRecall {
        for seed in UInt64(0) ..< 10 {
          guard let q = ask(idx, type, subject.id, seed: seed) else { continue }
          asked.insert(type)
          let shown = q.options.filter { $0.rule != .answer }.map { $0.subjectId }
          XCTAssertTrue(due.isDisjoint(with: shown), "\(type) of \(subject.id): \(shown)")
          if let from = q.fromSubjectId { XCTAssertFalse(due.contains(from)) }
        }
      }
    }
    XCTAssertEqual(asked, Set(PracticeQuestionType.allCases).subtracting([.typedRecall]))
    XCTAssertNotNil(ask(idx, .whichKanjiMeans, 104), "a due item can still be practised itself")
  }

  func testKanaSlipsClassVowelAndConsonantSlips() {
    XCTAssertEqual(KanaSlips.kind(of: "よう", right: "ゆう"), .vowel)
    XCTAssertEqual(KanaSlips.kind(of: "いとのむ", right: "いとなむ"), .vowel)
    XCTAssertEqual(KanaSlips.kind(of: "ふほう", right: "ふこう"), .consonant)
    XCTAssertEqual(KanaSlips.kind(of: "たんしょう", right: "たんじょう"), .voicing)
    XCTAssertNil(KanaSlips.kind(of: "まつ", right: "すえ"))
    XCTAssertFalse(KanaSlips.slips(of: "ゆう").contains { $0.kind == .vowel },
                   "vowel and consonant slips only when asked for")
  }

  // MARK: - Composition by radical

  func testCompositionAsksWhichRadicalTurnsTheLookAlikeIntoTheKanji() throws {
    for seed in UInt64(0) ..< 40 {
      let q = try XCTUnwrap(question(.composition, 100, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(q.mode, .chosen)
      XCTAssertEqual(q.fromSubjectId, 101)
      // Named by its meaning: the form would give the radical away (Dave, 2026-12-04).
      XCTAssertEqual(q.ask, "Which radical turns 堤 into the kanji for “Present”?")
      XCTAssertEqual(q.prompt, "堤")
      XCTAssertFalse(q.ask.contains("提") || q.prompt.contains("提") ||
        (q.detail ?? "").contains("提"), "the kanji is never shown")
      XCTAssertEqual(q.promptMeaning, "Present")
      XCTAssertEqual(q.cue, TrialFacet(subjectId: 100, facet: "meaning"))
      XCTAssertEqual(q.answers, [1])
      XCTAssertTrue(q.options.contains(PracticeOption(subjectId: 2, rule: .lookAlikePart)))
      XCTAssertFalse(q.options.contains { $0.subjectId == 3 }, "是 is in both")
      XCTAssertEqual(q.link, "construction")
      XCTAssertEqual(q.ruleName, "composition_turns_v2")
    }
  }

  func testCompositionWithoutALookAlikeAssemblesTheRadicals() throws {
    for seed in UInt64(0) ..< 40 {
      let q = try XCTUnwrap(question(.composition, 102, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(q.mode, .assembled)
      XCTAssertEqual(q.answers, [3, 4])
      XCTAssertEqual(q.picksNeeded, 2)
      XCTAssertEqual(q.options.count, 5, "two radicals, a control and two padded")
      XCTAssertEqual(q.padded, 2)
      XCTAssertEqual(q.floor, 0.1, accuracy: 1e-12)
      XCTAssertTrue(q.isCorrect([4, 3]))
      XCTAssertFalse(q.isCorrect([3]))
      XCTAssertFalse(q.isCorrect([3, 4, q.options.first { $0.rule == .control }!.subjectId]))
      XCTAssertEqual(q.ask, "Which 2 radicals make the kanji for “Topic”?")
      XCTAssertEqual(q.prompt, "“Topic”")
      XCTAssertEqual(q.promptMeaning, "Topic")
    }
  }

  func testCompositionNeedsALookAlikeThatSwapsOneRadicalForOne() throws {
    // 非 looks like 作 to WaniKani but shares no radical with it, and 罪 holds all of 非:
    // neither makes a "turns into" question, so 非 is assembled.
    var subjects = PracticeWorld.subjects
    let i = subjects.firstIndex { $0.id == 103 }!
    subjects[i].kanji.visuallySimilarKanjiIds = [111]
    subjects.append(PracticeWorld.kanji(111, "作", "Make", "さく", radicals: [10, 11]))
    subjects.append(PracticeWorld.radical(10, "亻", "Person"))
    subjects.append(PracticeWorld.radical(11, "乍", "Notch"))
    let world = PracticeIndex(subjects: subjects, learnt: Set(subjects.map { $0.id }),
                              confusions: [NamedBeforeKey(103, .meaning): [104]])
    for seed in UInt64(0) ..< 40 {
      var rng = PracticeRandom(seed: seed)
      let q = try XCTUnwrap(world.question(.composition, for: 103, using: &rng))
      XCTAssertEqual(q.mode, .assembled)
      XCTAssertNil(q.fromSubjectId)
      XCTAssertEqual(q.answers, [7])
      XCTAssertEqual(q.ruleName, "composition_build_v2")
    }
  }

  /// The meaning must name only the kanji: among the learnt kanji the same swap reaches from the
  /// look-alike for the chosen form, among all learnt kanji for the assembled one. The primary
  /// meaning when it is unique, else the next of its meanings that is, else no question.
  func testCompositionNamesTheKanjiByAMeaningOnlyItHas() throws {
    func world(_ edit: (inout [TKMSubject]) -> Void) -> PracticeIndex {
      var subjects = PracticeWorld.subjects
      edit(&subjects)
      return PracticeIndex(subjects: subjects, learnt: Set(subjects.map { $0.id }))
    }
    func ask(_ w: PracticeIndex, _ id: Int64) -> PracticeQuestion? {
      var rng = PracticeRandom(seed: 3)
      return w.question(.composition, for: id, using: &rng)
    }
    // 題 also means "Present", and 堤 turns into it as into 提: "present" names two kanji, and
    // 提 has no other meaning, so no chosen question; nor an assembled one (呈 and 題 share it).
    let shared = world { $0[$0.firstIndex { $0.id == 102 }!].meanings
      .append(PracticeWorld.meaning("present", .secondary))
    }
    XCTAssertNil(ask(shared, 100))
    // Give 提 a meaning of its own and that is used instead.
    let own = world {
      $0[$0.firstIndex { $0.id == 102 }!].meanings.append(PracticeWorld.meaning("Present",
                                                                                .secondary))
      $0[$0.firstIndex { $0.id == 100 }!].meanings.append(PracticeWorld.meaning("Hold Up",
                                                                                .secondary))
    }
    let q = try XCTUnwrap(ask(own, 100))
    XCTAssertEqual(q.mode, .chosen)
    XCTAssertEqual(q.promptMeaning, "Hold Up")
    XCTAssertEqual(q.ask, "Which radical turns 堤 into the kanji for “Hold Up”?")
    // A kanji the swap does not reach may share the meaning: 呈 means "Present" too, but no
    // one-for-one swap turns 堤 into 呈, so the base world asks with "Present" (above).
    XCTAssertEqual(PracticeIndex.oneForOne(from: [2, 3], to: [1, 3])?.added, 1)
    XCTAssertNil(PracticeIndex.oneForOne(from: [2, 3], to: [6]))
    XCTAssertNil(PracticeIndex.oneForOne(from: [2, 3], to: [2, 3]))
  }

  func testCompositionIsForKanji() {
    XCTAssertNil(question(.composition, 200))
    XCTAssertNil(question(.composition, 105), "木 is its one radical 木: no parts to ask about")
  }

  // MARK: - What does it mean?

  func testWhatDoesItMeanShowsTheFormAndAsksForItsMeaning() throws {
    for seed in UInt64(0) ..< 40 {
      let q = try XCTUnwrap(question(.whatDoesItMean, 100, seed: seed))
      checkInvariants(q)
      XCTAssertEqual(q.mode, .chosen)
      XCTAssertEqual(q.ask, "What does it mean?")
      XCTAssertEqual(q.prompt, "提")
      XCTAssertTrue(q.showsMeanings)
      XCTAssertEqual(q.direction, "from-form")
      XCTAssertEqual(q.link, "meaning")
      XCTAssertEqual(q.cue, TrialFacet(subjectId: 100, facet: "form"))
      XCTAssertEqual(q.target, TrialFacet(subjectId: 100, facet: "meaning"))
      XCTAssertEqual(q.ruleName, "what_does_it_mean_v1")
      XCTAssertTrue(q.options.contains(PracticeOption(subjectId: 101, rule: .lookAlike)),
                    "堤, its look-alike, means Dike")
      let shown = q.options.compactMap { index.subject($0.subjectId)?.primaryMeaning }
      XCTAssertEqual(Set(shown.map { $0.lowercased() }).count, shown.count, "no meaning twice")
      for option in q.options where option.rule != .answer {
        let meaning = try XCTUnwrap(index.subject(option.subjectId)?.primaryMeaning)
        XCTAssertFalse(PracticeIndex.accepts(index.subject(100)!, meaning: meaning),
                       "\(meaning) would be accepted for 提")
      }
    }
  }

  func testWhatDoesItMeanNeverOffersAMeaningTheItemAccepts() throws {
    let item = try XCTUnwrap(index.subject(100)) // Present
    XCTAssertTrue(PracticeIndex.accepts(item, meaning: "present"))
    XCTAssertTrue(PracticeIndex.accepts(item, meaning: "Presnt"), "a typo WaniKani takes")
    XCTAssertFalse(PracticeIndex.accepts(item, meaning: "Offer"))
    // A look-alike whose meaning is near enough to the item's is never an option.
    var subjects = PracticeWorld.subjects
    subjects[subjects.firstIndex { $0.id == 101 }!].meanings = [PracticeWorld.meaning("Presents")]
    let world = PracticeIndex(subjects: subjects, learnt: PracticeWorld.learnt)
    for seed in UInt64(0) ..< 40 {
      var rng = PracticeRandom(seed: seed)
      let q = try XCTUnwrap(world.question(.whatDoesItMean, for: 100, using: &rng))
      XCTAssertFalse(q.options.contains { $0.subjectId == 101 })
    }
  }

  func testWhatDoesItMeanAsksRadicalsAndWordsToo() throws {
    let radical = try XCTUnwrap(question(.whatDoesItMean, 1))
    checkInvariants(radical)
    XCTAssertTrue(radical.options
      .allSatisfy { index.subject($0.subjectId)?.subjectType == .radical })
    let stick = try XCTUnwrap(question(.whatDoesItMean, 7), "a radical with no characters")
    XCTAssertEqual(stick.answers, [7])
    let word = try XCTUnwrap(question(.whatDoesItMean, 202))
    XCTAssertTrue(word.options
      .allSatisfy { index.subject($0.subjectId)?.subjectType == .vocabulary })
  }

  // MARK: - Every type, every item

  func testEveryQuestionKeepsItsInvariants() {
    for subject in PracticeWorld.subjects {
      for type in PracticeQuestionType.allCases where type != .typedRecall {
        for seed in UInt64(0) ..< 10 {
          if let q = question(type, subject.id, seed: seed) {
            checkInvariants(q)
            XCTAssertEqual(q.type, type)
            XCTAssertEqual(q.subjectId, subject.id)
          }
        }
      }
    }
  }

  func testTheSameSeedGivesTheSameQuestion() {
    for type in PracticeQuestionType.allCases where type != .typedRecall {
      XCTAssertEqual(question(type, 202, seed: 7), question(type, 202, seed: 7))
      XCTAssertEqual(question(type, 100, seed: 7), question(type, 100, seed: 7))
    }
  }

  func testWithNothingElseLearntThereIsNoQuestion() {
    let bare = PracticeWorld.index(learnt: [100])
    var rng = PracticeRandom(seed: 1)
    XCTAssertNil(bare.question(.whichKanjiMeans, for: 100, using: &rng))
    XCTAssertEqual(bare.availableTypes(for: 100), [.typedRecall])
  }

  func testWithTooFewLearntTheOptionsAreFewerAndTheFloorSaysSo() throws {
    let small = PracticeWorld.index(learnt: [100, 101])
    var rng = PracticeRandom(seed: 1)
    let q = try XCTUnwrap(small.question(.whichKanjiMeans, for: 100, using: &rng))
    // 堤 is the only other learnt kanji: it is the look-alike, so no control is left.
    XCTAssertEqual(q.options.count, 2)
    XCTAssertEqual(q.floor, 0.5)
  }

  func testAvailableTypes() {
    XCTAssertEqual(index.availableTypes(for: 100),
                   [.typedRecall, .whichKanjiMeans, .whichWordReads, .composition,
                    .whatDoesItMean, .whichReading])
    XCTAssertEqual(index.availableTypes(for: 200),
                   [.typedRecall, .whichKanjiMeans, .missingKanji, .whichWordReads,
                    .whatDoesItMean, .whichReading])
  }
}
