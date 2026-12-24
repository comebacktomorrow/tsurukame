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

// FORK-ONLY. The shape of what is captured: CAPTURE.md section 4.
//
// Property names are camelCase and reach the file as snake_case. Optional properties are
// omitted from the output when nil, so an absent key means "not applicable", never "unknown".

/// One snapshot of the text in the answer field. `ms` counts from the first input.
struct EditTrailEntry: Encodable, Equatable {
  let ms: Int
  let text: String
}

/// What the app would have accepted for this task at this moment, in the vocabulary
/// `AnswerChecker` uses. It includes the user's own synonyms, which change over time and cannot
/// be reconstructed afterwards. Which keys are present depends on the axis.
struct AcceptedAnswersSnapshot: Encodable, Equatable {
  /// Reading axis: `primaryReadings` are what `.Precise` needs.
  var primary: [String]?
  /// Reading axis: `alternateReadings`. `.Precise` on anything but a kanji, where it gives
  /// `.OtherKanjiReading` instead.
  var alternate: [String]?
  /// Meaning axis: every meaning that is not blacklisted.
  var meanings: [String]?
  /// Meaning axis: the user's own synonyms from study materials.
  var synonyms: [String]?
  /// Meaning axis: meanings that are explicitly wrong.
  var blacklist: [String]?
}

/// The assignment's SRS state, as the review session holds it: the state *before* this session's
/// outcome, since the session's copy is not updated as answers land. With the answer's timestamp
/// this is what tells an on-time review from an overdue one, and either from a custom review of
/// something not yet due. Absent fields are ones the assignment does not have (a locked or
/// never-started item), and a synthetic practice item has none, so the whole object is omitted.
struct AssignmentSnapshot: Encodable, Equatable {
  /// 0 (unlocking, i.e. a lesson) to 9 (burned).
  var srsStage: Int?
  var level: Int?
  var availableAt: Date?
  var startedAt: Date?
  var passedAt: Date?
  var burnedAt: Date?
}

/// One submitted answer: what the fork wrote as `kind: answer` until the trial migration, and
/// still writes, field for field, inside a `TrialPayload`. Not a `CapturePayload` of its own, so
/// nothing can append an old-shaped answer any more. The envelope's `id` is the attempt's id: an
/// annotation refers to an attempt by it.
struct AnswerPayload: Encodable {
  var subjectId: Int64
  /// `meaning` or `reading`.
  var axis: String
  /// The string after `AnswerChecker.normalizedString`, which is what was checked. Empty for a
  /// self-graded (Anki) answer, where nothing is typed.
  var submittedText: String
  /// The string as typed, before normalisation.
  var rawText: String
  /// The `AnswerCheckerResult` case, never a correct/incorrect boolean. Absent for a
  /// self-graded answer, which no checker ever saw.
  var checkerResult: String?
  /// Whether the app accepted this as a correct answer. For a self-graded answer this is the
  /// user's own report. Absent for a skip, where correctness does not apply.
  var isCorrect: Bool?
  /// Whether this attempt reached `markAnswer` and so moved the wrong-answer counters. False for
  /// four of the seven checker results, which only shake the field. Not the same as "WaniKani
  /// saw it": `minimizeReviewPenalty` clamps the counts before they are sent.
  var marked: Bool
  var acceptedAnswersSnapshot: AcceptedAnswersSnapshot?
  /// One card's lifecycle within a session: every attempt at either of a subject's axes.
  var encounterId: String
  var sessionId: String
  /// `normal`, `practice`, `anki`, `retry` or `skipped`. A vocabulary of what kind of evidence
  /// this is: `retry` because the user had already been told an earlier answer was not accepted,
  /// `skipped` because there is no answer at all.
  var context: String
  /// Kept beside `context` because a self-graded answer in a practice session reads `anki`.
  var practiceSession: Bool
  /// Zero for the first attempt at this presentation of the task; each later go before the
  /// task changed counts up. The raw fact behind `context: retry`.
  var attemptIndex: Int
  /// When the question appeared (for a retry, when the previous attempt was submitted), and when
  /// the first character was entered. With the envelope's `ts` these give latency to first input
  /// and to submit.
  var presentedAt: Date
  var firstInputAt: Date?
  var editTrail: [EditTrailEntry]
  /// Set only when the trail hit its cap and later snapshots were dropped.
  var editTrailTruncated: Bool?
  /// Set only on a self-graded answer, when the app went on to grade the subject's other axis
  /// as correct without asking (`ankiModeCombineReadingMeaning`). That second grade is not
  /// captured as a row of its own.
  var ankiCombined: Bool?
  /// Set only on a skip: `empty_submit` (submitted an empty field) or `menu` (chose "Ask again
  /// later", possibly after a wrong answer, which is then a row of its own).
  var skippedVia: String?
  /// What the subject is, for the sink's reference list (2026-09-25): characters, type, level, so
  /// an item WaniKani adds after the sink's last cache copy still has a name there (塩素).
  /// No prose.
  var subjectRef: SubjectRef? = nil
  var assignment: AssignmentSnapshot?
}

/// `kind: trial` - one per submitted answer (japanese-apps docs/MIGRATION-PLAN.md section 2.1,
/// step S2). Every field of the answer stays on the line, flat, under its own name; the fields
/// every producer shares are added beside them, computed exactly as practice-sink's
/// `legacyToTrial` computes them from the same answer, so a trial written here and an old answer
/// converted on the sink say the same thing. No `from_legacy`: that is only on converted lines.
/// `trial_v` is a payload field, because the envelope's `v` is one constant for every kind.
struct TrialPayload: CapturePayload {
  static let kind = "trial"
  static let trialVersion = 1
  /// The fields the trial adds. None of the answer's own fields may use one of these names
  /// (practice-sink trial-contract.json, `reserved`).
  static let commonKeys = ["trial_v", "link", "direction", "mode", "cue", "target", "correct",
                           "help", "source", "timing"]

  var answer: AnswerPayload
  /// Set on every answer in a practice session (F2, `PracticeSession`): the step's question type
  /// and, for a chosen or assembled step, its options. Nil for an answer in a review.
  var practice: PracticeFields?

  init(_ answer: AnswerPayload, practice: PracticeFields? = nil) {
    self.answer = answer
    self.practice = practice
  }

  /// `meaning` or `reading`: what was asked for. A practice step names its own link
  /// (`construction` for composition). Null for anything else, which the fork never writes.
  var link: String? {
    if let practice = practice { return practice.link }
    return answer.axis == "meaning" || answer.axis == "reading" ? answer.axis : nil
  }

  /// A typed answer is from the form; a chosen or assembled practice step goes to it.
  var direction: String { practice?.direction ?? "from-form" }

  /// An Anki grade is the learner's own report after seeing the answer, not a checked typed one.
  var mode: String { practice?.mode ?? (answer.context == "anki" ? "reported" : "typed") }

  /// A skip is not scored. Otherwise the checker's verdict, or the learner's for an Anki grade.
  var correct: Bool? { answer.context == "skipped" ? nil : answer.isCorrect }

  /// Milliseconds from presentation to the first input, between the instants as they are written
  /// on the line (whole milliseconds), so the sink would compute the same number from them.
  var firstInputMs: Int? {
    guard let first = answer.firstInputAt else { return nil }
    let t0 = CaptureJSON.wholeMilliseconds(answer.presentedAt)
    return Int(((CaptureJSON.wholeMilliseconds(first) - t0) * 1000).rounded())
  }

  private enum Keys: String, CodingKey {
    case trialV, link, direction, mode, cue, target, correct, help, source, timing
  }

  private enum TimingKeys: String, CodingKey {
    case t0, firstInput
  }

  func encode(to encoder: Encoder) throws {
    try answer.encode(to: encoder)
    try practice?.encode(to: encoder)
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(TrialPayload.trialVersion, forKey: .trialV)
    try c.encode(link, forKey: .link)
    try c.encode(direction, forKey: .direction)
    try c.encode(mode, forKey: .mode)
    try c.encode(practice?.cue ?? TrialFacet(subjectId: answer.subjectId, facet: "form"),
                 forKey: .cue)
    try c.encode(practice?.target ?? TrialFacet(subjectId: answer.subjectId, facet: link),
                 forKey: .target)
    try c.encode(correct, forKey: .correct)
    try c.encodeNil(forKey: .help)
    try c.encodeNil(forKey: .source)
    var timing = c.nestedContainer(keyedBy: TimingKeys.self, forKey: .timing)
    try timing.encode(answer.presentedAt, forKey: .t0)
    try timing.encodeIfPresent(firstInputMs, forKey: .firstInput)
  }
}

/// FORK-ONLY. What a practice-session answer adds to its trial (japanese-apps
/// docs/CUSTODY-STACKS-QUESTIONS.md, "Events, contract"; the keys are practice-sink's
/// tsurukame-contract.json since S1). Every one of the seven keys is written on every practice
/// answer, null where it does not apply (a typed recall has no options), so a practice trial
/// always says what it was. `link`, `direction`, `mode`, `cue` and `target` are not keys of
/// their own: they set the trial's common fields.
struct PracticeFields: Encodable, Equatable {
  /// One option as it was shown, in the order shown: the subject and the rule that put it there.
  struct Option: Encodable, Equatable {
    /// Null for an option that is no subject: a near miss made from the item's own reading
    /// (which_reading_v2), whose `text` says what was shown.
    var subjectId: Int64?
    var rule: String
    var text: String? = nil

    private enum Keys: String, CodingKey {
      case subjectId, rule, text
    }

    func encode(to encoder: Encoder) throws {
      var c = encoder.container(keyedBy: Keys.self)
      try c.encode(subjectId, forKey: .subjectId)
      try c.encode(rule, forKey: .rule)
      try c.encodeIfPresent(text, forKey: .text)
    }
  }

  /// The rule that made the options, and how many of them were random padding because the rule
  /// found too few neighbours.
  struct DistractorRule: Encodable, Equatable {
    var name: String
    var padded: Int
  }

  /// `PracticeQuestionType`'s raw value.
  var questionType: String
  /// The step's place in the session, from 1. A typed recall asked again keeps its number; the
  /// answer's `attempt_index` counts the goes.
  var step: Int
  var options: [Option]?
  /// The subjects picked: one for a chosen step, the set for an assembled one.
  var picked: [Int64]?
  var distractorRule: DistractorRule?
  /// The chance of a right answer by guessing.
  var floor: Double?
  /// The plan item the session works; null when tried from Development.
  var planId: String?
  /// The English meaning the question showed, null where it showed none (composition names its
  /// kanji by a meaning since 2026-12-04, so the meaning chosen is recorded). A producer key the
  /// sink's contract does not list yet: its ingest keeps unknown keys.
  var promptMeaning: String? = nil

  var link: String
  var direction: String
  var mode: String
  var cue: TrialFacet
  var target: TrialFacet

  private enum Keys: String, CodingKey {
    case questionType, step, options, picked, distractorRule, floor, planId, promptMeaning
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(questionType, forKey: .questionType)
    try c.encode(step, forKey: .step)
    try c.encode(options, forKey: .options)
    try c.encode(picked, forKey: .picked)
    try c.encode(distractorRule, forKey: .distractorRule)
    try c.encode(floor, forKey: .floor)
    try c.encode(planId, forKey: .planId)
    try c.encode(promptMeaning, forKey: .promptMeaning)
  }
}

/// A trial's cue or target: a subject and which of its facets. The facet is written even when
/// null, as the trial contract asks.
struct TrialFacet: Encodable, Equatable {
  var subjectId: Int64
  var facet: String?

  private enum Keys: String, CodingKey {
    case subjectId, facet
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(subjectId, forKey: .subjectId)
    try c.encode(facet, forKey: .facet)
  }
}

/// A subject's name and place, nothing more.
struct SubjectRef: Encodable, Equatable {
  var characters: String
  /// `radical`, `kanji`, `vocabulary` or `kana_vocabulary`, as the terrain names them.
  var type: String
  var level: Int32

  init(_ subject: TKMSubject) {
    characters = subject.japanese
    switch subject.subjectType {
    case .radical: type = "radical"
    case .kanji: type = "kanji"
    default: type = subject.readings.isEmpty ? "kana_vocabulary" : "vocabulary"
    }
    level = subject.level
  }
}

/// `kind: encounter` - a subject was finished in a review session and its result queued for
/// WaniKani (CAPTURE.md section 4.6). The counts are exactly what will be sent, after
/// `minimizeReviewPenalty`'s clamp, so the log states for itself what WaniKani was told.
/// Practice sessions never send anything, so never write one.
struct EncounterPayload: CapturePayload {
  static let kind = "encounter"

  var subjectId: Int64
  var assignmentId: Int64
  var encounterId: String
  var sessionId: String
  /// `queued`. WaniKani's answer arrives later, as `encounter-result`.
  var status: String
  var isLesson: Bool
  var srsStageBefore: Int?
  var meaningWrong: Bool
  var readingWrong: Bool
  var meaningWrongCount: Int
  var readingWrongCount: Int
  /// The review's own timestamp as it will be sent; absent when the app leaves it to the server.
  var createdAt: Date?
  /// The stack that showed the review (F3): `reviews`, `fallen` or `leeches`. A lesson, and every
  /// review with the stack switches off, is `reviews`. The sink recomputes it and logs any
  /// disagreement.
  var reviewStack: String = LeechRules.Stack.reviews.rawValue
}

/// `kind: encounter-result` - WaniKani's answer to a queued review, written by the sender when
/// the outcome is final: accepted, or rejected with a 422 (dropped, as upstream always did). A
/// network failure is not final and writes nothing; the review is retried later. Joins to its
/// `encounter` by `assignment_id` and `created_at`. Only one result per subject is ever pending,
/// but one subject can be reviewed twice in a day, so the assignment alone is ambiguous
/// (CAPTURE.md section 4.6).
struct EncounterResultPayload: CapturePayload {
  static let kind = "encounter-result"

  var subjectId: Int64
  var assignmentId: Int64
  /// `submitted` (a review), `lesson_started` (a lesson quiz's result), or `rejected`.
  var status: String
  var createdAt: Date?
  var meaningWrongCount: Int
  var readingWrongCount: Int
  /// The assignment as WaniKani updated it: the real SRS stage after, and the next review date.
  /// Absent when rejected, or when the response did not include it.
  var after: AssignmentSnapshot?
}

/// `kind: reveal` - the details view was populated with the answer, and this is what it put on
/// screen (CAPTURE.md section 2.5). Nothing about contamination is computed here.
struct RevealPayload: CapturePayload {
  static let kind = "reveal"

  var subjectId: Int64
  var axisAsked: String
  /// The subject's own axes that were readable straight away: each axis it has, minus any hidden
  /// behind "Show all information" until the user asks.
  var axesShown: [String]
  /// Whether something was hidden behind "Show all information". If the user then tapped it, a
  /// `reveal-expand` event says so.
  var hiddenUntilExpanded: Bool
  var showFullAnswer: Bool
  /// Other subjects put on screen with this one, never hidden by "Show all information".
  var relatedShown: [RevealRender.Related]
  /// Attempts made at this presentation before the reveal.
  var attemptIndex: Int
  var encounterId: String
  var sessionId: String
}

/// `kind: reveal-expand` - "Show all information" was tapped after a reveal, unhiding the rest
/// of the subject's own axes. Once per reveal.
struct RevealExpandPayload: CapturePayload {
  static let kind = "reveal-expand"

  var revealId: String
  var subjectId: Int64
  var encounterId: String
  var sessionId: String
}

/// `kind: override` - the user told the app a rejected answer was right ("My answer was correct",
/// or adding it as a synonym), so WaniKani was told correct while the typed string was not. An
/// event of its own, because the attempt's row was written before this and the log is
/// append-only. Never written in Anki mode, where the same action is the ordinary self-grade.
struct OverridePayload: CapturePayload {
  static let kind = "override"

  /// The most recent attempt at this presentation. Absent if none was recorded.
  var attemptId: String?
  /// `mark_correct` or `add_synonym`.
  var how: String
  var subjectId: Int64
  var axis: String
  var encounterId: String
  var sessionId: String
}

/// `kind: exclude` - the user removed the item from reviews. A decision about the item, not an
/// attempt at recalling it, so it is not an `answer` row.
struct ExcludePayload: CapturePayload {
  static let kind = "exclude"

  var subjectId: Int64
  var axis: String
  var attemptIndex: Int
  var encounterId: String
  var sessionId: String
}

/// `kind: annotation` - the user accounted for one wrong attempt (CAPTURE.md sections 2.1-2.3,
/// 4): zero or more per encounter, at most one per attempt. Never asked as a category first:
/// `route` is derived from what was picked, and a bare category only appears once "none of
/// these" led to it.
struct AnnotationPayload: CapturePayload {
  static let kind = "annotation"

  /// The attempt this accounts for. The unit is the attempt, not the encounter.
  var attemptId: String
  var encounterId: String
  var sessionId: String
  /// Derived, never asked: `another_character` when `chosen` is non-empty, otherwise the picked
  /// category. Always a list, even though this UI only ever produces one entry -- CAPTURE.md 4.1
  /// found one real attempt with two independent routes, which a scalar could not hold.
  var route: [String]
  /// Subject ids the user meant. Empty for a bare category ("drew a blank", "typo", ...).
  var chosen: [Int64]
  /// One per `chosen` entry, same order: `offered` (picked from the candidate list) or
  /// `searched` (found via the library, section 2.1 tier 2 -- the most valuable row in the
  /// system, because it is how recall gets measured).
  var chosenVia: [String]
  /// One per `chosen` entry, same order: the candidate sources that had proposed it, or an empty
  /// list when it was not on the list shown (a search reaching past it). Added 2026-09-23,
  /// after David's first real annotations: `offered` held only the rejected candidates, so the
  /// sources behind every accepted one were lost, and precision per source cannot be computed
  /// from rejections alone. Absent on rows written before then, and when nothing was chosen.
  var chosenSources: [[String]]?
  /// Candidates that were shown and not picked, each with the source(s) that proposed it:
  /// rejection is as informative as acceptance.
  var offered: [AnnotationOffered]
  /// Which rung produced the list this annotation saw, or `none` if no list was shown at all.
  var candidateSource: String
  /// Whether the selector opened straight onto resolved candidates, or the user went through
  /// "none of these" first.
  var collapsed: Bool
  /// Free text, local-only, demoted: only ever elaboration behind a category, never a route of
  /// its own and never fed into any structured aggregation.
  var note: String?
  /// `ranked` or `shuffled` (`TileOrder`, 2026-09-28): the order the tiles were shown in. Absent
  /// when no tiles were shown (a give-up) and on rows written before then.
  var tileOrder: String?
  /// One per `chosen` entry, same order: its 0-based position among the tiles as shown, or null
  /// when it was not on them (found by search). With `offered`, which keeps the shown order, the
  /// whole order on screen can be rebuilt. Absent before 2026-09-28 and when nothing was chosen.
  var chosenPositions: [Int?]?
  /// With route `near_miss` on a word: the kanji of the word David was weakest on (2026-10-04,
  /// practice-sink LABELS-V4.md §4: 岩塩 かんえん was accounted 岩 meaning "my weakness was 岩", not
  /// "I thought it was 岩"). Not a confusion, so never in `chosen`. Empty when he tapped "Whole
  /// word"; absent when he wasn't asked (a kanji, or a word with one kanji) and before then.
  var weakPart: [Int64]?
  /// Review-flow prototype (2026-11-21): true when the answer was shown on the classification
  /// screen (the eye) before this account was given, so the account is not blind. Absent before.
  var answerSeen: Bool? = nil
  /// Round 5: the label shown once the answer was seen, and a verdict per change in it, as on a
  /// reflection. Absent when the answer was not seen.
  var labelText: String? = nil
  var changeVerdicts: [ChangeVerdict]? = nil
  /// Ask less (2026-11-22, David): how many tiles the card showed (4 by default, 8 with "Ask
  /// more after a mistake" on; 0 when none were shown), and whether the ✓/✗ on Looks like were
  /// offered (only with that setting on). Absent before.
  var tilesShown: Int? = nil
  var ticksAsked: Bool? = nil
  /// Naming the slip (2026-11-23, David): with "Ask more after a mistake" on, a Near Miss on a
  /// reading can be named from a fixed list (`length` (with っ and ん), `voicing`, `vowel`,
  /// `consonant`, `other_reading`, `not_sure`), any number, nothing pre-picked. Absent when not
  /// named.
  var named: [String]? = nil
  /// Why the card had no label, when it had none for a reason (`LabelAbsence`, 2026-11-30):
  /// `label_withheld`, `label_unavailable` or `no_candidate`. Absent when a label could be shown,
  /// and before then.
  var labelAbsent: String? = nil
  /// Batch 3, B (2026-11-30): for a kanji named for a word, the word's kanji it stands in for,
  /// inferred (`CandidateProvider.partPick`). Absent when nothing was named, or it can't be told.
  var chosenPart: ChosenPart? = nil
  /// For a Near Miss, what the card asked (2026-12-01, "After a near miss"): `name_it` (the
  /// chips), `which_part` (the word's kanji to tap) or `none`. Absent for anything else.
  var nearMissAsk: String? = nil
}

/// The part of the asked word a picked kanji stands in for (batch 3, B): `meant` the word's kanji
/// (by id), `given` the kanji named, `position` the word's kanji counted from 0, `via` how it was
/// told (`own_kanji`, `swap`, `look_alike`), `source` always `inferred` (nothing is asked).
struct ChosenPart: Encodable, Equatable {
  var meant: Int64
  var given: Int64
  var position: Int
  var via: String
  var source = "inferred"

  init(_ pick: PartPick) {
    meant = pick.meant
    given = pick.given
    position = pick.position
    via = pick.via
  }
}

/// One candidate that was offered for an annotation and not chosen.
struct AnnotationOffered: Encodable, Equatable {
  var subjectId: Int64
  var sources: [String]
}

/// One value in `CaptureStatePayload.settings`: a switch, or a number (`leech_threshold`). Encoded
/// as the bare JSON value, so a boolean setting reads exactly as it did when the map was all
/// booleans.
enum CaptureSettingValue: Encodable, Equatable, ExpressibleByBooleanLiteral,
  ExpressibleByFloatLiteral {
  case bool(Bool)
  case number(Double)

  init(booleanLiteral value: Bool) { self = .bool(value) }
  init(floatLiteral value: Double) { self = .number(value) }

  func encode(to encoder: Encoder) throws {
    var container = encoder.singleValueContainer()
    switch self {
    case let .bool(value): try container.encode(value)
    case let .number(value): try container.encode(value)
    }
  }
}

/// `kind: capture-state` - written whenever a capture switch could have changed the log, so
/// that a gap can be told apart from a week of not reviewing. Written whether or not capture is
/// on: a switch that stopped its own record of being off would defeat the point.
struct CaptureStatePayload: CapturePayload {
  static let kind = "capture-state"

  /// `session_start` or `changed`.
  var trigger: String
  var sessionId: String?
  var captureEnabled: Bool
  /// Whether the post-reveal "what did you mean?" affordance is on (section 2.6, stage 5): a
  /// gap in annotation rows can then be told apart from the affordance being switched off.
  var annotationUiEnabled: Bool?
  var practiceSession: Bool?
  /// The settings that change what a review means (CAPTURE.md section 2.4), as they stood. All
  /// booleans but `leech_threshold`, a number.
  var settings: [String: CaptureSettingValue]?
  /// Which kind of review this session is (`CaptureReviewKind`). Session start only.
  var reviewKind: String?
  var appVersion: String?
  var appBuild: String?
  /// The fork's own git revision, written into the app bundle by a build phase ("-dirty"
  /// when built from uncommitted changes). `appBuild` cannot identify the code: it does not change
  /// between the fork's own installs (CAPTURE.md section 9.17). Absent on older rows.
  var forkRevision: String? = nil
  /// Whether the post-review summary shows the device's own label beside each wrong attempt
  /// (`CaptureSettings.showSystemLabels`, CAPTURE.md section 2.8). Anything answered while it is
  /// on is anchored. Absent on rows written before stage 6.
  var showSystemLabels: Bool? = nil
  /// Which rows the summary walks after a review (`CaptureSettings.postReview`: `all`, `flagged`
  /// or `warn_only`). It changes what an untouched row means. Absent before the flags.
  var postReview: String? = nil
}

/// `kind: summary-shown` - the summary after a review, as shown (post-review flags, 2026-11-22):
/// the setting, the flag rule's version, and for each wrong attempt its mark (`none`, `warn`,
/// `look`), the rule's gap (`closer`, `further`; not shown since 2026-11-22) and why "Review n"
/// walks it (`all`, `warn`,
/// `look`, `audit`; absent when it doesn't). Once per summary. The sink recomputes every mark
/// (`report postreview`).
struct SummaryShownPayload: CapturePayload {
  static let kind = "summary-shown"

  struct Row: Encodable, Equatable {
    var attemptId: String
    var mark: String
    var gap: String?
    var walkReason: String?
  }

  var sessionId: String
  var setting: String
  var flagVersion: String
  var rows: [Row]
}

/// `kind: observation` - the session's 1-5, asked on the summary screen and freely skippable
/// (CAPTURE.md section 4). A scale and deliberately no "why". Tapping another number writes
/// another row; the latest for a session is its answer.
struct ObservationPayload: CapturePayload {
  static let kind = "observation"

  var sessionId: String
  /// `session`.
  var scope: String
  var scale: Int
  /// `self_rated_sharpness`.
  var scaleOf: String
  var max: Int
}

/// `kind: reflection` - the learner's account of one wrong attempt, given on the post-review
/// summary with the answer in view (CAPTURE.md section 2.8). Zero or more per attempt; never an
/// edit of anything.
struct ReflectionPayload: CapturePayload {
  static let kind = "reflection"

  var attemptId: String
  var encounterId: String
  var sessionId: String
  /// The same vocabulary as an annotation's: a category, or `another_character` when an item is
  /// associated. Empty when the only thing said was a verdict on the label (before v2), and since
  /// v2.1 (2026-11-18) when the learner said No and left without picking anything: then
  /// `review_answer: changed` or `label_verdict: disagree` says what the No was about. Since v2
  /// also `as_labelled`: Yes to the label's question.
  var route: [String]
  var chosen: [Int64]
  /// One per `chosen` entry: `offered` (a tile) or `searched`. Always `searched` before the pair
  /// screen offered tiles (2026-10-05). `label` since v2: the item a label named, said Yes to; and
  /// a `kept` reflection repeats the in-review annotation's own values.
  var chosenVia: [String]
  /// Free text, local-only.
  var note: String?
  /// The tiles, as on an annotation (2026-10-05, the pair screen offers the in-review screen's
  /// tiles): the sources behind each pick, the tiles shown and not picked in the order shown,
  /// which list made them, and each pick's position. Absent when no tiles were shown (a give-up,
  /// a verdict on its own) and on rows written before then.
  var chosenSources: [[String]]? = nil
  var offered: [AnnotationOffered]? = nil
  var candidateSource: String? = nil
  var chosenPositions: [Int?]? = nil
  /// With route `near_miss` on a word: the kanji it was weakest on, as on an annotation.
  var weakPart: [Int64]? = nil
  /// Whether the device's own label was on screen. `true` means the account is anchored, and is
  /// never pooled with unanchored ones.
  var labelsShown: Bool
  /// Only when `labelsShown`: what was shown, by which version of the diff, and whether the
  /// learner said it was right (`agree`, `disagree`, or absent when they said nothing).
  var systemLabel: SystemLabel?
  var labelVersion: String?
  var labelVerdict: String?
  /// The words on screen ("Vowel extension", "Kanji's meaning (資)"), when a label was shown
  /// (2026-09-24). A meaning's label has no `system_label`: only the kana diff is recomputed.
  var labelText: String? = nil
  /// `device` or `sink`, and the sink's labels version, when a label was shown.
  var labelSource: String? = nil
  var labelSourceVersion: String? = nil
  /// Pair screen v2 (2026-11-17, japanese-apps docs/PAIR-SCREEN-SPEC.md §4.1): `kept` (Yes to
  /// "Still right?", the in-review account repeated) or `changed` (No). Absent when there was no
  /// in-review account.
  var reviewAnswer: String? = nil
  /// The kanji the account is about (its character), or `whole`. Absent for one kanji, kana only,
  /// or when the part was never asked.
  var part: String? = nil
  /// `prefilled` (from the sink's reading split, so possibly anchoring) or `asked`.
  var partSource: String? = nil
  /// The kanji the screen pre-filled (its character), whenever a pre-fill was on screen, even
  /// when it was then changed (v2.1, 2026-11-18): so the split's agreement with the learner can
  /// be measured. Absent when no pre-fill was shown.
  var partPrefilled: String? = nil
  /// For each pick shown as a twin tile (a kanji and a word with the same characters), the other
  /// twin's id, in the order of `chosen`.
  var chosenTwins: [Int64]? = nil
  /// Review-flow prototype (2026-11-21, not shipped): one verdict per change in the kana diff,
  /// so "Vowel shortened · Voicing" can be judged a part at a time. `index` is the edit's place in
  /// `system_label.edits`; only the changes the learner tapped are listed.
  var changeVerdicts: [ChangeVerdict]? = nil
  /// Ask less (2026-11-22): as on an annotation.
  var tilesShown: Int? = nil
  var ticksAsked: Bool? = nil
  /// Naming the slip (2026-11-23): as on an annotation; after the review it starts as the
  /// in-review pick.
  var named: [String]? = nil
  /// As on an annotation (2026-11-30).
  var labelAbsent: String? = nil
  /// As on an annotation (batch 3, B).
  var chosenPart: ChosenPart? = nil
  /// As on an annotation (2026-12-01).
  var nearMissAsk: String? = nil
}

struct ChangeVerdict: Encodable, Equatable {
  var index: Int
  var verdict: String
}

/// `kind: annotation-amend` - a correction to an in-review annotation, given on the post-review
/// summary (CAPTURE.md section 2.8). **No longer sent** since pair screen v2 (2026-11-17): a later
/// `reflection` supersedes the in-review account instead, as the sink's readers already take the
/// latest account per attempt. Kept so the contract test still covers the kind the sink accepts.
/// Supersedes the annotation's account without replacing it:
/// both are kept, taken at different times. The residual thresholds stay defined on the in-review
/// annotation (practice-sink TAXONOMY.md section 7); amendments are reported beside them.
struct AnnotationAmendPayload: CapturePayload {
  static let kind = "annotation-amend"

  /// The annotation's own id.
  var amends: String
  var attemptId: String
  var sessionId: String
  /// The corrected account, in the annotation's own vocabulary, with the tiles it was chosen
  /// from when there were any (2026-10-05; `chosen_via` was always `searched` before).
  var route: [String]
  var chosen: [Int64]
  var chosenVia: [String]
  var note: String?
  var labelsShown: Bool
  var chosenSources: [[String]]? = nil
  var offered: [AnnotationOffered]? = nil
  var candidateSource: String? = nil
  var chosenPositions: [Int?]? = nil
  var weakPart: [Int64]? = nil
}

/// `kind: plan-item` - practice the phone decided an item is owed (F3: D26's reinforcement after a
/// first failure, the reinforce arm only). The plan item is the seam between the track that made
/// it and the session that works it (docs/CUSTODY-STACKS-QUESTIONS.md, "Who owns what"); custody's
/// are the sink's (F4). Every key is written, null where it has no value.
struct PlanItemPayload: CapturePayload, Equatable {
  static let kind = "plan-item"

  var planId: String
  var subjectId: Int64
  /// `reinforcement` (here), `custody` or `master_month`.
  var track: String
  /// `reinforce`: D26's hashed half. The other half makes no plan item.
  var arm: String
  /// The failed sides, `meaning` and/or `reading`: what the session works.
  var axes: [String]
  /// The review whose miss made the plan, and its session.
  var causeEncounterId: String?
  var sessionId: String?
  /// The stage the miss landed at, which sets the window's share.
  var landedStage: Int
  /// The window, as `LeechRules.isoString` writes the rule's own milliseconds.
  var opensAt: String
  var closesAt: String
  /// `phone` or `sink`.
  var madeBy: String
  var rulesVersion: String

  private enum Keys: String, CodingKey {
    case planId, subjectId, track, arm, axes, causeEncounterId, sessionId, landedStage, opensAt,
         closesAt, madeBy, rulesVersion
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(planId, forKey: .planId)
    try c.encode(subjectId, forKey: .subjectId)
    try c.encode(track, forKey: .track)
    try c.encode(arm, forKey: .arm)
    try c.encode(axes, forKey: .axes)
    try c.encode(causeEncounterId, forKey: .causeEncounterId)
    try c.encode(sessionId, forKey: .sessionId)
    try c.encode(landedStage, forKey: .landedStage)
    try c.encode(opensAt, forKey: .opensAt)
    try c.encode(closesAt, forKey: .closesAt)
    try c.encode(madeBy, forKey: .madeBy)
    try c.encode(rulesVersion, forKey: .rulesVersion)
  }
}

/// `kind: plan-outcome` - what became of a plan item: `done` after a session that recalled every
/// failed side, `missed` when its window closed with that not done, `superseded` when the item
/// failed again while it was owed (the next rung replaces it). `lapsed` and `released` are
/// custody's (F4). Every key is written, null where it has no value.
struct PlanOutcomePayload: CapturePayload, Equatable {
  static let kind = "plan-outcome"

  var planId: String
  var subjectId: Int64
  var track: String
  /// The practice session that did it, or null when no session did (missed, superseded).
  var sessionId: String?
  /// How many sessions this plan has had, this one included; 0 when none was opened.
  var sessionIndex: Int
  /// The question types asked in the session, in order (`PracticeQuestionType` raw values).
  var steps: [String]
  /// Typed-recall attempts per failed side that reached a verdict.
  var attempts: [String: Int]
  var escalated: Bool
  var outcome: String

  private enum Keys: String, CodingKey {
    case planId, subjectId, track, sessionId, sessionIndex, steps, attempts, escalated, outcome
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(planId, forKey: .planId)
    try c.encode(subjectId, forKey: .subjectId)
    try c.encode(track, forKey: .track)
    try c.encode(sessionId, forKey: .sessionId)
    try c.encode(sessionIndex, forKey: .sessionIndex)
    try c.encode(steps, forKey: .steps)
    try c.encode(attempts, forKey: .attempts)
    try c.encode(escalated, forKey: .escalated)
    try c.encode(outcome, forKey: .outcome)
  }
}

/// FORK-ONLY. `kind: pacing` - the day's lessons recommendation (D67; practice-sink
/// docs/specifications/PACING-RULES.md §8), written when the day's number is first fixed and each
/// time it goes down, so the sink can recompute it beside the phone's. Every key is always
/// written, null where it has no value.
struct PacingPayload: CapturePayload, Equatable {
  static let kind = "pacing"

  var rulesVersion: String
  /// The local day the number is for.
  var day: String
  var n: Int
  var pApprentice: Int?
  var pReviews: Int?
  var binding: String?
  var bindingDay: Int?
  /// Lessons already started today.
  var done: Int
  /// The look-ahead.
  var days: Int
  var apprenticeLimit: Int?
  var reviewTarget: Int?
  var reviewsInWindow: Int
  /// `phone` (the capture log's own) or `sink` (`GET /v1/pacing`, for a thin log).
  var ratesSource: String

  private enum Keys: String, CodingKey {
    case rulesVersion, day, n, pApprentice, pReviews, binding, bindingDay, done, days,
         apprenticeLimit, reviewTarget, reviewsInWindow, ratesSource
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(rulesVersion, forKey: .rulesVersion)
    try c.encode(day, forKey: .day)
    try c.encode(n, forKey: .n)
    try c.encode(pApprentice, forKey: .pApprentice)
    try c.encode(pReviews, forKey: .pReviews)
    try c.encode(binding, forKey: .binding)
    try c.encode(bindingDay, forKey: .bindingDay)
    try c.encode(done, forKey: .done)
    try c.encode(days, forKey: .days)
    try c.encode(apprenticeLimit, forKey: .apprenticeLimit)
    try c.encode(reviewTarget, forKey: .reviewTarget)
    try c.encode(reviewsInWindow, forKey: .reviewsInWindow)
    try c.encode(ratesSource, forKey: .ratesSource)
  }
}

/// FORK-ONLY. `kind: leech-seed` - every item in the Leeches stack when this phone first wrote them
/// down: where membership starts. The stack is decided from WaniKani's statistics as they stood, so
/// nothing can work it out again later. One event, not one an item. The log's first one counts
/// (`CaptureStore.leechesFromLog`).
struct LeechSeedPayload: CapturePayload, Equatable {
  static let kind = "leech-seed"

  /// Subject ids, ascending; empty when there were none.
  var members: [Int64]
  /// The Leeches stack's threshold then (`CaptureSettings.leechThreshold`).
  var threshold: Double
  var rulesVersion: String
}

/// FORK-ONLY. `kind: leech-change` - an item joined the Leeches stack, or left it, as a queue build
/// found it (`LeechRules.leechStep`). It says which stack shows a review, and nothing about when it
/// is due.
struct LeechChangePayload: CapturePayload, Equatable {
  static let kind = "leech-change"

  var subjectId: Int64
  /// True when it joined.
  var member: Bool
  /// The stage the build saw it at.
  var stage: Int
  var threshold: Double
  var rulesVersion: String
}
