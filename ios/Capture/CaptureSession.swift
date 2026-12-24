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
import UIKit
import WaniKaniAPI

// FORK-ONLY. The review screen's side of attempt capture (CAPTURE.md).
//
// `ReviewViewController` owns one `CaptureSession` per review session and calls into it from a
// handful of one-line hooks. Everything that decides what a row says lives here, so the upstream
// file changes by call sites only. Nothing here may throw, block a review or change what one
// does: every method returns nothing, and a store that failed to open just makes them no-ops.

extension CaptureStore {
  /// Where the daily files were written until 2026-12-23 (`OldExportFiles`).
  static var exportDirectory: URL {
    FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
      .appendingPathComponent("capture", isDirectory: true)
  }

  /// The app's one store, opened on first use. Nil if it could not be opened, in which case
  /// capture silently does nothing rather than take a review down with it.
  static let shared: CaptureStore? = {
    guard let support = try? FileManager.default.url(for: .applicationSupportDirectory,
                                                     in: .userDomainMask, appropriateFor: nil,
                                                     create: true) else { return nil }
    let store = CaptureStore(databaseURL: support.appendingPathComponent("capture/capture.sqlite"),
                             deviceSeed: UIDevice.current.identifierForVendor?.uuidString)
    if let store = store { CaptureStore.pushWhenBackgrounded(store) }
    return store
  }()

  /// A session is often abandoned by leaving the app rather than by ending it, so send from
  /// there too. It costs nothing when there is nothing new.
  private static func pushWhenBackgrounded(_ store: CaptureStore) {
    NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification,
                                           object: nil, queue: .main) { _ in
      var task = UIBackgroundTaskIdentifier.invalid
      task = UIApplication.shared.beginBackgroundTask(withName: "capture-push") {
        UIApplication.shared.endBackgroundTask(task)
        task = .invalid
      }
      CaptureSession.pushNew(store) {
        DispatchQueue.main.async {
          UIApplication.shared.endBackgroundTask(task)
          task = .invalid
        }
      }
    }
  }
}

/// Which entry point started a review session. Only the entry points know, so each says so;
/// `practice` is a practice session that did not.
enum CaptureReviewKind: String {
  /// The scheduled SRS reviews. What a session that says nothing and is not practice is.
  case srs
  /// The quiz at the end of a batch of lessons: the same review screen, the item just taught.
  case lessonQuiz = "lesson_quiz"
  case recentMistakes = "recent_mistakes"
  case recentLessons = "recent_lessons"
  case passedApprentice = "passed_apprentice"
  case leeches
  case burned
  case katakana
  case subjectPractice = "subject_practice"
  case practice
}

final class CaptureSession {
  /// A long trail is a person who kept editing; the cap only bounds a pathological row.
  static let kMaxEditTrailEntries = 300

  /// A wrong attempt at the current presentation, offered to the annotation UI (stage 5,
  /// CAPTURE.md section 2.3). Not every submitted answer becomes one: only wrong ones are worth
  /// accounting for.
  struct PendingAttempt {
    let attemptId: UUID
    let axis: TaskType
    /// As typed, matching what the row itself recorded as `raw_text`.
    let rawText: String
  }

  /// A wrong attempt as the post-review summary shows it (stage 6, CAPTURE.md section 2.8): the
  /// whole session's, not just the current presentation's. Kept in memory only; everything in it
  /// is already in the log.
  struct ReviewedAttempt {
    let attemptId: UUID
    let encounterId: String
    let subjectId: Int64
    let axis: TaskType
    /// What was checked (`submitted_text`), which is what the kana diff reads.
    let submittedText: String
    let rawText: String
    let accepted: AcceptedAnswersSnapshot
    /// The in-review account, if one was given: what an amendment refers to.
    var annotation: InReviewAccount?
    /// Marked correct afterwards ("My answer was correct"): a typo by the learner's own account,
    /// counted as B3 by the sink. The summary says so and asks nothing more.
    var overridden = false
    /// Typo, then a correct retype (`typo_retyped`): WaniKani was told this half was right, so it
    /// was never a wrong answer and the summary leaves it out (David, 2026-09-27: "a no-op"). Kept
    /// here all the same, because an account given for it still counts for the repeat check.
    var forgiven = false
    /// What the post-review flag reads (PostReviewFlag): ms from the question appearing to the
    /// first key, and the edit trail's texts, as the answer row recorded them.
    var firstInputMs: Int? = nil
    var trail: [String] = []

    /// What the summary shows as typed. A reading as it was checked: the field can still hold an
    /// unconverted romaji "n" (とざn) that submitting turns into ん. A meaning as it was typed,
    /// since normalising only lowercases it.
    var shownText: String { axis == .reading ? submittedText : rawText }
  }

  struct InReviewAccount {
    /// The annotation row's own id; nil if the row could not be written.
    let id: UUID?
    let route: [String]
    let chosen: [Int64]
    /// As the annotation recorded them, so a `kept` reflection can repeat the account exactly.
    var chosenVia: [String] = []
    var weakPart: [Int64]? = nil
    /// Round 5: a verdict per change given during the review, once the answer was shown.
    var changeVerdicts: [ChangeVerdict]? = nil
    /// The slip as named in the review (2026-11-23), if it was.
    var named: [String]? = nil
  }

  private struct Presentation {
    let item: ReviewItem
    let axis: TaskType
    let encounterId: String
    var presentedAt: Date
    var firstInputAt: Date?
    var trail = [EditTrailEntry]()
    var trailTruncated = false
    /// Attempts already made at this presentation of the task.
    var attempts = 0
    /// The last attempt recorded here, which an override refers to.
    var lastAttemptId: UUID?
    /// The reveal recorded for this presentation, which "Show all information" refers to.
    var revealId: UUID?
    var expandRecorded = false
    /// Wrong attempts at this presentation, offered for annotation.
    var wrongAttempts = [PendingAttempt]()
    var annotatedAttemptIds = Set<UUID>()
  }

  let sessionId = UUID()
  /// Every subject presented this session: all learnt, whatever the local cache says of them.
  private(set) var presentedSubjectIds = Set<Int64>()

  /// The subjects a candidate list may offer: lesson started (CandidateProvider v5). The local
  /// cache alone misses the ones answered this session: `sendProgress` deletes an answered
  /// item's assignment until the next sync (復習 went missing from 回復's list eight seconds
  /// after it was answered, David's phone, 2026-09-25), and those are the likeliest to carry
  /// over. So: started assignments, progress waiting to be sent, and this session's subjects.
  func learntSubjectIds(_ cache: LocalCachingClient) -> Set<Int64> {
    var learnt = Set(cache.getAllAssignments().filter { $0.hasStartedAt }.map { $0.subjectID })
    learnt.formUnion(cache.getAllPendingProgress().map { $0.assignment.subjectID })
    learnt.formUnion(presentedSubjectIds)
    return learnt
  }

  private let store: CaptureStore?
  private let isPracticeSession: Bool
  private let reviewKind: CaptureReviewKind
  private var wroteSessionStart = false
  /// The item is held so its identity cannot be reused for another while the session lives.
  private var encounters = [ObjectIdentifier: (item: ReviewItem, id: UUID)]()
  private var presentation: Presentation?
  /// Every plain wrong attempt this session, in order, for the post-review summary.
  private(set) var reviewedAttempts = [ReviewedAttempt]()
  /// Subjects with an annotation recorded earlier this session (section 2.2): the asked subject,
  /// not the chosen one. The next attempt at one of these is no longer unprompted recall.
  private var primedSubjectIds = Set<Int64>()

  /// The stack that showed this session's reviews (F3), written on each encounter.
  private let reviewStack: LeechRules.Stack
  /// Each item's own stack, when one session serves several (Start all).
  private let reviewStacks: [Int64: LeechRules.Stack]
  /// Items whose next ordinary review follows reinforcement practice (F3): their answers in this
  /// session are `primed`, and the priming is spent once the review is queued.
  private let reinforcedSubjectIds: Set<Int64>

  init(isPracticeSession: Bool, reviewKind: CaptureReviewKind? = nil,
       reviewStack: LeechRules.Stack = .reviews,
       reviewStacks: [Int64: LeechRules.Stack] = [:],
       store: CaptureStore? = CaptureStore.shared) {
    self.isPracticeSession = isPracticeSession
    self.reviewKind = reviewKind ?? (isPracticeSession ? .practice : .srs)
    self.reviewStack = reviewStack
    self.reviewStacks = reviewStacks
    self.store = store
    reinforcedSubjectIds = isPracticeSession ? [] : (store?.primedSubjects() ?? [])
    primedSubjectIds = reinforcedSubjectIds
  }

  // MARK: - Lifecycle

  /// A new task has been put in front of the user. Also where the session announces itself: a
  /// session that never shows a question writes nothing.
  func taskPresented(item: ReviewItem, taskType: TaskType, now: Date = Date()) {
    writeSessionStartIfNeeded(now)
    presentedSubjectIds.insert(item.assignment.subjectID)
    presentation = Presentation(item: item, axis: taskType,
                                encounterId: encounterId(for: item), presentedAt: now)
  }

  /// The answer field's text changed. Called for every change, and twice for some, so an
  /// unchanged text is ignored.
  func answerTextChanged(_ text: String, now: Date = Date()) {
    guard var p = presentation else { return }
    if p.firstInputAt == nil {
      if text.isEmpty { return }
      p.firstInputAt = now
    }
    if p.trail.last?.text == text { return }
    if p.trail.count >= CaptureSession.kMaxEditTrailEntries {
      p.trailTruncated = true
    } else {
      p.trail.append(EditTrailEntry(ms: Int(now.timeIntervalSince(p.firstInputAt!) * 1000),
                                    text: text))
    }
    presentation = p
  }

  /// The user submitted a typed answer and `AnswerChecker` has ruled on it. Called before
  /// anything is done with the result, so the row is durable before the screen changes.
  func recordSubmitted(rawText: String, normalizedText: String,
                       result: AnswerChecker.AnswerCheckerResult, subject: TKMSubject,
                       studyMaterials: TKMStudyMaterials?, preRevealRetry: Bool = false,
                       now: Date = Date()) {
    guard var p = presentation else { return }
    defer {
      // The next attempt at this task is a retry, timed from here.
      p.attempts += 1
      p.presentedAt = now
      p.firstInputAt = nil
      p.trail = []
      p.trailTruncated = false
      presentation = p
    }
    guard CaptureSettings.enabled, let store = store else { return }

    let verdict = CaptureSession.verdict(for: result)
    // Precedence: a retry is already "not clean recall" for its own reason (§2.3); priming
    // (§2.2) only names the first attempt at a presentation that follows an earlier annotation.
    let context: String
    if p.attempts > 0 {
      context = "retry"
    } else if primedSubjectIds.contains(subject.id) {
      context = "primed"
    } else {
      context = isPracticeSession ? "practice" : "normal"
    }
    let answer = AnswerPayload(subjectId: subject.id,
                               axis: CaptureSession.name(of: p.axis),
                               submittedText: normalizedText,
                               rawText: rawText,
                               checkerResult: verdict.name,
                               isCorrect: verdict.isCorrect,
                               marked: verdict.marked
                                 && (!preRevealRetry || verdict.isCorrect),
                               // a wrong loop retry never reaches markAnswer;
                               // a correct one answers the task (2026-09-25)
                               acceptedAnswersSnapshot: CaptureSession
                                 .snapshot(subject: subject,
                                           studyMaterials: studyMaterials,
                                           axis: p.axis),
                               encounterId: p.encounterId,
                               sessionId: sessionId.captureString,
                               context: context,
                               practiceSession: isPracticeSession,
                               attemptIndex: p.attempts,
                               presentedAt: p.presentedAt,
                               firstInputAt: p.firstInputAt,
                               editTrail: p.trail,
                               editTrailTruncated: p.trailTruncated ? true : nil,
                               ankiCombined: nil,
                               subjectRef: SubjectRef(subject),
                               assignment: CaptureSession
                                 .assignmentSnapshot(p.item.assignment))
    p.lastAttemptId = store.append(TrialPayload(answer), at: now)
    // Only a plain wrong answer is offered for accounting. The checker's shakes (another reading
    // of the kanji wanted, okurigana, stray characters, a reading where a meaning was asked, an
    // inexact match under exact-match mode) already say what happened, in the row's own
    // `checker_result`, and the user is simply meant to try again: asking would interrupt them to
    // record something the string already holds (practice-sink TAXONOMY.md section 10.1).
    if case .Incorrect = result, let attemptId = p.lastAttemptId {
      p.wrongAttempts.append(PendingAttempt(attemptId: attemptId, axis: p.axis, rawText: rawText))
      reviewedAttempts.append(ReviewedAttempt(attemptId: attemptId, encounterId: p.encounterId,
                                              subjectId: subject.id, axis: p.axis,
                                              submittedText: normalizedText, rawText: rawText,
                                              accepted: CaptureSession
                                                .snapshot(subject: subject,
                                                          studyMaterials: studyMaterials,
                                                          axis: p.axis),
                                              firstInputMs: p.firstInputAt.map {
                                                Int(($0.timeIntervalSince(p.presentedAt) * 1000)
                                                  .rounded())
                                              },
                                              trail: p.trail.map { $0.text }))
    }
  }

  /// Anki mode: the user has seen the answer and graded themselves. Nothing was typed and no
  /// checker ran, so this is the only moment there is an answer to record.
  func recordAnkiGrade(correct: Bool, subject: TKMSubject, studyMaterials: TKMStudyMaterials?,
                       now: Date = Date()) {
    guard let p = presentation, CaptureSettings.enabled, let store = store else { return }
    let combined = Settings.ankiModeCombineReadingMeaning &&
      p.item.assignment.subjectType != .radical
    let answer = AnswerPayload(subjectId: subject.id,
                               axis: CaptureSession.name(of: p.axis),
                               submittedText: "",
                               rawText: "",
                               checkerResult: nil,
                               isCorrect: correct,
                               marked: true,
                               acceptedAnswersSnapshot: CaptureSession
                                 .snapshot(subject: subject, studyMaterials: studyMaterials,
                                           axis: p.axis),
                               encounterId: p.encounterId,
                               sessionId: sessionId.captureString,
                               context: "anki",
                               practiceSession: isPracticeSession,
                               attemptIndex: p.attempts,
                               presentedAt: p.presentedAt,
                               firstInputAt: nil,
                               editTrail: [],
                               editTrailTruncated: nil,
                               ankiCombined: combined ? true : nil,
                               subjectRef: SubjectRef(subject),
                               assignment: CaptureSession
                                 .assignmentSnapshot(p.item.assignment))
    store.append(TrialPayload(answer), at: now)
  }

  /// The user skipped: submitted an empty field, or chose "Ask again later". A skip touches no
  /// counter and sends nothing to WaniKani, so this row is the only trace it leaves, and the
  /// cleanest "I do not know this" the app can produce.
  func recordSkipped(via: String, subject: TKMSubject, studyMaterials: TKMStudyMaterials?,
                     now: Date = Date()) {
    guard let p = presentation, CaptureSettings.enabled, let store = store else { return }
    let answer = AnswerPayload(subjectId: subject.id,
                               axis: CaptureSession.name(of: p.axis),
                               submittedText: "",
                               rawText: "",
                               checkerResult: nil,
                               isCorrect: nil,
                               marked: false,
                               acceptedAnswersSnapshot: CaptureSession
                                 .snapshot(subject: subject, studyMaterials: studyMaterials,
                                           axis: p.axis),
                               encounterId: p.encounterId,
                               sessionId: sessionId.captureString,
                               context: "skipped",
                               practiceSession: isPracticeSession,
                               attemptIndex: p.attempts,
                               presentedAt: p.presentedAt,
                               firstInputAt: p.firstInputAt,
                               editTrail: p.trail,
                               editTrailTruncated: p.trailTruncated ? true : nil,
                               ankiCombined: nil,
                               skippedVia: via,
                               subjectRef: SubjectRef(subject),
                               assignment: CaptureSession
                                 .assignmentSnapshot(p.item.assignment))
    store.append(TrialPayload(answer), at: now)
  }

  /// The user removed the item from reviews.
  func recordExcluded(subject: TKMSubject, now: Date = Date()) {
    guard let p = presentation, CaptureSettings.enabled, let store = store else { return }
    store.append(ExcludePayload(subjectId: subject.id,
                                axis: CaptureSession.name(of: p.axis),
                                attemptIndex: p.attempts,
                                encounterId: p.encounterId,
                                sessionId: sessionId.captureString),
                 at: now)
  }

  /// The user told the app a rejected answer was right. Not for Anki mode, where the same action
  /// is the ordinary self-grade and `recordAnkiGrade` has already recorded it.
  /// `attemptId`: the attempt the override is about, when it is not the last one (a Typo forgiven
  /// by a correct retype names the marked wrong answer, not the retype).
  func recordOverride(how: String, subject: TKMSubject, attemptId: UUID? = nil,
                      now: Date = Date()) {
    guard let p = presentation, CaptureSettings.enabled, let store = store else { return }
    if how == "mark_correct", let last = p.lastAttemptId,
       let index = reviewedAttempts.firstIndex(where: { $0.attemptId == last }) {
      reviewedAttempts[index].overridden = true
    }
    if how == "typo_retyped", let forgiven = attemptId,
       let index = reviewedAttempts.firstIndex(where: { $0.attemptId == forgiven }) {
      reviewedAttempts[index].forgiven = true
    }
    store.append(OverridePayload(attemptId: (attemptId ?? p.lastAttemptId)?.captureString,
                                 how: how,
                                 subjectId: subject.id,
                                 axis: CaptureSession.name(of: p.axis),
                                 encounterId: p.encounterId,
                                 sessionId: sessionId.captureString),
                 at: now)
  }

  /// The details view was populated with the answer. `render` is what it reports having put on
  /// screen; nothing is worked out here about what that does to any other review.
  func recordReveal(_ render: RevealRender, subject: TKMSubject, showFullAnswer: Bool,
                    now: Date = Date()) {
    guard var p = presentation, CaptureSettings.enabled, let store = store else { return }
    var axesShown = [String]()
    if !subject.meanings.isEmpty, render.meaningShown { axesShown.append("meaning") }
    if !subject.readings.isEmpty, render.readingShown { axesShown.append("reading") }
    p.revealId = store.append(RevealPayload(subjectId: subject.id,
                                            axisAsked: CaptureSession.name(of: p.axis),
                                            axesShown: axesShown,
                                            hiddenUntilExpanded: render.hidesUntilExpanded,
                                            showFullAnswer: showFullAnswer,
                                            relatedShown: render.related,
                                            attemptIndex: p.attempts,
                                            encounterId: p.encounterId,
                                            sessionId: sessionId.captureString),
                              at: now)
    p.expandRecorded = false
    presentation = p
  }

  /// "Show all information" was tapped. Recorded once per reveal, however often it is pressed.
  func detailsExpanded(subject: TKMSubject, now: Date = Date()) {
    guard var p = presentation, let revealId = p.revealId, !p.expandRecorded,
          CaptureSettings.enabled, let store = store else { return }
    store.append(RevealExpandPayload(revealId: revealId.captureString,
                                     subjectId: subject.id,
                                     encounterId: p.encounterId,
                                     sessionId: sessionId.captureString),
                 at: now)
    p.expandRecorded = true
    presentation = p
  }

  /// Wrong attempts at the current presentation not yet annotated: the reveal's primary content
  /// when `CaptureSettings.annotationUIEnabled` is on (CAPTURE.md section 2.3).
  func pendingAnnotations() -> [PendingAttempt] {
    guard let p = presentation else { return [] }
    return p.wrongAttempts.filter { !p.annotatedAttemptIds.contains($0.attemptId) }
  }

  /// Whether `attempt` repeats, word for word, an earlier attempt at the same encounter that
  /// already has an in-review account. The screen is not shown again for it (David, 2026-09-24:
  /// 非 "crime" was asked about twice); nothing is recorded, and the sink can see the repeat.
  func repeatsAnAccountedAttempt(_ attempt: PendingAttempt) -> Bool {
    guard let p = presentation else { return false }
    let text = AnswerChecker.normalizedString(attempt.rawText, taskType: attempt.axis)
    return reviewedAttempts.contains { earlier in
      earlier.encounterId == p.encounterId && earlier.axis == attempt.axis
        && earlier.attemptId != attempt.attemptId && earlier.annotation != nil
        && AnswerChecker.normalizedString(earlier.rawText, taskType: earlier.axis) == text
    }
  }

  /// The user accounted for one attempt. `chosen` is a list of `(subjectId, chosenVia)` pairs --
  /// usually one, but "I could not tell 末 from 味" is real (section 2.1). Marks `subject` -- the
  /// one that was asked, not the one chosen -- primed for the rest of this session (section
  /// 2.2): writing this down rehearsed the distinction, so the next attempt at it is no longer
  /// unprompted recall.
  func recordAnnotation(attemptId: UUID, subject: TKMSubject,
                        chosen: [(subjectId: Int64, via: String)],
                        chosenSources: [[CandidateSource]] = [],
                        offered: [(subjectId: Int64, sources: [CandidateSource])],
                        candidateSource: String, collapsed: Bool, category: String?,
                        note: String?, tileOrder: TileOrder? = nil, chosenPositions: [Int?] = [],
                        weakPart: [Int64]? = nil, answerSeen: Bool = false,
                        labelText: String? = nil, changeVerdicts: [ChangeVerdict]? = nil,
                        tilesShown: Int? = nil, ticksAsked: Bool? = nil, named: [String]? = nil,
                        labelAbsent: LabelAbsence? = nil, chosenPart: PartPick? = nil,
                        nearMissAsk: String? = nil,
                        now: Date = Date()) {
    if !chosen.isEmpty { namedBefore = nil } // v10: read again with this one
    guard var p = presentation, CaptureSettings.enabled, let store = store else { return }
    let route = chosen.isEmpty ? [category ?? "something_else"] : ["another_character"]
    let annotationId = store.append(AnnotationPayload(attemptId: attemptId.captureString,
                                                      encounterId: p.encounterId,
                                                      sessionId: sessionId.captureString,
                                                      route: route,
                                                      chosen: chosen.map { $0.subjectId },
                                                      chosenVia: chosen.map { $0.via },
                                                      chosenSources: chosen.isEmpty ? nil : chosen
                                                        .indices.map {
                                                          $0 < chosenSources.count
                                                            ? chosenSources[$0].map { $0.rawValue }
                                                            .sorted() : []
                                                        },
                                                      offered: offered.map {
                                                        AnnotationOffered(subjectId: $0.subjectId,
                                                                          sources: $0.sources
                                                                            .map { $0.rawValue })
                                                      },
                                                      candidateSource: candidateSource,
                                                      collapsed: collapsed,
                                                      note: note,
                                                      tileOrder: tileOrder?.rawValue,
                                                      chosenPositions: chosen.isEmpty ? nil : chosen
                                                        .indices.map {
                                                          $0 < chosenPositions.count
                                                            ? chosenPositions[$0] : nil
                                                        },
                                                      weakPart: weakPart,
                                                      answerSeen: answerSeen ? true : nil,
                                                      labelText: labelText,
                                                      changeVerdicts: changeVerdicts,
                                                      tilesShown: tilesShown,
                                                      ticksAsked: ticksAsked,
                                                      named: named,
                                                      labelAbsent: labelAbsent?.rawValue,
                                                      chosenPart: chosen.isEmpty ? nil
                                                        : chosenPart.map(ChosenPart.init),
                                                      nearMissAsk: nearMissAsk),
                                    at: now)
    if let index = reviewedAttempts.firstIndex(where: { $0.attemptId == attemptId }) {
      reviewedAttempts[index].annotation = InReviewAccount(id: annotationId, route: route,
                                                           chosen: chosen.map { $0.subjectId },
                                                           chosenVia: chosen.map { $0.via },
                                                           weakPart: weakPart,
                                                           changeVerdicts: changeVerdicts,
                                                           named: named)
    }
    p.annotatedAttemptIds.insert(attemptId)
    presentation = p
    primedSubjectIds.insert(subject.id)
  }

  /// The classification screen for a wrong attempt was dismissed and control returned to the
  /// review card. Bumps the presentation's clock so a retry's `presented_at`/latency reflects
  /// when the user actually saw the question again, not the earlier submission time
  /// `recordSubmitted`'s own bookkeeping would otherwise leave it at.
  func classificationDismissed(now: Date = Date()) {
    guard var p = presentation else { return }
    p.presentedAt = now
    presentation = p
  }

  /// The candidate index, built once per session and shared by the review and its summary.
  /// Decoding every cached subject is about a second (9,410 subjects, simulator, 2026-10-05), and
  /// building it in the summary's segue was the pause between the last review and the summary.
  private var candidateIndex: CandidateProvider?
  private let candidateIndexLock = NSLock()
  /// v10: what this phone's accounts have named for each asked item and axis, read once and read
  /// again after anything is named (`recordAnnotation`, `recordReflection`).
  private var namedBefore: [NamedBeforeKey: Set<Int64>]?
  /// Batch 3 C: the learner's kanji swaps, read once a session (`KanjiSwaps`).
  private var swaps: [Int64: [KanjiSwaps.Swap]]?

  /// Starts building the index off the main thread, so the first wrong answer finds it ready.
  func prepareCandidates(_ cache: LocalCachingClient) {
    guard CaptureSettings.enabled, candidateIndex == nil else { return }
    DispatchQueue.global(qos: .utility).async { [self] in _ = index(cache) }
    KanjiSwaps.refresh() // batch 3 C: for the next summary's tiles, once a run
  }

  private func index(_ cache: LocalCachingClient) -> CandidateProvider {
    candidateIndexLock.lock()
    defer { candidateIndexLock.unlock() }
    if let built = candidateIndex { return built }
    let built = CandidateProvider(subjects: cache.getAllSubjectsDecodedOffQueue())
    candidateIndex = built
    return built
  }

  /// The session's index with what is learnt now (main thread). Waits for the background build
  /// if it is still running, rather than building a second one.
  func candidateProvider(_ cache: LocalCachingClient) -> CandidateProvider {
    let provider = index(cache)
    provider.learnt = learntSubjectIds(cache)
    if namedBefore == nil { namedBefore = store?.namedBefore() ?? [:] }
    provider.namedBefore = namedBefore ?? [:]
    if swaps == nil { swaps = KanjiSwaps.load() }
    provider.swaps = swaps ?? [:]
    return provider
  }

  /// The review session is over, however it ended. Sends whatever is new, if sending is on; never
  /// waits.
  func sessionEnded() {
    if let store = store { CaptureSession.pushNew(store) }
  }

  /// Sends what the copy chosen under Sync does not have yet: the sink (stage 7) or iCloud. The log
  /// is the durable copy either way. Never waits on the caller.
  static func pushNew(_ store: CaptureStore, completion: (() -> Void)? = nil) {
    if CaptureSettings.syncPlace == .cloud {
      CaptureCloud.sendIfOn(store: store) { _ in completion?() }
    } else {
      CapturePush.pushIfEnabled(store: store) { _ in completion?() }
    }
  }

  // MARK: - After the review (stage 6, CAPTURE.md section 2.8)

  // These run on the summary screen, after `sessionEnded`, so unlike everything above they never
  // depend on a current presentation.

  /// The session's 1-5 (`kind: observation`). A second tap writes a second row; the latest wins.
  /// For each attempt, the post-review flag's repeat: nil when this wrong answer (the same
  /// subject, axis and compare key) was never typed in an earlier encounter; otherwise the route
  /// of the in-review account given the last time it was ([] when that time had none).
  func repeatRoutes(for attempts: [ReviewedAttempt]) -> [UUID: [String]] {
    guard let store = store else { return [:] }
    let earlier = store.wrongAnswers(subjectIds: Array(Set(attempts.map { $0.subjectId })))
    var last = [UUID: String]()
    for attempt in attempts {
      let mine = earlier.first { $0.id == attempt.attemptId.captureString }
      let axis = CaptureSession.name(of: attempt.axis)
      let key = PostReviewFlag.compareKey(attempt.axis, attempt.submittedText)
      if let match = earlier.first(where: {
        $0.id != attempt.attemptId.captureString && $0.subjectId == attempt.subjectId
          && $0.axis == axis && (mine == nil || $0.ts < mine!.ts)
          && $0.encounterId != attempt.encounterId
          && PostReviewFlag.compareKey(attempt.axis, $0.submittedText) == key
      }) {
        last[attempt.attemptId] = match.id
      }
    }
    let routes = store.annotationRoutes(attemptIds: Array(Set(last.values)))
    return last.mapValues { routes[$0] ?? [] }
  }

  /// The summary as shown: its setting, the flag rule's version, and each row's mark.
  func recordSummaryShown(setting: CaptureSettings.PostReview, rows: [SummaryShownPayload.Row],
                          now: Date = Date()) {
    guard CaptureSettings.enabled, let store = store, !rows.isEmpty else { return }
    store.append(SummaryShownPayload(sessionId: sessionId.captureString,
                                     setting: setting.rawValue,
                                     flagVersion: PostReviewFlag.version, rows: rows), at: now)
  }

  func recordObservation(scale: Int, now: Date = Date()) {
    guard CaptureSettings.enabled, let store = store, (1 ... 5).contains(scale) else { return }
    store.append(ObservationPayload(sessionId: sessionId.captureString, scope: "session",
                                    scale: scale, scaleOf: "self_rated_sharpness", max: 5),
                 at: now)
  }

  /// The tiles an account after the review was given on: which list made them, and the
  /// candidates in the order shown. Nil when none were shown.
  struct TileScreen {
    var candidateSource: String
    var shown: [Candidate]
    /// For a twin tile (pair screen v2), the id it counts as to the other twin's id.
    var twins: [Int64: Int64] = [:]
    /// v9: a radical folded into a kanji's tile, to the id the tile counts as.
    var radicals: [Int64: Int64] = [:]

    init(candidateSource: String, shown: [Candidate]) {
      self.candidateSource = candidateSource
      self.shown = shown
    }

    /// The pair screen's tiles, in the order shown.
    init(candidateSource: String, tiles: [PairTile]) {
      self.candidateSource = candidateSource
      shown = tiles.map { $0.candidate }
      for tile in tiles {
        if let twin = tile.twinId { twins[tile.subjectId] = twin }
        if let radical = tile.radicalId { radicals[radical] = tile.subjectId }
      }
    }

    /// The other twin of each pick shown as a twin tile, in the order of `chosen`; nil if none.
    func chosenTwins(_ chosen: [Int64]) -> [Int64]? {
      let found = chosen.compactMap { twins[$0] }
      return found.isEmpty ? nil : found
    }

    /// What a payload records of them, for the items chosen: as on an annotation.
    func fields(chosen: [Int64]) -> (chosenSources: [[String]]?, offered: [AnnotationOffered],
                                     positions: [Int?]?) {
      let offered = shown.filter { !chosen.contains($0.subjectId) }.map {
        AnnotationOffered(subjectId: $0.subjectId, sources: $0.sources.map { $0.rawValue }.sorted())
      }
      guard !chosen.isEmpty else { return (nil, offered, nil) }
      // A radical folded into a kanji's tile is where that tile is, with its sources.
      let tileId = { (id: Int64) in self.radicals[id] ?? id }
      let sources = chosen.map { id in
        (shown.first { $0.subjectId == tileId(id) }?.sources)
          .map { $0.map { $0.rawValue }.sorted() } ?? []
      }
      return (sources, offered,
              chosen.map { id in shown.firstIndex { $0.subjectId == tileId(id) } })
    }

    func via(_ id: Int64, searched: Bool) -> String {
      !searched && shown.contains { $0.subjectId == (radicals[id] ?? id) } ? "offered" : "searched"
    }
  }

  /// What the pair screen has been told so far, and so what its one reflection carries
  /// (japanese-apps docs/PAIR-SCREEN-SPEC.md §4.1 and §8). Kept apart from the screen so the
  /// rules can be tested.
  struct PairAnswers {
    /// The screen's opinion, asked about in step 1.
    enum Asked {
      /// "Still right?" about the in-review account.
      case inReview
      /// "Is that what happened?" about the label.
      case label
      /// No opinion: the screen started at step 2.
      case none
    }

    let asked: Asked
    /// Whether a label was on screen under the in-review account, so its chips were offered.
    let labelUnderInReview: Bool
    var answeredNo = false
    /// v2.1: the optional Right/Wrong chips on a label shown under an in-review account,
    /// `agree` or `disagree`; nil when neither is chosen. Tapping the chosen one again clears it.
    private(set) var labelChip: String?
    /// The part named: a kanji's character, or `whole`.
    var part: String?
    var partSource: String?
    /// v2.1: the kanji pre-filled, once it has been on screen, whatever happens to it after.
    var prefilledShown: String?

    init(asked: Asked, labelUnderInReview: Bool) {
      self.asked = asked
      self.labelUnderInReview = asked == .inReview && labelUnderInReview
    }

    mutating func tapChip(_ value: String) {
      guard labelUnderInReview else { return }
      labelChip = labelChip == value ? nil : value
    }

    /// The fields of the reflection written when an account is given: a Yes, or an option.
    func onAccount() -> Fields {
      let named = answeredNo || asked == .none ? part : nil
      switch asked {
      case .inReview:
        return Fields(reviewAnswer: answeredNo ? "changed" : "kept", verdict: labelChip,
                      part: named, partSource: named == nil ? nil : partSource,
                      partPrefilled: prefilledShown)
      case .label:
        return Fields(reviewAnswer: nil, verdict: answeredNo ? "disagree" : "agree", part: named,
                      partSource: named == nil ? nil : partSource, partPrefilled: prefilledShown)
      case .none:
        return Fields(reviewAnswer: nil, verdict: nil, part: named,
                      partSource: named == nil ? nil : partSource, partPrefilled: prefilledShown)
      }
    }

    /// v2.1 (reverses spec §8's third point): leaving without an account (Back, Next, a swipe)
    /// still records a No, or a chip, as a reflection with an empty route, as verdicts were
    /// before v2. Nil when nothing was said. A part counts only when the learner named it; a
    /// pre-fill left standing is not their word, though `partPrefilled` still says it was shown.
    func onLeaving() -> Fields? {
      let named = partSource == "asked" ? part : nil
      let fields = Fields(reviewAnswer: asked == .inReview && answeredNo ? "changed" : nil,
                          verdict: asked == .label ? (answeredNo ? "disagree" : nil) : labelChip,
                          part: named, partSource: named == nil ? nil : "asked",
                          partPrefilled: prefilledShown)
      return fields.reviewAnswer == nil && fields.verdict == nil ? nil : fields
    }

    struct Fields: Equatable {
      var reviewAnswer: String?
      var verdict: String?
      var part: String?
      var partSource: String?
      var partPrefilled: String?
    }
  }

  /// The learner's account of a wrong attempt, with the answer in view (the pair screen). The
  /// label's fields are recorded only when it was shown. Since v2 (2026-11-17, japanese-apps
  /// docs/PAIR-SCREEN-SPEC.md §4.1) this is the only thing the pair screen writes:
  /// - `chosenVia` overrides what the tiles say: `label` for an item a label named, or a `kept`
  ///   account's own values.
  /// - `labelsShown` overrides the default (a label was given): a pre-filled part anchors too.
  /// - `reviewAnswer`, `part`, `partSource` and `partPrefilled` as the payload says.
  /// - `labelAbsent`: why the card had no label (`LabelAbsence`), only when none was shown.
  func recordReflection(_ attempt: ReviewedAttempt, route: [String], chosen: [Int64],
                        note: String?, systemLabel: SystemLabel?, verdict: String?,
                        labelText: String? = nil, labelSource: String? = nil,
                        labelSourceVersion: String? = nil, tiles: TileScreen? = nil,
                        searched: Bool = true, weakPart: [Int64]? = nil,
                        chosenVia: [String]? = nil, labelsShown: Bool? = nil,
                        reviewAnswer: String? = nil, part: String? = nil,
                        partSource: String? = nil, partPrefilled: String? = nil,
                        changeVerdicts: [ChangeVerdict]? = nil,
                        tilesShown: Int? = nil, ticksAsked: Bool? = nil, named: [String]? = nil,
                        labelAbsent: LabelAbsence? = nil, chosenPart: PartPick? = nil,
                        nearMissAsk: String? = nil,
                        now: Date = Date()) {
    if !chosen.isEmpty { namedBefore = nil } // v10: read again with this one
    let labelOnScreen = systemLabel != nil || labelText != nil
    let shown = labelsShown ?? labelOnScreen
    guard CaptureSettings.enabled, let store = store else { return }
    let t = tiles?.fields(chosen: chosen)
    store.append(ReflectionPayload(attemptId: attempt.attemptId.captureString,
                                   encounterId: attempt.encounterId,
                                   sessionId: sessionId.captureString,
                                   route: route, chosen: chosen,
                                   chosenVia: chosenVia ?? chosen.map {
                                     tiles?.via($0, searched: searched) ?? "searched"
                                   },
                                   note: note,
                                   chosenSources: t?.chosenSources,
                                   offered: t?.offered,
                                   candidateSource: tiles?.candidateSource,
                                   chosenPositions: t?.positions,
                                   weakPart: weakPart,
                                   labelsShown: shown,
                                   systemLabel: shown ? systemLabel : nil,
                                   labelVersion: shown && systemLabel != nil
                                     ? KanaDiff.labelVersion : nil,
                                   labelVerdict: shown && labelOnScreen ? verdict : nil,
                                   labelText: shown ? labelText : nil,
                                   labelSource: shown && labelOnScreen
                                     ? (labelSource ?? "device") : nil,
                                   labelSourceVersion: shown && labelOnScreen
                                     ? labelSourceVersion : nil,
                                   reviewAnswer: reviewAnswer,
                                   part: part,
                                   partSource: part == nil ? nil : partSource,
                                   partPrefilled: partPrefilled,
                                   chosenTwins: tiles?.chosenTwins(chosen),
                                   changeVerdicts: shown && labelOnScreen ? changeVerdicts : nil,
                                   tilesShown: tilesShown, ticksAsked: ticksAsked,
                                   named: named,
                                   // Only with no label on screen: one shown says otherwise.
                                   labelAbsent: labelOnScreen ? nil : labelAbsent?.rawValue,
                                   chosenPart: chosen.isEmpty ? nil : chosenPart
                                     .map(ChosenPart.init),
                                   nearMissAsk: nearMissAsk),
                 at: now)
  }

  /// The summary screen closed. Sends again, so what was said there reaches the sink now rather
  /// than at the next session.
  func summaryClosed() {
    if let store = store { CaptureSession.pushNew(store) }
  }

  // MARK: - Private

  private func writeSessionStartIfNeeded(_ now: Date) {
    guard !wroteSessionStart else { return }
    wroteSessionStart = true
    let info = Bundle.main.infoDictionary
    store?.append(CaptureStatePayload(trigger: "session_start",
                                      sessionId: sessionId.captureString,
                                      captureEnabled: CaptureSettings.enabled,
                                      annotationUiEnabled: CaptureSettings.annotationUIEnabled,
                                      practiceSession: isPracticeSession,
                                      settings: [
                                        "show_answer_immediately":
                                          .bool(Settings.showAnswerImmediately),
                                        "show_full_answer": .bool(Settings.showFullAnswer),
                                        "allow_skipping_reviews":
                                          .bool(Settings.allowSkippingReviews),
                                        "enable_cheats": .bool(Settings.enableCheats),
                                        "minimize_review_penalty":
                                          .bool(Settings.minimizeReviewPenalty),
                                        "exact_match": .bool(Settings.exactMatch),
                                        "group_meaning_reading":
                                          .bool(Settings.groupMeaningReading),
                                        "anki_mode": .bool(Settings.ankiMode),
                                        "name_near_misses": .bool(CaptureSettings.nameNearMisses),
                                        "which_part_near_misses":
                                          .bool(CaptureSettings.whichPartNearMisses),
                                        "tiles_off": .bool(CaptureSettings.tileLimit == 0),
                                        "tiles_eight": .bool(CaptureSettings.tileLimit == 8),
                                        "stack_fallen": .bool(CaptureSettings.fallenStackOn),
                                        "stack_leeches": .bool(CaptureSettings.leechesOn),
                                        "review_boxes": .bool(ReviewBoxes.isOn()),
                                        "stack_recovery": .bool(CaptureSettings.recoveryOn),
                                        "stack_recovery_woven":
                                          .bool(CaptureSettings.recoveryPlacement == .reviews),
                                        "leech_threshold":
                                          .number(CaptureSettings.leechThreshold),
                                      ],
                                      reviewKind: reviewKind.rawValue,
                                      appVersion: info?["CFBundleShortVersionString"] as? String,
                                      appBuild: info?["CFBundleVersion"] as? String,
                                      forkRevision: CaptureSettings.forkRevision,
                                      showSystemLabels: CaptureSettings.showSystemLabels,
                                      postReview: CaptureSettings.postReview.rawValue),
                  at: now)
  }

  private func encounterId(for item: ReviewItem) -> String {
    let key = ObjectIdentifier(item)
    if let existing = encounters[key] { return existing.id.captureString }
    let id = UUID()
    encounters[key] = (item, id)
    return id.captureString
  }

  private static func name(of taskType: TaskType) -> String {
    taskType == .reading ? "reading" : "meaning"
  }

  /// What the app did with a checker result, mirroring `ReviewViewController.submit()`. Only
  /// the first three ever reach `markAnswer`; the rest just shake the field.
  static func verdict(for result: AnswerChecker.AnswerCheckerResult)
    -> (name: String, isCorrect: Bool, marked: Bool) {
    switch result {
    case .Precise: return ("precise", true, true)
    case .Imprecise: return ("imprecise", !Settings.exactMatch, !Settings.exactMatch)
    case .Incorrect: return ("incorrect", false, true)
    case .OtherKanjiReading: return ("other_kanji_reading", false, false)
    case .MismatchingOkurigana: return ("mismatching_okurigana", false, false)
    case .ContainsInvalidCharacters: return ("contains_invalid_characters", false, false)
    case .IsReadingButWantMeaning: return ("is_reading_but_want_meaning", false, false)
    }
  }

  /// A subject was finished and its result queued for WaniKani (`kind: encounter`). `progress` is
  /// exactly what was queued. Called while the finished task's presentation is still current, so
  /// the row carries its encounter id.
  func recordEncounterQueued(_ progress: TKMProgress, now: Date = Date()) {
    guard let p = presentation, CaptureSettings.enabled, let store = store else { return }
    let a = progress.assignment
    store.append(EncounterPayload(subjectId: a.subjectID,
                                  assignmentId: a.id,
                                  encounterId: p.encounterId,
                                  sessionId: sessionId.captureString,
                                  status: "queued",
                                  isLesson: progress.isLesson,
                                  srsStageBefore: a.hasSrsStageNumber
                                    ? Int(a.srsStageNumber) : nil,
                                  meaningWrong: progress.meaningWrong,
                                  readingWrong: progress.readingWrong,
                                  meaningWrongCount: Int(progress.meaningWrongCount),
                                  readingWrongCount: Int(progress.readingWrongCount),
                                  createdAt: progress.hasCreatedAt
                                    ? progress.createdAtDate : nil,
                                  reviewStack: progress.isLesson ? LeechRules.Stack.reviews
                                    .rawValue : (reviewStacks[a.subjectID] ?? reviewStack)
                                    .rawValue),
                 at: now)
    if !progress.isLesson, reinforcedSubjectIds.contains(a.subjectID) {
      store.clearPrimed(subjectId: a.subjectID)
    }
  }

  /// The assignment's state as the session holds it, or nil if it has none of these fields.
  static func assignmentSnapshot(_ a: TKMAssignment) -> AssignmentSnapshot? {
    var s = AssignmentSnapshot()
    if a.hasSrsStageNumber { s.srsStage = Int(a.srsStageNumber) }
    if a.hasLevel { s.level = Int(a.level) }
    if a.hasAvailableAt { s.availableAt = a.availableAtDate }
    if a.hasStartedAt { s.startedAt = a.startedAtDate }
    if a.hasPassedAt { s.passedAt = a.passedAtDate }
    if a.hasBurnedAt { s.burnedAt = a.burnedAtDate }
    return s == AssignmentSnapshot() ? nil : s
  }

  /// Read the same way `AnswerChecker.checkAnswer` reads them.
  static func snapshot(subject: TKMSubject, studyMaterials: TKMStudyMaterials?,
                       axis: TaskType) -> AcceptedAnswersSnapshot {
    switch axis {
    case .reading:
      return AcceptedAnswersSnapshot(primary: subject.primaryReadings.map { $0.reading },
                                     alternate: subject.alternateReadings.map { $0.reading })
    case .meaning:
      return AcceptedAnswersSnapshot(meanings: subject.meanings.filter { $0.type != .blacklist }
        .map { $0.meaning },
        synonyms: studyMaterials?.meaningSynonyms ?? [],
        blacklist: subject.meanings.filter { $0.type == .blacklist }.map { $0.meaning })
    }
  }
}

/// FORK-ONLY. WaniKani's answer to a queued review (`kind: encounter-result`), recorded by
/// `LocalCachingClient` once the outcome is final. Kept apart from `CaptureSession` because the
/// review may be sent long after its session ended -- offline, then synced -- so there is no
/// session to ask. Respects the capture switch like everything else.
enum CaptureSubmissions {
  static func record(_ progress: TKMProgress, updated: TKMAssignment?, rejected: Bool,
                     store: CaptureStore? = CaptureStore.shared, now: Date = Date(),
                     fallenOn: Bool = CaptureSettings.fallenStackOn) {
    guard CaptureSettings.enabled, let store = store else { return }
    let status = rejected ? "rejected" : (progress.isLesson ? "lesson_started" : "submitted")
    store.append(EncounterResultPayload(subjectId: progress.assignment.subjectID,
                                        assignmentId: progress.assignment.id,
                                        status: status,
                                        createdAt: progress.hasCreatedAt
                                          ? progress.createdAtDate : nil,
                                        meaningWrongCount: Int(progress.meaningWrongCount),
                                        readingWrongCount: Int(progress.readingWrongCount),
                                        after: rejected ? nil : updated
                                          .flatMap { CaptureSession.assignmentSnapshot($0) }),
                 at: now)
    // F3: D26 on a final miss, with the Fallen stack on (else this does nothing).
    if !rejected, let review = Reinforcement.review(progress, updated: updated, now: now) {
      Reinforcement.reviewFinished(review, store: store, now: now, fallenOn: fallenOn)
    }
  }
}
