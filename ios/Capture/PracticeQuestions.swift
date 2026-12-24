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

// FORK-ONLY. The question types of a practice session (build step F2 of japanese-apps
// docs/CUSTODY-STACKS-QUESTIONS.md, "Question types"; D59, D60). Typed recall already exists; the
// four new ones are chosen (or, for composition, assembled) answers whose options a stored rule
// makes:
//
//   which_kanji_means  meaning · to-form · chosen     the item among its look-alikes and the
//                                                      learner's recorded confusions
//   missing_kanji      meaning · to-form · chosen     a word with one kanji blanked, among the
//                                                      sink's kanji swaps and its look-alikes
//   which_word_reads   reading · to-form · chosen     the item among learnt words one KanaDiff
//                                                      edit away
//   composition        construction · to-form         which radical turns a look-alike into the
//                      · chosen or assembled          kanji, or which radicals make it; the kanji
//                                                      named by a meaning, never shown (Dave,
//                                                      2026-12-04: the form gave the answer away)
//   what_does_it_mean  meaning · from-form · chosen   the item's form; pick its meaning among the
//                                                      meanings of its look-alikes and confusions
//   which_reading      reading · from-form · chosen   the item's form; pick its reading among the
//                                                      readings of learnt words one KanaDiff edit
//                                                      away (Dave, 2026-12-20, D68)
//
// Every chosen question has 4 options: the answer, up to 2 neighbours the rule finds, and 1
// random learnt item of the same kind as a control. Fewer than 2 neighbours: the rest are random
// learnt items of the same kind, and the rule records how many were padded. The guessing floor is
// stored with the prompt. No option is another right answer (a homophone, a shared meaning),
// none repeats, and every distractor is learnt (its lesson started).
//
// This file only builds questions. Which steps a session runs, and what counts, is
// `PracticeSession`'s.

enum PracticeQuestionType: String, CaseIterable {
  case typedRecall = "typed_recall"
  case whichKanjiMeans = "which_kanji_means"
  case missingKanji = "missing_kanji"
  case whichWordReads = "which_word_reads"
  case composition
  case whatDoesItMean = "what_does_it_mean"
  case whichReading = "which_reading"

  /// The failed side a step of this type may serve: one link per type, so evidence never
  /// crosses the axis. Composition is its own link and joins only a meaning session. Nil for
  /// typed recall, which serves whichever side it recalls.
  var side: TaskType? {
    switch self {
    case .typedRecall: return nil
    case .whichKanjiMeans, .missingKanji, .composition, .whatDoesItMean: return .meaning
    case .whichWordReads, .whichReading: return .reading
    }
  }

  var title: String {
    switch self {
    case .typedRecall: return "Typed recall"
    case .whichKanjiMeans: return "Which kanji means…"
    case .missingKanji: return "Missing kanji in a word"
    case .whichWordReads: return "Which word reads…"
    case .composition: return "Composition by radical"
    case .whatDoesItMean: return "What does it mean?"
    case .whichReading: return "Which reading?"
    }
  }
}

/// One option on screen.
struct PracticeOption: Equatable {
  enum Rule: String {
    case answer
    case lookAlike = "look_alike"
    case confusion
    case kanjiSwap = "kanji_swap"
    case kanaEdit = "kana_edit"
    /// A radical of the look-alike that the asked kanji does not have.
    case lookAlikePart = "look_alike_part"
    /// The item's own reading with one slip a learner makes: a dropped or added ten-ten
    /// (rendaku), a long or short vowel, a small っ or ゃゅょ (which_reading).
    case nearMiss = "near_miss"
    /// Your own answers (EVIDENCE-DISTRACTORS.md): the latest wrong answer typed in a review
    /// (for an item in Recovery, the one it fell on), then the others, most typed first.
    case fallAnswer = "fall_answer"
    case pastWrong = "past_wrong"
    /// A slip of the kind you make most on this item, or across all items.
    case slipItem = "slip_item"
    case slipLearner = "slip_learner"
    /// The word read with one kanji's other reading.
    case componentReading = "component_reading"
    /// An item the after-review card's candidate finder relates to this one (a shared kanji, a
    /// near reading or meaning, a look-alike), filling a slot nothing above filled, so there are
    /// four options (Dave, 2026-12-20).
    case related
    case control
    case padding
  }

  let subjectId: Int64
  let rule: Rule
  /// What a near miss shows; its `subjectId` is negative and stands for no subject.
  var text: String? = nil

  /// Whether this option is a subject (every option but a near miss).
  var isSubject: Bool { subjectId >= 0 }
}

/// A chosen or assembled question, ready to show and to record.
struct PracticeQuestion: Equatable {
  enum Mode: String {
    case chosen, assembled
  }

  let type: PracticeQuestionType
  let mode: Mode
  /// The item practised.
  let subjectId: Int64
  /// The words of the question: "Which kanji means “injustice”?".
  let ask: String
  /// What the question shows above the options: the meaning, the reading, the word with its
  /// blank, the kanji to build. Japanese text where the question is about Japanese.
  let prompt: String
  /// Under the prompt: the word's gloss for missing_kanji; the look-alike for composition.
  let detail: String?
  /// For composition's chosen form: the look-alike the answer turns into the item.
  let fromSubjectId: Int64?
  let options: [PracticeOption]
  /// One for a chosen question; every radical of the kanji for an assembled one.
  let answers: Set<Int64>
  let ruleName: String
  let padded: Int
  /// The chance of being right by guessing: 1 in the options for a chosen question, 1 in the
  /// sets of that size for an assembled one.
  let floor: Double
  let link: String
  let cue: TrialFacet
  let target: TrialFacet
  /// The trial's direction: `to-form` (pick a form) or `from-form` (pick a meaning).
  var direction = "to-form"
  /// The options are shown by their meanings, not their forms (what_does_it_mean).
  var showsMeanings = false
  /// The options are shown by their readings, not their forms (which_reading).
  var showsReadings = false
  /// The English meaning the question shows, where it shows one: the trial's `prompt_meaning`.
  var promptMeaning: String?

  var picksNeeded: Int { answers.count }

  func isCorrect(_ picked: [Int64]) -> Bool { Set(picked) == answers && picked.count == answers
    .count
  }

  var fields: (options: [PracticeFields.Option], rule: PracticeFields.DistractorRule) {
    (options.map { PracticeFields.Option(subjectId: $0.isSubject ? $0.subjectId : nil,
                                         rule: $0.rule.rawValue, text: $0.text) },
     PracticeFields.DistractorRule(name: ruleName, padded: padded))
  }
}

/// A small seedable generator (SplitMix64), so tests and a recorded seed give the same options.
struct PracticeRandom: RandomNumberGenerator {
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

/// What the questions are built from: every cached subject, what is learnt, the learner's recorded
/// confusions and the sink's kanji swaps.
final class PracticeIndex {
  /// Options on screen for a chosen question.
  static let optionCount = 4
  /// Random learnt items of the same kind among them, always.
  static let controlCount = 1
  static var neighbourSlots: Int { optionCount - 1 - controlCount }

  private let subjectsById: [Int64: TKMSubject]
  private let kanjiIdByCharacter: [String: Int64]
  let learnt: Set<Int64>
  /// What this phone's accounts named for each asked item and axis (`CaptureStore.namedBefore`).
  let confusions: [NamedBeforeKey: Set<Int64>]
  /// The kanji swaps by the kanji that went wrong (`KanjiSwaps.load`).
  let swaps: [Int64: [KanjiSwaps.Swap]]
  /// Wrong answers typed in reviews, by item and axis, newest first (`CaptureStore.reviewWrongs`).
  let wrongs: [NamedBeforeKey: [Wrong]]
  private var learntByKind = [String: [Int64]]()
  private var learnerSlips: [KanaSlips.Kind: Int]?
  private var candidateFinder: CandidateProvider?

  struct Wrong: Equatable {
    var text: String
    /// Seconds since 1970.
    var at: Double
  }

  /// Items never shown as a wrong option, nor as composition's look-alike: their own review is
  /// due now or within `dueSoonWithin`, so a practice question would remind you of them just
  /// before a review that counts, in either arm of the custody test (its review, 2026-12-21; the
  /// phone doesn't know the arms). The item practised is always asked about.
  let dueSoon: Set<Int64>
  /// Two days, the gap custody keeps before a released item's review.
  static let dueSoonWithin: TimeInterval = 2 * 24 * 3600

  /// Which reviews are due by then, of (item, when its review is due).
  static func dueSoon(_ reviews: [(subjectId: Int64, availableAt: Date)],
                      now: Date = Date()) -> Set<Int64> {
    let until = now.addingTimeInterval(dueSoonWithin)
    return Set(reviews.filter { $0.availableAt <= until }.map { $0.subjectId })
  }

  init(subjects: [TKMSubject], learnt: Set<Int64>,
       confusions: [NamedBeforeKey: Set<Int64>] = [:],
       swaps: [Int64: [KanjiSwaps.Swap]] = [:],
       wrongs: [NamedBeforeKey: [Wrong]] = [:], dueSoon: Set<Int64> = []) {
    var byId = [Int64: TKMSubject]()
    var kanji = [String: Int64]()
    for subject in subjects {
      byId[subject.id] = subject
      if subject.subjectType == .kanji { kanji[subject.japanese] = subject.id }
    }
    subjectsById = byId
    kanjiIdByCharacter = kanji
    self.learnt = learnt
    self.confusions = confusions
    self.swaps = swaps
    self.wrongs = wrongs
    self.dueSoon = dueSoon
  }

  func subject(_ id: Int64) -> TKMSubject? { subjectsById[id] }

  /// Every subject indexed, in no particular order.
  var subjects: [TKMSubject] { Array(subjectsById.values) }

  /// `SubjectRef`'s kind: radical, kanji, vocabulary or kana_vocabulary.
  static func kind(_ subject: TKMSubject) -> String { SubjectRef(subject).type }

  /// Learnt subjects of one kind, by id, so a seed always draws the same ones.
  private func learnt(kind: String) -> [Int64] {
    if let cached = learntByKind[kind] { return cached }
    let ids = learnt.filter { id in subjectsById[id].map { Self.kind($0) == kind } ?? false }
      .sorted()
    learntByKind[kind] = ids
    return ids
  }

  /// Every type that can be asked of this item, in `PracticeQuestionType` order.
  func availableTypes(for subjectId: Int64) -> [PracticeQuestionType] {
    var rng = PracticeRandom(seed: 0)
    return PracticeQuestionType.allCases.filter { type in
      type == .typedRecall || question(type, for: subjectId, using: &rng) != nil
    }
  }

  /// The question of this type for the item, or nil when the item cannot have one (a kanji has
  /// no missing kanji; a word has no radicals; nothing learnt to choose from).
  func question<R: RandomNumberGenerator>(_ type: PracticeQuestionType, for subjectId: Int64,
                                          using rng: inout R) -> PracticeQuestion? {
    guard let item = subjectsById[subjectId] else { return nil }
    switch type {
    case .typedRecall: return nil
    case .whichKanjiMeans: return whichKanjiMeans(item, &rng)
    case .missingKanji: return missingKanji(item, &rng)
    case .whichWordReads: return whichWordReads(item, &rng)
    case .composition: return composition(item, &rng)
    case .whatDoesItMean: return whatDoesItMean(item, &rng)
    case .whichReading: return whichReading(item, &rng)
    }
  }

  // MARK: - Which kanji means X

  private func whichKanjiMeans<R: RandomNumberGenerator>(_ item: TKMSubject,
                                                         _ rng: inout R) -> PracticeQuestion? {
    guard item.subjectType == .kanji || item.subjectType == .vocabulary,
          !item.primaryMeaning.isEmpty else { return nil }
    let kind = Self.kind(item)
    let asked = Self.meaning(item.primaryMeaning)
    // Another item that also means X would be a second right answer.
    let allowed = { (id: Int64) -> Bool in
      guard let s = self.subjectsById[id], Self.kind(s) == kind else { return false }
      return !s.meanings.contains { $0.type != .blacklist && Self.meaning($0.meaning) == asked }
    }
    let confused = (confusions[NamedBeforeKey(item.id, .meaning)] ?? []).sorted()
    // A wrong meaning you typed that names a learnt item joins the confusions
    // (EVIDENCE-DISTRACTORS.md).
    let named = pastWrongSubjects(item, .meaning, kind: kind)
    let options = build(answer: item.id, sources: [
      (.confusion, confused), (.pastWrong, named), (.lookAlike, lookAlikes(of: item)),
      (.related, Array(related(item, .meaning).prefix(6))),
    ], kind: kind, allowed: allowed, &rng)
    guard let (opts, padded) = options else { return nil }
    let noun = item.subjectType == .kanji ? "kanji" : "word"
    return PracticeQuestion(type: .whichKanjiMeans, mode: .chosen, subjectId: item.id,
                            ask: "Which \(noun) means “\(item.primaryMeaning)”?",
                            prompt: item.primaryMeaning, detail: nil, fromSubjectId: nil,
                            options: opts, answers: [item.id], ruleName: "which_kanji_means_v1",
                            padded: padded, floor: 1 / Double(opts.count), link: "meaning",
                            cue: TrialFacet(subjectId: item.id, facet: "meaning"),
                            target: TrialFacet(subjectId: item.id, facet: "form"),
                            promptMeaning: item.primaryMeaning)
  }

  // MARK: - Missing kanji in a word

  private func missingKanji<R: RandomNumberGenerator>(_ item: TKMSubject,
                                                      _ rng: inout R) -> PracticeQuestion? {
    guard item.subjectType == .vocabulary, !item.primaryMeaning.isEmpty else { return nil }
    let characters = item.japanese.map { String($0) }
    let kanjiAt = characters.indices.filter { kanjiIdByCharacter[characters[$0]] != nil }
    guard !kanjiAt.isEmpty else { return nil }
    // The blank: a kanji swapped in this very word before, else one with a learnt look-alike,
    // else the first.
    let swappedHere = Set((swaps.values.joined()).filter { $0.word == item.id }.map { $0.meant })
    let position = kanjiAt.first { swappedHere.contains(kanjiIdByCharacter[characters[$0]]!) }
      ?? kanjiAt.first { i in
        let k = subjectsById[kanjiIdByCharacter[characters[i]]!]!
        return lookAlikes(of: k).contains { learnt.contains($0) }
      } ?? kanjiAt[0]
    let blankId = kanjiIdByCharacter[characters[position]]!
    let blank = subjectsById[blankId]!
    // The swaps for this kanji in this word first, then in other words.
    let swapsOfBlank = swaps[blankId] ?? []
    let swapped = swapsOfBlank.filter { $0.word == item.id }.map { $0.given }
      + swapsOfBlank.filter { $0.word != item.id }.map { $0.given }
    var seen = Set<Int64>()
    let swapIds = swapped.filter { seen.insert($0).inserted }
    let others = Set(kanjiAt.compactMap { kanjiIdByCharacter[characters[$0]] })
    let options = build(answer: blankId, sources: [
      (.kanjiSwap, swapIds), (.lookAlike, lookAlikes(of: blank)),
      (.related, Array(related(blank, .meaning).prefix(6))),
    ], kind: "kanji", allowed: { !others.contains($0) }, &rng)
    guard let (opts, padded) = options else { return nil }
    var shown = characters
    shown[position] = "＿"
    return PracticeQuestion(type: .missingKanji, mode: .chosen, subjectId: item.id,
                            ask: "Which kanji is missing?", prompt: shown.joined(),
                            detail: item.primaryMeaning, fromSubjectId: nil, options: opts,
                            answers: [blankId], ruleName: "missing_kanji_v1", padded: padded,
                            floor: 1 / Double(opts.count), link: "meaning",
                            cue: TrialFacet(subjectId: item.id, facet: "meaning"),
                            target: TrialFacet(subjectId: blankId, facet: "form"),
                            promptMeaning: item.primaryMeaning)
  }

  // MARK: - Which word reads X

  private func whichWordReads<R: RandomNumberGenerator>(_ item: TKMSubject,
                                                        _ rng: inout R) -> PracticeQuestion? {
    guard item.subjectType == .kanji || item.subjectType == .vocabulary,
          let first = item.primaryReadings.first else { return nil }
    let kind = Self.kind(item)
    let asked = AnswerChecker.convertKatakanaToHiragana(first.reading)
    let reads = { (s: TKMSubject) in
      s.readings.map { AnswerChecker.convertKatakanaToHiragana($0.reading) }
    }
    // A homophone would be a second right answer.
    let allowed = { (id: Int64) -> Bool in
      guard let s = self.subjectsById[id], Self.kind(s) == kind else { return false }
      return !reads(s).contains(asked)
    }
    // Learnt items of the same kind one kana edit away (KanaDiff: length, voicing, a vowel...),
    // the cheapest first.
    let askedCount = asked.count
    var near = [(cost: Int, id: Int64)]()
    for id in learnt(kind: kind) where id != item.id {
      guard let s = subjectsById[id], let theirs = s.primaryReadings.first else { continue }
      let reading = AnswerChecker.convertKatakanaToHiragana(theirs.reading)
      guard abs(reading.count - askedCount) <= 2, reading != asked else { continue }
      let diff = KanaDiff.diff(target: asked, typed: reading)
      if diff.edits.count == 1 { near.append((diff.cost, id)) }
    }
    let byCost = near.sorted { ($0.cost, $0.id) < ($1.cost, $1.id) }.map { $0.id }
    // A wrong reading you typed that is a learnt word's reading comes first
    // (EVIDENCE-DISTRACTORS.md).
    let named = pastWrongSubjects(item, .reading, kind: kind)
    let options = build(answer: item.id, sources: [(.pastWrong, named), (.kanaEdit, byCost),
                                                   (.related, Array(related(item, .reading)
                                                       .prefix(6)))],
                        kind: kind, allowed: allowed, keepOrder: true, &rng)
    guard let (opts, padded) = options else { return nil }
    let noun = item.subjectType == .kanji ? "kanji" : "word"
    return PracticeQuestion(type: .whichWordReads, mode: .chosen, subjectId: item.id,
                            ask: "Which \(noun) reads \(asked)?", prompt: asked, detail: nil,
                            fromSubjectId: nil, options: opts, answers: [item.id],
                            ruleName: "which_word_reads_v1", padded: padded,
                            floor: 1 / Double(opts.count), link: "reading",
                            cue: TrialFacet(subjectId: item.id, facet: "reading"),
                            target: TrialFacet(subjectId: item.id, facet: "form"))
  }

  // MARK: - Which reading?

  /// The item's primary reading, in hiragana.
  static func reading(_ subject: TKMSubject) -> String? {
    subject.primaryReadings.first.map { AnswerChecker.convertKatakanaToHiragana($0.reading) }
  }

  /// The item shown; pick its reading (which_reading_v3, EVIDENCE-DISTRACTORS.md). The two
  /// wrong options come from your own answers first, in this order: the latest wrong reading you
  /// typed in a review (for a Recovery item, the one it fell on); your other wrong readings for
  /// it, most typed first; a slip of the kind you make most on this item; the word read with one
  /// kanji's other reading; a slip of the kind you make most overall; then any general slip. The
  /// third is a control, the reading of a learnt word of the same kind. No option is a reading
  /// the item accepts, and no two read the same. Text options stand for no subject: their ids are
  /// negative.
  private func whichReading<R: RandomNumberGenerator>(_ item: TKMSubject,
                                                      _ rng: inout R) -> PracticeQuestion? {
    guard item.subjectType == .kanji || item.subjectType == .vocabulary,
          let asked = Self.reading(item) else { return nil }
    let kind = Self.kind(item)
    let accepted = Set(item.readings.map { AnswerChecker.convertKatakanaToHiragana($0.reading) })
    var shown = accepted
    var picked = [(text: String, rule: PracticeOption.Rule)]()
    func take(_ text: String, _ rule: PracticeOption.Rule) {
      guard picked.count < Self.neighbourSlots, !text.isEmpty, !shown.contains(text) else { return }
      shown.insert(text)
      picked.append((text, rule))
    }
    for (text, rule) in pastWrongs(item, .reading) { take(text, rule) }
    // Slips of the kinds this item has shown, most first; ties go to your overall habit.
    let overall = learnerSlipCounts()
    let itemKinds = itemSlipCounts(item, asked: asked).sorted {
      ($0.value, overall[$0.key] ?? 0, $0.key.rawValue) > ($1.value, overall[$1.key] ?? 0,
                                                           $1.key.rawValue)
    }.map { $0.key }
    for k in itemKinds {
      var texts = KanaSlips.slips(of: asked, kinds: [k]).map { $0.text }
      texts.shuffle(using: &rng)
      texts.forEach { take($0, .slipItem) }
    }
    var components = componentReadings(item, asked: asked)
    components.shuffle(using: &rng)
    components.forEach { take($0, .componentReading) }
    let learnerKinds = overall.filter { $0.value > 0 }
      .sorted { ($0.value, $0.key.rawValue) > ($1.value, $1.key.rawValue) }.map { $0.key }
    for k in learnerKinds {
      var texts = KanaSlips.slips(of: asked, kinds: [k]).map { $0.text }
      texts.shuffle(using: &rng)
      if let text = texts.first(where: { !shown.contains($0) }) { take(text, .slipLearner) }
    }
    // Then the general slips, one of each kind first, as v2 did.
    var general = KanaSlips.slips(of: asked)
    general.shuffle(using: &rng)
    var byKind = [KanaSlips.Kind: [String]]()
    general.forEach { byKind[$0.kind, default: []].append($0.text) }
    for round in 0 ..< 4 {
      for k in KanaSlips.Kind.general {
        if let text = byKind[k]?.dropFirst(round).first { take(text, .nearMiss) }
      }
    }
    // Last, readings of related items (the candidate finder), so there are four options.
    for id in related(item, .reading).prefix(6) {
      if let s = subjectsById[id], let r = Self.reading(s) { take(r, .related) }
    }
    guard !picked.isEmpty else { return nil }
    // The control: a learnt word of the same kind, one kana edit away if any, else any.
    let askedCount = asked.count
    let usable = learnt(kind: kind).filter { id in
      guard id != item.id, !dueSoon.contains(id), let s = subjectsById[id],
            let r = Self.reading(s) else { return false }
      return !shown.contains(r)
    }
    let near = usable.filter { id in
      let r = Self.reading(subjectsById[id]!)!
      return abs(r.count - askedCount) <= 2 && KanaDiff.diff(target: asked, typed: r).edits
        .count == 1
    }
    let pool = near.isEmpty ? usable : near
    guard let control = pool.randomElement(using: &rng) else { return nil }
    var options = [PracticeOption(subjectId: item.id, rule: .answer),
                   PracticeOption(subjectId: control, rule: .control)]
    for (i, p) in picked.enumerated() {
      options.append(PracticeOption(subjectId: -Int64(i + 1), rule: p.rule, text: p.text))
    }
    options.shuffle(using: &rng)
    return PracticeQuestion(type: .whichReading, mode: .chosen, subjectId: item.id,
                            ask: "Which reading is right?", prompt: item.japanese, detail: nil,
                            fromSubjectId: nil, options: options, answers: [item.id],
                            ruleName: "which_reading_v3", padded: 0,
                            floor: 1 / Double(options.count), link: "reading",
                            cue: TrialFacet(subjectId: item.id, facet: "form"),
                            target: TrialFacet(subjectId: item.id, facet: "reading"),
                            direction: "from-form", showsReadings: true)
  }

  // MARK: - Your own answers (EVIDENCE-DISTRACTORS.md)

  /// A typed answer that says "I don't know" rather than a guess.
  static func isGiveUp(_ text: String) -> Bool {
    let t = text.trimmingCharacters(in: .whitespaces)
    return t.isEmpty || ["あ", "a", "?", "？", "-", "x"].contains(t.lowercased())
  }

  /// Your wrong answers for the item on this side, as options: the latest first (`fall_answer`),
  /// then the others, most typed first, then most recent (`past_wrong`). Readings in hiragana,
  /// meanings as typed. "I don't know" and anything the item accepts are left out.
  func pastWrongs(_ item: TKMSubject, _ side: TaskType) -> [(String, PracticeOption.Rule)] {
    let list = wrongs[NamedBeforeKey(item.id, side)] ?? []
    var texts = [String]()
    var counts = [String: Int]()
    for wrong in list where !Self.isGiveUp(wrong.text) {
      // A meaning is shown in WaniKani's Title Case, so your own answer doesn't stand out by
      // its lower case.
      let text = side == .reading ? AnswerChecker.convertKatakanaToHiragana(wrong.text)
        : wrong.text.trimmingCharacters(in: .whitespaces).capitalized
      if side == .reading {
        let accepted = item.readings.map { AnswerChecker.convertKatakanaToHiragana($0.reading) }
        if accepted.contains(text) { continue }
      } else if Self.accepts(item, meaning: text) {
        continue
      }
      let key = side == .reading ? text : Self.meaning(text)
      if counts[key] == nil { texts.append(text) }
      counts[key, default: 0] += 1
    }
    guard let latest = texts.first else { return [] }
    let key = { (t: String) in side == .reading ? t : Self.meaning(t) }
    let rest = texts.dropFirst().enumerated().sorted {
      (counts[key($0.element)]!, -$0.offset) > (counts[key($1.element)]!, -$1.offset)
    }.map { $0.element }
    return [(latest, .fallAnswer)] + rest.map { ($0, .pastWrong) }
  }

  /// Learnt items of the item's kind that the after-review card's candidate finder relates to it,
  /// best first: what it would offer had you typed the item's own meaning (or reading) for it.
  /// Shared kanji, near readings and meanings, look-alikes, WaniKani's blacklist.
  func related(_ item: TKMSubject, _ side: TaskType) -> [Int64] {
    if candidateFinder == nil {
      candidateFinder = CandidateProvider(subjects: Array(subjectsById.values), learnt: learnt)
    }
    let finder = candidateFinder!
    let own = side == .reading ? Self.reading(item) : item.primaryMeaning
    guard let typed = own, !typed.isEmpty else { return [] }
    let kind = Self.kind(item)
    return finder.ranked(finder.candidates(forTypedText: typed, axis: side,
                                           askedSubjectId: item.id),
                         askedSubjectId: item.id)
      .map { $0.subjectId }
      .filter { id in
        !dueSoon.contains(id) && (subjectsById[id].map { Self.kind($0) == kind } ?? false)
      }
  }

  /// Learnt items of a kind whose meaning (or reading) is one you've typed for this item: a wrong
  /// answer that names something you know.
  func pastWrongSubjects(_ item: TKMSubject, _ side: TaskType, kind: String) -> [Int64] {
    let typed = pastWrongs(item, side).map { side == .reading ? $0.0 : Self.meaning($0.0) }
    guard !typed.isEmpty else { return [] }
    var out = [Int64]()
    for text in typed {
      for id in learnt(kind: kind) where id != item.id && !out.contains(id) {
        guard let s = subjectsById[id] else { continue }
        let names = side == .reading
          ? s.readings.map { AnswerChecker.convertKatakanaToHiragana($0.reading) }
          : s.meanings.filter { $0.type != .blacklist }.map { Self.meaning($0.meaning) }
        if names.contains(text) { out.append(id) }
      }
    }
    return out
  }

  /// The slip kinds of your wrong readings of this item, counted.
  func itemSlipCounts(_ item: TKMSubject, asked: String) -> [KanaSlips.Kind: Int] {
    var out = [KanaSlips.Kind: Int]()
    for wrong in wrongs[NamedBeforeKey(item.id, .reading)] ?? [] {
      let text = AnswerChecker.convertKatakanaToHiragana(wrong.text)
      if let k = KanaSlips.kind(of: text, right: asked) { out[k, default: 0] += 1 }
    }
    return out
  }

  /// The slip kinds of all your wrong readings in the last 90 days (as pacing's window), counted.
  func learnerSlipCounts(now: Date = Date()) -> [KanaSlips.Kind: Int] {
    if let cached = learnerSlips { return cached }
    let since = now.timeIntervalSince1970 - 90 * 24 * 3600
    var out = [KanaSlips.Kind: Int]()
    for (key, list) in wrongs where key.reading {
      guard let s = subjectsById[key.subjectId], let right = Self.reading(s) else { continue }
      for wrong in list where wrong.at >= since {
        let text = AnswerChecker.convertKatakanaToHiragana(wrong.text)
        if let k = KanaSlips.kind(of: text, right: right) { out[k, default: 0] += 1 }
      }
    }
    learnerSlips = out
    return out
  }

  /// The word read with one of its kanji's other readings in that kanji's place (末 → まつ for
  /// すえ). Found where the reading splits as the kanji's readings followed by the word's kana
  /// (a ten-ten on a later kanji allowed, as rendaku makes it). Kanji items have none: every
  /// reading a kanji has is one WaniKani accepts or asks again for.
  func componentReadings(_ item: TKMSubject, asked: String) -> [String] {
    guard item.subjectType == .vocabulary else { return [] }
    let chars = item.japanese.map { String($0) }
    // Each character: a kanji's readings, or the kana itself.
    let parts: [[String]] = chars.map { c in
      if let id = kanjiIdByCharacter[c], let k = subjectsById[id] {
        return k.readings.map { AnswerChecker.convertKatakanaToHiragana($0.reading) }
      }
      return [AnswerChecker.convertKatakanaToHiragana(c)]
    }
    guard chars.contains(where: { kanjiIdByCharacter[$0] != nil }) else { return [] }
    // Split the reading over the parts, depth first; the first split found is used.
    func voicedVariants(_ r: String) -> [String] {
      guard let first = r.first else { return [r] }
      return [r] + KanaSlips.slips(of: String(first), kinds: [.voicing])
        .map { $0.text + r.dropFirst() }
    }
    func split(_ i: Int, _ rest: Substring) -> [String]? {
      if i == parts.count { return rest.isEmpty ? [] : nil }
      let options = kanjiIdByCharacter[chars[i]] != nil
        ? parts[i].flatMap { i > 0 ? voicedVariants($0) : [$0] } + parts[i].map { $0 + "っ" }
        : parts[i]
      for r in options where rest.hasPrefix(r) {
        if let tail = split(i + 1, rest.dropFirst(r.count)) { return [r] + tail }
      }
      return nil
    }
    guard let pieces = split(0, Substring(asked)) else { return [] }
    var out = [String]()
    for (i, piece) in pieces.enumerated() where kanjiIdByCharacter[chars[i]] != nil {
      for other in parts[i] where other != piece && !piece.hasPrefix(other) {
        var next = pieces
        next[i] = other
        let text = next.joined()
        if text != asked, !out.contains(text) { out.append(text) }
      }
    }
    return out
  }

  // MARK: - Composition by radical

  /// WaniKani's radicals for a kanji.
  func radicals(of kanji: TKMSubject) -> [Int64] {
    var seen = Set<Int64>()
    return kanji.componentSubjectIds.filter {
      subjectsById[$0]?.subjectType == .radical && seen.insert($0).inserted
    }
  }

  private func composition<R: RandomNumberGenerator>(_ item: TKMSubject,
                                                     _ rng: inout R) -> PracticeQuestion? {
    guard item.subjectType == .kanji else { return nil }
    let own = radicals(of: item)
    guard !own.isEmpty else { return nil }
    // A kanji that is its one radical (非, 木) has no parts to ask about: the answer would be
    // the prompt again.
    if own.count == 1, let only = subjectsById[own[0]], !only.japanese.isEmpty,
       only.japanese == item.japanese {
      return nil
    }
    let ownSet = Set(own)
    // Radicals of learnt kanji, the pool for the control and the padding.
    let learntRadicals = Set(learnt(kind: "kanji").flatMap { id -> [Int64] in
      subjectsById[id].map { radicals(of: $0) } ?? []
    })
    let pool = learntRadicals.subtracting(ownSet).sorted()
    let likes = lookAlikes(of: item).compactMap { subjectsById[$0] }
      .filter { learnt.contains($0.id) }
    // Chosen: a learnt look-alike (or a recorded confusion) that differs by exactly one radical:
    // the two share a radical and swap one for one, as 提 and 堤 do. A pair with nothing in
    // common (作 and 非) would replace the whole kanji, which is no question about its parts.
    let confused = (confusions[NamedBeforeKey(item.id, .meaning)] ?? []).sorted()
      .compactMap { subjectsById[$0] }.filter { $0.subjectType == .kanji }
    let learntKanji = learnt(kind: "kanji").compactMap { subjectsById[$0] }
    for other in confused + likes where !dueSoon.contains(other.id) {
      let theirs = Set(radicals(of: other))
      guard let answer = Self.oneForOne(from: theirs, to: ownSet)?.added else { continue }
      let replaced = theirs.subtracting(ownSet)
      // The kanji is named by a meaning, so the meaning must name only it among the learnt kanji
      // this same kind of swap reaches from the look-alike.
      let reachable = learntKanji.filter { Self.oneForOne(from: theirs,
                                                          to: Set(radicals(of: $0))) !=
          nil
      }
      guard let shown = uniqueMeaning(of: item, among: reachable) else { continue }
      let options = build(answer: answer, sources: [(.lookAlikePart, replaced.sorted())],
                          pool: pool, allowed: { !ownSet.contains($0) }, &rng)
      guard let (opts, padded) = options else { continue }
      return PracticeQuestion(type: .composition, mode: .chosen, subjectId: item.id,
                              ask: "Which radical turns \(other.japanese) into the kanji for " +
                                "“\(shown)”?",
                              prompt: other.japanese, detail: "into “\(shown)”",
                              fromSubjectId: other.id, options: opts, answers: [answer],
                              ruleName: "composition_turns_v2", padded: padded,
                              floor: 1 / Double(opts.count), link: "construction",
                              cue: TrialFacet(subjectId: item.id, facet: "meaning"),
                              target: TrialFacet(subjectId: item.id, facet: "parts"),
                              promptMeaning: shown)
    }
    // Assembled: pick the kanji's radicals among the look-alikes' others and a control, the kanji
    // named by a meaning no other learnt kanji has.
    guard let shown = uniqueMeaning(of: item, among: learntKanji) else { return nil }
    let likeParts = likes.flatMap { radicals(of: $0) }
    let options = build(answers: own, sources: [(.lookAlikePart, likeParts)], pool: pool,
                        allowed: { !ownSet.contains($0) }, &rng)
    guard let (opts, padded) = options else { return nil }
    return PracticeQuestion(type: .composition, mode: .assembled, subjectId: item.id,
                            ask: own.count == 1 ? "Which radical makes the kanji for “\(shown)”?"
                              : "Which \(own.count) radicals make the kanji for “\(shown)”?",
                            prompt: "“\(shown)”", detail: nil, fromSubjectId: nil,
                            options: opts, answers: ownSet, ruleName: "composition_build_v2",
                            padded: padded, floor: 1 / Double(Self.choose(opts.count, own.count)),
                            link: "construction",
                            cue: TrialFacet(subjectId: item.id, facet: "meaning"),
                            target: TrialFacet(subjectId: item.id, facet: "parts"),
                            promptMeaning: shown)
  }

  /// A one-for-one radical swap from one kanji's radicals to another's: they share a radical,
  /// and exactly one is dropped and one added (題 to 提). nil otherwise, or when they are the same.
  static func oneForOne(from: Set<Int64>, to: Set<Int64>) -> (dropped: Int64, added: Int64)? {
    let added = to.subtracting(from), dropped = from.subtracting(to)
    guard added.count == 1, dropped.count == 1, !from.isDisjoint(with: to) else { return nil }
    return (dropped.first!, added.first!)
  }

  /// The first of the item's WaniKani meanings (the primary first) that no other subject in
  /// `rivals` has among its own, compared as the answer checker compares meanings; nil if none.
  func uniqueMeaning(of item: TKMSubject, among rivals: [TKMSubject]) -> String? {
    let taken = Set(rivals.filter { $0.id != item.id }.flatMap { rival in
      rival.meanings.filter { $0.type != .blacklist }.map { Self.meaning($0.meaning) }
    })
    let ordered = item.meanings.filter { $0.type == .primary }
      + item.meanings.filter { $0.type != .primary && $0.type != .blacklist }
    return ordered.first { !taken.contains(Self.meaning($0.meaning)) }?.meaning
  }

  // MARK: - What does it mean?

  private func whatDoesItMean<R: RandomNumberGenerator>(_ item: TKMSubject,
                                                        _ rng: inout R) -> PracticeQuestion? {
    guard !item.primaryMeaning.isEmpty else { return nil }
    let kind = Self.kind(item)
    // No option may be a meaning WaniKani would accept for the item: one of its own meanings,
    // or near enough that the checker would call it imprecise. And no two options may read the
    // same.
    let allowed = { (id: Int64) -> Bool in
      guard let s = self.subjectsById[id], Self.kind(s) == kind, !s.primaryMeaning.isEmpty
      else { return false }
      return !Self.accepts(item, meaning: s.primaryMeaning)
        && Self.meaning(s.primaryMeaning) != Self.meaning(item.primaryMeaning)
    }
    let confused = (confusions[NamedBeforeKey(item.id, .meaning)] ?? []).sorted()
    var shownMeanings = Set([Self.meaning(item.primaryMeaning)])
    let distinct = { (id: Int64) -> Bool in
      guard allowed(id), let s = self.subjectsById[id] else { return false }
      return shownMeanings.insert(Self.meaning(s.primaryMeaning)).inserted
    }
    // Recorded confusions first; then wrong meanings you typed for it, as text
    // (EVIDENCE-DISTRACTORS.md); then look-alikes' meanings.
    let confusedShown = confused.filter(allowed).compactMap { subjectsById[$0] }
    let confusedMeanings = Set(confusedShown.map { Self.meaning($0.primaryMeaning) })
    var texts = [PracticeOption]()
    for (text, rule) in pastWrongs(item, .meaning)
      where confusedShown.count + texts.count < Self.neighbourSlots {
      let key = Self.meaning(text)
      guard text.count >= 2, !confusedMeanings.contains(key),
            shownMeanings.insert(key).inserted else { continue }
      texts.append(PracticeOption(subjectId: -Int64(texts.count + 1), rule: rule, text: text))
    }
    let options = build(answer: item.id, sources: [
      (.confusion, confused), (.lookAlike, lookAlikes(of: item)),
      (.related, Array(related(item, .meaning).prefix(6))),
    ], pool: learnt(kind: kind), allowed: distinct,
    slots: Self.neighbourSlots - texts.count, &rng)
    guard let (built, padded) = options else { return nil }
    var opts = built + texts
    opts.shuffle(using: &rng)
    return PracticeQuestion(type: .whatDoesItMean, mode: .chosen, subjectId: item.id,
                            ask: "What does it mean?", prompt: item.japanese, detail: nil,
                            fromSubjectId: nil, options: opts, answers: [item.id],
                            ruleName: texts.isEmpty ? "what_does_it_mean_v1"
                              : "what_does_it_mean_v2", padded: padded,
                            floor: 1 / Double(opts.count), link: "meaning",
                            cue: TrialFacet(subjectId: item.id, facet: "form"),
                            target: TrialFacet(subjectId: item.id, facet: "meaning"),
                            direction: "from-form", showsMeanings: true)
  }

  /// Whether the answer checker would take `meaning` for the item: one of its meanings (not a
  /// blacklisted one), exactly or within `AnswerChecker`'s typo tolerance. The learner's own
  /// synonyms are not known here.
  static func accepts(_ item: TKMSubject, meaning text: String) -> Bool {
    let answer = Self.meaning(text)
    if item.meanings
      .contains(where: { $0.type == .blacklist && Self.meaning($0.meaning) == answer }) {
      return false
    }
    return item.meanings.filter { $0.type != .blacklist }.contains { m in
      let own = Self.meaning(m.meaning)
      return own == answer || Int(own.levenshteinDistance(to: answer)) <= typoTolerance(own)
    }
  }

  /// `AnswerChecker.distanceTolerance`, which is private upstream.
  static func typoTolerance(_ answer: String) -> Int {
    if answer.count <= 3 { return 0 }
    if answer.count <= 5 { return 1 }
    if answer.count <= 7 { return 2 }
    return Int(2 + 1 * floor(Double(answer.count) / 7))
  }

  // MARK: - Options

  /// The answer, up to `neighbourSlots` neighbours taken in turn from each source, one control,
  /// and padding for any neighbour slot left empty. Every distractor is learnt, of the item's
  /// kind, `allowed`, and not already an option. Nil when not even one distractor can be found.
  /// `keepOrder` takes each source's best first instead of a random draw from it.
  private func build<R: RandomNumberGenerator>(answer: Int64,
                                               sources: [(PracticeOption.Rule, [Int64])],
                                               kind: String,
                                               allowed: @escaping (Int64) -> Bool,
                                               keepOrder: Bool = false,
                                               _ rng: inout R) -> ([PracticeOption], Int)? {
    build(answer: answer, sources: sources, pool: learnt(kind: kind),
          allowed: { id in
            guard let s = self.subjectsById[id] else { return false }
            return Self.kind(s) == kind && allowed(id)
          }, keepOrder: keepOrder, &rng)
  }

  private func build<R: RandomNumberGenerator>(answer: Int64,
                                               sources: [(PracticeOption.Rule, [Int64])],
                                               pool: [Int64],
                                               allowed: @escaping (Int64) -> Bool,
                                               keepOrder: Bool = false,
                                               slots: Int = PracticeIndex.neighbourSlots,
                                               _ rng: inout R) -> ([PracticeOption], Int)? {
    build(answers: [answer], sources: sources, pool: pool, allowed: allowed,
          keepOrder: keepOrder, slots: slots, &rng)
  }

  /// The general form: every answer, then the distractors (neighbours, control, padding), shuffled.
  /// Returns the options and how many were padding.
  private func build<R: RandomNumberGenerator>(answers: [Int64],
                                               sources: [(PracticeOption.Rule, [Int64])],
                                               pool: [Int64],
                                               allowed: @escaping (Int64) -> Bool,
                                               keepOrder: Bool = false,
                                               slots: Int = PracticeIndex.neighbourSlots,
                                               _ rng: inout R) -> ([PracticeOption], Int)? {
    var used = Set(answers)
    let ok = { (id: Int64) in
      !used.contains(id) && self.learnt.contains(id) && !self.dueSoon.contains(id) && allowed(id)
    }
    // Each source, without repeats, drawn in a random order (or its own), then taken in turn.
    var queues = sources.map { rule, ids -> (PracticeOption.Rule, [Int64]) in
      var seen = Set<Int64>()
      var list = ids.filter { seen.insert($0).inserted }
      if !keepOrder { list.shuffle(using: &rng) }
      return (rule, list)
    }
    var distractors = [PracticeOption]()
    // The rule's own sources in turn first; related items (the candidate finder) only fill what
    // they leave.
    for fallback in [false, true] {
      var took = true
      while distractors.count < slots, took {
        took = false
        for i in queues.indices where distractors.count < slots &&
          (queues[i].0 == .related) == fallback {
          while !queues[i].1.isEmpty {
            let id = queues[i].1.removeFirst()
            guard ok(id) else { continue }
            distractors.append(PracticeOption(subjectId: id, rule: queues[i].0))
            used.insert(id)
            took = true
            break
          }
        }
      }
    }
    // One control from the pool at random. A chosen question is never padded (Dave,
    // 2026-12-20): a neighbour slot the rule can't fill is left out, so it has three options, or
    // two, rather than a random wrong one nobody would pick. An assembled one (several answers to
    // pick) is still padded, or picking every option would be the answer.
    // Related items come before this, from the candidate finder; random padding is only the last
    // resort, so a chosen question keeps its four (Dave, 2026-12-20).
    let pad = true
    let neighbourGap = slots - distractors.count
    var rest = pool.filter { ok($0) }
    rest.shuffle(using: &rng)
    var padded = 0
    for id in rest {
      if !distractors.contains(where: { $0.rule == .control }) {
        distractors.append(PracticeOption(subjectId: id, rule: .control))
      } else if pad, padded < neighbourGap {
        distractors.append(PracticeOption(subjectId: id, rule: .padding))
        padded += 1
      } else {
        break
      }
    }
    guard !distractors.isEmpty else { return nil }
    var options = answers.map { PracticeOption(subjectId: $0, rule: .answer) } + distractors
    options.shuffle(using: &rng)
    return (options, padded)
  }

  /// WaniKani's look-alikes of a kanji, both ways round: those it lists, and those that list it.
  func lookAlikes(of kanji: TKMSubject) -> [Int64] {
    guard kanji.subjectType == .kanji else { return [] }
    var out = [Int64]()
    var seen: Set<Int64> = [kanji.id]
    func add(_ id: Int64?) {
      if let id = id, subjectsById[id] != nil, seen.insert(id).inserted { out.append(id) }
    }
    kanji.kanji.visuallySimilarKanjiIds.forEach { add($0) }
    kanji.kanji.visuallySimilarKanji.forEach { add(kanjiIdByCharacter[String($0)]) }
    if lookAlikedBy == nil { buildLookAlikedBy() }
    lookAlikedBy?[kanji.id]?.sorted().forEach { add($0) }
    return out
  }

  private var lookAlikedBy: [Int64: Set<Int64>]?

  private func buildLookAlikedBy() {
    var out = [Int64: Set<Int64>]()
    for subject in subjectsById.values where subject.subjectType == .kanji {
      for id in subject.kanji.visuallySimilarKanjiIds { out[id, default: []].insert(subject.id) }
      for character in subject.kanji.visuallySimilarKanji {
        if let id = kanjiIdByCharacter[String(character)] {
          out[id, default: []].insert(subject.id)
        }
      }
    }
    lookAlikedBy = out
  }

  /// A meaning as `AnswerChecker` compares meanings.
  static func meaning(_ text: String) -> String {
    AnswerChecker.normalizedString(text, taskType: .meaning)
  }

  /// n choose k.
  static func choose(_ n: Int, _ k: Int) -> Int {
    guard k >= 0, k <= n else { return 0 }
    var result = 1
    for i in 0 ..< min(k, n - k) { result = result * (n - i) / (i + 1) }
    return result
  }
}

/// FORK-ONLY (D68). The slips a learner makes in a reading they nearly know, each one change to
/// the reading: a ten-ten or maru added or dropped (rendaku: たんじょう → たんしょう), a long vowel
/// shortened or a short one lengthened (こう → こ, そ → そう), a small っ dropped or added (がっこう →
/// がこう), and ゃゅょ made big or small (きょう → きよう). Every slip is hiragana.
enum KanaSlips {
  enum Kind: String, CaseIterable {
    case voicing, length, smallTsu, smallKana
    /// The same consonant with another vowel (ゆう → よう), or the same vowel after another
    /// consonant (いとなむ → いとのむ): offered only where you have made that kind of slip
    /// (EVIDENCE-DISTRACTORS.md), since there are many of them.
    case vowel, consonant

    /// The kinds any reading is offered, history or none.
    static let general: [Kind] = [.voicing, .length, .smallTsu, .smallKana]
  }

  private static let grid: [[Character]] = [
    "あいうえお", "かきくけこ", "さしすせそ", "たちつてと", "なにぬねの", "はひふへほ", "まみむめも",
    "や.ゆ.よ", "らりるれろ", "わ...を", "がぎぐげご", "ざじずぜぞ", "だぢづでど", "ばびぶべぼ",
    "ぱぴぷぺぽ",
  ].map(Array.init)
  /// Rows whose consonants are swapped for one another: the plain ones, and the voiced ones.
  private static let plainRows = [1, 2, 3, 4, 5, 6, 8]
  private static let voicedRows = [10, 11, 12, 13]

  private static func place(_ c: Character) -> (row: Int, col: Int)? {
    for (r, row) in grid.enumerated() {
      if let col = row.firstIndex(of: c), c != "." { return (r, col) }
    }
    return nil
  }

  /// The slip that turns `right` into `wrong`, if one does.
  static func kind(of wrong: String, right: String) -> Kind? {
    slips(of: right, kinds: Kind.allCases).first { $0.text == wrong }?.kind
  }

  /// Every slip of these kinds.
  static func slips(of reading: String, kinds: [Kind]) -> [Slip] {
    var out = slips(of: reading).filter { kinds.contains($0.kind) }
    var seen = Set(out.map { $0.text }).union([reading])
    let chars = Array(reading)
    for (i, c) in chars.enumerated() {
      guard let (r, col) = place(c) else { continue }
      if kinds.contains(.vowel) {
        for (j, v) in grid[r].enumerated() where j != col && v != "." {
          var next = chars
          next[i] = v
          let text = String(next)
          if seen.insert(text).inserted { out.append(Slip(kind: .vowel, text: text)) }
        }
      }
      if kinds.contains(.consonant) {
        let rows = plainRows.contains(r) ? plainRows : voicedRows.contains(r) ? voicedRows : []
        for other in rows where other != r {
          let v = grid[other][col]
          guard v != "." else { continue }
          var next = chars
          next[i] = v
          let text = String(next)
          if seen.insert(text).inserted { out.append(Slip(kind: .consonant, text: text)) }
        }
      }
    }
    return out
  }

  struct Slip: Equatable {
    var kind: Kind
    var text: String
  }

  private static let voiced: [Character: [Character]] = {
    var map = [Character: [Character]]()
    let pairs: [(String, String)] = [("かきくけこ", "がぎぐげご"), ("さしすせそ", "ざじずぜぞ"),
                                     ("たちつてと", "だぢづでど"), ("はひふへほ", "ばびぶべぼ")]
    for (plain, voiced) in pairs {
      for (p, v) in zip(plain, voiced) {
        map[p, default: []].append(v)
        map[v, default: []].append(p)
      }
    }
    for (h, p) in zip("はひふへほ", "ぱぴぷぺぽ") {
      map[h, default: []].append(p)
      map[p, default: []].append(h)
    }
    return map
  }()

  private static let small: [Character: Character] = [
    "ゃ": "や", "ゅ": "ゆ", "ょ": "よ", "や": "ゃ", "ゆ": "ゅ", "よ": "ょ",
  ]

  /// The vowel a kana ends in, for the long-vowel slips.
  private static func vowel(_ c: Character) -> Character? {
    let rows: [(String, Character)] = [
      ("あかさたなはまやらわがざだばぱぁゃ", "a"), ("いきしちにひみりぎじぢびぴぃ", "i"),
      ("うくすつぬふむゆるぐずづぶぷぅゅ", "u"), ("えけせてねへめれげぜでべぺぇ", "e"),
      ("おこそとのほもよろをごぞどぼぽぉょ", "o"),
    ]
    return rows.first { $0.0.contains(c) }?.1
  }

  private static let consonantStart = Set("かきくけこさしすせそたちつてとぱぴぷぺぽ")

  static func slips(of reading: String) -> [Slip] {
    let chars = Array(reading)
    var out = [Slip]()
    var seen: Set<String> = [reading]
    func add(_ kind: Kind, _ c: [Character]) {
      let text = String(c)
      if !text.isEmpty, seen.insert(text).inserted { out.append(Slip(kind: kind, text: text)) }
    }
    for (i, c) in chars.enumerated() {
      for v in voiced[c] ?? [] {
        var next = chars
        next[i] = v
        add(.voicing, next)
      }
      if let s = small[c], i > 0, vowel(chars[i - 1]) == "i" {
        var next = chars
        next[i] = s
        add(.smallKana, next)
      }
      if c == "っ" {
        var next = chars
        next.remove(at: i)
        add(.smallTsu, next)
      } else if i > 0, consonantStart.contains(c), chars[i - 1] != "っ", chars[i - 1] != "ん" {
        var next = chars
        next.insert("っ", at: i)
        add(.smallTsu, next)
      }
      // A long vowel shortened: おう/おお, うう, えい, いい, ああ after their own vowel.
      if i > 0, let v = vowel(chars[i - 1]) {
        let long = (v == "o" && (c == "う" || c == "お")) || (v == "u" && c == "う") ||
          (v == "e" && c == "い") || (v == "i" && c == "い") || (v == "a" && c == "あ")
        if long {
          var next = chars
          next.remove(at: i)
          add(.length, next)
        }
      }
    }
    // A short vowel lengthened, after the last kana of a mora that ends in o or u.
    for i in chars.indices.reversed() {
      guard let v = vowel(chars[i]), v == "o" || v == "u" else { continue }
      // Already long (じょう, こう): another う is no slip anyone makes.
      if i > 0, chars[i] == "う" || chars[i] == "お", vowel(chars[i - 1]) == "o" ||
        vowel(chars[i - 1]) == "u" { continue }
      if i + 1 < chars.count, chars[i + 1] == "う" || chars[i + 1] == "ゃ" || chars[i + 1] == "ゅ" ||
        chars[i + 1] == "ょ" { continue }
      var next = chars
      next.insert("う", at: i + 1)
      add(.length, next)
    }
    return out
  }
}
