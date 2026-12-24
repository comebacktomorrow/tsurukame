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

// FORK-ONLY. The practice-session runner (build step F2 of japanese-apps
// docs/CUSTODY-STACKS-QUESTIONS.md, "Layer 3: the session"; D59, D60, D62). One runner, fed a
// plan, used by every track: reinforcement and custody (F3, F4) and the Development entry.
//
// - A plan names the item, the sides that failed, and the chosen steps to run first.
// - One link per type: a step whose type serves a side that did not fail is refused, so a meaning
//   failure is worked only with meaning types and a reading failure only with reading types.
//   Composition joins only a meaning session.
// - Every session ends with typed recall of each failed side. Only that counts: the session is
//   done when each failed side has been typed correctly once. A miss shows the answer and the
//   recall comes back, after the other side's if both failed, until it is right.
// - A chosen step is asked once; a wrong pick shows the answer and the session moves on. It never
//   counts towards done.
// - Context practice only. Nothing here touches the WaniKani review queue or sends anything to
//   WaniKani: every answer is a `trial` with `context: practice`.

struct PracticePlan: Equatable {
  /// The plan item worked, or nil when tried from Development.
  var planId: String?
  var subjectId: Int64
  /// The sides that failed, in the order their typed recall is asked.
  var failedSides: [TaskType]
  /// The chosen steps, run first, in order. Typed recall is the runner's to add.
  var steps: [PracticeQuestionType]
}

/// One step as the runner asks it.
enum PracticeStep: Equatable {
  case chosen(PracticeQuestion)
  case typed(TaskType)

  var type: PracticeQuestionType {
    switch self {
    case let .chosen(question): return question.type
    case .typed: return .typedRecall
    }
  }
}

/// What a finished (or abandoned) session amounts to: the plan-outcome's fields, which F4 sends.
struct PracticeOutcome: Equatable {
  /// The question types asked, in order, one per step.
  var steps: [PracticeQuestionType]
  /// Typed-recall attempts per failed side that reached a verdict (a shake is not an attempt).
  var attempts: [TaskType: Int]
  /// More than 3 attempts at a side's typed recall: the next custody session switches that
  /// side's step (custody's escalation, applied by F4).
  var escalated: Bool
  /// Every failed side typed correctly once.
  var done: Bool
  /// A chosen (practice) step was answered wrong (Dave, 2026-12-21: amber on the ring).
  var chosenMissed = false
}

final class PracticeRunner {
  /// Custody's escalation threshold: more than this many attempts at a side.
  static let escalationAttempts = 3

  let plan: PracticePlan
  /// The steps run, in order; a typed recall missed is asked again under its own number.
  private(set) var steps: [PracticeStep] = []
  /// Plan steps not run: a type for a side that did not fail (the axis is never crossed), or one
  /// that could not be built for this item.
  private(set) var refused: [PracticeQuestionType] = []
  private(set) var unavailable: [PracticeQuestionType] = []

  /// Indices into `steps` still to ask, the current one first.
  private var queue: [Int] = []
  private(set) var attempts: [TaskType: Int] = [:]
  private(set) var recalled: Set<TaskType> = []
  /// Goes at each step so far, including shakes: the trial's `attempt_index`.
  private(set) var goes: [Int: Int] = [:]

  /// - Parameter build: the question of a type for the plan's item (`PracticeIndex.question`).
  init(plan: PracticePlan, build: (PracticeQuestionType) -> PracticeQuestion?) {
    self.plan = plan
    var sides = [TaskType]()
    for side in plan.failedSides where !sides.contains(side) { sides.append(side) }
    for type in plan.steps where type != .typedRecall {
      guard let side = type.side, sides.contains(side) else {
        refused.append(type)
        continue
      }
      guard let question = build(type) else {
        unavailable.append(type)
        continue
      }
      steps.append(.chosen(question))
    }
    for side in sides { steps.append(.typed(side)) }
    queue = Array(steps.indices)
  }

  /// The step on screen, with its number from 1; nil once the session is over.
  var current: (number: Int, step: PracticeStep)? {
    queue.first.map { ($0 + 1, steps[$0]) }
  }

  var isFinished: Bool { queue.isEmpty }

  /// The goes already taken at the current step: the next answer's `attempt_index`.
  var currentAttemptIndex: Int { queue.first.map { goes[$0] ?? 0 } ?? 0 }

  /// A chosen step answered. Returns whether it was right; the session moves on either way.
  @discardableResult
  func answerChosen(_ picked: [Int64]) -> Bool {
    guard let index = queue.first, case let .chosen(question) = steps[index] else { return false }
    goes[index, default: 0] += 1
    queue.removeFirst()
    let right = question.isCorrect(picked)
    if !right { chosenMissed = true }
    return right
  }

  private(set) var chosenMissed = false

  /// A typed recall checked. `marked` is false for a shake (another kanji reading, okurigana...):
  /// nothing changes and the same recall stays on screen. A miss puts the recall at the back of
  /// what is left, so it comes back until it is right.
  func answerTyped(correct: Bool, marked: Bool) {
    guard let index = queue.first, case let .typed(side) = steps[index] else { return }
    goes[index, default: 0] += 1
    guard marked else { return }
    attempts[side, default: 0] += 1
    queue.removeFirst()
    if correct {
      recalled.insert(side)
    } else {
      queue.append(index)
    }
  }

  var outcome: PracticeOutcome {
    let sides = steps.compactMap { step -> TaskType? in
      if case let .typed(side) = step { return side }
      return nil
    }
    return PracticeOutcome(steps: steps.map { $0.type },
                           attempts: attempts,
                           escalated: attempts.values.contains { $0 > Self.escalationAttempts },
                           done: !sides.isEmpty && sides.allSatisfy { recalled.contains($0) },
                           chosenMissed: chosenMissed)
  }
}

/// Writes a session's answers as trials (`context: practice`, the S1 keys), never anything else.
struct PracticeRecorder {
  let store: CaptureStore?
  let sessionId = UUID().uuidString.lowercased()
  /// One encounter per session: every answer about the item in it.
  let encounterId = UUID().uuidString.lowercased()

  static func sideName(_ side: TaskType) -> String { side == .reading ? "reading" : "meaning" }

  /// What a pick says, for `submitted_text`: the characters, or a radical's name in brackets
  /// where it has none.
  static func text(_ ids: [Int64], _ subject: (Int64) -> TKMSubject?) -> String {
    ids.map { id in
      guard let s = subject(id) else { return "?" }
      return s.japanese.isEmpty ? "[\(s.primaryMeaning)]" : s.japanese
    }.joined(separator: " ")
  }

  /// The trial for a chosen or assembled answer.
  func chosenTrial(_ question: PracticeQuestion, step: Int, attemptIndex: Int, picked: [Int64],
                   planId: String?, item: TKMSubject, assignment: AssignmentSnapshot?,
                   presentedAt: Date, pickedAt: Date,
                   subject: (Int64) -> TKMSubject?) -> TrialPayload {
    // A meaning picked is written as the meaning shown.
    let text = question.showsMeanings
      ? picked.map { id in
        question.options.first { $0.subjectId == id }?.text ?? subject(id)?.primaryMeaning ?? "?"
      }.joined(separator: " ")
      : question.showsReadings
      ? picked.map { id in
        question.options.first { $0.subjectId == id }?.text
          ?? subject(id).flatMap(PracticeIndex.reading) ?? "?"
      }.joined(separator: " ")
      : Self.text(picked, subject)
    let side = question.type.side.map(Self.sideName) ?? "meaning"
    let answer = AnswerPayload(subjectId: item.id, axis: side, submittedText: text,
                               rawText: text, checkerResult: nil,
                               isCorrect: question.isCorrect(picked), marked: false,
                               acceptedAnswersSnapshot: nil, encounterId: encounterId,
                               sessionId: sessionId, context: "practice", practiceSession: true,
                               attemptIndex: attemptIndex, presentedAt: presentedAt,
                               firstInputAt: pickedAt, editTrail: [],
                               subjectRef: SubjectRef(item), assignment: assignment)
    let (options, rule) = question.fields
    return TrialPayload(answer, practice: PracticeFields(questionType: question.type.rawValue,
                                                         step: step, options: options,
                                                         // A near miss is no subject: its
                                                         // text is the answer's submitted text.
                                                         picked: picked.filter { $0 >= 0 },
                                                         distractorRule: rule,
                                                         floor: question.floor, planId: planId,
                                                         promptMeaning: question.promptMeaning,
                                                         link: question.link,
                                                         direction: question.direction,
                                                         mode: question.mode.rawValue,
                                                         cue: question.cue,
                                                         target: question.target))
  }

  /// The trial for a typed recall: an answer as a review writes it, in context practice, with
  /// the practice keys (no options).
  func typedTrial(side: TaskType, step: Int, attemptIndex: Int, item: TKMSubject,
                  studyMaterials: TKMStudyMaterials?, rawText: String, normalizedText: String,
                  verdict: (name: String, isCorrect: Bool, marked: Bool), planId: String?,
                  assignment: AssignmentSnapshot?, presentedAt: Date, firstInputAt: Date?,
                  editTrail: [EditTrailEntry]) -> TrialPayload {
    let name = Self.sideName(side)
    let answer = AnswerPayload(subjectId: item.id, axis: name, submittedText: normalizedText,
                               rawText: rawText, checkerResult: verdict.name,
                               isCorrect: verdict.isCorrect,
                               // never sent to WaniKani: marked says only what a review would do
                               marked: verdict.marked,
                               acceptedAnswersSnapshot: CaptureSession
                                 .snapshot(subject: item, studyMaterials: studyMaterials,
                                           axis: side),
                               encounterId: encounterId, sessionId: sessionId,
                               context: "practice", practiceSession: true,
                               attemptIndex: attemptIndex, presentedAt: presentedAt,
                               firstInputAt: firstInputAt, editTrail: editTrail,
                               subjectRef: SubjectRef(item), assignment: assignment)
    return TrialPayload(answer, practice: PracticeFields(questionType: PracticeQuestionType
        .typedRecall.rawValue,
      step: step, options: nil, picked: nil,
      distractorRule: nil, floor: nil,
      planId: planId, link: name,
      direction: "from-form", mode: "typed",
      cue: TrialFacet(subjectId: item.id,
                      facet: "form"),
      target: TrialFacet(subjectId: item.id,
                         facet: name)))
  }

  /// Appends, if capture is on.
  @discardableResult
  func record(_ trial: TrialPayload, at date: Date = Date()) -> UUID? {
    guard CaptureSettings.enabled, let store = store else { return nil }
    return store.append(trial, at: date)
  }
}
