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

// FORK-ONLY. Stage 4: the candidate provider (PLAN.md, CAPTURE.md section 4.1).
class CandidateProviderTest: XCTestCase {
  // MARK: - The worked example, on made-up data (MadeUpSubjects)

  private func workedExample() -> CandidateProvider {
    CandidateProvider(subjects: MadeUpSubjects.all)
  }

  private func sources(_ candidates: [Candidate], for subjectId: Int64) -> Set<CandidateSource>? {
    candidates.first { $0.subjectId == subjectId }?.sources
  }

  func testAttempt1FromTheWorkedExampleFindsHareByExactReading() {
    // 外れ asked for its reading; typed はれ, which is 晴れ's own exact reading (CAPTURE.md 4.1).
    let candidates = workedExample().candidates(forTypedText: "はれ", axis: .reading,
                                                askedSubjectId: MadeUpSubjects.hazure.id)
    XCTAssertEqual(sources(candidates, for: MadeUpSubjects.hare.id), [.readingExact])
  }

  func testAttempt2FromTheWorkedExampleFindsHazusuByMeaningWithoutTheLeadingTo() {
    // 外れ asked for its meaning; typed "disconnect", which 外す accepts as
    // "To Disconnect". The leading "to " is the verb form, not part of what was meant, so
    // this is an exact match (v2; v1 reached it only through the near-miss tolerance).
    // 外す also genuinely shares 外れ's component (外), so both sources are expected together.
    let candidates = workedExample().candidates(forTypedText: "disconnect", axis: .meaning,
                                                askedSubjectId: MadeUpSubjects.hazure.id)
    XCTAssertEqual(sources(candidates, for: MadeUpSubjects.hazusu.id),
                   [.meaningExact, .sharesKanji])
  }

  func testTheSharedToOfTwoVerbsIsNotEvidenceThatTheyAreClose() {
    // "to mix" and "to die" are two edits apart as whole strings, inside the checker's tolerance
    // for six characters; without the "to " they are "mix" and "die", three letters, which the
    // tolerance allows no edits at all. Seen for real on 交じる (2026-09-23).
    XCTAssertEqual(CandidateProvider.meaningCore("to mix"), "mix")
    XCTAssertEqual(CandidateProvider.distanceTolerance(CandidateProvider.meaningCore("to die")), 0)
    XCTAssertEqual(CandidateProvider.meaningCore("mix"), "mix", "no \"to \" to remove")
  }

  func testBothAttemptsExcludeTheAskedSubjectFromItsOwnCandidateList() {
    let provider = workedExample()
    let attempt1 = provider.candidates(forTypedText: "はれ", axis: .reading,
                                       askedSubjectId: MadeUpSubjects.hazure.id)
    let attempt2 = provider.candidates(forTypedText: "disconnect", axis: .meaning,
                                       askedSubjectId: MadeUpSubjects.hazure.id)
    XCTAssertNil(sources(attempt1, for: MadeUpSubjects.hazure.id))
    XCTAssertNil(sources(attempt2, for: MadeUpSubjects.hazure.id))
  }

  func testSharesAKanjiFindsBothSiblingsOfHazureRegardlessOfWhatWasTyped() {
    // 外れ's component is 外; the words 外 is in include 外れる and 外す.
    // This source is structural, not text-matching, so an unrelated typed string still finds them.
    let candidates = workedExample().candidates(forTypedText: "nonsense", axis: .meaning,
                                                askedSubjectId: MadeUpSubjects.hazure.id)
    XCTAssertEqual(sources(candidates, for: MadeUpSubjects.hazureru.id), [.sharesKanji])
    XCTAssertEqual(sources(candidates, for: MadeUpSubjects.hazusu.id), [.sharesKanji])
  }

  func testSharesAKanjiFindsTheSiblingOfMiViaTheSharedRadical() {
    // 未 the kanji's component is the radical 未, which is in 末 too -- one hop, through the radical,
    // not through 未来.
    let candidates = workedExample().candidates(forTypedText: "nonsense", axis: .meaning,
                                                askedSubjectId: MadeUpSubjects.mi.id)
    XCTAssertEqual(sources(candidates, for: MadeUpSubjects.matsuKanji.id), [.sharesKanji])
  }

  func testBlacklistMatchFindsTheSubjectThatOwnsTheBlacklistedMeaning() {
    // 外す blacklists "To Come Off" -- which is 外れる's own primary meaning
    // (PLAN.md's own worked example for this source). Typing exactly that phrase for 外す should
    // point at 外れる, which is also found by ordinary exact match: both are real evidence about
    // the same confusion, so both sources are kept rather than one overwriting the other.
    // And a sibling of 外す through the shared component 外. (v1 also counted 外れる's
    // "To Be Off" as a near-miss, but only through the "to " both share:
    // without it, "come off" is three edits from "be off", beyond the tolerance for six
    // characters. v2 drops that match, which is the point of v2.)
    let candidates = workedExample().candidates(forTypedText: "To Come Off", axis: .meaning,
                                                askedSubjectId: MadeUpSubjects.hazusu.id)
    XCTAssertEqual(sources(candidates, for: MadeUpSubjects.hazureru.id),
                   [.meaningExact, .blacklistMatch, .sharesKanji])
  }

  func testBlacklistMatchRequiresAnExactHitOnTheAskedSubjectsOwnBlacklistEntry() {
    // Typing something merely close to a blacklisted meaning must not trigger it -- the checker
    // itself treats a blacklist hit as exact-only, and this source claims to mirror that.
    let candidates = workedExample().candidates(forTypedText: "to come of", axis: .meaning,
                                                askedSubjectId: MadeUpSubjects.hazusu.id)
    XCTAssertFalse(sources(candidates, for: MadeUpSubjects.hazureru.id)?
      .contains(.blacklistMatch) ?? false)
  }

  func testACandidateFoundByTwoSourcesKeepsBothRatherThanPickingOne() {
    // 外す asked for its meaning; typing exactly one of ITS OWN accepted meanings is not a
    // realistic wrong-answer case, but it is the cleanest way to prove sources accumulate rather
    // than overwrite: "To Remove" is 外す's own primary meaning, found via meaningExact, and 外す
    // is also its own component's sibling -- excluded only because it is the asked subject
    // itself. Use 外れる's sibling status alongside a meaning it happens to share instead.
    var hazureruWithSharedMeaning = MadeUpSubjects.hazureru
    hazureruWithSharedMeaning.meanings.append({
      var m = TKMMeaning()
      m.meaning = "Shared Test Meaning"
      m.type = .auxiliaryWhitelist
      return m
    }())
    let provider = CandidateProvider(subjects: [MadeUpSubjects.hazure,
                                                MadeUpSubjects.gai,
                                                hazureruWithSharedMeaning])
    let candidates = provider.candidates(forTypedText: "shared test meaning", axis: .meaning,
                                         askedSubjectId: MadeUpSubjects.hazure.id)
    XCTAssertEqual(sources(candidates, for: MadeUpSubjects.hazureru.id),
                   [.meaningExact, .sharesKanji])
  }

  // MARK: - The near-miss mechanism, synthetic (no real worked example needed for its plumbing)

  private func synthetic(reading: String, id: Int64 = 1) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.vocabulary = TKMVocabulary()
    var m = TKMMeaning()
    m.meaning = "placeholder"
    m.type = .primary
    s.meanings = [m]
    var r = TKMReading()
    r.reading = reading
    r.isPrimary = true
    s.readings = [r]
    return s
  }

  func testAReadingOneMoraShortIsANearMissAtNormalLength() {
    // はずれ with the ず dropped is はれ: edit distance 1, the textbook dropped-mora case.
    let target = synthetic(reading: "はずれ", id: 99)
    let provider = CandidateProvider(subjects: [target])
    let candidates = provider.candidates(forTypedText: "はれ", axis: .reading, askedSubjectId: -1)
    XCTAssertEqual(sources(candidates, for: 99), [.readingNearMiss])
  }

  func testAnExactReadingIsNeverAlsoTaggedNearMiss() {
    let target = synthetic(reading: "はれ", id: 99)
    let provider = CandidateProvider(subjects: [target])
    let candidates = provider.candidates(forTypedText: "はれ", axis: .reading, askedSubjectId: -1)
    XCTAssertEqual(sources(candidates, for: 99), [.readingExact])
  }

  func testAVeryShortReadingRequiresAnExactMatchNotANearMiss() {
    // One mora: an edit-distance-1 tolerance would match almost anything, so short readings get
    // none. み (1 char) vs an unrelated ま must not match.
    let target = synthetic(reading: "み", id: 99)
    let provider = CandidateProvider(subjects: [target])
    let candidates = provider.candidates(forTypedText: "ま", axis: .reading, askedSubjectId: -1)
    XCTAssertNil(sources(candidates, for: 99))
  }

  func testADistanceBeyondToleranceIsNotACandidateAtAll() {
    let target = synthetic(reading: "はずれる", id: 99) // 4 chars, tolerance 1
    let provider = CandidateProvider(subjects: [target])
    let candidates = provider.candidates(forTypedText: "かきくけ", axis: .reading, askedSubjectId: -1)
    XCTAssertNil(sources(candidates, for: 99))
  }

  // MARK: - Determinism and ordering

  func testCandidatesAreSortedBySubjectIdForADeterministicResult() {
    let candidates = workedExample().candidates(forTypedText: "nonsense", axis: .meaning,
                                                askedSubjectId: MadeUpSubjects.hazure.id)
    XCTAssertEqual(candidates.map { $0.subjectId }, candidates.map { $0.subjectId }.sorted())
  }

  func testNoAttemptEverProducesZeroCandidatesWhenSomethingRealMatches() {
    // Not a universal guarantee (a genuinely novel typo can legitimately match nothing), just a
    // check that the worked example, at least, is never accidentally silent.
    let candidates = workedExample().candidates(forTypedText: "はれ", axis: .reading,
                                                askedSubjectId: MadeUpSubjects.hazure.id)
    XCTAssertFalse(candidates.isEmpty)
  }

  // MARK: - v3: the item's own look-alikes (David's 派/旅, 2026-09-23)

  /// 派 and 旅 share a component, and 派's visually-similar *string* names 旅 (its id list does not).
  /// David typed たば for 派, a sound left over from once confusing it
  /// with 旅 (たび). v2 buried 旅 behind other component-sharers ordered by id. Made-up ids and
  /// lists.
  func testALookAlikeFromTheStringOutranksOtherComponentSharers() {
    func kanji(_ id: Int64, _ japanese: String, reading: String, components: [Int64],
               similar: String = "") -> TKMSubject {
      var s = TKMSubject()
      s.id = id
      s.japanese = japanese
      s.componentSubjectIds = components
      var k = TKMKanji()
      k.visuallySimilarKanji = similar
      s.kanji = k
      var r = TKMReading()
      r.reading = reading
      r.isPrimary = true
      s.readings = [r]
      return s
    }
    var radical = TKMSubject()
    radical.id = 23000
    radical.radical = TKMRadical()
    radical.amalgamationSubjectIds = [
      20910,
      20920,
      20930,
      20940,
      20950,
      20960,
      20970,
      20980,
      21020,
      21460,
    ]
    var subjects = [radical,
                    kanji(21460, "派", reading: "は", components: [23000], similar: "施旋旅族"),
                    kanji(21020, "旅", reading: "たび", components: [23000])]
    for id: Int64 in [20910, 20920, 20930, 20940, 20950, 20960, 20970, 20980] {
      subjects.append(kanji(id, "k\(id)", reading: "x\(id)", components: [23000]))
    }
    let provider = CandidateProvider(subjects: subjects)
    let found = provider.candidates(forTypedText: "たば", axis: .reading, askedSubjectId: 21460)
    // v4 adds the third source, the sound itself: たび is one vowel from たば.
    XCTAssertEqual(sources(found, for: 21020),
                   [.visuallySimilar, .sharesKanji, .readingLabelledEdit])
    let top = provider.ranked(found, askedSubjectId: 21460).prefix(8).map { $0.subjectId }
    XCTAssertEqual(top.first, 21020, "the look-alike first, not ninth of eight")
  }

  // MARK: - v4: one labelled edit at two mora (practice-sink TAXONOMY.md section 11a)

  func testAtTwoMoraOneVowelOrOneVoicingMarkIsACandidate() {
    let provider = CandidateProvider(subjects: [synthetic(reading: "たび", id: 21020),
                                                synthetic(reading: "たは", id: 2),
                                                synthetic(reading: "だば", id: 3)])
    let found = provider.candidates(forTypedText: "たば", axis: .reading, askedSubjectId: -1)
    XCTAssertEqual(sources(found, for: 21020), [.readingLabelledEdit], "one vowel")
    XCTAssertEqual(sources(found, for: 2), [.readingLabelledEdit], "one voicing mark")
    XCTAssertEqual(sources(found, for: 3), [.readingLabelledEdit], "one voicing mark, first mora")
  }

  func testAtTwoMoraAnythingElseIsStillNotACandidate() {
    // A consonant matches nearly any reading; length, small kana and spelling describe the word
    // spelt wrong, not a neighbour reached for; one mora has too few sounds to mean anything.
    let cases: [(reading: String, typed: String, why: String)] = [
      ("たま", "たば", "a consonant"),
      ("こう", "こお", "the same sound spelled another way"),
      ("こう", "こ", "vowel length"),
      ("まつ", "まっ", "small kana"),
      ("み", "ま", "one mora, one vowel"),
      ("が", "か", "one mora, one voicing mark"),
      ("たび", "だべ", "two edits"),
    ]
    for c in cases {
      let provider = CandidateProvider(subjects: [synthetic(reading: c.reading, id: 99)])
      let found = provider.candidates(forTypedText: c.typed, axis: .reading, askedSubjectId: -1)
      XCTAssertNil(sources(found, for: 99), "\(c.reading) typed \(c.typed): \(c.why)")
    }
  }

  func testALongerReadingKeepsItsPlainEditDistanceAndGainsNothingNew() {
    // Three kana and more already have a tolerance; v4 only fills the gap where there was none.
    let provider = CandidateProvider(subjects: [synthetic(reading: "たびる", id: 99)])
    let found = provider.candidates(forTypedText: "たばる", axis: .reading, askedSubjectId: -1)
    XCTAssertEqual(sources(found, for: 99), [.readingNearMiss])
  }

  // MARK: - v5: only what has been learnt (David, 2026-09-23)

  func testNothingUnlearntIsOfferedWhateverFoundIt() {
    // 派, with 旅 sharing its component and on its look-alike list, 束 reading exactly たば, and a
    // component-sharer (20910). Only 旅's lesson has been started.
    var radical = TKMSubject()
    radical.id = 23000
    radical.radical = TKMRadical()
    radical.amalgamationSubjectIds = [20910, 21020, 21460]
    func kanji(_ id: Int64, _ japanese: String, reading: String,
               similar: String = "") -> TKMSubject {
      var s = TKMSubject()
      s.id = id
      s.japanese = japanese
      s.componentSubjectIds = [23000]
      var k = TKMKanji()
      k.visuallySimilarKanji = similar
      s.kanji = k
      var r = TKMReading()
      r.reading = reading
      r.isPrimary = true
      s.readings = [r]
      return s
    }
    let subjects = [radical, kanji(21460, "派", reading: "は", similar: "旅"),
                    kanji(21020, "旅", reading: "たび"), kanji(20910, "k20910", reading: "x"),
                    synthetic(reading: "たば", id: 21140)]
    let found = CandidateProvider(subjects: subjects, learnt: [21020, 21460, 23000])
      .candidates(forTypedText: "たば", axis: .reading, askedSubjectId: 21460)
    XCTAssertEqual(found.map { $0.subjectId }, [21020], "旅 alone: learnt, and found three ways")
    XCTAssertEqual(sources(found, for: 21020),
                   [.visuallySimilar, .sharesKanji, .readingLabelledEdit])

    let unfiltered = CandidateProvider(subjects: subjects)
      .candidates(forTypedText: "たば", axis: .reading, askedSubjectId: 21460)
    XCTAssertEqual(Set(unfiltered.map { $0.subjectId }), [20910, 21020, 21140],
                   "without a learnt set, everything a source finds")
  }

  func testTheListVersionIsV7() {
    XCTAssertEqual(CandidateProvider.sourceTag, "rung1_local_v7")
  }

  func testAnExactMatchAsTypedComesBeforeOneThatNeededItsToDropped() {
    // 運 (word) answered "carry" (David, 2026-09-26): 運ぶ is "To Carry", exact only without its
    // "to", and shares the kanji, so it had more sources; 運 (kanji) is "Carry" as typed, and is
    // what he meant.
    var asked = TKMSubject()
    asked.id = 23110
    asked.japanese = "運"
    asked.componentSubjectIds = [23100]
    asked.vocabulary = TKMVocabulary()
    var kanji = TKMSubject()
    kanji.id = 23100
    kanji.japanese = "運"
    kanji.kanji = TKMKanji()
    kanji.amalgamationSubjectIds = [23110, 23120]
    var m = TKMMeaning()
    m.meaning = "Carry"
    m.type = .primary
    kanji.meanings = [m]
    var verb = TKMSubject()
    verb.id = 23120
    verb.japanese = "運ぶ"
    verb.vocabulary = TKMVocabulary()
    var v = TKMMeaning()
    v.meaning = "To Carry"
    v.type = .primary
    verb.meanings = [v]
    let provider = CandidateProvider(subjects: [asked, kanji, verb])
    let found = provider.candidates(forTypedText: "carry", axis: .meaning, askedSubjectId: 23110)
    XCTAssertEqual(found.first { $0.subjectId == 23100 }?.asTyped, true)
    XCTAssertEqual(found.first { $0.subjectId == 23120 }?.asTyped, false)
    XCTAssertTrue(found.first { $0.subjectId == 23120 }!.sources.count
      > found.first { $0.subjectId == 23100 }!.sources.count, "the verb has more sources")
    XCTAssertEqual(provider.ranked(found, askedSubjectId: 23110).first?.subjectId, 23100,
                   "the kanji first, as typed")
  }

  func testAnExactEnglishTieGoesToTheItemWhoseMainMeaningItIs() {
    // 訓 answered "lesson" (David, 2026-10-05): suppose 勉強 accepts Lesson; it is 教訓's primary
    // meaning, and 教訓 is what he meant. Nothing else separates the two: both words, both exact.
    func word(_ id: Int64, _ japanese: String, _ meanings: [(String, TKMMeaning.TypeEnum)])
      -> TKMSubject {
      var s = TKMSubject()
      s.id = id
      s.japanese = japanese
      s.vocabulary = TKMVocabulary()
      s.meanings = meanings.map { text, type in
        var m = TKMMeaning()
        m.meaning = text
        m.type = type
        return m
      }
      return s
    }
    var asked = TKMSubject()
    asked.id = 23130
    asked.japanese = "訓"
    asked.kanji = TKMKanji()
    let provider = CandidateProvider(subjects: [
      asked,
      word(23140, "勉強", [("Study", .primary), ("Lesson", .auxiliaryWhitelist)]),
      word(23150, "教訓", [("Lesson", .primary), ("Moral", .secondary)]),
    ])
    let found = provider.candidates(forTypedText: "lesson", axis: .meaning, askedSubjectId: 23130)
    XCTAssertEqual(found.first { $0.subjectId == 23150 }?.meaningRank, 2)
    XCTAssertEqual(found.first { $0.subjectId == 23140 }?.meaningRank, 0)
    XCTAssertEqual(provider.ranked(found, askedSubjectId: 23130).map { $0.subjectId },
                   [23150, 23140],
                   "教訓 first, though 勉強's id is lower")
  }

  // MARK: - The formulas themselves

  func testMeaningToleranceMirrorsTheCheckersOwnFormula() {
    // The exact numbers CAPTURE.md's stage 4 finding states, so a drift between this copy and
    // AnswerChecker's private original would be caught here rather than found by surprise later.
    XCTAssertEqual(CandidateProvider.distanceTolerance("abc"), 0)
    XCTAssertEqual(CandidateProvider.distanceTolerance("abcd"), 1)
    XCTAssertEqual(CandidateProvider.distanceTolerance("abcdef"), 2)
    XCTAssertEqual(CandidateProvider.distanceTolerance("to disconnect"), 3) // 13 characters
    XCTAssertEqual("to disconnect".levenshteinDistance(to: "disconnect"), 3, accuracy: 0.001)
  }

  func testKanaToleranceIsZeroForOneOrTwoMoraAndGrowsWithLength() {
    XCTAssertEqual(CandidateProvider.kanaTolerance("み"), 0)
    XCTAssertEqual(CandidateProvider.kanaTolerance("がい"), 0)
    XCTAssertEqual(CandidateProvider.kanaTolerance("はずれ"), 1)
    XCTAssertEqual(CandidateProvider.kanaTolerance("はずれます"), 1)
    XCTAssertEqual(CandidateProvider.kanaTolerance("はずれました"), 2)
  }

  // MARK: - Ranking (stage 5, redesigned): which few candidates a UI shows first

  func testRankPutsExactMatchesFirstThenMoreEvidenceThenSubjectId() {
    let candidates = [
      Candidate(subjectId: 30, sources: [.sharesKanji]),
      Candidate(subjectId: 10, sources: [.readingExact]),
      Candidate(subjectId: 20, sources: [.meaningExact, .sharesKanji]),
      Candidate(subjectId: 5, sources: [.sharesKanji, .readingNearMiss]),
    ]
    XCTAssertEqual(CandidateProvider.rank(candidates).map { $0.subjectId }, [20, 10, 5, 30])
  }

  func testRankPutsASharedKanjiAheadOfANearMissWhenEvidenceIsOtherwiseEqual() {
    let candidates = [
      Candidate(subjectId: 1, sources: [.meaningNearMiss]),
      Candidate(subjectId: 2, sources: [.sharesKanji]),
    ]
    XCTAssertEqual(CandidateProvider.rank(candidates).map { $0.subjectId }, [2, 1])
  }

  func testRankPutsHigherAffinityAheadWhenEvidenceIsOtherwiseEqual() {
    let candidates = [
      Candidate(subjectId: 1, sources: [.sharesKanji]),
      Candidate(subjectId: 2, sources: [.sharesKanji]),
      Candidate(subjectId: 3, sources: [.sharesKanji]),
    ]
    let affinity: [Int64: Int] = [1: 0, 2: 2, 3: 1]
    XCTAssertEqual(CandidateProvider.rank(candidates) { affinity[$0] ?? 0 }.map { $0.subjectId },
                   [2, 3, 1])
  }

  func testATypedVerbIsStillExactForTheSameVerbMeaning() {
    // v2 stopped a typed verb being exact for a plain meaning (the radical "Mix" for "to mix");
    // it must not have stopped it being exact for the verb itself.
    let provider = workedExample()
    let asVerb = provider.candidates(forTypedText: "To Come Off", axis: .meaning,
                                     askedSubjectId: MadeUpSubjects.hazusu.id)
    XCTAssertTrue(sources(asVerb, for: MadeUpSubjects.hazureru.id)?
      .contains(.meaningExact) ?? false)
  }

  func testRankBreaksATieBySubjectId() {
    let candidates = [
      Candidate(subjectId: 99, sources: [.readingExact]),
      Candidate(subjectId: 1, sources: [.meaningExact]),
    ]
    XCTAssertEqual(CandidateProvider.rank(candidates).map { $0.subjectId }, [1, 99])
  }

  // MARK: - One character (David, 2026-11-29)

  /// 条 typed さ meant 査: same radical (木), read さ. 左 is read さ too but looks nothing like it;
  /// 明 is read あ. Made-up ids.
  private func oneKanaProvider(learnt: Set<Int64>? = nil) -> CandidateProvider {
    func radical(_ id: Int64) -> TKMSubject {
      var s = TKMSubject()
      s.id = id
      s.radical = TKMRadical()
      return s
    }
    func kanji(_ id: Int64, _ japanese: String, _ reading: String, _ components: [Int64])
      -> TKMSubject {
      var s = TKMSubject()
      s.id = id
      s.japanese = japanese
      s.componentSubjectIds = components
      s.kanji = TKMKanji()
      var r = TKMReading()
      r.reading = reading
      r.isPrimary = true
      s.readings = [r]
      return s
    }
    var word = TKMSubject()
    word.id = 3000
    word.japanese = "条約"
    word.componentSubjectIds = [23190]
    word.vocabulary = TKMVocabulary()
    var r = TKMReading()
    r.reading = "じょうやく"
    r.isPrimary = true
    word.readings = [r]
    // 合's あ (合う) is a kun reading not accepted for the kanji, and it shares 木 with
    // 条 here: it must not count (week-one report, 2026-12-06).
    var au = kanji(400, "合", "ごう", [8001])
    var alternate = TKMReading()
    alternate.reading = "あ"
    alternate.isPrimary = false
    au.readings.append(alternate)
    return CandidateProvider(subjects: [radical(8001), radical(8002), radical(8003),
                                        radical(8004), radical(8005), au,
                                        kanji(23190, "条", "じょう", [8003, 8001]),
                                        kanji(23180, "査", "さ", [8001, 8002]),
                                        kanji(100, "左", "さ", [8004]),
                                        kanji(200, "明", "あ", [8005]),
                                        kanji(300, "子", "し", [8004]), word],
                             learnt: learnt)
  }

  func testOneTapKanaIsAnAnswerWhenALookAlikeReadsThatWay() {
    let provider = oneKanaProvider()
    let asked = provider.subject(23190)!
    XCTAssertEqual(provider.oneKanaLookAlikes("さ", asked: asked), [23180], "査, not 左")
    XCTAssertFalse(provider.isBlank("さ", axis: .reading, asked: asked))
    XCTAssertTrue(provider.isBlank("あ", axis: .reading, asked: asked),
                  "明 looks nothing like 条, and 合's あ is not an accepted reading")
  }

  func testAWordsKanjiCountForItsLookAlikes() {
    let provider = oneKanaProvider()
    let word = provider.subject(3000)!
    XCTAssertEqual(provider.oneKanaLookAlikes("さ", asked: word), [23180])
    XCTAssertFalse(provider.isBlank("さ", axis: .reading, asked: word))
  }

  func testOnlyLearntLookAlikesCount() {
    let provider = oneKanaProvider(learnt: [23190, 100, 200])
    XCTAssertTrue(provider.isBlank("さ", axis: .reading, asked: provider.subject(23190)!))
  }

  func testASwipeKanaOrALongerAnswerIsNeverBlankAndOneLetterMeaningsAlwaysAre() {
    let provider = oneKanaProvider()
    let asked = provider.subject(23190)!
    XCTAssertFalse(provider.isBlank("し", axis: .reading, asked: asked), "needs a swipe: meant")
    XCTAssertFalse(provider.isBlank("さき", axis: .reading, asked: asked))
    XCTAssertTrue(provider.isBlank("a", axis: .meaning, asked: asked))
    XCTAssertFalse(provider.isBlank("ax", axis: .meaning, asked: asked))
  }

  func testOneTapKanaPutsItsLookAlikesFirstOnTheCard() {
    let provider = oneKanaProvider()
    let tiles = provider.pairTiles(forTypedText: "さ", axis: .reading,
                                   asked: provider.subject(23190)!, part: nil)
    XCTAssertEqual(tiles.first?.subjectId, 23180)
    XCTAssertTrue(tiles.contains { $0.subjectId == 100 }, "the rest still fill the row")
  }

  func testOneTapKanaNeverFindsATypedWordKanjiAndWordKanjiOnlyFillTheRowLast() {
    // 条約 typed さ: 査 (looks like 条) leads. One kana leaves no reading for a swapped kanji, and
    // a kanji found only in a word in play comes after every other tile (2026-11-29: "the usual
    // items fill the rest").
    let provider = oneKanaProvider()
    let word = provider.subject(3000)!
    let tiles = provider.pairTiles(forTypedText: "さ", axis: .reading, asked: word, part: nil)
    XCTAssertEqual(tiles.first?.subjectId, 23180)
    XCTAssertFalse(tiles.contains { $0.candidate.sources.contains(.kanjiInTypedWord) })
    let wordKanjiOnly = tiles.map { $0.candidate.sources.isSubset(of: CandidateSource.wordKanji) }
    XCTAssertEqual(wordKanjiOnly, wordKanjiOnly.sorted { !$0 && $1 }, "word-kanji tiles last")
    // あ stays blank: no tiles are asked for (the pair screen gates on isBlank).
    XCTAssertTrue(provider.isBlank("あ", axis: .reading, asked: word))
  }

  func testALabelNamingARadicalAndItsKanjiNamesTheKanjiTheTileStandsFor() throws {
    // 口 the radical and 口 the kanji both mean Mouth; the tile is the kanji's, so a label is too.
    let provider = CandidateProvider(subjects: [
      meant(item(50, "叫", kind: .kanji, readings: ["きょう"]), "Shout"),
      meant(item(60, "人口", kind: .vocabulary, readings: ["じんこう"], components: [70, 20]),
            "Population"),
      meant(item(70, "人", kind: .kanji, readings: ["じん"]), "Person"),
      meant(item(10, "口", kind: .radical), "Mouth"),
      meant(item(20, "口", kind: .kanji, readings: ["こう"]), "Mouth"),
    ])
    for asked in [50, 60] as [Int64] {
      let attempt = CaptureSession.ReviewedAttempt(attemptId: UUID(), encounterId: "e",
                                                   subjectId: asked, axis: .meaning,
                                                   submittedText: "mouth", rawText: "mouth",
                                                   accepted: AcceptedAnswersSnapshot(),
                                                   annotation: nil)
      let label = try XCTUnwrap(ShownLabel.make(for: attempt, asked: provider.subject(asked)!,
                                                provider: provider))
      XCTAssertEqual(label.names, 20, "asked \(asked): \(label.text)")
    }
  }

  // MARK: - v10, tiles ranked by mistake type (batch 3, 2026-11-30)

  func testV10PutsExactReadersFirstAndAmongThemTheNamedBeforeThenTheNearestLevel() {
    // 態 typed じょう: three kanji read じょう; 状 was named for 態 before.
    func kanji(_ id: Int64, _ japanese: String, _ reading: String, level: Int32,
               similar: String = "") -> TKMSubject {
      var s = item(id, japanese, kind: .kanji, readings: [reading], similar: similar)
      s.level = level
      return s
    }
    let provider = CandidateProvider(subjects: [
      kanji(1, "態", "たい", level: 30, similar: "能"),
      kanji(2, "上", "じょう", level: 10),
      kanji(3, "状", "じょう", level: 28),
      kanji(4, "場", "じょう", level: 20),
      kanji(5, "能", "のう", level: 27),
    ])
    let asked = provider.subject(1)!
    func order(_ finder: PairFinder) -> [Int64] {
      provider.pairTiles(forTypedText: "じょう", axis: .reading, asked: asked, part: nil,
                         finder: finder).map { $0.subjectId }
    }
    XCTAssertEqual(order(.v9), [2, 3, 4, 5], "v9: by id; the look-alike 能 after them")
    XCTAssertEqual(order(.v10), [3, 4, 2, 5], "v10: the level nearest 態's first")
    provider.namedBefore = [NamedBeforeKey(1, .reading): [4]]
    XCTAssertEqual(order(.v10), [4, 3, 2, 5], "named before for 態 leads")
    provider.namedBefore = [NamedBeforeKey(1, .meaning): [4]]
    XCTAssertEqual(order(.v10), [3, 4, 2, 5], "only for the same axis")
  }

  func testV10PutsAMeaningsLikelyTypoFirstAndAWordsOwnKanjiLast() {
    // 資本 typed "capitoll": "Capitol" (首都, made up here) is one letter off, the likely typo.
    let provider = CandidateProvider(subjects: [
      meant(item(1, "資本", kind: .vocabulary, components: [10, 11]), "Capital"),
      meant(item(10, "資", kind: .kanji, amalgamations: [1, 20]), "Resources"),
      meant(item(11, "本", kind: .kanji), "Book"),
      meant(item(20, "資金", kind: .vocabulary, components: [10]), "Funds"),
      meant(item(30, "首都", kind: .vocabulary), "Capitol"),
      meant(item(40, "都", kind: .kanji), "Capitals"),
    ])
    let asked = provider.subject(1)!
    let tiles = provider.pairTiles(forTypedText: "capitoll", axis: .meaning, asked: asked,
                                   part: nil, finder: .v10).map { $0.subjectId }
    XCTAssertEqual(tiles.first, 30, "the closest English (one letter off) is the snap")
    XCTAssertEqual(Array(tiles.suffix(2)), [10, 11], "the word's own kanji last")
    XCTAssertEqual(tiles.firstIndex(of: 20), 1, "a word sharing a kanji next")
  }

  func testV10RanksAWordReadingsNeighboursByHowCloseTheyReadOnceTheAnswerIsLong() {
    // 坊主 typed ぼうしゅ: 防止 (ぼうし, one kana off) ahead of 主人 (しゅじん, sharing 主).
    let provider = CandidateProvider(subjects: [
      item(1, "坊主", kind: .vocabulary, readings: ["ぼうず"], components: [10, 11]),
      item(10, "坊", kind: .kanji, readings: ["ぼう"]),
      item(11, "主", kind: .kanji, readings: ["しゅ"], amalgamations: [1, 20]),
      item(20, "主人", kind: .vocabulary, readings: ["しゅじん"], components: [11]),
      item(30, "防止", kind: .vocabulary, readings: ["ぼうし"]),
      item(40, "用意", kind: .vocabulary, readings: ["ようい"]),
      item(41, "要因", kind: .vocabulary, readings: ["よういん"], components: [42]),
      item(42, "要", kind: .kanji, readings: ["よう"], amalgamations: [41, 43]),
      item(43, "重要", kind: .vocabulary, readings: ["じゅうよう"], components: [42]),
    ])
    func order(_ asked: Int64, _ typed: String, _ finder: PairFinder = .v10) -> [Int64] {
      provider.pairTiles(forTypedText: typed, axis: .reading, asked: provider.subject(asked)!,
                         part: nil, finder: finder).map { $0.subjectId }
    }
    let monk = order(1, "ぼうしゅ")
    XCTAssertLessThan(try XCTUnwrap(monk.firstIndex(of: 30)),
                      try XCTUnwrap(monk.firstIndex(of: 20)))
    // Two kana (よい): the word sharing 要 stays ahead of a near miss.
    let cause = order(41, "よい")
    XCTAssertLessThan(try XCTUnwrap(cause.firstIndex(of: 43)),
                      try XCTUnwrap(cause.firstIndex(of: 40)))
  }

  func testV10TakesNoTypoWhenTwoEnglishAreEquallyClose() {
    // 被 typed "collar": one letter from "Dollar" and from "Cellar". A guess, not a typo: the
    // look-alike (袖, sharing 衤) keeps its place ahead of them.
    let provider = CandidateProvider(subjects: [
      meant(item(1, "被", kind: .kanji, similar: "袖"), "Cover"),
      meant(item(2, "袖", kind: .kanji), "Sleeve"),
      meant(item(3, "弗", kind: .kanji), "Dollar"),
      meant(item(4, "地下", kind: .vocabulary), "Underground", "Cellar"),
    ])
    let order = provider.pairTiles(forTypedText: "collar", axis: .meaning,
                                   asked: provider.subject(1)!, part: nil, finder: .v10)
      .map { $0.subjectId }
    XCTAssertEqual(order.first, 2)
    // One English that close is a typo: it comes first.
    let typo = provider.pairTiles(forTypedText: "dollat", axis: .meaning,
                                  asked: provider.subject(1)!, part: nil, finder: .v10)
      .map { $0.subjectId }
    XCTAssertEqual(typo.first, 3)
  }

  func testV10KeepsTheOneKanaRowAndTheSplitIsHalfAndStable() {
    let provider = oneKanaProvider()
    let asked = provider.subject(23190)!
    XCTAssertEqual(provider.pairTiles(forTypedText: "さ", axis: .reading, asked: asked,
                                      part: nil, finder: .v10).map { $0.subjectId },
                   provider.pairTiles(forTypedText: "さ", axis: .reading, asked: asked,
                                      part: nil, finder: .v9).map { $0.subjectId })
    let ids = (0 ..< 2000).map { _ in UUID() }
    let v10 = ids.filter { PairFinder.of($0) == .v10 }.count
    XCTAssertEqual(Double(v10) / 2000, 0.5, accuracy: 0.05)
    XCTAssertEqual(ids.map(PairFinder.of), ids.map(PairFinder.of))
    // Independent of the tile shuffle and the unlabelled sample.
    let shuffled = ids.filter { TileOrder.of($0) == .shuffled }
    XCTAssertEqual(Double(shuffled.filter { PairFinder.of($0) == .v10 }.count)
      / Double(shuffled.count), 0.5, accuracy: 0.1)
  }

  // MARK: - Batch 3, B: the part a picked kanji stands in for

  func testAPickedKanjiStandsInForOneOfTheWordsKanjiWhenThePhoneCanTell() throws {
    let provider = clothesProvider()
    let word = provider.subject(1)! // 脱衣
    // The typed reading has 服's ふく in 衣's place.
    XCTAssertEqual(provider.partPick(300, typed: "だつふく", axis: .reading, asked: word),
                   PartPick(meant: 200, given: 300, position: 1, via: "swap"))
    // One of the word's own kanji: the word taken for it.
    XCTAssertEqual(provider.partPick(200, typed: "clothes", axis: .meaning, asked: word),
                   PartPick(meant: 200, given: 200, position: 1, via: "own_kanji"))
    // Nothing to tell it by: the whole item.
    XCTAssertNil(provider.partPick(300, typed: "clothing", axis: .meaning, asked: word))
    XCTAssertNil(provider.partPick(400, typed: "いふく", axis: .reading, asked: word), "a word")
    XCTAssertNil(provider.partPick(200, typed: "い", axis: .reading,
                                   asked: provider.subject(100)!), "a kanji asked")
    // The tile says which: "for 衣".
    let tile = try XCTUnwrap(provider.pairTiles(forTypedText: "だつふく", axis: .reading,
                                                asked: word, part: nil)
        .first { $0.subjectId == 300 })
    XCTAssertEqual(CandidateProvider.tags(for: tile.candidate, subject: provider.subject(300)!,
                                          asked: word, standsFor: provider.subject(200)).first,
                   "for 衣")
  }

  func testAPickThatLooksLikeExactlyOneOfTheWordsKanjiStandsInForIt() {
    // 総合 named 統: 統 is on 総's look-alike list, and like nothing in 合.
    let provider = CandidateProvider(subjects: [
      item(1, "総合", kind: .vocabulary, readings: ["そうごう"], components: [10, 11]),
      item(10, "総", kind: .kanji, readings: ["そう"], similar: "統"),
      item(11, "合", kind: .kanji, readings: ["ごう"]),
      item(12, "統", kind: .kanji, readings: ["とう"]),
      item(13, "勢", kind: .kanji, readings: ["せい"]),
    ])
    let word = provider.subject(1)!
    XCTAssertEqual(provider.partPick(12, typed: "unite", axis: .meaning, asked: word),
                   PartPick(meant: 10, given: 12, position: 0, via: "look_alike"))
    XCTAssertNil(provider.partPick(13, typed: "せい", axis: .reading, asked: word))
  }

  // MARK: - Batch 3, C: kanji swapped before

  func testAKanjiSwappedBeforeIsOfferedForItsKanjiOnTheNewFinderOnly() throws {
    // 服 was given for 脱 in 脱衣 (made up here, from a typed reading); 脱 is asked now.
    let provider = clothesProvider()
    provider.swaps = KanjiSwaps.parse(Data("""
    {"version": "kanji_swaps_v1", "swaps": [
      {"meant": 100, "given": 300, "word": 1, "via": "partner", "source": "split", "day": "2026-11-01"}]}
    """.utf8)) ?? [:]
    let datsu = provider.subject(100)!
    func ids(_ finder: PairFinder, _ axis: TaskType = .reading, _ typed: String = "ぬの")
      -> [Int64] {
      provider.pairTiles(forTypedText: typed, axis: axis, asked: datsu, part: nil, finder: finder)
        .map { $0.subjectId }
    }
    XCTAssertTrue(ids(.v10).contains(300))
    XCTAssertFalse(ids(.v9).contains(300), "the old arm stays as it was")
    XCTAssertFalse(ids(.v10, .meaning, "zzzz").contains(300), "a meaning reads named swaps only")
    // The asked word's kanji too: 脱衣 asked, its 脱 was swapped for 服 before.
    let tile = try XCTUnwrap(provider.pairTiles(forTypedText: "ぬのい", axis: .reading,
                                                asked: provider.subject(1)!, part: nil,
                                                finder: .v10).first { $0.subjectId == 300 })
    XCTAssertTrue(tile.candidate.sources.contains(.swappedBefore))
    XCTAssertEqual(CandidateProvider.tags(for: tile.candidate, subject: provider.subject(300)!,
                                          asked: datsu, swapWord: provider.subject(1)).first,
                   "swapped in 脱衣")
    // A named one reaches a meaning.
    provider.swaps = [100: [KanjiSwaps.Swap(meant: 100, given: 300, word: 1, named: true)]]
    XCTAssertTrue(ids(.v10, .meaning, "zzzz").contains(300))
  }

  func testTheSwapsFileKeepsOnlySwapsToAnotherKanji() {
    let swaps = KanjiSwaps.parse(Data("""
    {"swaps": [{"meant": 1, "given": 2, "word": 9, "source": "named"},
               {"meant": 1, "given": 1, "word": 9, "source": "named"},
               {"meant": 3, "word": 9, "source": "split"}]}
    """.utf8))
    XCTAssertEqual(swaps, [1: [KanjiSwaps.Swap(meant: 1, given: 2, word: 9, named: true)]])
    XCTAssertNil(KanjiSwaps.parse(Data("[]".utf8)))
  }

  // MARK: - Tile tags (2026-09-24)

  private func subject(_ id: Int64, _ japanese: String) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.japanese = japanese
    return s
  }

  func testAWordsOwnKanjiIsTaggedAsPartOfItNotJustTheSameEnglish() {
    // 資本 answered "resources": 資 (Resources) is offered. It is the word's own kanji, M5.
    let tags = CandidateProvider.tags(for: Candidate(subjectId: 21450,
                                                     sources: [.meaningExact, .sharesKanji]),
                                      subject: subject(21450, "資"), asked: subject(23170, "資本"))
    XCTAssertEqual(tags, ["same English", "part of it"])
  }

  func testALongerWordContainingTheAskedOneSaysSo() {
    // 丁度 answered "exactly right": 丁度いい (Just Right).
    let tags = CandidateProvider.tags(for: Candidate(subjectId: 23260, sources: [.sharesKanji]),
                                      subject: subject(23260, "丁度いい"), asked: subject(23270, "丁度"))
    XCTAssertEqual(tags, ["contains it"])
  }

  func testAnotherWordWithAKanjiInCommonNamesTheKanji() {
    let tags = CandidateProvider.tags(for: Candidate(subjectId: 23280, sources: [.sharesKanji]),
                                      subject: subject(23280, "本気"), asked: subject(23170, "資本"))
    XCTAssertEqual(tags, ["shares 本"])
  }

  func testALookAlikeWithTheSameReadingSaysBoth() {
    let tags = CandidateProvider.tags(for: Candidate(subjectId: 23290,
                                                     sources: [.readingExact, .visuallySimilar]),
                                      subject: subject(23290, "議"), asked: subject(23250, "識"))
    XCTAssertEqual(tags, ["same reading", "looks alike"])
  }

  func testTagsNeverExceedTwo() {
    let tags = CandidateProvider.tags(for: Candidate(subjectId: 21510,
                                                     sources: [.meaningExact, .visuallySimilar,
                                                               .sharesKanji]),
                                      subject: subject(1, "資料"), asked: subject(2, "資本"))
    XCTAssertEqual(tags, ["same English", "shares 資"])
  }

  func testAOneCharacterAnswerIsAGiveUp() {
    XCTAssertTrue(CandidateProvider.isGiveUp("a"))
    XCTAssertTrue(CandidateProvider.isGiveUp("あ"))
    XCTAssertTrue(CandidateProvider.isGiveUp(" a "))
    XCTAssertFalse(CandidateProvider.isGiveUp("はれ"))
    XCTAssertFalse(CandidateProvider.isGiveUp(""))
  }

  // MARK: - The pair screen's tiles (v8, 2026-11-17)

  private func item(_ id: Int64, _ japanese: String, kind: TKMSubject.TypeEnum,
                    readings: [String] = [], components: [Int64] = [],
                    amalgamations: [Int64] = [], similar: String = "") -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.japanese = japanese
    s.componentSubjectIds = components
    s.amalgamationSubjectIds = amalgamations
    switch kind {
    case .kanji:
      var k = TKMKanji()
      k.visuallySimilarKanji = similar
      s.kanji = k
    case .vocabulary: s.vocabulary = TKMVocabulary()
    default: s.radical = TKMRadical()
    }
    s.readings = readings.map {
      var r = TKMReading()
      r.reading = $0
      r.isPrimary = true
      return r
    }
    return s
  }

  func testAKanjiAndItsWordAreOneTileCountedAsTheAskedType() {
    // 派 typed たば: the kanji 束 and the word 束 both read たば. One tile, the kanji, as 派 is.
    let provider = CandidateProvider(subjects: [
      item(21460, "派", kind: .kanji, readings: ["は"]),
      item(21140, "束", kind: .kanji, readings: ["そく", "たば"]),
      item(22240, "束", kind: .vocabulary, readings: ["たば"]),
    ])
    let tiles = provider.pairTiles(forTypedText: "たば", axis: .reading,
                                   asked: provider.subject(21460)!, part: nil)
    XCTAssertEqual(tiles.count, 1)
    XCTAssertEqual(tiles.first?.subjectId, 21140)
    XCTAssertEqual(tiles.first?.twinId, 22240)
    XCTAssertEqual(tiles.first?.candidate.sources, [.readingExact])
  }

  func testATwinCountsAsTheOtherWhenOnlyTheOtherCarriesWhatWasTyped() {
    // 低 typed そこ: only the word 底 reads そこ; the kanji 底 is offered as a look-alike.
    let provider = CandidateProvider(subjects: [
      item(500, "低", kind: .kanji, readings: ["てい"], similar: "底"),
      item(501, "底", kind: .kanji, readings: ["てい"]),
      item(3000, "底", kind: .vocabulary, readings: ["そこ"]),
    ])
    let tiles = provider.pairTiles(forTypedText: "そこ", axis: .reading,
                                   asked: provider.subject(500)!, part: nil)
    XCTAssertEqual(tiles.map { $0.subjectId }, [3000])
    XCTAssertEqual(tiles.first?.twinId, 501)
    XCTAssertEqual(tiles.first?.candidate.sources, [.readingExact, .visuallySimilar],
                   "both twins' evidence")
  }

  func testThePartRanksItsTilesFirstAndHidesNothing() {
    // 夕焼け's kanji 夕 and 焼; their other words share one each.
    let provider = CandidateProvider(subjects: [
      item(1, "夕焼け", kind: .vocabulary, readings: ["ゆうやけ"], components: [100, 200]),
      item(100, "夕", kind: .kanji, readings: ["ゆう"], amalgamations: [1, 10]),
      item(200, "焼", kind: .kanji, readings: ["しょう"], amalgamations: [1, 20]),
      item(10, "夕方", kind: .vocabulary, readings: ["ゆうがた"]),
      item(20, "焼く", kind: .vocabulary, readings: ["やく"]),
    ])
    let asked = provider.subject(1)!
    let plain = provider.pairTiles(forTypedText: "ゆやけ", axis: .reading, asked: asked,
                                   part: nil).map { $0.subjectId }
    // v9: the word's own kanji follow, as kanji in the word.
    XCTAssertEqual(plain, [10, 20, 100, 200])
    let yaku = provider.pairTiles(forTypedText: "ゆやけ", axis: .reading, asked: asked,
                                  part: "焼").map { $0.subjectId }
    XCTAssertEqual(yaku, [20, 200, 10, 100], "the tiles that share 焼 first, the rest kept")
    XCTAssertEqual(provider.pairTiles(forTypedText: "ゆやけ", axis: .reading, asked: asked,
                                      part: nil, finder: .v8).map { $0.subjectId }, [10, 20])
    XCTAssertEqual(provider.pairTiles(forTypedText: "ゆやけ", axis: .reading, asked: asked,
                                      part: "whole").map { $0.subjectId }, plain)
  }

  // MARK: - TileOrder (2026-09-28)

  func testOneAttemptInFiveIsShuffledIndependentlyOfTheLabelSample() {
    let ids = (0 ..< 5000).map { _ in UUID() }
    let shuffled = ids.filter { TileOrder.of($0) == .shuffled }
    XCTAssertEqual(Double(shuffled.count) / 5000, 0.2, accuracy: 0.03)
    // Both samples at once should be about one in 25, not one in five.
    let both = shuffled.filter(ShownLabel.isInUnlabelledSample).count
    XCTAssertEqual(Double(both) / 5000, 0.04, accuracy: 0.015)
  }

  func testAShuffleKeepsTheSameTilesAndIsTheSameEveryTime() {
    let tiles = Array(0 ..< 8)
    let id = UUID()
    let once = TileOrder.shuffled.apply(tiles, attemptId: id)
    XCTAssertEqual(once.sorted(), tiles, "the same eight, only reordered")
    XCTAssertEqual(TileOrder.shuffled.apply(tiles, attemptId: id), once, "reproducible from the id")
    XCTAssertEqual(TileOrder.ranked.apply(tiles, attemptId: id), tiles, "ranked is left alone")
    let orders = Set((0 ..< 50).map { _ in TileOrder.shuffled.apply(tiles, attemptId: UUID()) })
    XCTAssertGreaterThan(orders.count, 40, "different attempts get different orders")
  }

  // MARK: - v9 (2026-11-30): radicals into kanji, kanji inside words

  private func meant(_ subject: TKMSubject, _ meanings: String...) -> TKMSubject {
    var s = subject
    s.meanings = meanings.enumerated().map { index, text in
      var m = TKMMeaning()
      m.meaning = text
      m.type = index == 0 ? .primary : .secondary
      return m
    }
    return s
  }

  func testARadicalAndTheKanjiDrawnTheSameAreOneTileThatRecordsBoth() throws {
    // 叫 answered "mouth": the radical 口 and the kanji 口 both mean Mouth.
    let provider = CandidateProvider(subjects: [
      meant(item(50, "叫", kind: .kanji, readings: ["きょう"]), "Shout"),
      meant(item(10, "口", kind: .radical), "Mouth"),
      meant(item(20, "口", kind: .kanji, readings: ["こう"]), "Mouth"),
    ])
    let asked = provider.subject(50)!
    let tiles = provider.pairTiles(forTypedText: "mouth", axis: .meaning, asked: asked, part: nil)
    XCTAssertEqual(tiles.map { $0.subjectId }, [20])
    XCTAssertEqual(tiles.first?.radicalId, 10)
    XCTAssertEqual(tiles.first?.radicalFound, true)
    XCTAssertEqual(tiles.first?.ids, [20, 10])
    XCTAssertEqual(tiles.first?.candidate.sources, [.meaningExact])
    // v8 kept them apart.
    XCTAssertEqual(provider.pairTiles(forTypedText: "mouth", axis: .meaning, asked: asked,
                                      part: nil, finder: .v8).map { $0.subjectId }, [20, 10])

    // Picking it records both, with the tile's sources and place for each.
    let screen = CaptureSession.TileScreen(candidateSource: CandidateProvider.pairSourceTag,
                                           tiles: tiles)
    let fields = screen.fields(chosen: [20, 10])
    XCTAssertEqual(fields.chosenSources, [["meaning_exact"], ["meaning_exact"]])
    XCTAssertEqual(fields.positions, [0, 0])
    XCTAssertEqual(screen.via(10, searched: false), "offered")
    XCTAssertEqual(CandidateProvider.pairSourceTag, "rung1_local_v9")
  }

  func testARadicalFoundAloneStandsAsItsKanjiAndAKanjiAloneCarriesItsRadical() {
    let provider = CandidateProvider(subjects: [
      meant(item(50, "社", kind: .kanji, readings: ["しゃ"]), "Company"),
      meant(item(11, "土", kind: .radical), "Ground"),
      meant(item(21, "土", kind: .kanji, readings: ["ど", "と"]), "Soil"),
      meant(item(12, "工", kind: .radical), "Construction"),
    ], learnt: [50, 11, 21, 12])
    let asked = provider.subject(50)!
    let ground = provider.pairTiles(forTypedText: "ground", axis: .meaning, asked: asked,
                                    part: nil)
    XCTAssertEqual(ground.map { $0.ids }, [[21, 11]])
    let soil = provider.pairTiles(forTypedText: "soil", axis: .meaning, asked: asked, part: nil)
    XCTAssertEqual(soil.map { $0.ids }, [[21, 11]])
    XCTAssertEqual(soil.first?.radicalFound, false, "the kanji was found itself")
    // A radical with no kanji drawn the same stays a radical.
    XCTAssertEqual(provider.pairTiles(forTypedText: "construction", axis: .meaning, asked: asked,
                                      part: nil).map { $0.ids }, [[12]])
    XCTAssertEqual(provider.identicalRadical(ofKanji: provider.subject(21)!), 11)
    // Not learnt: no fold.
    provider.learnt = [50, 11]
    XCTAssertEqual(provider.pairTiles(forTypedText: "ground", axis: .meaning, asked: asked,
                                      part: nil).map { $0.ids }, [[11]])
  }

  /// 脱衣 and 衣服, with their kanji 脱, 衣 and 服.
  private func clothesProvider() -> CandidateProvider {
    CandidateProvider(subjects: [
      meant(item(1, "脱衣", kind: .vocabulary, readings: ["だつい"], components: [100, 200]),
            "Undressing"),
      meant(item(100, "脱", kind: .kanji, readings: ["だつ"], amalgamations: [1]), "Undress"),
      meant(item(200, "衣", kind: .kanji, readings: ["い"], amalgamations: [1, 400]), "Clothes"),
      meant(item(300, "服", kind: .kanji, readings: ["ふく"], amalgamations: [400]), "Clothes"),
      meant(item(400, "衣服", kind: .vocabulary, readings: ["いふく"], components: [200, 300]),
            "Clothing"),
    ])
  }

  func testTheAskedWordsOwnKanjiComeAfterEverythingElse() throws {
    let provider = clothesProvider()
    let asked = provider.subject(1)!
    let tiles = provider.pairTiles(forTypedText: "undressed clothes", axis: .meaning,
                                   asked: asked, part: nil)
    XCTAssertEqual(tiles.map { $0.subjectId }, [400, 100, 200])
    let i = try XCTUnwrap(tiles.last)
    XCTAssertEqual(i.candidate.sources, [.kanjiInWord])
    XCTAssertEqual(i.candidate.viaWord, 1)
    XCTAssertEqual(CandidateProvider.tags(for: i.candidate, subject: provider.subject(200)!,
                                          asked: asked, viaWord: asked), ["part of it"])
    XCTAssertTrue(provider.pairTiles(forTypedText: "undressed clothes", axis: .meaning,
                                     asked: asked, part: nil, finder: .v8)
        .allSatisfy { $0.subjectId == 400 })
  }

  func testTheKanjiOfATypedWordAndOfTheAskedKanjisWords() throws {
    let provider = clothesProvider()
    // 脱 asked, typed いふく: the word 衣服 exactly, then its kanji, then 脱's words' kanji.
    let asked = provider.subject(100)!
    let candidates = provider.candidates(forTypedText: "いふく", axis: .reading,
                                         askedSubjectId: 100, wordKanji: true)
    XCTAssertEqual(sources(candidates, for: 400), [.readingExact])
    XCTAssertEqual(sources(candidates, for: 200), [.kanjiInWord, .kanjiInFamily])
    XCTAssertEqual(sources(candidates, for: 300), [.kanjiInWord])
    XCTAssertEqual(candidates.first { $0.subjectId == 300 }?.viaWord, 400)
    XCTAssertNil(sources(provider.candidates(forTypedText: "いふく", axis: .reading,
                                             askedSubjectId: 100), for: 300),
                 "only when asked for")
    // 衣 asked: the kanji of its words, 脱 (脱衣) and 服 (衣服), as family, tagged with the word.
    let family = provider.candidates(forTypedText: "nonsense", axis: .meaning,
                                     askedSubjectId: 200, wordKanji: true)
    let fuku = try XCTUnwrap(family.first { $0.subjectId == 300 })
    XCTAssertEqual(fuku.sources, [.kanjiInFamily])
    XCTAssertEqual(CandidateProvider.tags(for: fuku, subject: provider.subject(300)!,
                                          asked: provider.subject(200)!,
                                          viaWord: provider.subject(400)), ["in 衣服"])
    _ = asked
  }

  func testAKanjiTheTypedReadingHasInPlaceOfOneOfTheAskedWords() throws {
    // 脱衣 typed だつふく: 脱's だつ, then ふく, which 服 reads: 脱服.
    let provider = clothesProvider()
    let asked = provider.subject(1)!
    let tiles = provider.pairTiles(forTypedText: "だつふく", axis: .reading, asked: asked,
                                   part: nil)
    // 服 does not look like 衣 here, so it keeps its place after 衣服 (shares 衣).
    XCTAssertEqual(tiles.map { $0.subjectId }, [400, 300, 100, 200])
    let fuku = try XCTUnwrap(tiles.first { $0.subjectId == 300 })
    XCTAssertEqual(fuku.candidate.sources, [.kanjiInTypedWord])
    XCTAssertEqual(fuku.candidate.splitReading, "ふく")
    XCTAssertEqual(CandidateProvider.tags(for: fuku.candidate, subject: provider.subject(300)!,
                                          asked: asked), ["reads ふく"])
    // The word's own reading, or nothing left for the slot, finds nothing.
    for typed in ["だつい", "だつ"] {
      XCTAssertNil(sources(provider.candidates(forTypedText: typed, axis: .reading,
                                               askedSubjectId: 1, wordKanji: true), for: 300)?
          .intersection([.kanjiInTypedWord]).first, typed)
    }
  }

  func testATypedWordKanjiComesUpOnlyWhereItLooksLikeTheKanjiItReplaces() {
    // An exact reading leads; a swapped kanji that looks like the one it replaces comes next,
    // ahead of a word sharing a kanji. One that does not keeps its place behind that word.
    func provider(_ fuku: TKMSubject, radical: Bool = false) -> CandidateProvider {
      CandidateProvider(subjects: [
        meant(item(1, "脱衣", kind: .vocabulary, readings: ["だつい"], components: [100, 200]),
              "Undressing"),
        meant(item(100, "脱", kind: .kanji, readings: ["だつ"], amalgamations: [1, 500]),
              "Undress"),
        meant(item(200, "衣", kind: .kanji, readings: ["い"], components: radical ? [900] : [],
                   amalgamations: [1]), "Clothes"),
        meant(fuku, "Clothes"),
        meant(item(500, "脱出", kind: .vocabulary, readings: ["だっしゅつ"], components: [100]),
              "Escape"),
        meant(item(600, "脱ぐ", kind: .vocabulary, readings: ["だつふく"]), "To Take Off"),
        meant(item(900, "衣", kind: .radical), "Clothes"),
      ])
    }
    func order(_ p: CandidateProvider) -> [Int64] {
      Array(p.pairTiles(forTypedText: "だつふく", axis: .reading, asked: p.subject(1)!,
                        part: nil).map { $0.subjectId }.prefix(3))
    }
    // 脱ぐ (made up here to read だつふく) leads in each.
    let unlike = item(300, "服", kind: .kanji, readings: ["ふく"])
    XCTAssertEqual(order(provider(unlike)), [600, 500, 300], "no likeness: stays low")
    let listed = item(300, "服", kind: .kanji, readings: ["ふく"], similar: "衣")
    XCTAssertEqual(order(provider(listed)), [600, 300, 500], "a WaniKani look-alike")
    let sharing = item(300, "服", kind: .kanji, readings: ["ふく"], components: [900])
    XCTAssertEqual(order(provider(sharing, radical: true)), [600, 300, 500], "a shared radical")
  }

  func testWordKanjiNeverMoveACandidateFoundOtherwise() {
    // Two shares-kanji siblings: the one that is also a kanji in a word does not jump the other.
    let a = Candidate(subjectId: 5, sources: [.sharesKanji])
    let b = Candidate(subjectId: 6, sources: [.sharesKanji, .kanjiInWord])
    let family = Candidate(subjectId: 1, sources: [.kanjiInFamily])
    let inWord = Candidate(subjectId: 2, sources: [.kanjiInWord])
    let typed = Candidate(subjectId: 3, sources: [.kanjiInTypedWord])
    let typedLookAlike = Candidate(subjectId: 4, sources: [.kanjiInTypedWord],
                                   looksLikeReplaced: true)
    XCTAssertEqual(CandidateProvider.rank([family, b, inWord, typed, a, typedLookAlike])
      .map { $0.subjectId }, [5, 6, 4, 3, 2, 1])
  }
}
