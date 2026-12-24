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

// FORK-ONLY. Stage 4 of CAPTURE.md: given a wrong attempt, which subjects might it have been.
// Pure logic, read-only over the cache, no UI and no review-hot-path cost — built once per
// session from `getAllSubjects()` and queried after the fact, at the reveal or later.
//
// Three sources from PLAN.md's stage 4, plus a fourth found while checking the first against
// David's real cache:
//
//   1. Reverse index, both axes. Reading is exact only, matching AnswerChecker: it has no
//      tolerance for readings, so neither does this. Meaning is exact-or-checker-tolerance:
//      "disconnect" only resolves to 外す's real entry "To Disconnect" if the same Levenshtein
//      tolerance AnswerChecker itself would use is applied in reverse, against every subject's
//      meanings — including AUXILIARY_WHITELIST ones, which the first version of this brief
//      missed entirely (PLAN.md, stage 4).
//   2. Shares a kanji: the asked subject's own components, and THEIR amalgamations. One hop,
//      not two, and axis-independent: it catches the word-family class (外れ / 外す) that no
//      amount of text matching would find, because nothing was typed close to a sibling's own
//      meaning or reading. Confirmed against 外れ→[外す, 外れる, ...] and 未→末 on real data.
//   3. Phonological near-miss: kana edit distance, reading axis only. A mechanism
//      `AnswerChecker` does not have at all — it is not mirroring the checker, it exists because
//      Japanese near-misses (wrong vowel length, wrong voicing, a dropped mora) resolve to
//      nothing today. The tolerance below is a judgement call, not a checker-derived constant:
//      revisable, unlike the raw log it will one day be run against. Where it allows nothing (one
//      or two kana), v4 accepts one vowel or one voicing change at two mora instead
//      (`isOneSoundAway`), as its own source.
//   4. Blacklist match: the asked subject's own BLACKLIST meanings are WaniKani naming a
//      confusion it anticipated (外す blacklists 外れる's real primary meaning). If the typed
//      text exactly matches one of the asked subject's blacklist entries, whichever other
//      subject actually owns that meaning is proposed. Exact match only, mirroring how
//      AnswerChecker itself treats a blacklist hit (no tolerance there either).
//
// Only what has been learnt is offered (v5): a subject whose lesson has been started. WaniKani
// assignments say so; levels do not, because WaniKani moves subjects between levels, and an item
// learnt long ago can now sit far above the learner's level. Search still reaches everything.
//
// A subject found by more than one source keeps every source that found it, rather than picking
// one: CAPTURE.md's `offered` field wants "the evidence source that proposed it", and collapsing
// to a single source would throw that away for the (real, in §4.1) case of one attempt having two
// independent explanations.
enum CandidateSource: String, Encodable, CaseIterable {
  case readingExact = "reading_exact"
  case readingNearMiss = "reading_near_miss"
  case meaningExact = "meaning_exact"
  case meaningNearMiss = "meaning_near_miss"
  case sharesKanji = "shares_kanji"
  case blacklistMatch = "blacklist_match"
  /// On the asked kanji's own visually-similar list in WaniKani, read the way the details view
  /// reads it: the id list, then the character string.
  case visuallySimilar = "visually_similar"
  /// v4. A two-mora reading one vowel or one voicing mark away from what was typed (たび for
  /// たば), by the kana diff (practice-sink KANA-DIFF.md: `vowel_quality` or `voicing`). Where
  /// plain edit distance allows nothing, because at two mora it matches nearly everything.
  case readingLabelledEdit = "reading_labelled_edit"
  /// The pair screen, v9 (2026-11-30): a kanji of a word that is in play. The asked word's own
  /// kanji (脱衣's 衣, for 脱衣 answered as if it were 脱服), or a kanji of a word that what was
  /// typed is exactly. Ranked after every source above.
  case kanjiInWord = "kanji_in_word"
  /// v9: a kanji of a learnt word that contains the asked kanji (for 衣: 服, from 衣服). After
  /// `kanjiInWord`.
  case kanjiInFamily = "kanji_in_family"
  /// v9: a kanji the typed reading has in place of one of the asked word's: だつふく for 脱衣 is
  /// 脱's だつ and then ふく, which 服 reads. In `rank`, first among v9's three, and the ones that
  /// look like the kanji they replace (a look-alike, or a shared radical) first. On the pair
  /// screen those look-alike ones come up to just after the leading exact and reading near-miss
  /// matches (`pairTiles`); the rest stay where `rank` put them.
  case kanjiInTypedWord = "kanji_in_typed_word"
  /// Batch 3 (section C, v10 only): a kanji given before in place of the asked kanji, or of one of
  /// the asked word's, inside a word (`KanjiSwaps`, from the sink): 服 when 衣 is asked, having been
  /// given for it in 脱衣. Readings read every swap; meanings only the ones a pick named. Evidence
  /// like any other source; on the pair screen it comes just after the exact matches.
  case swappedBefore = "swapped_before"

  /// v9's three, which never move a candidate found by anything else: they are not counted as
  /// evidence when ranking, and a candidate with nothing else comes after every one that has.
  static let wordKanji: Set<CandidateSource> = [.kanjiInTypedWord, .kanjiInWord, .kanjiInFamily]
}

struct Candidate: Equatable {
  let subjectId: Int64
  var sources: Set<CandidateSource>
  /// For an exact English match, how main that English is to the candidate: 2 its primary
  /// meaning, 1 a secondary, 0 an extra accepted one; -1 when there is no exact English match.
  /// The last thing ranking looks at before the id (v6).
  var meaningRank: Int = -1
  /// For an exact English match, whether one of its meanings is the typed text itself, with no
  /// verb's "to" dropped from either side ("carry" is 運 as typed, 運ぶ only without its "to").
  /// Among exact matches, these come first (v7).
  var asTyped: Bool = false
  /// v9: for `kanjiInWord` or `kanjiInFamily`, the word the kanji was found in, for the tile's
  /// "in 衣服". The first one found.
  var viaWord: Int64? = nil
  /// v9: for `kanjiInTypedWord`, the part of the typed reading it reads (ふく), and whether it
  /// looks like the asked word's kanji it would replace.
  var splitReading: String? = nil
  var looksLikeReplaced = false
  /// v10: for a meaning near miss, its edit distance from the typed English (the closest of the
  /// candidate's meanings); nil otherwise. The closest are the meaning snap (`pairTiles`).
  var meaningDistance: Int? = nil
  /// v10: the English the meaning near miss is closest to (its core, without a verb's "to").
  var meaningNearest: String? = nil
  /// For `swappedBefore`: the word the swap was made in (脱衣). The first one found.
  var swapWord: Int64? = nil
}

final class CandidateProvider {
  /// Recorded as each annotation's `candidate_source`, so rows made against different versions
  /// of this matching can be told apart (proposal section 7a: tag every annotation with what
  /// produced the list it saw). v2 (2026-09-23): meanings compared without WaniKani's leading
  /// "to ", and a shared kanji outranks a fuzzy near-miss. v3 (2026-09-23): WaniKani's own
  /// visually-similar kanji are a source, and outrank the other structural ones on a tie (from
  /// David's 派/旅: 旅 shared a component and was on 派's look-alike list, and still came ninth of
  /// eight, behind other component-sharers ordered by id). v4 (2026-09-23): a two-mora reading one
  /// vowel or one voicing mark away is a source (`readingLabelledEdit`, the same case: たび is one
  /// vowel from たば). v5 (2026-09-23): only subjects whose lesson has been started are offered
  /// (David: the list was offering kanji he had not learnt; 36 of the 96 offered in his real
  /// annotations had never been started, most of them words sharing the asked kanji). v6
  /// (2026-10-07): exact-English ties that nothing else separates go to the item whose matching
  /// English is its main meaning, before the id (tested on 80 recorded screens: the label's pick
  /// matched David's account 61 times against 58; practice-sink BATCHES.md, 2026-10-07). v7
  /// (2026-10-09): among exact-English matches, one as typed comes before one that needed a verb's
  /// "to" dropped, ahead of the source count (David typing "carry" meant 運, not 運ぶ: 65 of the
  /// same 80 screens against 61; practice-sink BATCHES.md, 2026-10-09).
  static let sourceTag = "rung1_local_v7"

  // Every non-blacklist reading, keyed by its hiragana form, across every cached subject.
  private var readingIndex: [String: [Int64]] = [:]
  // Every non-blacklist meaning, normalised, with the subject it belongs to. A flat list rather
  // than a dictionary: near-miss matching has to scan every entry regardless, since the typed
  // text is not the dictionary key.
  private var meaningEntries: [(text: String, subjectId: Int64, rank: Int)] = []
  private var subjectsById: [Int64: TKMSubject] = [:]
  private var kanjiIdByCharacter: [String: Int64] = [:]
  private var radicalIdByCharacter: [String: Int64] = [:]
  /// Subjects that may be offered; nil offers anything (tests that are not about this). The
  /// session refreshes it each time it hands the index out (`CaptureSession.candidateProvider`),
  /// since what counts as learnt grows during a session while the index itself does not change.
  var learnt: Set<Int64>?
  /// v10: the items named before for each asked item and axis, from this phone's own accounts
  /// (`CaptureStore.namedBefore`): what was mixed up before ranks first among its band.
  var namedBefore: [NamedBeforeKey: Set<Int64>] = [:]
  /// Batch 3, C: the learner's kanji swaps by the kanji that went wrong (`KanjiSwaps.load`).
  var swaps: [Int64: [KanjiSwaps.Swap]] = [:]

  /// Whether a subject may be offered (or searched for, in review): its lesson was started.
  func isOffered(_ subjectId: Int64) -> Bool { learnt?.contains(subjectId) ?? true }

  func subject(_ subjectId: Int64) -> TKMSubject? { subjectsById[subjectId] }

  /// - Parameter learnt: the subjects whose lessons have been started. Everything is still indexed,
  ///   because a learnt item's structure runs through its components, but only these are offered.
  init(subjects: [TKMSubject], learnt: Set<Int64>? = nil) {
    self.learnt = learnt
    for subject in subjects {
      subjectsById[subject.id] = subject
      if subject.subjectType == .kanji { kanjiIdByCharacter[subject.japanese] = subject.id }
      if subject.subjectType == .radical, !subject.japanese.isEmpty {
        radicalIdByCharacter[subject.japanese] = subject.id
      }
      for reading in subject.readings {
        let key = AnswerChecker.convertKatakanaToHiragana(reading.reading)
        readingIndex[key, default: []].append(subject.id)
      }
      for meaning in subject.meanings where meaning.type != .blacklist {
        let text = AnswerChecker.normalizedString(meaning.meaning, taskType: .meaning)
        let rank = meaning.type == .primary ? 2 : meaning.type == .secondary ? 1 : 0
        meaningEntries.append((text, subject.id, rank))
      }
    }
  }

  /// - Parameters:
  ///   - rawText: the answer as typed, before `AnswerChecker.normalizedString` — this function
  ///     normalises it itself, the same way `AnswerChecker.checkAnswer` does.
  ///   - askedSubjectId: excluded from the result. Proposing "the thing you were asked" back as
  ///     a candidate for its own wrong answer is circular, and can otherwise happen for real: an
  ///     `.OtherKanjiReading` miss is, by definition, an exact match on the asked subject's own
  ///     alternate reading.
  /// - Parameter wordKanji: v9 (the pair screen only): add the kanji of the words in play
  ///   (`CandidateSource.kanjiInWord`, `.kanjiInFamily`).
  /// - Parameter swapped: v10 (batch 3 C): add the kanji swapped before for the asked kanji or
  ///   the asked word's (`CandidateSource.swappedBefore`).
  func candidates(forTypedText rawText: String, axis: TaskType,
                  askedSubjectId: Int64, wordKanji: Bool = false,
                  swapped: Bool = false) -> [Candidate] {
    var sourcesBySubject: [Int64: Set<CandidateSource>] = [:]
    var viaWord: [Int64: Int64] = [:]
    var splitReading: [Int64: String] = [:]
    var looksLikeReplaced = Set<Int64>()
    var meaningRank: [Int64: Int] = [:]
    var asTyped = Set<Int64>()
    var meaningDistance = [Int64: Int]()
    var meaningNearest = [Int64: String]()
    var swapWord = [Int64: Int64]()
    func add(_ subjectId: Int64, _ source: CandidateSource) {
      guard subjectId != askedSubjectId, learnt?.contains(subjectId) ?? true else { return }
      sourcesBySubject[subjectId, default: []].insert(source)
    }

    switch axis {
    case .reading:
      let typed = AnswerChecker.convertKatakanaToHiragana(AnswerChecker.normalizedString(rawText,
                                                                                         taskType: .reading))
      for subjectId in readingIndex[typed] ?? [] { add(subjectId, .readingExact) }
      for (reading, subjectIds) in readingIndex {
        guard reading != typed else { continue } // already exact; not a "near" miss
        let distance = Int(typed.levenshteinDistance(to: reading))
        if distance <= CandidateProvider.kanaTolerance(reading) {
          for subjectId in subjectIds { add(subjectId, .readingNearMiss) }
        } else if distance == 1, CandidateProvider.isOneSoundAway(typed: typed, reading: reading) {
          for subjectId in subjectIds { add(subjectId, .readingLabelledEdit) }
        }
      }

    case .meaning:
      let typed = AnswerChecker.normalizedString(rawText, taskType: .meaning)
      // Compared without WaniKani's leading "to ": it is the English verb form, not part of what
      // was meant. Kept in, it is three characters every verb shares, and under the checker's
      // tolerance it let "to mix" match "to die" and crowd real siblings out of the list
      // (seen 2026-09-23: five such matches pushed 交わる out of 交じる's candidates). Without it,
      // "disconnect" is exactly "To Disconnect", as it should be.
      // One asymmetry: typing a verb ("to mix") is only an exact match for a verb meaning. The
      // radical and the kanji whose meaning is plain "Mix" are still found, as near-misses, but
      // they must not outrank the verbs the learner was reaching for. Typing without the "to"
      // ("disconnect") is exact for either, since learners drop it all the time.
      let typedCore = CandidateProvider.meaningCore(typed)
      let typedIsVerb = typedCore != typed
      for (text, subjectId, rank) in meaningEntries {
        let core = CandidateProvider.meaningCore(text)
        if text == typed || (!typedIsVerb && core == typedCore) {
          add(subjectId, .meaningExact)
          meaningRank[subjectId] = max(meaningRank[subjectId] ?? -1, rank)
          if text == typed { asTyped.insert(subjectId) }
        } else {
          let distance = Int(core.levenshteinDistance(to: typedCore))
          if distance <= CandidateProvider.distanceTolerance(core) {
            add(subjectId, .meaningNearMiss)
            if distance < meaningDistance[subjectId] ?? .max {
              meaningDistance[subjectId] = distance
              meaningNearest[subjectId] = core
            }
          }
        }
      }
      if let asked = subjectsById[askedSubjectId] {
        for blacklisted in asked.meanings where blacklisted.type == .blacklist {
          let blacklistedText = AnswerChecker.normalizedString(blacklisted.meaning,
                                                               taskType: .meaning)
          guard blacklistedText == typed else { continue }
          for (text, subjectId, _) in meaningEntries where text == blacklistedText {
            add(subjectId, .blacklistMatch)
          }
        }
      }
    }

    if let asked = subjectsById[askedSubjectId], asked.hasKanji {
      for id in asked.kanji.visuallySimilarKanjiIds where subjectsById[id] != nil {
        add(id, .visuallySimilar)
      }
      for character in asked.kanji.visuallySimilarKanji {
        if let id = kanjiIdByCharacter[String(character)] { add(id, .visuallySimilar) }
      }
    }

    if let asked = subjectsById[askedSubjectId] {
      for componentId in asked.componentSubjectIds {
        guard let component = subjectsById[componentId] else { continue }
        for siblingId in component.amalgamationSubjectIds {
          add(siblingId, .sharesKanji)
        }
      }
    }

    if wordKanji, let asked = subjectsById[askedSubjectId] {
      func addKanji(of word: TKMSubject, _ source: CandidateSource) {
        for kanji in kanjiOf(word) where kanji.id != askedSubjectId {
          add(kanji.id, source)
          if sourcesBySubject[kanji.id]?.contains(source) == true, viaWord[kanji.id] == nil {
            viaWord[kanji.id] = word.id
          }
        }
      }
      // The asked word's own kanji.
      if asked.subjectType == .vocabulary { addKanji(of: asked, .kanjiInWord) }
      // The kanji of a word that what was typed exactly is: its reading or its English.
      let exact: Set<CandidateSource> = [.readingExact, .meaningExact, .blacklistMatch]
      let typedWords = sourcesBySubject
        .filter { !$0.value.isDisjoint(with: exact) }
        .compactMap { subjectsById[$0.key] }
        .filter { $0.subjectType == .vocabulary }
        .sorted { $0.id < $1.id }
      for word in typedWords { addKanji(of: word, .kanjiInWord) }
      // A kanji the typed reading has in place of one of the asked word's (readings only, a word
      // of kanji alone): its other kanji's readings stripped from the front and the back, one
      // slot left, and what is left read exactly by a kanji.
      if axis == .reading, asked.subjectType == .vocabulary {
        let typed = AnswerChecker.convertKatakanaToHiragana(AnswerChecker.normalizedString(rawText,
                                                                                           taskType: .reading))
        if let (slot, left) = replacedSlot(typed, in: asked) {
          for id in readingIndex[left] ?? [] {
            guard let kanji = subjectsById[id], kanji.subjectType == .kanji,
                  !kanjiOf(asked).contains(where: { $0.id == id }) else { continue }
            add(id, .kanjiInTypedWord)
            guard sourcesBySubject[id]?.contains(.kanjiInTypedWord) == true else { continue }
            splitReading[id] = left
            if looksAlike(slot, kanji) { looksLikeReplaced.insert(id) }
          }
        }
      }
      // The kanji of the learnt words the asked kanji is in.
      if asked.subjectType == .kanji {
        for wordId in asked.amalgamationSubjectIds.sorted() where isOffered(wordId) {
          if let word = subjectsById[wordId] { addKanji(of: word, .kanjiInFamily) }
        }
      }
    }

    if swapped, let asked = subjectsById[askedSubjectId] {
      for kanji in kanjiOf(asked) {
        for swap in swaps[kanji.id] ?? [] where axis == .reading || swap.named {
          add(swap.given, .swappedBefore)
          if sourcesBySubject[swap.given]?.contains(.swappedBefore) == true,
             swapWord[swap.given] == nil {
            swapWord[swap.given] = swap.word
          }
        }
      }
    }

    return sourcesBySubject
      .map { Candidate(subjectId: $0.key, sources: $0.value,
                       meaningRank: $0.value.contains(.meaningExact)
                         ? meaningRank[$0.key] ?? -1 : -1,
                       asTyped: $0.value.contains(.meaningExact) && asTyped.contains($0.key),
                       viaWord: viaWord[$0.key], splitReading: splitReading[$0.key],
                       looksLikeReplaced: looksLikeReplaced.contains($0.key),
                       meaningDistance: meaningDistance[$0.key],
                       meaningNearest: meaningNearest[$0.key], swapWord: swapWord[$0.key]) }
      .sorted { $0.subjectId < $1.subjectId }
  }

  /// Batch 3, section B: which kanji of the asked word a picked kanji stands in for, when the
  /// phone can tell without asking. A word only (two kanji or more), and a kanji pick only:
  /// - `own_kanji`: the pick is one of the word's own kanji (資金 answered as 資): the word taken
  ///   for its kanji; `meant` and `given` are the same;
  /// - `swap`: the typed reading has the pick's reading in one kanji's place (脱衣 typed だつふく:
  ///   服 for 衣), as `kanji_in_typed_word` finds it;
  /// - `look_alike`: the pick looks like exactly one of the word's kanji (統 for 総 in 総合), on
  ///   WaniKani's list or by a shared radical.
  /// Anything else (努力 named 勢) is nil: the whole item, as before.
  func partPick(_ chosen: Int64, typed: String, axis: TaskType, asked: TKMSubject) -> PartPick? {
    guard asked.subjectType == .vocabulary, let pick = subjectsById[chosen],
          pick.subjectType == .kanji else { return nil }
    let kanji = asked.japanese.compactMap { kanjiIdByCharacter[String($0)] }
      .compactMap { subjectsById[$0] }
    guard kanji.count >= 2 else { return nil }
    if let i = kanji.firstIndex(where: { $0.id == chosen }) {
      return PartPick(meant: chosen, given: chosen, position: i, via: "own_kanji")
    }
    if axis == .reading {
      let text = AnswerChecker.convertKatakanaToHiragana(AnswerChecker.normalizedString(typed,
                                                                                        taskType: .reading))
      if let (slot, left) = replacedSlot(text, in: asked),
         pick.readings
         .contains(where: { AnswerChecker.convertKatakanaToHiragana($0.reading) == left }),
         let i = kanji.firstIndex(where: { $0.id == slot.id }) {
        return PartPick(meant: slot.id, given: chosen, position: i, via: "swap")
      }
    }
    let alike = kanji.indices.filter { looksAlike(kanji[$0], pick) }
    if alike.count == 1, let i = alike.first {
      return PartPick(meant: kanji[i].id, given: chosen, position: i, via: "look_alike")
    }
    return nil
  }

  /// For a word of kanji alone and a typed reading: the one kanji slot left when the other kanji's
  /// readings are stripped from the front and the back, and the kana left for it. Nil when no
  /// single slot is left, or nothing is left for it.
  private func replacedSlot(_ typed: String, in word: TKMSubject) -> (TKMSubject, String)? {
    let kanji = word.japanese.compactMap { kanjiIdByCharacter[String($0)] }
      .compactMap { subjectsById[$0] }
    guard kanji.count >= 2, kanji.count == word.japanese.count else { return nil }
    let readings = { (k: TKMSubject) in
      k.readings.map { AnswerChecker.convertKatakanaToHiragana($0.reading) }
        .filter { !$0.isEmpty }.sorted { $0.count > $1.count }
    }
    var rest = typed
    var first = 0, last = kanji.count - 1
    while first < last,
          let r = readings(kanji[first])
          .first(where: { rest.hasPrefix($0) && rest.count > $0.count }) {
      rest.removeFirst(r.count)
      first += 1
    }
    while last > first,
          let r = readings(kanji[last])
          .first(where: { rest.hasSuffix($0) && rest.count > $0.count }) {
      rest.removeLast(r.count)
      last -= 1
    }
    guard first == last, !rest.isEmpty,
          !readings(kanji[first]).contains(rest) else { return nil }
    return (kanji[first], rest)
  }

  // MARK: - Ranking

  /// Puts the candidates worth showing first: an exact match (reading or meaning) outranks a
  /// near-miss or a structural one, more independent evidence outranks less, and subject id
  /// breaks any remaining tie so the order is deterministic. Used to decide which few candidates
  /// a UI shows, not part of `candidates(forTypedText:axis:askedSubjectId:)` itself, because that
  /// function's own contract is "sorted by subject id" for anyone reading the full set.
  static func rank(_ candidates: [Candidate],
                   affinity: (Int64) -> Int = { _ in 0 }) -> [Candidate] {
    candidates.sorted { lhs, rhs in
      // v9: a kanji found only in a word in play comes after everything found otherwise; the
      // asked word's or the typed word's before the family's. Neither counts as evidence below.
      let lhsStrong = lhs.sources.subtracting(CandidateSource.wordKanji)
      let rhsStrong = rhs.sources.subtracting(CandidateSource.wordKanji)
      if lhsStrong.isEmpty != rhsStrong.isEmpty { return !lhsStrong.isEmpty }
      if lhsStrong.isEmpty {
        let lhsTyped = lhs.sources.contains(.kanjiInTypedWord)
        let rhsTyped = rhs.sources.contains(.kanjiInTypedWord)
        if lhsTyped != rhsTyped { return lhsTyped }
        if lhsTyped, lhs.looksLikeReplaced != rhs.looksLikeReplaced { return lhs.looksLikeReplaced }
        let lhsInWord = lhs.sources.contains(.kanjiInWord)
        let rhsInWord = rhs.sources.contains(.kanjiInWord)
        if lhsInWord != rhsInWord { return lhsInWord }
      }
      let lhsExact = lhs.sources.contains(.readingExact) || lhs.sources.contains(.meaningExact)
      let rhsExact = rhs.sources.contains(.readingExact) || rhs.sources.contains(.meaningExact)
      if lhsExact != rhsExact { return lhsExact }
      // v7: among exact matches, one as typed before one that needed a verb's "to" dropped.
      if lhsExact, rhsExact, lhs.asTyped != rhs.asTyped { return lhs.asTyped }
      if lhsStrong.count != rhsStrong.count { return lhsStrong.count > rhsStrong.count }
      // Then the kind of thing that was asked: a verb's siblings that are verbs before the nouns
      // that merely share its kanji, and a kanji's neighbours that are kanji before words.
      let lhsAffinity = affinity(lhs.subjectId)
      let rhsAffinity = affinity(rhs.subjectId)
      if lhsAffinity != rhsAffinity { return lhsAffinity > rhsAffinity }
      // Structural evidence before a guess at a typo: WaniKani's own look-alike list first (it
      // names the pairs people actually confuse), then a shared kanji, then a near-miss.
      let lhsLookAlike = lhs.sources.contains(.visuallySimilar)
      let rhsLookAlike = rhs.sources.contains(.visuallySimilar)
      if lhsLookAlike != rhsLookAlike { return lhsLookAlike }
      let lhsSibling = lhs.sources.contains(.sharesKanji)
      let rhsSibling = rhs.sources.contains(.sharesKanji)
      if lhsSibling != rhsSibling { return lhsSibling }
      // v6: the same English as its main meaning before as an extra one (教訓's Lesson is its
      // primary; 勉強 merely accepts it).
      if lhs.meaningRank != rhs.meaningRank { return lhs.meaningRank > rhs.meaningRank }
      return lhs.subjectId < rhs.subjectId
    }
  }

  /// `rank`, with affinity to the asked subject: 2 for the same kind of item and, for
  /// vocabulary, the same broad part of speech (verb, adjective, or anything else); 1 for the same
  /// kind of item only; 0 otherwise.
  func ranked(_ candidates: [Candidate], askedSubjectId: Int64) -> [Candidate] {
    guard let asked = subjectsById[askedSubjectId] else { return Self.rank(candidates) }
    let askedClasses = Self.speechClasses(asked)
    return Self.rank(candidates) { [subjectsById] id in
      guard let candidate = subjectsById[id], candidate.subjectType == asked.subjectType else {
        return 0
      }
      guard asked.subjectType == .vocabulary else { return 1 }
      return askedClasses.isDisjoint(with: Self.speechClasses(candidate)) ? 1 : 2
    }
  }

  /// A vocabulary item's broad parts of speech: "verb", "adjective", or the raw value otherwise.
  static func speechClasses(_ subject: TKMSubject) -> Set<String> {
    guard subject.hasVocabulary else { return [] }
    return Set(subject.vocabulary.partsOfSpeech.map { pos in
      switch pos {
      case .intransitiveVerb, .transitiveVerb, .ichidanVerb, .godanVerb, .suruVerb:
        return "verb"
      case .naAdjective, .iAdjective, .noAdjective, .adjective:
        return "adjective"
      default:
        return String(pos.rawValue)
      }
    })
  }

  /// A normalised meaning without WaniKani's leading "to ".
  static func meaningCore(_ normalized: String) -> String {
    normalized.hasPrefix("to ") ? String(normalized.dropFirst(3)) : normalized
  }

  /// A one-character answer: "a" for a meaning, あ for a reading (practice-sink TAXONOMY.md B1),
  /// David's way of saying "I don't know". Only where there is no index to ask (no
  /// `CandidateProvider`); with one, `isBlank(_:axis:asked:)` decides.
  static func isGiveUp(_ rawText: String) -> Bool {
    rawText.trimmingCharacters(in: .whitespacesAndNewlines).count == 1
  }

  // MARK: - One character (David, 2026-11-29)

  /// The kana the phone's kana keypad types with one tap, no swipe: the only single kana that can
  /// be a give-up. Anything needing a swipe (し, ひ, く) was meant.
  static let tapKana: Set<String> = ["あ", "か", "さ", "た", "な", "は", "ま", "や", "ら", "わ"]

  /// Whether an answer says nothing about any other item, so no tiles, no label and, after a
  /// Forgot, the part asked for (TAXONOMY.md B1, without assuming how anyone answers):
  /// - a one-letter meaning, always: no meaning is one letter;
  /// - a single tap kana on a reading, unless a learnt item reads exactly that way and looks like
  ///   the asked item or one of its kanji (`oneKanaLookAlikes`). On David's 182 one-kana wrong
  ///   readings to 2026-11-29: あ had such an item 0 times in 84, and every item he picked after
  ///   one tap kana that the phone can see (条, 委 → 査; 制 → 刺) was one.
  /// A single swipe kana, and anything longer, is an answer.
  func isBlank(_ rawText: String, axis: TaskType, asked: TKMSubject) -> Bool {
    let trimmed = rawText.trimmingCharacters(in: .whitespacesAndNewlines)
    guard trimmed.count == 1 else { return false }
    guard axis == .reading else { return true }
    let kana = AnswerChecker.convertKatakanaToHiragana(trimmed)
    guard Self.tapKana.contains(kana) else { return false }
    return oneKanaLookAlikes(kana, asked: asked).isEmpty
  }

  /// For one tap kana: the learnt items read exactly `kana` that look like the asked item or (for
  /// a word) one of its kanji: on one's WaniKani look-alike list, or sharing a radical. Ranked.
  func oneKanaLookAlikes(_ rawText: String, asked: TKMSubject) -> [Int64] {
    let kana = AnswerChecker
      .convertKatakanaToHiragana(rawText.trimmingCharacters(in: .whitespacesAndNewlines))
    guard Self.tapKana.contains(kana) else { return [] }
    let askedKanji = kanjiOf(asked)
    let ids = (readingIndex[kana] ?? []).filter { id in
      guard id != asked.id, isOffered(id), let candidate = subjectsById[id],
            Self.accepts(candidate, kana) else { return false }
      return kanjiOf(candidate).contains { theirs in
        askedKanji.contains { ours in ours.id != theirs.id && looksAlike(ours, theirs) }
      }
    }
    let unique = Array(Set(ids))
    return ranked(unique.map { Candidate(subjectId: $0, sources: [.readingExact]) },
                  askedSubjectId: asked.id).map { $0.subjectId }
  }

  /// Whether the answer checker takes `kana` as this item's reading (2026-12-06): for a kanji
  /// only its primary readings (an alternate is "another reading of the kanji"), for a word any.
  /// The week-one report found あ given tiles through readings WaniKani doesn't accept, the あ of
  /// 合う, 上がる and 会う (docs/ONE-KANA-WEEK-1.md); 明 is the learnt kanji that is read あ.
  static func accepts(_ subject: TKMSubject, _ kana: String) -> Bool {
    let readings = subject.subjectType == .kanji ? subject.primaryReadings : subject.readings
    return readings.contains { AnswerChecker.convertKatakanaToHiragana($0.reading) == kana }
  }

  /// A kanji itself; a word's kanji; nothing for a radical.
  private func kanjiOf(_ subject: TKMSubject) -> [TKMSubject] {
    switch subject.subjectType {
    case .kanji: return [subject]
    case .vocabulary:
      return subject.componentSubjectIds.compactMap { subjectsById[$0] }
        .filter { $0.subjectType == .kanji }
    default: return []
    }
  }

  /// Two kanji WaniKani lists as looking alike (either way round), or that share a radical.
  private func looksAlike(_ a: TKMSubject, _ b: TKMSubject) -> Bool {
    func lists(_ x: TKMSubject, _ y: TKMSubject) -> Bool {
      guard x.hasKanji else { return false }
      return x.kanji.visuallySimilarKanjiIds.contains(y.id)
        || (!y.japanese.isEmpty && x.kanji.visuallySimilarKanji.contains(y.japanese))
    }
    if lists(a, b) || lists(b, a) { return true }
    let radicals = { (x: TKMSubject) in
      Set(x.componentSubjectIds.filter { self.subjectsById[$0]?.subjectType == .radical })
    }
    return !radicals(a).isDisjoint(with: radicals(b))
  }

  // MARK: - Why a candidate is there

  /// The short tags a candidate's tile shows (David, 2026-09-24): what the match was based on,
  /// then how the two items are built, at most one of each. Never a sentence, and never anything
  /// about the asked item's own answer: a tile only says how *it* relates to what was typed and to
  /// the asked item's characters, both already on screen.
  /// - "same English" / "close English" / "known mix-up" (WaniKani's blacklist names it);
  /// - "same reading" / "close reading"; "looks alike";
  /// - "part of it" (資 for 資本: a word given its kanji's meaning is M5, not a misidentification),
  ///   "contains it" (丁度いい for 丁度), or "shares 本" for another word with a kanji in common.
  /// - v9: "reads ふく" for a kanji the typed reading has in place of one of the asked word's;
  ///   "in 衣服" for a kanji found only in a word in play (`viaWord`), other than the asked word
  ///   itself, which says "part of it".
  static func tags(for candidate: Candidate, subject: TKMSubject, asked: TKMSubject,
                   viaWord: TKMSubject? = nil, standsFor: TKMSubject? = nil,
                   swapWord: TKMSubject? = nil) -> [String] {
    let s = candidate.sources
    var tags = [String]()
    // Batch 3, B: a kanji standing in for one of the asked word's says which ("for 衣").
    if let part = standsFor, part.id != subject.id, !part.japanese.isEmpty {
      tags.append("for \(part.japanese)")
    } else if s.contains(.swappedBefore), !s.contains(.readingExact), !s.contains(.meaningExact) {
      // Batch 3 C: "swapped in 脱衣", or "swapped before" in the word itself.
      if let word = swapWord, word.id != asked.id, !word.japanese.isEmpty {
        tags.append("swapped in \(word.japanese)")
      } else {
        tags.append("swapped before")
      }
    } else if s.isSubset(of: CandidateSource.wordKanji) {
      if let kana = candidate.splitReading, s.contains(.kanjiInTypedWord) {
        tags.append("reads \(kana)")
      } else if let word = viaWord, word.id != asked.id, !word.japanese.isEmpty {
        tags.append("in \(word.japanese)")
      }
    }
    if s.contains(.meaningExact) { tags.append("same English") }
    else if s.contains(.blacklistMatch) { tags.append("known mix-up") }
    else if s.contains(.meaningNearMiss) { tags.append("close English") }
    else if s.contains(.readingExact) { tags.append("same reading") }
    else if s.contains(.readingNearMiss) || s.contains(.readingLabelledEdit) {
      tags.append("close reading")
    } else if s.contains(.visuallySimilar) { tags.append("looks alike") }

    let mine = subject.japanese, theirs = asked.japanese
    if !mine.isEmpty, !theirs.isEmpty, mine != theirs {
      if theirs.contains(mine) { tags.append("part of it") }
      else if mine.contains(theirs) { tags.append("contains it") }
      else if let shared = mine.first(where: { theirs.contains($0) && $0.isKanjiCharacter }) {
        tags.append("shares \(shared)")
      }
    }
    if tags.count < 2, s.contains(.visuallySimilar), !tags.contains("looks alike") {
      tags.append("looks alike")
    }
    return Array(tags.prefix(2))
  }

  // MARK: - Tolerances

  /// Deliberately mirrors `AnswerChecker`'s own private `distanceTolerance(_:)` exactly, because
  /// this source's whole point is to find what the checker itself would have accepted, computed
  /// in reverse across every subject rather than just the one that was asked. `AnswerChecker.swift`
  /// is not touched (CAPTURE.md section 3), so this is a second copy of the same three-line
  /// formula rather than a shared one; `testMeaningToleranceMirrorsTheCheckersOwnFormula` in
  /// `CandidateProviderTest` is the check that the two have not drifted apart.
  static func distanceTolerance(_ text: String) -> Int {
    if text.count <= 3 { return 0 }
    if text.count <= 5 { return 1 }
    if text.count <= 7 { return 2 }
    return Int(2 + 1 * floor(Double(text.count) / 7))
  }

  /// Unlike `distanceTolerance`, this mirrors nothing: `AnswerChecker` has no fuzzy reading
  /// match at all, so there is no existing formula to match. A judgement call, revisable by
  /// design — what is captured is irrecoverable, what a near-miss threshold means is not.
  static func kanaTolerance(_ reading: String) -> Int {
    if reading
      .count <= 2 { return 0 } // one or two mora: an edit distance of 1 is nearly everything
    return reading.count <= 5 ? 1 : 2
  }

  /// v4, where `kanaTolerance` allows nothing: both two mora, and one substitution that changes
  /// only a vowel or only a voicing mark (practice-sink TAXONOMY.md section 11a). Deliberately
  /// narrow:
  /// - Two mora, never one. A one-mora reading has a handful of such neighbours, each shared by
  ///   dozens of kanji, so they say nothing about which one was meant.
  /// - Vowel or voicing only. A consonant change matches nearly any reading (たば: たま, たら,
  ///   たな...). A length, small-kana or spelling change (こお for こう) describes a word spelt
  ///   wrong, not a neighbour reached for.
  static func isOneSoundAway(typed: String, reading: String) -> Bool {
    let d = KanaDiff.diff(target: reading, typed: typed)
    guard d.targetMorae.count == 2, d.typedMorae.count == 2, d.edits.count == 1,
          let edit = d.edits.first, edit.op == "sub" else { return false }
    return edit.labels == ["vowel_quality"] || edit.labels == ["voicing"]
  }
}

// MARK: - The pair screen's tiles (v8, 2026-11-17)

/// FORK-ONLY. One tile on the post-review pair screen (japanese-apps docs/PAIR-SCREEN-SPEC.md
/// §2, step 3). A kanji and a word with the same characters (束 and 束) are one tile, which counts
/// as one of the two: the asked item's type, unless only the other twin carries what was typed (a
/// reading, or an accepted meaning), as 低 typed そこ means the word 底. Both ids are recorded.
/// Batch 3, section B: the kanji of the asked word a picked kanji stands in for
/// (`CandidateProvider.partPick`). `position` counts the word's kanji from 0.
struct PartPick: Equatable {
  let meant: Int64
  let given: Int64
  let position: Int
  /// `own_kanji`, `swap` or `look_alike`.
  let via: String
}

struct PairTile: Equatable {
  /// The item the tile counts as. For a twin tile, with both twins' sources.
  var candidate: Candidate
  /// The other twin's id, when the tile stands for both.
  var twinId: Int64?
  /// v9 (2026-11-30): the radical drawn the same as this kanji (口 the radical, 口 the kanji),
  /// when it is learnt. One tile stands for both, and picking it records both ids (David:
  /// picking the radical means the core of the character was misread, which can be the kanji).
  var radicalId: Int64? = nil
  /// Whether it was the radical, not the kanji, that the finder found: the tile says so.
  var radicalFound = false

  var subjectId: Int64 { candidate.subjectId }
  /// Every id the tile stands for: the item, its twin, its radical.
  var ids: [Int64] { [subjectId] + [twinId, radicalId].compactMap { $0 } }
}

/// Which of the pair screen's finders: v8 (2026-11-17), v9 (2026-11-30) or v10 (batch 3, tiles
/// ranked by mistake type). v8 is kept for the replay that compares them (TileReplayTest).
enum PairFinder: String {
  case v8 = "rung1_local_v8"
  case v9 = "rung1_local_v9"
  case v10 = "rung1_local_v10"

  /// The live split for v10 (batch 3, section A): half the attempts keep v9's order, half get
  /// v10's, both in the same weeks. Keyed on the attempt like the 1-in-5 samples, on byte 2 (byte
  /// 0 is the unlabelled-label sample, byte 1 the tile shuffle), so the three never coincide. The
  /// arm is recorded as the screen's `candidate_source`.
  static func of(_ attemptId: UUID) -> PairFinder {
    attemptId.uuid.2 % 2 == 0 ? .v10 : .v9
  }
}

/// An asked item and axis, for `CandidateProvider.namedBefore`.
struct NamedBeforeKey: Hashable {
  let subjectId: Int64
  let reading: Bool
  init(_ subjectId: Int64, _ axis: TaskType) {
    self.subjectId = subjectId
    reading = axis == .reading
  }
}

extension CandidateProvider {
  /// The pair screen's `candidate_source`: v7's matching and ranking, with twins merged into one
  /// tile and the tiles that relate to the part the learner named ranked first. The in-review
  /// screen stays on `sourceTag`. v9 (2026-11-30): a radical is folded into the kanji drawn the
  /// same, and the kanji of the words in play are candidates, after everything else.
  static let pairSourceTag = PairFinder.v9.rawValue

  /// v10 (batch 3, section A): the order depends on the mistake. Each candidate gets a band by
  /// the asked item's kind and the axis; among exact reading matches, what was named before for
  /// this item comes first, then what looks like it; `rank`'s order breaks the rest. Bands, first
  /// to last:
  /// - kanji reading: reads exactly what was typed; look-alikes and shared parts; anything else;
  ///   the kanji of words in play;
  /// - word reading: reads exactly what was typed, or a swapped kanji that looks like the one it
  ///   replaces; look-alikes and words sharing a kanji; anything else (near misses); the kanji of
  ///   words in play. Typed in three kana or more, the middle two are one band, the reading
  ///   closest to what was typed first;
  /// - kanji (or radical) meaning: the meaning snap; accepts the typed English; look-alikes;
  ///   anything else (shared parts, close meanings); the kanji of words in play;
  /// - word meaning: the meaning snap; accepts the typed English, or shares a kanji; anything else
  ///   (close meanings); the kanji of words in play (parts).
  /// The meaning snap is the meaning near misses closest to the typed English, when nothing
  /// accepts it exactly: the likely typo.
  func rankedByMistake(_ ranked: [Candidate], axis: TaskType, asked: TKMSubject,
                       typed rawText: String = "") -> [Candidate] {
    let before = namedBefore[NamedBeforeKey(asked.id, axis)] ?? []
    let word = asked.subjectType == .vocabulary
    // A word reading typed in three kana or more: the words sharing a kanji, the look-alikes and
    // the near misses are one band, closest reading to what was typed first (坊主 typed ぼうしゅ:
    // 防止 ぼうし is one kana off, 主人 しゅじん four). Shorter answers are one kana from too much
    // (よい), so there the shared kanji keep their place ahead (David, 2026-11-30).
    let typedKana = AnswerChecker.convertKatakanaToHiragana(AnswerChecker.normalizedString(rawText,
                                                                                           taskType: .reading))
    let byCloseness = axis == .reading && word && typedKana.count > 2
    func kanaDistance(_ c: Candidate) -> Int {
      (subjectsById[c.subjectId]?.readings ?? [])
        .map { Int(typedKana.levenshteinDistance(to: AnswerChecker
            .convertKatakanaToHiragana($0.reading))) }
        .min() ?? .max
    }
    var snapped = Set<Int64>()
    if axis == .meaning, !ranked.contains(where: { $0.sources.contains(.meaningExact) }),
       let closest = ranked.compactMap(\.meaningDistance).min() {
      let nearest = ranked.filter { $0.meaningDistance == closest }
      // Only one English that close: two ("collar": dollar, cellar) is a guess, not a typo.
      if Set(nearest.compactMap(\.meaningNearest)).count == 1 {
        snapped = Set(nearest.map(\.subjectId))
      }
    }
    func band(_ c: Candidate) -> Int {
      let s = c.sources
      let wordKanjiOnly = s.subtracting(CandidateSource.wordKanji).isEmpty
      let swapLooks = s.contains(.kanjiInTypedWord) && c.looksLikeReplaced
      let looks = s.contains(.visuallySimilar)
      let shares = s.contains(.sharesKanji)
      switch (axis, word) {
      case (.reading, false):
        if s.contains(.readingExact) || s.contains(.swappedBefore) { return 0 }
        if wordKanjiOnly { return 3 }
        return looks || shares ? 1 : 2
      case (.reading, true):
        if s.contains(.readingExact) || s.contains(.swappedBefore) || swapLooks { return 0 }
        if wordKanjiOnly { return 3 }
        if byCloseness { return 1 }
        return looks || shares ? 1 : 2
      case (_, false):
        if snapped.contains(c.subjectId) { return 0 }
        if s.contains(.meaningExact) || s.contains(.swappedBefore) { return 1 }
        if wordKanjiOnly { return 4 }
        return looks ? 2 : 3
      case (_, true):
        if snapped.contains(c.subjectId) { return 0 }
        if s.contains(.meaningExact) || shares || s.contains(.swappedBefore) { return 1 }
        return wordKanjiOnly ? 3 : 2
      }
    }
    // Among the exact reading matches: what was named before for this item, then look-alikes,
    // then the rest; a swapped kanji (word readings) after them, as it reads only part of what
    // was typed. Elsewhere `rank`'s order stands.
    // A swap made before (batch 3 C) comes after the exact matches and before a swapped kanji
    // seen only now: below what this item was itself taken for, above the general look-alikes.
    func within(_ c: Candidate, band: Int) -> Int {
      if byCloseness, band == 1 { return kanaDistance(c) }
      let swapped = c.sources.contains(.swappedBefore)
      guard axis == .reading, band == 0 else {
        return band == 1 && swapped && !c.sources.contains(.meaningExact) ? 1 : 0
      }
      let exact = c.sources.contains(.readingExact)
      if before.contains(c.subjectId) { return 0 }
      if exact { return c.sources.contains(.visuallySimilar) ? 1 : 2 }
      return swapped ? 3 : 4
    }
    // Then, among the exact reading matches, more evidence first and then the level nearest the
    // asked item's: of a dozen kanji read じょう, the ones learnt around the same time (on the
    // replay, 1 Oct to 28 Nov, 11 more searched picks on a tile, 22 tile picks up and 5 down).
    func closeness(_ c: Candidate, band: Int) -> (Int, Int) {
      guard axis == .reading, band == 0, c.sources.contains(.readingExact) else { return (0, 0) }
      let level = subjectsById[c.subjectId].map { Int($0.level) } ?? 0
      return (-c.sources.subtracting(CandidateSource.wordKanji).count,
              abs(level - Int(asked.level)))
    }
    return ranked.enumerated()
      .map { i, c -> (Int, Int, Int, Int, Int, Candidate) in
        let b = band(c)
        let (evidence, distance) = closeness(c, band: b)
        return (b, within(c, band: b), evidence, distance, i, c)
      }
      .sorted { ($0.0, $0.1, $0.2, $0.3, $0.4) < ($1.0, $1.1, $1.2, $1.3, $1.4) }
      .map(\.5)
  }

  /// The learnt radical drawn the same as `kanji` (their characters match), if there is one.
  func identicalRadical(ofKanji kanji: TKMSubject) -> Int64? {
    guard kanji.subjectType == .kanji, !kanji.japanese.isEmpty else { return nil }
    return radicalIdByCharacter[kanji.japanese].flatMap { isOffered($0) ? $0 : nil }
  }

  /// The learnt kanji drawn the same as `radical`, if there is one.
  func identicalKanji(ofRadical radical: TKMSubject) -> Int64? {
    guard radical.subjectType == .radical, !radical.japanese.isEmpty else { return nil }
    return kanjiIdByCharacter[radical.japanese].flatMap { isOffered($0) ? $0 : nil }
  }

  /// The item a label names, as the tiles show it (v9): a radical stands as the learnt kanji drawn
  /// the same, unless that kanji is the asked item, as its folded tile does.
  func asTileShowsIt(_ id: Int64?, asked: Int64) -> Int64? {
    guard let id = id, let subject = subjectsById[id],
          let kanji = identicalKanji(ofRadical: subject), kanji != asked else { return id }
    return kanji
  }

  /// The pair screen's tiles, at most `limit`: ranked as in review, twins merged, then (when a
  /// kanji `part` was named) the tiles that relate to it moved to the front, keeping their order.
  /// Nothing is dropped for the part: the set is the same whichever part was named.
  func pairTiles(forTypedText rawText: String, axis: TaskType, asked: TKMSubject,
                 part: String?, limit: Int = 8, finder: PairFinder = .v9) -> [PairTile] {
    // v10: one tap kana keeps v9's row, its look-alikes first (`isBlank` has let it through).
    let oneKana = axis == .reading && !oneKanaLookAlikes(rawText, asked: asked).isEmpty
    let finder = finder == .v10 && oneKana ? .v9 : finder
    let v9OrLater = finder != .v8
    var ranked = self.ranked(candidates(forTypedText: rawText, axis: axis,
                                        askedSubjectId: asked.id, wordKanji: v9OrLater,
                                        swapped: finder == .v10),
                             askedSubjectId: asked.id)
    if finder == .v10 { ranked = rankedByMistake(ranked, axis: axis, asked: asked, typed: rawText) }
    // v9: a kanji the typed reading has in place of one of the asked word's, where it looks like
    // the kanji it replaces (a WaniKani look-alike, or a shared radical, as 統 and 総 share 糸),
    // comes up to just after the leading exact and reading near-miss matches. The rest keep
    // their low place: with all of them up, 総合 typed とうごう had seven "reads とう" tiles
    // crowding out the words sharing 合 (David, 2026-11-30, "look-alikes only").
    if finder == .v9 {
      let moves = { (c: Candidate) -> Bool in
        c.sources.subtracting(CandidateSource.wordKanji).isEmpty
          && c.sources.contains(.kanjiInTypedWord) && c.looksLikeReplaced
      }
      let lead: Set<CandidateSource> = [.readingExact, .meaningExact, .readingNearMiss,
                                        .readingLabelledEdit]
      let moved = ranked.filter(moves)
      if !moved.isEmpty {
        let rest = ranked.filter { !moves($0) }
        let at = rest.firstIndex { $0.sources.isDisjoint(with: lead) } ?? rest.count
        ranked = Array(rest[..<at]) + moved + Array(rest[at...])
      }
    }
    // v9: a radical stands as the kanji drawn the same, where that is learnt and not the asked
    // item; the two candidates become one, where the better of them was.
    var radicalOf = [Int64: Int64]()
    var radicalFound = Set<Int64>()
    if v9OrLater {
      var merged = [Candidate]()
      var at = [Int64: Int]()
      for var candidate in ranked {
        if let subject = subjectsById[candidate.subjectId], subject.subjectType == .radical,
           let kanjiId = identicalKanji(ofRadical: subject), kanjiId != asked.id {
          radicalOf[kanjiId] = subject.id
          radicalFound.insert(kanjiId)
          candidate = Candidate(subjectId: kanjiId, sources: candidate.sources,
                                meaningRank: candidate.meaningRank, asTyped: candidate.asTyped,
                                viaWord: candidate.viaWord)
        }
        if let i = at[candidate.subjectId] {
          merged[i].sources.formUnion(candidate.sources)
          merged[i].meaningRank = max(merged[i].meaningRank, candidate.meaningRank)
          merged[i].asTyped = merged[i].asTyped || candidate.asTyped
          continue
        }
        at[candidate.subjectId] = merged.count
        merged.append(candidate)
      }
      ranked = merged
    }
    var tiles = [PairTile]()
    var tileByCharacters = [String: Int]()
    for candidate in ranked {
      guard let subject = subjectsById[candidate.subjectId] else { continue }
      let characters = subject.japanese
      if !characters.isEmpty, let at = tileByCharacters[characters], tiles[at].twinId == nil,
         let first = subjectsById[tiles[at].subjectId],
         Set([first.subjectType, subject.subjectType]) == [.kanji, .vocabulary] {
        tiles[at] = twinTile(tiles[at].candidate, candidate, asked: asked)
        continue
      }
      if !characters.isEmpty { tileByCharacters[characters] = tiles.count }
      tiles.append(PairTile(candidate: candidate, twinId: nil))
    }
    // One tap kana (2026-11-29): its look-alikes first, then the rest as ranked, to fill the row.
    if axis == .reading {
      let lookAlikes = Set(oneKanaLookAlikes(rawText, asked: asked))
      if !lookAlikes.isEmpty {
        let isLookAlike = { (t: PairTile) in
          lookAlikes.contains(t.subjectId) || t.twinId.map { lookAlikes.contains($0) } ?? false
        }
        tiles = tiles.filter(isLookAlike) + tiles.filter { !isLookAlike($0) }
      }
    }
    if v9OrLater {
      // Every kanji tile carries the radical drawn the same, found or not.
      for i in tiles.indices {
        for id in [tiles[i].subjectId] + (tiles[i].twinId.map { [$0] } ?? []) {
          guard let kanji = subjectsById[id], kanji.subjectType == .kanji,
                let radical = radicalOf[id] ?? identicalRadical(ofKanji: kanji) else { continue }
          tiles[i].radicalId = radical
          tiles[i].radicalFound = radicalFound.contains(id)
        }
      }
    }
    tiles = Array(tiles.prefix(limit))
    guard let part = part, part.count == 1 else { return tiles }
    let related = tiles.filter { relates($0, toKanji: part) }
    return related + tiles.filter { !relates($0, toKanji: part) }
  }

  /// One tile for a kanji and its same-character word, ranked where the better of them was.
  private func twinTile(_ first: Candidate, _ second: Candidate, asked: TKMSubject) -> PairTile {
    let carries = { (c: Candidate) in
      c.sources.contains(.readingExact) || c.sources.contains(.meaningExact)
    }
    let firstIsAskedType = subjectsById[first.subjectId]?.subjectType == asked.subjectType
    let secondIsAskedType = subjectsById[second.subjectId]?.subjectType == asked.subjectType
    // The asked item's type; failing that (a radical asked), the better-ranked one.
    var (counted, other) = !firstIsAskedType && secondIsAskedType
      ? (second, first) : (first, second)
    if !carries(counted), carries(other) { swap(&counted, &other) }
    var merged = counted
    merged.sources.formUnion(other.sources)
    merged.meaningRank = max(counted.meaningRank, other.meaningRank)
    merged.asTyped = counted.asTyped || other.asTyped
    return PairTile(candidate: merged, twinId: other.subjectId)
  }

  /// Whether a tile has to do with the kanji `part`: it is that kanji or contains it (either
  /// twin), or WaniKani lists one as looking like the other.
  func relates(_ tile: PairTile, toKanji part: String) -> Bool {
    let ids = [tile.subjectId] + (tile.twinId.map { [$0] } ?? [])
    let partId = kanjiIdByCharacter[part]
    let partSubject = partId.flatMap { subjectsById[$0] }
    for id in ids {
      guard let subject = subjectsById[id] else { continue }
      if subject.japanese.contains(part) { return true }
      if subject.hasKanji {
        if subject.kanji.visuallySimilarKanji.contains(part) { return true }
        if let partId = partId, subject.kanji.visuallySimilarKanjiIds.contains(partId) {
          return true
        }
      }
      if let partSubject = partSubject, partSubject.hasKanji, subject.subjectType == .kanji {
        if partSubject.kanji.visuallySimilarKanjiIds.contains(id) { return true }
        if !subject.japanese.isEmpty,
           partSubject.kanji.visuallySimilarKanji.contains(subject.japanese) { return true }
      }
    }
    return false
  }
}

private extension Character {
  /// CJK unified ideographs, including 々: what "shares 本" can name.
  var isKanjiCharacter: Bool {
    unicodeScalars.allSatisfy { (0x4E00 ... 0x9FFF).contains($0.value) || $0.value == 0x3005 }
  }
}

/// FORK-ONLY (David, 2026-09-28). The order the in-review tiles are shown in. The ranked order is
/// meant, in time, to be the system's belief about the likeliest cause (practice-sink PLAN.md M7),
/// scored by the learner's accounts. A fixed one attempt in five shows the same tiles shuffled
/// instead: position then carries no information, so how much position alone sways a choice can
/// be measured, and any future ranking can be scored offline against accounts no order steered.
/// The set of tiles is the same either way, so recall does not change. Meant to end (a share of
/// 0) once position bias is measured and the ranking is calibrated.
enum TileOrder: String {
  case ranked
  case shuffled

  /// One attempt in five. Byte 1 of the id, not byte 0: the unlabelled-label sample uses byte 0
  /// (`ShownLabel.isInUnlabelledSample`), and the two samples must not coincide.
  static func of(_ attemptId: UUID) -> TileOrder {
    attemptId.uuid.1 % 5 == 0 ? .shuffled : .ranked
  }

  /// `items` in this order. Shuffled with a generator seeded from the id, so an attempt always
  /// shows the same order.
  func apply<T>(_ items: [T], attemptId: UUID) -> [T] {
    guard self == .shuffled else { return items }
    let b = attemptId.uuid
    let seed = [b.8, b.9, b.10, b.11, b.12, b.13, b.14, b.15]
      .reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
    var rng = SplitMix64(seed: seed)
    return items.shuffled(using: &rng)
  }
}

/// A small seeded generator (SplitMix64), for a shuffle that can be reproduced.
struct SplitMix64: RandomNumberGenerator {
  private var state: UInt64
  init(seed: UInt64) { state = seed }
  mutating func next() -> UInt64 {
    state &+= 0x9E37_79B9_7F4A_7C15
    var z = state
    z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
    z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
    return z ^ (z >> 31)
  }
}
