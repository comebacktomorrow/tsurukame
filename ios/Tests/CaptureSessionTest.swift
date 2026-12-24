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

// FORK-ONLY. What a captured row says (CAPTURE.md section 4).
class CaptureSessionTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!

  // Settings these tests change, put back afterwards: they live in the real UserDefaults.
  private var savedCaptureEnabled = true
  private var savedExactMatch = false
  private var savedAnkiCombine = false

  private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("capture-session-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
    savedCaptureEnabled = CaptureSettings.enabled
    savedExactMatch = Settings.exactMatch
    savedAnkiCombine = Settings.ankiModeCombineReadingMeaning
    CaptureSettings.enabled = true
    Settings.exactMatch = false
    Settings.ankiModeCombineReadingMeaning = false
  }

  override func tearDownWithError() throws {
    CaptureSettings.enabled = savedCaptureEnabled
    Settings.exactMatch = savedExactMatch
    Settings.ankiModeCombineReadingMeaning = savedAnkiCombine
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Helpers

  private func session(practice: Bool = false) -> CaptureSession {
    CaptureSession(isPracticeSession: practice, store: store)
  }

  private func kanji(id: Int64 = 7) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.kanji = TKMKanji()
    var primary = TKMReading()
    primary.reading = "み"
    primary.isPrimary = true
    var alternate = TKMReading()
    alternate.reading = "び"
    alternate.isPrimary = false
    s.readings = [primary, alternate]
    for (text, type) in [("not yet", TKMMeaning.TypeEnum.primary),
                         ("un", TKMMeaning.TypeEnum.secondary),
                         ("already", TKMMeaning.TypeEnum.blacklist)] {
      var m = TKMMeaning()
      m.meaning = text
      m.type = type
      s.meanings.append(m)
    }
    return s
  }

  private func item(_ subject: TKMSubject, type: TKMSubject.TypeEnum = .kanji) -> ReviewItem {
    var a = TKMAssignment()
    a.subjectID = subject.id
    a.subjectType = type
    return ReviewItem(assignment: a, subject: subject)
  }

  private func rows() throws -> [[String: Any]] {
    let url = directory.appendingPathComponent("all.jsonl")
    _ = try store.writeEverything(to: url)
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
      try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
    }
  }

  /// The answer rows. Since the trial migration (step S2) each is a `trial`, and no line says
  /// `answer` any more.
  private func answers() throws -> [[String: Any]] {
    let all = try rows()
    XCTAssertFalse(all.contains { $0["kind"] as? String == "answer" }, "no old-shaped answer")
    return all.filter { $0["kind"] as? String == "trial" }
  }

  // MARK: - Session state

  func testTheSessionAnnouncesItselfOnceWithTheSettingsThatChangeWhatAReviewMeans() throws {
    let saved = (Settings.showAnswerImmediately, Settings.allowSkippingReviews)
    defer { (Settings.showAnswerImmediately, Settings.allowSkippingReviews) = saved }
    Settings.showAnswerImmediately = false
    Settings.allowSkippingReviews = true

    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)

    let state = try rows()
    XCTAssertEqual(state.count, 1)
    XCTAssertEqual(state[0]["kind"] as? String, "capture-state")
    XCTAssertEqual(state[0]["trigger"] as? String, "session_start")
    XCTAssertEqual(state[0]["session_id"] as? String, capture.sessionId.captureString)
    XCTAssertEqual(state[0]["capture_enabled"] as? Bool, true)
    XCTAssertEqual(state[0]["practice_session"] as? Bool, false)
    let settings = try XCTUnwrap(state[0]["settings"] as? [String: Any])
    XCTAssertEqual(settings["show_answer_immediately"] as? Bool, false)
    XCTAssertEqual(settings["allow_skipping_reviews"] as? Bool, true)
    XCTAssertEqual(settings["leech_threshold"] as? Double, 1.0)
    XCTAssertEqual(Set(settings.keys), ["show_answer_immediately", "show_full_answer",
                                        "allow_skipping_reviews", "enable_cheats",
                                        "minimize_review_penalty", "exact_match",
                                        "group_meaning_reading", "anki_mode", "name_near_misses",
                                        "which_part_near_misses", "tiles_off",
                                        "tiles_eight", "stack_fallen", "stack_leeches",
                                        "stack_recovery",
                                        "stack_recovery_woven", "review_boxes",
                                        "leech_threshold"])
  }

  /// After a near miss starts from the old Name near misses switch until it is chosen, and
  /// session_start says which it is.
  func testAfterANearMissFollowsTheOldSwitchUntilChosen() throws {
    let saved = (CaptureSettings.askMoreStored, CaptureSettings.afterNearMissRaw)
    defer { (CaptureSettings.askMoreStored, CaptureSettings.afterNearMissRaw) = saved }
    CaptureSettings.afterNearMissRaw = ""
    CaptureSettings.askMoreStored = true
    XCTAssertEqual(CaptureSettings.afterNearMiss, .whichPart, "unset, with the old switch on")
    XCTAssertEqual(CaptureSettings.nearMissAsks(onWord: true), .whichPart)
    XCTAssertEqual(CaptureSettings.nearMissAsks(onWord: false), .nameIt)
    CaptureSettings.askMoreStored = false
    XCTAssertEqual(CaptureSettings.afterNearMiss, .nothing)
    XCTAssertEqual(CaptureSettings.nearMissAsks(onWord: true), .nothing)
    CaptureSettings.afterNearMiss = .nothing
    CaptureSettings.askMoreStored = true
    XCTAssertEqual(CaptureSettings.nearMissAsks(onWord: true), .nothing, "Nothing means both")
    XCTAssertEqual(CaptureSettings.nearMissAsks(onWord: false), .nothing)
    CaptureSettings.afterNearMiss = .whichPart
    CaptureSettings.askMoreStored = true
    XCTAssertEqual(CaptureSettings.afterNearMiss, .whichPart)
    XCTAssertEqual(CaptureSettings.nearMissAsks(onWord: false), .nameIt, "kanji always Name it")
    CaptureSettings.afterNearMiss = .nameIt
    XCTAssertEqual(CaptureSettings.nearMissAsks(onWord: true), .nameIt)
    CaptureSettings.afterNearMiss = .whichPart

    let capture = session()
    capture.taskPresented(item: item(kanji()), taskType: .reading, now: t0)
    let settings = try XCTUnwrap(rows()[0]["settings"] as? [String: Bool])
    XCTAssertEqual(settings["which_part_near_misses"], true)
    XCTAssertEqual(settings["name_near_misses"], true, "kanji still get Name it")
  }

  func testASessionThatShowsNoQuestionWritesNothing() throws {
    _ = session()
    XCTAssertEqual(try rows().count, 0)
  }

  func testWithCaptureOffTheSessionSaysSoAndRecordsNoAnswers() throws {
    CaptureSettings.enabled = false
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)

    let all = try rows()
    XCTAssertEqual(all.count, 1, "the gap explains itself, and nothing else is written")
    XCTAssertEqual(all[0]["kind"] as? String, "capture-state")
    XCTAssertEqual(all[0]["capture_enabled"] as? Bool, false)
  }

  func testSwitchingCaptureIsRecordedInBothDirectionsWhateverTheSwitchSays() throws {
    CaptureSettings.setEnabled(false, store: store)
    XCTAssertFalse(CaptureSettings.enabled)
    CaptureSettings.setEnabled(true, store: store)
    XCTAssertTrue(CaptureSettings.enabled)

    let all = try rows()
    XCTAssertEqual(all.map { $0["trigger"] as? String }, ["changed", "changed"])
    XCTAssertEqual(all.map { $0["capture_enabled"] as? Bool }, [false, true])
    XCTAssertNil(all[0]["session_id"], "a switch change belongs to no session")
  }

  // MARK: - What the checker said

  func testEveryCheckerResultIsRecordedAsWhatSubmitDidWithIt() {
    let cases: [(AnswerChecker.AnswerCheckerResult, String, Bool, Bool)] = [
      (.Precise, "precise", true, true),
      (.Imprecise, "imprecise", true, true),
      (.Incorrect, "incorrect", false, true),
      (.OtherKanjiReading, "other_kanji_reading", false, false),
      (.MismatchingOkurigana([NSRange(location: 0, length: 1)]), "mismatching_okurigana", false,
       false),
      (.ContainsInvalidCharacters([NSRange(location: 0, length: 1)]),
       "contains_invalid_characters", false, false),
      (.IsReadingButWantMeaning, "is_reading_but_want_meaning", false, false),
    ]
    for (result, name, isCorrect, marked) in cases {
      let v = CaptureSession.verdict(for: result)
      XCTAssertEqual(v.name, name)
      XCTAssertEqual(v.isCorrect, isCorrect, name)
      XCTAssertEqual(v.marked, marked, name)
    }
  }

  func testAnImpreciseAnswerIsRejectedWithoutBeingMarkedWhenExactMatchIsOn() {
    Settings.exactMatch = true
    let v = CaptureSession.verdict(for: .Imprecise)
    XCTAssertEqual(v.name, "imprecise")
    XCTAssertFalse(v.isCorrect)
    XCTAssertFalse(v.marked)
  }

  // MARK: - The answer row

  func testAnAnswerRowSaysWhatWasAskedTypedAcceptedAndRuled() throws {
    let capture = session()
    let subject = kanji(id: 7)
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "まつ ", normalizedText: "まつ", result: .Incorrect,
                            subject: subject, studyMaterials: nil,
                            now: t0.addingTimeInterval(4))

    let row = try XCTUnwrap(answers().first)
    XCTAssertEqual(row["subject_id"] as? Int, 7)
    XCTAssertEqual(row["axis"] as? String, "reading")
    XCTAssertEqual(row["submitted_text"] as? String, "まつ")
    XCTAssertEqual(row["raw_text"] as? String, "まつ ")
    XCTAssertEqual(row["checker_result"] as? String, "incorrect")
    XCTAssertEqual(row["is_correct"] as? Bool, false)
    XCTAssertEqual(row["marked"] as? Bool, true)
    XCTAssertEqual(row["context"] as? String, "normal")
    XCTAssertEqual(row["practice_session"] as? Bool, false)
    XCTAssertEqual(row["attempt_index"] as? Int, 0)
    XCTAssertEqual(row["session_id"] as? String, capture.sessionId.captureString)
    XCTAssertFalse((row["encounter_id"] as? String ?? "").isEmpty)
    XCTAssertEqual(row["presented_at"] as? String, CaptureJSON.timestamp(t0))
    XCTAssertEqual(row["ts"] as? String, CaptureJSON.timestamp(t0.addingTimeInterval(4)))
    XCTAssertNil(row["first_input_at"], "nothing was typed through the field in this test")
    XCTAssertNil(row["anki_combined"])
    let snapshot = try XCTUnwrap(row["accepted_answers_snapshot"] as? [String: Any])
    XCTAssertEqual(snapshot["primary"] as? [String], ["み"])
    XCTAssertEqual(snapshot["alternate"] as? [String], ["び"])
    XCTAssertNil(snapshot["meanings"])
  }

  /// The fields every producer's trial shares (MIGRATION-PLAN.md section 2.1), from the review
  /// screen's own hooks. TrialVectorTest holds the same computation to the sink's vectors.
  func testAnAnswerIsATrialFromTheFormTypedAndTimedFromPresentation() throws {
    let capture = session()
    let subject = kanji(id: 7)
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.answerTextChanged("ま", now: t0.addingTimeInterval(1.25))
    capture.recordSubmitted(rawText: "まつ", normalizedText: "まつ", result: .Incorrect,
                            subject: subject, studyMaterials: nil,
                            now: t0.addingTimeInterval(4))

    let row = try XCTUnwrap(answers().first)
    XCTAssertEqual(row["v"] as? Int, CaptureEnvelope.version, "the envelope's v is unchanged")
    XCTAssertEqual(row["trial_v"] as? Int, 1)
    XCTAssertEqual(row["link"] as? String, "reading")
    XCTAssertEqual(row["axis"] as? String, "reading", "the fork's own name stays on the line")
    XCTAssertEqual(row["direction"] as? String, "from-form")
    XCTAssertEqual(row["mode"] as? String, "typed")
    XCTAssertEqual(row["cue"] as? [String: AnyHashable], ["subject_id": 7, "facet": "form"])
    XCTAssertEqual(row["target"] as? [String: AnyHashable], ["subject_id": 7, "facet": "reading"])
    XCTAssertEqual(row["correct"] as? Bool, false)
    XCTAssertEqual(row["is_correct"] as? Bool, false)
    XCTAssertTrue(row["help"] is NSNull)
    XCTAssertTrue(row["source"] is NSNull)
    XCTAssertEqual(row["timing"] as? [String: AnyHashable],
                   ["t0": CaptureJSON.timestamp(t0), "first_input": 1250])
    XCTAssertNil(row["from_legacy"], "only a converted line has from_legacy")
  }

  func testATrialWithNothingTypedHasATimingOfItsPresentationOnly() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Precise,
                            subject: subject, studyMaterials: nil, now: t0)

    let row = try XCTUnwrap(answers().first)
    XCTAssertEqual(row["timing"] as? [String: AnyHashable], ["t0": CaptureJSON.timestamp(t0)])
    XCTAssertEqual(row["correct"] as? Bool, true)
    XCTAssertEqual(row["link"] as? String, "meaning")
  }

  func testTheMeaningSnapshotHoldsTheUsersSynonymsAndTheBlacklist() throws {
    let capture = session()
    let subject = kanji()
    var materials = TKMStudyMaterials()
    materials.subjectID = subject.id
    materials.meaningSynonyms = ["nope", "future"]
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    capture.recordSubmitted(rawText: "future", normalizedText: "future", result: .Precise,
                            subject: subject, studyMaterials: materials, now: t0)

    let row = try XCTUnwrap(answers().first)
    XCTAssertEqual(row["axis"] as? String, "meaning")
    let snapshot = try XCTUnwrap(row["accepted_answers_snapshot"] as? [String: Any])
    XCTAssertEqual(snapshot["meanings"] as? [String], ["not yet", "un"])
    XCTAssertEqual(snapshot["synonyms"] as? [String], ["nope", "future"])
    XCTAssertEqual(snapshot["blacklist"] as? [String], ["already"])
    XCTAssertNil(snapshot["primary"])
  }

  // MARK: - Retries, encounters, practice

  func testASecondGoAtTheSameQuestionIsARetryWithItsOwnTimingAndTrail() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.answerTextChanged("ま", now: t0.addingTimeInterval(1))
    capture.recordSubmitted(rawText: "ま", normalizedText: "ま", result: .OtherKanjiReading,
                            subject: subject, studyMaterials: nil, now: t0.addingTimeInterval(2))
    capture.answerTextChanged("み", now: t0.addingTimeInterval(5))
    capture.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise,
                            subject: subject, studyMaterials: nil, now: t0.addingTimeInterval(6))

    let rows = try answers()
    XCTAssertEqual(rows.map { $0["context"] as? String }, ["normal", "retry"])
    XCTAssertEqual(rows.map { $0["attempt_index"] as? Int }, [0, 1])
    XCTAssertEqual(rows.map { $0["marked"] as? Bool }, [false, true])
    XCTAssertEqual(rows[1]["presented_at"] as? String,
                   CaptureJSON.timestamp(t0.addingTimeInterval(2)),
                   "a retry is timed from the previous submit")
    XCTAssertEqual(rows[1]["first_input_at"] as? String,
                   CaptureJSON.timestamp(t0.addingTimeInterval(5)))
    let trail = try XCTUnwrap(rows[1]["edit_trail"] as? [[String: Any]])
    XCTAssertEqual(trail.count, 1, "the first attempt's typing is not in the second's trail")
    XCTAssertEqual(trail[0]["text"] as? String, "み")
    XCTAssertEqual(rows[0]["encounter_id"] as? String, rows[1]["encounter_id"] as? String)
  }

  func testANewPresentationStartsOverButStaysTheSameEncounter() throws {
    let capture = session()
    let a = kanji(id: 1), b = kanji(id: 2)
    let itemA = item(a), itemB = item(b)

    capture.taskPresented(item: itemA, taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect, subject: a,
                            studyMaterials: nil, now: t0)
    capture.taskPresented(item: itemB, taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "y", normalizedText: "y", result: .Incorrect, subject: b,
                            studyMaterials: nil, now: t0)
    // A's other axis, later: a new presentation of the same card.
    capture.taskPresented(item: itemA, taskType: .meaning, now: t0)
    capture.recordSubmitted(rawText: "z", normalizedText: "z", result: .Incorrect, subject: a,
                            studyMaterials: nil, now: t0)

    let rows = try answers()
    XCTAssertEqual(rows.map { $0["context"] as? String }, ["normal", "normal", "normal"])
    XCTAssertEqual(rows.map { $0["attempt_index"] as? Int }, [0, 0, 0])
    let ids = rows.map { $0["encounter_id"] as? String }
    XCTAssertEqual(ids[0], ids[2], "both axes of one card share an encounter")
    XCTAssertNotEqual(ids[0], ids[1])
  }

  func testAPracticeSessionSaysSoAndARetryInOneStillSaysRetry() throws {
    let capture = session(practice: true)
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    capture.recordSubmitted(rawText: "y", normalizedText: "y", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)

    let rows = try answers()
    XCTAssertEqual(rows.map { $0["context"] as? String }, ["practice", "retry"])
    XCTAssertEqual(rows.map { $0["practice_session"] as? Bool }, [true, true])
  }

  func testNothingIsRecordedForAnAnswerWithNoQuestionOnScreen() throws {
    let capture = session()
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: kanji(), studyMaterials: nil, now: t0)
    capture.answerTextChanged("x", now: t0)
    XCTAssertEqual(try rows().count, 0)
  }

  // MARK: - The edit trail

  func testTheEditTrailIsWhatWasInTheFieldAndWhenAndIgnoresRepeats() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.answerTextChanged("", now: t0.addingTimeInterval(0.5)) // not an input yet
    capture.answerTextChanged("ま", now: t0.addingTimeInterval(1))
    capture.answerTextChanged("ま", now: t0.addingTimeInterval(1.1)) // the same change, twice
    capture.answerTextChanged("まつ", now: t0.addingTimeInterval(1.5))
    capture.answerTextChanged("ま", now: t0.addingTimeInterval(2)) // backspaced
    capture.recordSubmitted(rawText: "ま", normalizedText: "ま", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0.addingTimeInterval(3))

    let row = try XCTUnwrap(answers().first)
    XCTAssertEqual(row["first_input_at"] as? String,
                   CaptureJSON.timestamp(t0.addingTimeInterval(1)))
    let trail = try XCTUnwrap(row["edit_trail"] as? [[String: Any]])
    XCTAssertEqual(trail.map { $0["ms"] as? Int }, [0, 500, 1000])
    XCTAssertEqual(trail.map { $0["text"] as? String }, ["ま", "まつ", "ま"])
    XCTAssertNil(row["edit_trail_truncated"])
  }

  func testAnEndlessTrailIsCappedAndSaysSo() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    for i in 1 ... CaptureSession.kMaxEditTrailEntries + 5 {
      capture.answerTextChanged(String(repeating: "あ", count: i), now: t0.addingTimeInterval(1))
    }
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0.addingTimeInterval(2))

    let row = try XCTUnwrap(answers().first)
    XCTAssertEqual((row["edit_trail"] as? [Any])?.count, CaptureSession.kMaxEditTrailEntries)
    XCTAssertEqual(row["edit_trail_truncated"] as? Bool, true)
  }

  // MARK: - Anki

  func testASelfGradedAnswerHasNothingTypedAndNoCheckerVerdict() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    capture.recordAnkiGrade(correct: true, subject: subject, studyMaterials: nil, now: t0)

    let row = try XCTUnwrap(answers().first)
    XCTAssertEqual(row["context"] as? String, "anki")
    XCTAssertEqual(row["submitted_text"] as? String, "")
    XCTAssertEqual(row["raw_text"] as? String, "")
    XCTAssertNil(row["checker_result"])
    XCTAssertEqual(row["is_correct"] as? Bool, true, "the user's own report")
    XCTAssertEqual(row["marked"] as? Bool, true)
    XCTAssertNil(row["anki_combined"])
    XCTAssertEqual(row["mode"] as? String, "reported", "self-graded, not a checked typed answer")
    XCTAssertEqual(row["correct"] as? Bool, true)
    XCTAssertEqual(row["timing"] as? [String: AnyHashable], ["t0": CaptureJSON.timestamp(t0)])
  }

  func testACombinedAnkiGradeSaysTheOtherAxisWasGradedWithoutAsking() throws {
    Settings.ankiModeCombineReadingMeaning = true
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    capture.recordAnkiGrade(correct: false, subject: subject, studyMaterials: nil, now: t0)
    XCTAssertEqual(try answers().first?["anki_combined"] as? Bool, true)

    // Radicals have no reading, so there is no second axis to combine.
    let radical = kanji(id: 99)
    capture.taskPresented(item: item(radical, type: .radical), taskType: .meaning, now: t0)
    capture.recordAnkiGrade(correct: true, subject: radical, studyMaterials: nil, now: t0)
    XCTAssertNil(try answers().last?["anki_combined"])
  }

  // MARK: - Stage 2: skips, exclusions, overrides

  private func rowsOfKind(_ kind: String) throws -> [[String: Any]] {
    try rows().filter { $0["kind"] as? String == kind }
  }

  func testASkipIsAnAnswerRowWithNoVerdictAndNothingTyped() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSkipped(via: "empty_submit", subject: subject, studyMaterials: nil, now: t0)

    let row = try XCTUnwrap(answers().first)
    XCTAssertEqual(row["context"] as? String, "skipped")
    XCTAssertEqual(row["skipped_via"] as? String, "empty_submit")
    XCTAssertEqual(row["submitted_text"] as? String, "")
    XCTAssertEqual(row["marked"] as? Bool, false)
    XCTAssertNil(row["is_correct"], "correctness does not apply to a skip")
    XCTAssertNil(row["checker_result"])
    XCTAssertEqual(row["attempt_index"] as? Int, 0)
    XCTAssertNotNil(row["accepted_answers_snapshot"],
                    "what the user did not know is still recorded")
    XCTAssertTrue(row["correct"] is NSNull, "a skip is not scored")
    XCTAssertEqual(row["mode"] as? String, "typed")
  }

  func testSkippingAfterAWrongAnswerKeepsBothAndTheTypingThatWasNeverSubmitted() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0.addingTimeInterval(1))
    capture.answerTextChanged("ま", now: t0.addingTimeInterval(2))
    capture.answerTextChanged("まつ", now: t0.addingTimeInterval(3))
    capture.recordSkipped(via: "menu", subject: subject, studyMaterials: nil,
                          now: t0.addingTimeInterval(4))

    let rows = try answers()
    XCTAssertEqual(rows.map { $0["context"] as? String }, ["normal", "skipped"],
                   "a skip is never a retry, whatever came before it")
    XCTAssertEqual(rows[1]["attempt_index"] as? Int, 1)
    XCTAssertEqual(rows[1]["skipped_via"] as? String, "menu")
    let trail = try XCTUnwrap(rows[1]["edit_trail"] as? [[String: Any]])
    XCTAssertEqual(trail.map { $0["text"] as? String }, ["ま", "まつ"])
  }

  func testAnExclusionIsAnEventOfItsOwnNotAnAnswer() throws {
    let capture = session()
    let subject = kanji(id: 55)
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    capture.recordExcluded(subject: subject, now: t0)

    XCTAssertEqual(try answers().count, 0)
    let row = try XCTUnwrap(rowsOfKind("exclude").first)
    XCTAssertEqual(row["subject_id"] as? Int, 55)
    XCTAssertEqual(row["axis"] as? String, "meaning")
    XCTAssertEqual(row["session_id"] as? String, capture.sessionId.captureString)
  }

  func testAnOverrideNamesTheAttemptItOverrode() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    capture.recordOverride(how: "mark_correct", subject: subject, now: t0)

    let attempt = try XCTUnwrap(answers().first)
    let override = try XCTUnwrap(rowsOfKind("override").first)
    XCTAssertEqual(override["attempt_id"] as? String, attempt["id"] as? String)
    XCTAssertEqual(override["how"] as? String, "mark_correct")
    XCTAssertEqual(override["encounter_id"] as? String, attempt["encounter_id"] as? String)
  }

  func testAnOverrideRefersToTheLatestAttemptNotTheFirst() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    for text in ["a", "b"] {
      capture.recordSubmitted(rawText: text, normalizedText: text, result: .Incorrect,
                              subject: subject, studyMaterials: nil, now: t0)
    }
    capture.recordOverride(how: "add_synonym", subject: subject, now: t0)

    let attempts = try answers()
    let override = try XCTUnwrap(rowsOfKind("override").first)
    XCTAssertEqual(override["attempt_id"] as? String, attempts[1]["id"] as? String)
    XCTAssertEqual(override["how"] as? String, "add_synonym")
  }

  func testAnOverrideWithNoAttemptOnRecordSaysSoByOmittingIt() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordOverride(how: "mark_correct", subject: subject, now: t0)
    XCTAssertNil(try XCTUnwrap(rowsOfKind("override").first)["attempt_id"])
  }

  func testAnOverrideDoesNotReachBackToAnEarlierPresentation() throws {
    let capture = session()
    let a = kanji(id: 1), b = kanji(id: 2)
    capture.taskPresented(item: item(a), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect, subject: a,
                            studyMaterials: nil, now: t0)
    capture.taskPresented(item: item(b), taskType: .reading, now: t0)
    capture.recordOverride(how: "mark_correct", subject: b, now: t0)
    XCTAssertNil(try XCTUnwrap(rowsOfKind("override").first)["attempt_id"])
  }

  // MARK: - Stage 2: the reveal

  private func render(meaning: Bool = true, reading: Bool = true, hides: Bool = false)
    -> RevealRender {
    var r = RevealRender()
    r.meaningShown = meaning
    r.readingShown = reading
    r.hidesUntilExpanded = hides
    r.addChips(ids: [11, 12])
    r.addRows([kanji(id: 21)], via: "used_in")
    var radical = TKMSubject()
    radical.id = 31
    radical.radical = TKMRadical()
    var m = TKMMeaning()
    m.meaning = "jet"
    radical.meanings = [m]
    r.addRows([radical], via: "similar")
    return r
  }

  func testARevealRecordsWhatWasOnScreenAndHowManyAttemptsPrecededIt() throws {
    let capture = session()
    let subject = kanji(id: 7)
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    capture.recordReveal(render(meaning: false, reading: true, hides: true), subject: subject,
                         showFullAnswer: false, now: t0.addingTimeInterval(1))

    let row = try XCTUnwrap(rowsOfKind("reveal").first)
    XCTAssertEqual(row["subject_id"] as? Int, 7)
    XCTAssertEqual(row["axis_asked"] as? String, "reading")
    XCTAssertEqual(row["axes_shown"] as? [String], ["reading"], "the meaning was hidden")
    XCTAssertEqual(row["hidden_until_expanded"] as? Bool, true)
    XCTAssertEqual(row["show_full_answer"] as? Bool, false)
    XCTAssertEqual(row["attempt_index"] as? Int, 1)
    let related = try XCTUnwrap(row["related_shown"] as? [[String: Any]])
    XCTAssertEqual(related.map { $0["id"] as? Int }, [11, 12, 21, 31])
    XCTAssertEqual(related.map { $0["via"] as? String }, ["component", "component", "used_in",
                                                          "similar"])
    XCTAssertEqual(related[0]["axes"] as? [String], ["meaning"], "a chip shows only a meaning")
    XCTAssertEqual(related[2]["axes"] as? [String], ["reading", "meaning"])
    XCTAssertEqual(related[3]["axes"] as? [String], ["meaning"], "a radical has no reading")
  }

  func testARevealListsOnlyAxesTheSubjectActuallyHas() throws {
    let capture = session()
    var radical = TKMSubject()
    radical.id = 9
    radical.radical = TKMRadical()
    var m = TKMMeaning()
    m.meaning = "jet"
    radical.meanings = [m]
    capture.taskPresented(item: item(radical, type: .radical), taskType: .meaning, now: t0)
    capture.recordReveal(render(), subject: radical, showFullAnswer: true, now: t0)

    let row = try XCTUnwrap(rowsOfKind("reveal").first)
    XCTAssertEqual(row["axes_shown"] as? [String], ["meaning"])
    XCTAssertEqual(row["show_full_answer"] as? Bool, true)
  }

  func testShowAllInformationIsRecordedOncePerRevealAndNeverBeforeOne() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.detailsExpanded(subject: subject, now: t0) // nothing revealed yet
    XCTAssertEqual(try rowsOfKind("reveal-expand").count, 0)

    capture.recordReveal(render(hides: true), subject: subject, showFullAnswer: false, now: t0)
    capture.detailsExpanded(subject: subject, now: t0)
    capture.detailsExpanded(subject: subject, now: t0) // pressed again
    let expands = try rowsOfKind("reveal-expand")
    XCTAssertEqual(expands.count, 1)
    let reveal = try XCTUnwrap(rowsOfKind("reveal").first)
    XCTAssertEqual(expands[0]["reveal_id"] as? String, reveal["id"] as? String)

    // A second reveal of the same presentation can be expanded in its own right.
    capture.recordReveal(render(hides: true), subject: subject, showFullAnswer: false, now: t0)
    capture.detailsExpanded(subject: subject, now: t0)
    XCTAssertEqual(try rowsOfKind("reveal-expand").count, 2)
  }

  func testTheRowAxesFollowWhatASubjectRowDisplays() {
    var vocab = TKMSubject()
    vocab.vocabulary = TKMVocabulary()
    var meaning = TKMMeaning()
    meaning.meaning = "x"
    vocab.meanings = [meaning] // no readings
    XCTAssertEqual(RevealRender.axes(ofRow: vocab), ["meaning"])
    XCTAssertEqual(RevealRender.axes(ofRow: kanji()), ["reading", "meaning"])
    var radical = TKMSubject()
    radical.radical = TKMRadical()
    XCTAssertEqual(RevealRender.axes(ofRow: radical), ["meaning"])
  }

  // MARK: - Stage 2: switched off

  func testWithCaptureOffNoneOfTheStageTwoEventsAreWritten() throws {
    CaptureSettings.enabled = false
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSkipped(via: "menu", subject: subject, studyMaterials: nil, now: t0)
    capture.recordExcluded(subject: subject, now: t0)
    capture.recordOverride(how: "mark_correct", subject: subject, now: t0)
    capture.recordReveal(render(hides: true), subject: subject, showFullAnswer: false, now: t0)
    capture.detailsExpanded(subject: subject, now: t0)

    XCTAssertEqual(try rows().map { $0["kind"] as? String }, ["capture-state"])
  }

  // MARK: - Stage 3: the retry loop

  func testAWrongRetryIsUnmarkedAndACorrectOneAnswersTheTask() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    // The first wrong answer reaches markAnswer, as it always did.
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, preRevealRetry: false, now: t0)
    // Every go after it, before the reveal, is routed around markAnswer.
    capture.recordSubmitted(rawText: "y", normalizedText: "y", result: .Incorrect,
                            subject: subject, studyMaterials: nil, preRevealRetry: true, now: t0)
    capture.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise,
                            subject: subject, studyMaterials: nil, preRevealRetry: true, now: t0)

    let rows = try answers()
    XCTAssertEqual(rows.map { $0["context"] as? String }, ["normal", "retry", "retry"])
    XCTAssertEqual(rows.map { $0["marked"] as? Bool }, [true, false, true],
                   "a wrong retry leaves the counters alone; a correct one answers the task, " +
                     "as the later re-ask did (2026-09-25)")
    XCTAssertEqual(rows.map { $0["is_correct"] as? Bool }, [false, false, true],
                   "what the checker said is still recorded")
  }

  func testTheDefaultIsAMarkedAnswerSoOrdinaryReviewsAreUnchanged() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise, subject: subject,
                            studyMaterials: nil, now: t0)
    XCTAssertEqual(try answers().first?["marked"] as? Bool, true)
  }

  // MARK: - Stage 3.1: what kind of review, and the item's SRS state

  private func startRow(_ capture: CaptureSession) throws -> [String: Any] {
    capture.taskPresented(item: item(kanji()), taskType: .reading, now: t0)
    return try XCTUnwrap(rowsOfKind("capture-state")
      .first { $0["trigger"] as? String == "session_start" })
  }

  func testAReviewSessionSaysWhichKindItIs() throws {
    XCTAssertEqual(try startRow(session())["review_kind"] as? String, "srs",
                   "a session that says nothing and is not practice is the scheduled reviews")
  }

  func testAPracticeSessionThatSaysNothingIsJustPractice() throws {
    XCTAssertEqual(try startRow(session(practice: true))["review_kind"] as? String, "practice")
  }

  func testAnEntryPointsOwnKindWinsOverTheDefault() throws {
    let leeches = CaptureSession(isPracticeSession: true, reviewKind: .leeches, store: store)
    XCTAssertEqual(try startRow(leeches)["review_kind"] as? String, "leeches")
    XCTAssertEqual(try startRow(leeches)["practice_session"] as? Bool, true)
  }

  func testALessonQuizIsNotMistakenForAScheduledReview() throws {
    // Not practice, because the quiz submits; but not "srs" either: the item was just taught.
    let quiz = CaptureSession(isPracticeSession: false, reviewKind: .lessonQuiz, store: store)
    let row = try startRow(quiz)
    XCTAssertEqual(row["review_kind"] as? String, "lesson_quiz")
    XCTAssertEqual(row["practice_session"] as? Bool, false)
  }

  func testTheKindNamesAreFixedBecauseFilesAreReadForYears() {
    XCTAssertEqual([CaptureReviewKind.srs, .lessonQuiz, .recentMistakes, .recentLessons,
                    .passedApprentice, .leeches, .burned, .katakana, .subjectPractice, .practice]
        .map { $0.rawValue },
      ["srs", "lesson_quiz", "recent_mistakes", "recent_lessons", "passed_apprentice",
       "leeches", "burned", "katakana", "subject_practice", "practice"])
  }

  func testASwitchChangeCarriesNoReviewKind() throws {
    CaptureSettings.setEnabled(false, store: store)
    XCTAssertNil(try XCTUnwrap(rowsOfKind("capture-state").first)["review_kind"],
                 "a switch change belongs to no session, so to no kind")
  }

  private func itemWithState(_ subject: TKMSubject) -> ReviewItem {
    var a = TKMAssignment()
    a.subjectID = subject.id
    a.subjectType = .kanji
    a.srsStageNumber = 5
    a.level = 7
    a.availableAt = 1_790_000_000
    a.startedAt = 1_780_000_000
    a.passedAt = 1_785_000_000
    return ReviewItem(assignment: a, subject: subject)
  }

  func testEveryKindOfAnswerRowCarriesTheItemsSRSStateBeforeThisSession() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: itemWithState(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    capture.recordSkipped(via: "menu", subject: subject, studyMaterials: nil, now: t0)
    capture.recordAnkiGrade(correct: true, subject: subject, studyMaterials: nil, now: t0)

    let rows = try answers()
    XCTAssertEqual(rows.count, 3)
    for row in rows {
      let a = try XCTUnwrap(row["assignment"] as? [String: Any], "\(row["context"] ?? "")")
      XCTAssertEqual(a["srs_stage"] as? Int, 5)
      XCTAssertEqual(a["level"] as? Int, 7)
      XCTAssertEqual(a["available_at"] as? String,
                     CaptureJSON.timestamp(Date(timeIntervalSince1970: 1_790_000_000)))
      XCTAssertEqual(a["started_at"] as? String,
                     CaptureJSON.timestamp(Date(timeIntervalSince1970: 1_780_000_000)))
      XCTAssertEqual(a["passed_at"] as? String,
                     CaptureJSON.timestamp(Date(timeIntervalSince1970: 1_785_000_000)))
      XCTAssertNil(a["burned_at"],
                   "an item that is not burned has no burn date, and says so by omission")
    }
  }

  func testAnItemWithNoSRSFieldsHasNoAssignmentObjectAtAll() throws {
    // The synthetic items of katakana practice and subject practice.
    let capture = session(practice: true)
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    XCTAssertNil(try XCTUnwrap(answers().first)["assignment"])
  }

  func testALessonItemIsRecognisableByItsStage() throws {
    var a = TKMAssignment()
    a.subjectID = 7
    a.subjectType = .kanji
    a.srsStageNumber = 0 // unlocking: not yet started
    a.level = 3
    let snapshot = try XCTUnwrap(CaptureSession.assignmentSnapshot(a))
    XCTAssertEqual(snapshot.srsStage, 0)
    XCTAssertNil(snapshot.startedAt)
    XCTAssertNil(snapshot.availableAt)
  }

  func testAnAssignmentWithNothingSetHasNoSnapshot() {
    XCTAssertNil(CaptureSession.assignmentSnapshot(TKMAssignment()))
  }

  // MARK: - Tiles after the review (2026-10-05)

  func testATilePickAfterTheReviewIsRecordedAsAnAnnotationsIs() {
    let screen = CaptureSession.TileScreen(candidateSource: "rung1_local_v5", shown: [
      Candidate(subjectId: 10, sources: [.meaningExact]),
      Candidate(subjectId: 11, sources: [.sharesKanji, .visuallySimilar]),
      Candidate(subjectId: 12, sources: [.meaningNearMiss]),
    ])
    let picked = screen.fields(chosen: [11])
    XCTAssertEqual(picked.chosenSources, [["shares_kanji", "visually_similar"]])
    XCTAssertEqual(picked.positions, [1])
    XCTAssertEqual(picked.offered.map { $0.subjectId }, [10, 12], "the rest, in the order shown")
    XCTAssertEqual(screen.via(11, searched: false), "offered")
    // A search that lands on a tile's item is still a search; one past the tiles has no position.
    XCTAssertEqual(screen.via(11, searched: true), "searched")
    XCTAssertEqual(screen.fields(chosen: [99]).positions, [nil])
    XCTAssertEqual(screen.fields(chosen: [99]).chosenSources, [[]])
    // A category: every tile was passed over, nothing chosen.
    let none = screen.fields(chosen: [])
    XCTAssertNil(none.chosenSources)
    XCTAssertNil(none.positions)
    XCTAssertEqual(none.offered.count, 3)
  }

  // MARK: - The export contract (practice-sink PLAN.md M0)

  /// Producer keys the fork writes before the sink's contract lists them (the sink's ingest keeps
  /// unknown keys), and why. Nothing else may be extra; when the contract gains one, this fails
  /// until its entry is removed.
  private static let aheadOfSink: [String: Set<String>] = [
    // The meaning a practice question showed (Dave, 2026-12-04: composition names its kanji by a
    // meaning). For the sink's contract with the next S step.
    "trial": ["prompt_meaning"],
  ]

  /// Contract entries the sink lists since S1 (practice-sink e87194a) that a later build step of
  /// japanese-apps docs/CUSTODY-STACKS-QUESTIONS.md writes, and that step. `keys` nil: the whole
  /// kind. Nothing else may be missing.
  /// Since F3 (review stacks, D26's reinforcement and its outcomes) everything is written.
  private static let notYetWritten: [String: (keys: Set<String>?, step: String)] = [:]

  /// Every kind this fork writes, encoded by the real encoder with every optional field set, must
  /// have exactly the keys practice-sink's contract lists. A field added, renamed or dropped here
  /// fails this test until the contract -- and with it the sink's fixture -- is updated too. The
  /// contract lives in the sink's repository beside the fixture it governs; this test is skipped
  /// on a machine without it checked out alongside.
  func testEveryKindMatchesTheSinksContract() throws {
    let contractURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // ios
      .deletingLastPathComponent() // the repository
      .deletingLastPathComponent() // ~/Development/Japanese Projects/Japanese Apps/tsurukame
      .deletingLastPathComponent() // ~/Development/Japanese Projects/Japanese Apps
      .appendingPathComponent("practice-sink/test/fixtures/tsurukame-contract.json")
    guard let data = try? Data(contentsOf: contractURL) else {
      throw XCTSkip("practice-sink is not checked out beside this repository")
    }
    var contract = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: [String]])
    // Since the trial migration (MIGRATION-PLAN.md step S2) an answer is written as a `trial`:
    // every key of the contract's `answer`, flat, plus the trial's common fields. The sink's
    // contract still lists `answer`, which its fixture and older lines use; when it gains a
    // `trial` of its own, that is held to here instead.
    if let answerKeys = contract.removeValue(forKey: "answer"), contract["trial"] == nil {
      XCTAssertTrue(Set(answerKeys).isDisjoint(with: TrialPayload.commonKeys),
                    "an answer field would collide with a trial field")
      contract["trial"] = (answerKeys + TrialPayload.commonKeys).sorted()
    }

    let at = t0
    var snapshot = AcceptedAnswersSnapshot()
    snapshot.primary = ["み"]
    snapshot.alternate = ["び"]
    snapshot.meanings = ["Not Yet"]
    snapshot.synonyms = ["yet"]
    snapshot.blacklist = ["End"]
    let assignment = AssignmentSnapshot(srsStage: 5, level: 3, availableAt: at, startedAt: at,
                                        passedAt: at, burnedAt: at)
    let answer = AnswerPayload(subjectId: 1, axis: "reading", submittedText: "み", rawText: "み",
                               checkerResult: "precise", isCorrect: true, marked: true,
                               acceptedAnswersSnapshot: snapshot, encounterId: "e",
                               sessionId: "s", context: "normal", practiceSession: false,
                               attemptIndex: 0, presentedAt: at, firstInputAt: at,
                               editTrail: [EditTrailEntry(ms: 0, text: "み")],
                               editTrailTruncated: true, ankiCombined: true,
                               skippedVia: "menu", subjectRef: SubjectRef(kanji()),
                               assignment: assignment)
    // A practice answer (F2) carries the S1 keys too; this one sets every one of them.
    store.append(TrialPayload(answer,
                              practice: PracticeFields(questionType: "which_kanji_means",
                                                       step: 1,
                                                       options: [PracticeFields
                                                         .Option(subjectId: 1, rule: "answer")],
                                                       picked: [1],
                                                       distractorRule: PracticeFields
                                                         .DistractorRule(name: "r", padded: 0),
                                                       floor: 0.25, planId: "p",
                                                       promptMeaning: "injustice",
                                                       link: "meaning", direction: "to-form",
                                                       mode: "chosen",
                                                       cue: TrialFacet(subjectId: 1,
                                                                       facet: "meaning"),
                                                       target: TrialFacet(subjectId: 1,
                                                                          facet: "form"))),
                 at: at)
    store.append(RevealPayload(subjectId: 1, axisAsked: "reading", axesShown: ["reading"],
                               hiddenUntilExpanded: true, showFullAnswer: false,
                               relatedShown: [RevealRender.Related(id: 2, via: "component",
                                                                   axes: ["meaning"])],
                               attemptIndex: 1, encounterId: "e", sessionId: "s"), at: at)
    store.append(RevealExpandPayload(revealId: "r", subjectId: 1, encounterId: "e",
                                     sessionId: "s"), at: at)
    store.append(OverridePayload(attemptId: "a", how: "mark_correct", subjectId: 1,
                                 axis: "meaning", encounterId: "e", sessionId: "s"), at: at)
    store.append(ExcludePayload(subjectId: 1, axis: "meaning", attemptIndex: 0, encounterId: "e",
                                sessionId: "s"), at: at)
    // Every optional key is set, so the contract sees every key the encoder can write (the
    // review-flow audit, 2026-11-21: weak_part, answer_seen, label_text and change_verdicts had
    // been left out, so the test passed while the contract missed them).
    store.append(AnnotationPayload(attemptId: "a", encounterId: "e", sessionId: "s",
                                   route: ["another_character"], chosen: [2],
                                   chosenVia: ["offered"], chosenSources: [["reading_exact"]],
                                   offered: [AnnotationOffered(subjectId: 3,
                                                               sources: ["shares_kanji"])],
                                   candidateSource: "rung1_local_v2", collapsed: true,
                                   note: "n", tileOrder: "ranked", chosenPositions: [0],
                                   weakPart: [4], answerSeen: true, labelText: "Voicing",
                                   changeVerdicts: [ChangeVerdict(index: 0, verdict: "agree")],
                                   tilesShown: 4, ticksAsked: false, named: [
                                     "voicing",
                                     "other_reading",
                                   ], labelAbsent: "label_withheld",
                                   chosenPart: ChosenPart(PartPick(meant: 1, given: 2, position: 1,
                                                                   via: "swap")),
                                   nearMissAsk: "which_part"),
                 at: at)
    store.append(CaptureStatePayload(trigger: "session_start", sessionId: "s",
                                     captureEnabled: true, annotationUiEnabled: true,
                                     practiceSession: false, settings: ["exact_match": false],
                                     reviewKind: "srs", appVersion: "1", appBuild: "1",
                                     forkRevision: "abc", showSystemLabels: false,
                                     postReview: "flagged"), at: at)
    store.append(SummaryShownPayload(sessionId: "s", setting: "flagged",
                                     flagVersion: PostReviewFlag.version,
                                     rows: [SummaryShownPayload.Row(attemptId: "a", mark: "look",
                                                                    gap: "closer",
                                                                    walkReason: "look")]),
                 at: at)
    store.append(EncounterPayload(subjectId: 1, assignmentId: 9, encounterId: "e",
                                  sessionId: "s", status: "queued", isLesson: false,
                                  srsStageBefore: 5, meaningWrong: false, readingWrong: true,
                                  meaningWrongCount: 0, readingWrongCount: 1, createdAt: at,
                                  reviewStack: "fallen"),
                 at: at)
    store.append(EncounterResultPayload(subjectId: 1, assignmentId: 9, status: "submitted",
                                        createdAt: at, meaningWrongCount: 0,
                                        readingWrongCount: 1, after: assignment), at: at)
    store.append(PlanItemPayload(planId: "p", subjectId: 1, track: "reinforcement",
                                 arm: "reinforce", axes: ["reading"], causeEncounterId: "e",
                                 sessionId: "s", landedStage: 4,
                                 opensAt: "2026-09-23T02:12:20.000Z",
                                 closesAt: "2026-09-23T03:00:22.000Z", madeBy: "phone",
                                 rulesVersion: LeechRules.rulesVersion), at: at)
    store.append(PlanOutcomePayload(planId: "p", subjectId: 1, track: "reinforcement",
                                    sessionId: "s2", sessionIndex: 1,
                                    steps: ["typed_recall"], attempts: ["reading": 2],
                                    escalated: false, outcome: "done"), at: at)
    store.append(PacingPayload(rulesVersion: PacingRules.rulesVersion, day: "2026-09-24", n: 6,
                               pApprentice: 6, pReviews: nil, binding: "apprentice",
                               bindingDay: 6, done: 0, days: 84, apprenticeLimit: 75,
                               reviewTarget: 130, reviewsInWindow: 412, ratesSource: "phone"),
                 at: at)
    store.append(ObservationPayload(sessionId: "s", scope: "session", scale: 3,
                                    scaleOf: "self_rated_sharpness", max: 5), at: at)
    store.append(ReflectionPayload(attemptId: "a", encounterId: "e", sessionId: "s",
                                   route: ["another_character"], chosen: [2],
                                   chosenVia: ["offered"], note: "n",
                                   chosenSources: [["meaning_exact"]],
                                   offered: [AnnotationOffered(subjectId: 3,
                                                               sources: ["shares_kanji"])],
                                   candidateSource: "rung1_local_v5", chosenPositions: [0],
                                   weakPart: [4], labelsShown: true,
                                   systemLabel: SystemLabel(against: "み", near: true,
                                                            edits: [KanaDiff.Edit(op: "sub", t: 0,
                                                                                  y: 0,
                                                                                  target: "み",
                                                                                  typed: "び",
                                                                                  labels: [
                                                                                    "voicing",
                                                                                  ])]),
                                   labelVersion: KanaDiff.labelVersion, labelVerdict: "agree",
                                   labelText: "Voicing", labelSource: "device",
                                   labelSourceVersion: "meaning_labels_v1",
                                   reviewAnswer: "changed", part: "夕", partSource: "prefilled",
                                   partPrefilled: "夕", chosenTwins: [5],
                                   changeVerdicts: [ChangeVerdict(index: 0, verdict: "agree")],
                                   tilesShown: 8, ticksAsked: true, named: ["length"],
                                   labelAbsent: "label_unavailable",
                                   chosenPart: ChosenPart(PartPick(meant: 1, given: 2, position: 1,
                                                                   via: "swap")),
                                   nearMissAsk: "which_part"),
                 at: at)
    store.append(AnnotationAmendPayload(amends: "n1", attemptId: "a", sessionId: "s",
                                        route: ["another_character"], chosen: [2],
                                        chosenVia: ["offered"], note: "n",
                                        labelsShown: false, chosenSources: [["meaning_exact"]],
                                        offered: [AnnotationOffered(subjectId: 3,
                                                                    sources: ["shares_kanji"])],
                                        candidateSource: "rung1_local_v5", chosenPositions: [0],
                                        weakPart: [4]), at: at)

    var observed = [String: [String]]()
    for row in try rows() {
      let kind = try XCTUnwrap(row["kind"] as? String)
      observed[kind] = Array(row.keys).sorted()
    }
    // The contract runs ahead of the fork while the custody and stacks build lands in steps:
    // what a later step writes is taken out here, by name, and must not be written yet. When a
    // step writes it, this fails until its entry below is removed.
    for (kind, entry) in Self.notYetWritten {
      if let keys = entry.keys {
        XCTAssertNil(observed[kind].map { Set($0).intersection(keys) }.flatMap {
          $0.isEmpty ? nil : $0
        }, "\(kind) now writes \(keys), which \(entry.step) was to write: drop it from the list")
        contract[kind] = contract[kind]?.filter { !keys.contains($0) }
      } else {
        XCTAssertNil(observed[kind], "\(kind) is now written, which \(entry.step) was to " +
          "write: drop it from the list")
        contract.removeValue(forKey: kind)
      }
    }
    for (kind, keys) in Self.aheadOfSink {
      XCTAssertTrue(Set(contract[kind] ?? []).isDisjoint(with: keys),
                    "the sink's contract now lists \(keys) for \(kind): drop it from aheadOfSink")
      XCTAssertTrue(Set(observed[kind] ?? []).isSuperset(of: keys),
                    "\(kind) no longer writes \(keys)")
      observed[kind] = observed[kind]?.filter { !keys.contains($0) }
    }
    let json = try String(data: JSONSerialization.data(withJSONObject: observed,
                                                       options: [.prettyPrinted, .sortedKeys]),
                          encoding: .utf8)!
    XCTAssertEqual(observed, contract,
                   "The export's shape changed. If intended, update practice-sink's " +
                     "tsurukame-contract.json and its fixture to:\n\(json)")
  }

  // MARK: - Encounters: what WaniKani was told, and what it answered

  func testAFinishedSubjectRecordsExactlyWhatWasQueuedUnderItsEncounter() throws {
    let capture = session()
    let subject = kanji(id: 7)
    var assignment = TKMAssignment()
    assignment.id = 4242
    assignment.subjectID = subject.id
    assignment.subjectType = .kanji
    assignment.srsStageNumber = 5
    let reviewItem = ReviewItem(assignment: assignment, subject: subject)
    capture.taskPresented(item: reviewItem, taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise,
                            subject: subject, studyMaterials: nil, now: t0)
    var progress = TKMProgress()
    progress.assignment = reviewItem.assignment
    progress.readingWrong = true
    progress.readingWrongCount = 1
    progress.createdAt = 1_790_000_000
    capture.recordEncounterQueued(progress, now: t0)

    let answer = try XCTUnwrap(answers().first)
    let row = try XCTUnwrap(rows().first { $0["kind"] as? String == "encounter" })
    XCTAssertEqual(row["encounter_id"] as? String, answer["encounter_id"] as? String)
    XCTAssertEqual(row["assignment_id"] as? Int, 4242)
    XCTAssertEqual(row["status"] as? String, "queued")
    XCTAssertEqual(row["srs_stage_before"] as? Int, 5)
    XCTAssertEqual(row["reading_wrong_count"] as? Int, 1)
    XCTAssertEqual(row["meaning_wrong_count"] as? Int, 0)
    XCTAssertNotNil(row["created_at"])
  }

  func testWaniKanisAnswerIsRecordedWithTheRealStageAfter() throws {
    var progress = TKMProgress()
    progress.assignment.id = 4242
    progress.assignment.subjectID = 7
    var updated = TKMAssignment()
    updated.srsStageNumber = 4
    updated.availableAt = 1_790_100_000
    CaptureSubmissions.record(progress, updated: updated, rejected: false, store: store, now: t0)
    CaptureSubmissions.record(progress, updated: nil, rejected: true, store: store, now: t0)

    let results = try rows().filter { $0["kind"] as? String == "encounter-result" }
    XCTAssertEqual(results.count, 2)
    XCTAssertEqual(results[0]["status"] as? String, "submitted")
    let after = try XCTUnwrap(results[0]["after"] as? [String: Any])
    XCTAssertEqual(after["srs_stage"] as? Int, 4, "WaniKani's stage, not the local guess")
    XCTAssertNotNil(after["available_at"])
    XCTAssertEqual(results[1]["status"] as? String, "rejected")
    XCTAssertNil(results[1]["after"], "a rejected review changed nothing")
  }

  // MARK: - Stage 5: annotations and priming

  func testPendingAnnotationsListsOnlyWrongAttemptsNotYetAnnotated() {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    XCTAssertEqual(capture.pendingAnnotations().count, 0, "nothing submitted yet")

    capture.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise,
                            subject: subject, studyMaterials: nil, now: t0)
    XCTAssertEqual(capture.pendingAnnotations().count, 0, "a correct attempt needs no accounting")

    capture.recordSubmitted(rawText: "はれ", normalizedText: "はれ", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let pending = capture.pendingAnnotations()
    XCTAssertEqual(pending.count, 1)
    XCTAssertEqual(pending[0].rawText, "はれ")
    XCTAssertEqual(pending[0].axis, .reading)

    capture.recordAnnotation(attemptId: pending[0].attemptId, subject: subject, chosen: [],
                             offered: [], candidateSource: "rung1_local", collapsed: false,
                             category: "typo", note: nil, now: t0)
    XCTAssertEqual(capture.pendingAnnotations().count, 0, "annotated attempts drop off the list")
  }

  func testTheCheckersShakesAreNotOfferedForAccounting() throws {
    // Each of these already says what happened in its own checker_result, and the user is
    // meant to simply try again; only a plain wrong answer is asked about.
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "そと", normalizedText: "そと", result: .OtherKanjiReading,
                            subject: subject, studyMaterials: nil, now: t0)
    capture.recordSubmitted(rawText: "そとa", normalizedText: "そとa",
                            result: .ContainsInvalidCharacters([]), subject: subject,
                            studyMaterials: nil, now: t0)
    XCTAssertEqual(capture.pendingAnnotations().count, 0)
    XCTAssertEqual(try answers().count, 2, "both are still recorded as answers")
  }

  func testEachWrongAttemptAtAPresentationGetsItsOwnAnnotationSlot() {
    // Two wrong retries before a correct answer: each is its own account, not one collapsed row.
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "はれ", normalizedText: "はれ", result: .Incorrect,
                            subject: subject, studyMaterials: nil, preRevealRetry: true, now: t0)
    capture.recordSubmitted(rawText: "あじ", normalizedText: "あじ", result: .Incorrect,
                            subject: subject, studyMaterials: nil, preRevealRetry: true, now: t0)
    capture.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise,
                            subject: subject, studyMaterials: nil, now: t0)
    let pending = capture.pendingAnnotations()
    XCTAssertEqual(pending.map { $0.rawText }, ["はれ", "あじ"])

    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    capture.recordSubmitted(rawText: "disconnect", normalizedText: "disconnect",
                            result: .Incorrect, subject: subject, studyMaterials: nil, now: t0)
    XCTAssertEqual(capture.pendingAnnotations().count, 1,
                   "a new presentation's own pending list, not the previous one's")
  }

  func testTheStoreSaysWhatWasNamedBeforeForEachItemAndAxis() throws {
    // v10: an annotation that named 23010 for subject 7's reading; a bare category names nothing.
    let capture = session()
    let subject = kanji(id: 7)
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "はれ", normalizedText: "はれ", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId
    capture.recordAnnotation(attemptId: attemptId, subject: subject,
                             chosen: [(subjectId: 23010, via: "offered")],
                             offered: [], candidateSource: "rung1_local_v10", collapsed: true,
                             category: nil, note: nil, now: t0.addingTimeInterval(1))
    XCTAssertEqual(store.namedBefore(), [NamedBeforeKey(7, .reading): [23010]])
  }

  func testAPickRecordsThePartItStandsInFor() throws {
    // Batch 3, B: inferred, never asked.
    let capture = session()
    let subject = kanji(id: 7)
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "はれ", normalizedText: "はれ", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId
    capture.recordAnnotation(attemptId: attemptId, subject: subject,
                             chosen: [(subjectId: 23010, via: "offered")],
                             offered: [], candidateSource: "rung1_local_v10", collapsed: true,
                             category: nil, note: nil,
                             chosenPart: PartPick(meant: 200, given: 23010, position: 1,
                                                  via: "swap"),
                             now: t0.addingTimeInterval(1))
    let row = try XCTUnwrap(rowsOfKind("annotation").first)
    let part = try XCTUnwrap(row["chosen_part"] as? [String: Any])
    XCTAssertEqual(part["meant"] as? Int, 200)
    XCTAssertEqual(part["given"] as? Int, 23010)
    XCTAssertEqual(part["position"] as? Int, 1)
    XCTAssertEqual(part["via"] as? String, "swap")
    XCTAssertEqual(part["source"] as? String, "inferred")
  }

  func testRecordAnnotationWritesRouteChosenViaOfferedAndCandidateSource() throws {
    let capture = session()
    let subject = kanji(id: 7)
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "はれ", normalizedText: "はれ", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let attemptRow = try XCTUnwrap(answers().first)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId

    capture.recordAnnotation(attemptId: attemptId, subject: subject,
                             chosen: [(subjectId: 23010, via: "offered")],
                             chosenSources: [[.readingExact, .sharesKanji]],
                             offered: [(subjectId: 20310,
                                        sources: [.sharesKanji, .readingNearMiss])],
                             candidateSource: "rung1_local", collapsed: true, category: nil,
                             note: nil, now: t0.addingTimeInterval(1))

    let row = try XCTUnwrap(rowsOfKind("annotation").first)
    XCTAssertEqual(row["attempt_id"] as? String, attemptId.captureString)
    XCTAssertEqual(row["encounter_id"] as? String, attemptRow["encounter_id"] as? String)
    XCTAssertEqual(row["route"] as? [String], ["another_character"])
    XCTAssertEqual(row["chosen"] as? [Int], [23010])
    XCTAssertEqual(row["chosen_via"] as? [String], ["offered"])
    XCTAssertEqual(row["chosen_sources"] as? [[String]], [["reading_exact", "shares_kanji"]],
                   "the accepted candidate's sources, not only the rejected ones'")
    XCTAssertEqual(row["candidate_source"] as? String, "rung1_local")
    XCTAssertEqual(row["collapsed"] as? Bool, true)
    let offered = try XCTUnwrap(row["offered"] as? [[String: Any]])
    XCTAssertEqual(offered.count, 1)
    XCTAssertEqual(offered[0]["subject_id"] as? Int, 20310)
    XCTAssertEqual(Set(offered[0]["sources"] as? [String] ?? []),
                   ["shares_kanji", "reading_near_miss"])
    XCTAssertNil(row["note"])
  }

  func testRecordAnnotationWithNoChosenSubjectUsesTheCategoryAsRoute() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId

    capture.recordAnnotation(attemptId: attemptId, subject: subject, chosen: [], offered: [],
                             candidateSource: "none", collapsed: false, category: "drew_a_blank",
                             note: "totally blanked", now: t0)

    let row = try XCTUnwrap(rowsOfKind("annotation").first)
    XCTAssertEqual(row["route"] as? [String], ["drew_a_blank"])
    XCTAssertEqual(row["chosen"] as? [Int], [])
    XCTAssertEqual(row["chosen_via"] as? [String], [])
    XCTAssertEqual(row["note"] as? String, "totally blanked")
  }

  func testANearMissRecordsTheWeakKanjiApartFromChosen() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "かんえん", normalizedText: "かんえん", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId

    capture.recordAnnotation(attemptId: attemptId, subject: subject, chosen: [], offered: [],
                             candidateSource: "none", collapsed: false, category: "near_miss",
                             note: nil, weakPart: [23030], now: t0)
    capture.recordAnnotation(attemptId: attemptId, subject: subject, chosen: [], offered: [],
                             candidateSource: "none", collapsed: false, category: "drew_a_blank",
                             note: nil, now: t0)

    let rows = try rowsOfKind("annotation")
    XCTAssertEqual(rows.first?["route"] as? [String], ["near_miss"])
    XCTAssertEqual(rows.first?["chosen"] as? [Int], [], "the weak part is not a confusion")
    XCTAssertEqual(rows.first?["weak_part"] as? [Int], [23030])
    XCTAssertNil(rows.last?["weak_part"], "absent when not asked")
  }

  func testAnAttemptAtASubjectAnnotatedEarlierInTheSessionIsPrimed() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId
    capture.recordAnnotation(attemptId: attemptId, subject: subject, chosen: [], offered: [],
                             candidateSource: "none", collapsed: false, category: "typo",
                             note: nil, now: t0)

    // The same subject comes back later in the session: a new presentation, primed.
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0.addingTimeInterval(60))
    capture.recordSubmitted(rawText: "y", normalizedText: "y", result: .Incorrect,
                            subject: subject, studyMaterials: nil,
                            now: t0.addingTimeInterval(60))
    // A retry within that primed presentation is still a retry -- not clean recall for its own
    // reason, and the two are not conflated.
    capture.recordSubmitted(rawText: "z", normalizedText: "z", result: .Incorrect,
                            subject: subject, studyMaterials: nil,
                            now: t0.addingTimeInterval(61))

    let rows = try answers()
    XCTAssertEqual(rows.map { $0["context"] as? String }, ["normal", "primed", "retry"])
  }

  func testPrimingAppliesToTheAskedSubjectNotTheChosenCandidate() throws {
    let capture = session()
    let asked = kanji(id: 1)
    let chosen = kanji(id: 2)
    capture.taskPresented(item: item(asked), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: asked, studyMaterials: nil, now: t0)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId
    capture.recordAnnotation(attemptId: attemptId, subject: asked,
                             chosen: [(subjectId: chosen.id, via: "offered")], offered: [],
                             candidateSource: "rung1_local", collapsed: true, category: nil,
                             note: nil, now: t0)

    capture.taskPresented(item: item(chosen), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "y", normalizedText: "y", result: .Incorrect,
                            subject: chosen, studyMaterials: nil, now: t0)
    XCTAssertEqual(try answers().last?["context"] as? String, "normal",
                   "the candidate that was picked was never itself annotated")
  }

  func testWithCaptureOffRecordAnnotationWritesNothing() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId
    CaptureSettings.enabled = false
    capture.recordAnnotation(attemptId: attemptId, subject: subject, chosen: [], offered: [],
                             candidateSource: "none", collapsed: false, category: "typo",
                             note: nil, now: t0)
    XCTAssertEqual(try rowsOfKind("annotation").count, 0)
  }

  func testTheAnnotationUISwitchIsRecordedAtSessionStartAndOnChange() throws {
    let saved = CaptureSettings.annotationUIEnabled
    defer { CaptureSettings.annotationUIEnabled = saved }
    CaptureSettings.annotationUIEnabled = true

    XCTAssertEqual(try startRow(session())["annotation_ui_enabled"] as? Bool, true)

    CaptureSettings.setAnnotationUIEnabled(false, store: store)
    let changed = try XCTUnwrap(rowsOfKind("capture-state")
      .first { $0["trigger"] as? String == "changed" })
    XCTAssertEqual(changed["annotation_ui_enabled"] as? Bool, false)
    XCTAssertFalse(CaptureSettings.annotationUIEnabled)
  }

  // MARK: - Stage 5, redesigned: the classification screen's own clock

  func testClassificationDismissedBumpsTheNextAttemptsPresentedAtToWhenControlReturned() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)

    // The classification screen was on screen for a while before the user got back to retrying.
    let resumedAt = t0.addingTimeInterval(30)
    capture.classificationDismissed(now: resumedAt)
    capture.recordSubmitted(rawText: "y", normalizedText: "y", result: .Incorrect,
                            subject: subject, studyMaterials: nil,
                            now: resumedAt.addingTimeInterval(2))

    let rows = try answers()
    XCTAssertEqual(rows[1]["presented_at"] as? String, CaptureJSON.timestamp(resumedAt),
                   "the retry's clock starts when the user actually saw the question again, " +
                     "not when the previous attempt was submitted")
  }

  func testClassificationDismissedWithNoPresentationDoesNothing() {
    // Nothing on screen yet (or the session already moved on) -- must not crash or resurrect one.
    session().classificationDismissed()
  }

  // MARK: - Stage 6: the post-review pass (CAPTURE.md section 2.8)

  func testTheSessionKeepsEveryPlainWrongAttemptForTheSummaryAcrossPresentations() throws {
    let capture = session()
    let first = kanji(id: 7)
    let second = kanji(id: 8)
    capture.taskPresented(item: item(first), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "ひ", normalizedText: "ひ", result: .Incorrect,
                            subject: first, studyMaterials: nil, now: t0)
    capture.recordSubmitted(rawText: "び", normalizedText: "び", result: .OtherKanjiReading,
                            subject: first, studyMaterials: nil, now: t0)
    capture.recordSubmitted(rawText: "み", normalizedText: "み", result: .Precise,
                            subject: first, studyMaterials: nil, now: t0)
    capture.taskPresented(item: item(second), taskType: .meaning, now: t0)
    capture.recordSubmitted(rawText: "Already ", normalizedText: "already", result: .Incorrect,
                            subject: second, studyMaterials: nil, now: t0)

    let kept = capture.reviewedAttempts
    XCTAssertEqual(kept.map { $0.rawText }, ["ひ", "Already "],
                   "plain wrong answers only, from every presentation, in order")
    XCTAssertEqual(kept.map { $0.submittedText }, ["ひ", "already"])
    XCTAssertEqual(kept.map { $0.subjectId }, [7, 8])
    XCTAssertEqual(kept[0].accepted.primary, ["み"])
    XCTAssertEqual(kept[0].accepted.alternate, ["び"])
    let rows = try answers()
    XCTAssertEqual(kept[0].attemptId.captureString, rows[0]["id"] as? String)
    XCTAssertEqual(kept[1].encounterId, rows[3]["encounter_id"] as? String)
    XCTAssertNil(kept[0].annotation)
  }

  func testAnInReviewAnnotationIsKeptWithItsAttemptSoItCanBeAskedAbout() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "たば", normalizedText: "たば", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let attemptId = try XCTUnwrap(capture.pendingAnnotations().first).attemptId
    capture.recordAnnotation(attemptId: attemptId, subject: subject,
                             chosen: [(subjectId: 21020, via: "searched")], offered: [],
                             candidateSource: "none", collapsed: false, category: nil, note: nil,
                             now: t0)

    let account = try XCTUnwrap(capture.reviewedAttempts.first?.annotation)
    let row = try XCTUnwrap(rowsOfKind("annotation").first)
    XCTAssertEqual(account.id?.captureString, row["id"] as? String)
    XCTAssertEqual(account.route, ["another_character"])
    XCTAssertEqual(account.chosen, [21020])
    XCTAssertEqual(account.chosenVia, ["searched"])
    XCTAssertNil(account.weakPart)
  }

  func testTheOneToFiveIsWrittenAfterTheSessionEndedAndALaterTapIsAnotherRow() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.sessionEnded()
    capture.recordObservation(scale: 3, now: t0)
    capture.recordObservation(scale: 4, now: t0.addingTimeInterval(2))
    capture.recordObservation(scale: 6, now: t0)
    capture.recordObservation(scale: 0, now: t0)

    let rows = try rowsOfKind("observation")
    XCTAssertEqual(rows.map { $0["scale"] as? Int }, [3, 4], "out-of-range values are dropped")
    XCTAssertEqual(rows[0]["session_id"] as? String, capture.sessionId.captureString)
    XCTAssertEqual(rows[0]["scope"] as? String, "session")
    XCTAssertEqual(rows[0]["scale_of"] as? String, "self_rated_sharpness")
    XCTAssertEqual(rows[0]["max"] as? Int, 5)
  }

  private func wrongReading(_ capture: CaptureSession, typed: String,
                            accepted: String = "とうさん") throws -> CaptureSession.ReviewedAttempt {
    var subject = kanji()
    var reading = TKMReading()
    reading.reading = accepted
    reading.isPrimary = true
    subject.readings = [reading]
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: typed, normalizedText: typed, result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    return try XCTUnwrap(capture.reviewedAttempts.last)
  }

  func testAnUnanchoredReflectionCarriesNoLabelAtAll() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "とおさん")
    capture.recordReflection(attempt, route: ["typo"], chosen: [], note: "  ",
                             systemLabel: nil, verdict: "agree", now: t0)

    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["attempt_id"] as? String, attempt.attemptId.captureString)
    XCTAssertEqual(row["encounter_id"] as? String, attempt.encounterId)
    XCTAssertEqual(row["route"] as? [String], ["typo"])
    XCTAssertEqual(row["labels_shown"] as? Bool, false)
    XCTAssertNil(row["system_label"])
    XCTAssertNil(row["label_version"])
    XCTAssertNil(row["label_verdict"], "no verdict on a label that was never shown")
  }

  func testAnAnchoredReflectionSaysWhatWasShownAndTheVerdict() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "とおさん")
    let label = try XCTUnwrap(attempt.systemLabel)
    capture.recordReflection(attempt, route: ["another_character"], chosen: [3392],
                             note: "old habit", systemLabel: label, verdict: "disagree", now: t0)

    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["labels_shown"] as? Bool, true)
    XCTAssertEqual(row["chosen"] as? [Int], [3392])
    XCTAssertEqual(row["chosen_via"] as? [String], ["searched"])
    XCTAssertEqual(row["note"] as? String, "old habit")
    XCTAssertEqual(row["label_version"] as? String, KanaDiff.labelVersion)
    XCTAssertEqual(row["label_verdict"] as? String, "disagree")
    let shown = try XCTUnwrap(row["system_label"] as? [String: Any])
    XCTAssertEqual(shown["against"] as? String, "とうさん")
    XCTAssertEqual(shown["near"] as? Bool, true)
    let edits = try XCTUnwrap(shown["edits"] as? [[String: Any]])
    XCTAssertEqual(edits.first?["labels"] as? [String], ["same_sound"])
  }

  // MARK: - No label, and why (2026-11-30)

  func testAReflectionWithNoLabelSaysWhyAndOneWithALabelNever() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "とおさん")
    capture.recordReflection(attempt, route: ["typo"], chosen: [], note: nil, systemLabel: nil,
                             verdict: nil, labelAbsent: .withheld, now: t0)
    capture.recordReflection(attempt, route: ["typo"], chosen: [], note: nil, systemLabel: nil,
                             verdict: nil, labelAbsent: .unavailable, now: t0)
    // A label on screen says there was one, whatever was passed.
    capture.recordReflection(attempt, route: ["typo"], chosen: [], note: nil,
                             systemLabel: attempt.systemLabel, verdict: nil,
                             labelText: "Vowel", labelAbsent: .withheld, now: t0)
    capture.recordReflection(attempt, route: ["typo"], chosen: [], note: nil, systemLabel: nil,
                             verdict: nil, now: t0)
    XCTAssertEqual(try rowsOfKind("reflection").map { $0["label_absent"] as? String },
                   ["label_withheld", "label_unavailable", nil, nil])
  }

  func testAnAnnotationWithNoLabelSaysWhy() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "あ")
    capture.recordAnnotation(attemptId: attempt.attemptId, subject: kanji(), chosen: [],
                             offered: [], candidateSource: "none", collapsed: false,
                             category: "drew_a_blank", note: nil, labelAbsent: .noCandidate,
                             now: t0)
    XCTAssertEqual(try rowsOfKind("annotation").first?["label_absent"] as? String, "no_candidate")
  }

  func testWhyAnAttemptStartsWithNoLabel() {
    var asked = TKMSubject()
    asked.id = 23040
    asked.japanese = "一"
    asked.kanji = TKMKanji()
    let provider = CandidateProvider(subjects: [asked])
    func attempt(_ typed: String, _ axis: TaskType = .reading,
                 inSample: Bool) -> CaptureSession.ReviewedAttempt {
      // The sample is byte 0 of the id, a multiple of 5.
      var id = UUID().uuid
      id.0 = inSample ? 5 : 6
      return CaptureSession.ReviewedAttempt(attemptId: UUID(uuid: id), encounterId: "e",
                                            subjectId: 23040, axis: axis, submittedText: typed,
                                            rawText: typed, accepted: AcceptedAnswersSnapshot(),
                                            annotation: nil)
    }
    func of(_ a: CaptureSession.ReviewedAttempt, every: Bool = false) -> LabelAbsence? {
      LabelAbsence.of(a, asked: asked, provider: provider, labelEvery: every)
    }
    XCTAssertEqual(of(attempt("いち", inSample: true)), .withheld)
    XCTAssertNil(of(attempt("いち", inSample: true), every: true), "labelling every one")
    XCTAssertNil(of(attempt("いち", inSample: false)))
    // A blank answer: no candidate, sampled or not, and no marker for it.
    XCTAssertEqual(of(attempt("あ", inSample: false)), .noCandidate)
    XCTAssertEqual(of(attempt("あ", inSample: true)), .noCandidate)
    XCTAssertEqual(of(attempt("x", .meaning, inSample: false)), .noCandidate)
    XCTAssertNil(LabelAbsence.noCandidate.marker)
    XCTAssertEqual(LabelAbsence.withheld.marker?.text, "Label withheld")
    // A tag struck through, not an eye: nothing can be revealed (David, 2026-11-30).
    XCTAssertEqual(LabelAbsence.withheld.marker?.symbol, "tag.slash")
    XCTAssertEqual(LabelAbsence.unavailable.marker?.text, "Label unavailable")
    // The marker never carries the label's words.
    XCTAssertEqual(LabelAbsence.withheld.rawValue, "label_withheld")
  }

  // MARK: - Pair screen v2 (2026-11-17, japanese-apps docs/PAIR-SCREEN-SPEC.md §4.1)

  func testTheInReviewAccountKeepsWhatAKeptReflectionRepeats() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "ゆやけ", accepted: "ゆうやけ")
    capture.recordAnnotation(attemptId: attempt.attemptId, subject: kanji(), chosen: [],
                             offered: [], candidateSource: "none", collapsed: false,
                             category: "near_miss", note: nil, weakPart: [4], now: t0)
    let annotated = try XCTUnwrap(capture.reviewedAttempts.last)
    let account = try XCTUnwrap(annotated.annotation)
    XCTAssertEqual(account.route, ["near_miss"])
    XCTAssertEqual(account.weakPart, [4])
    XCTAssertEqual(account.chosenVia, [])

    // Yes to "Still right?": the account repeated, with the label that was under it.
    let label = try XCTUnwrap(annotated.systemLabel)
    capture.recordReflection(annotated, route: account.route, chosen: account.chosen, note: nil,
                             systemLabel: label, verdict: nil, labelText: "Vowel shortened",
                             weakPart: account.weakPart, chosenVia: account.chosenVia,
                             reviewAnswer: "kept", now: t0)
    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["review_answer"] as? String, "kept")
    XCTAssertEqual(row["route"] as? [String], ["near_miss"])
    XCTAssertEqual(row["weak_part"] as? [Int], [4])
    XCTAssertEqual(row["labels_shown"] as? Bool, true)
    XCTAssertNil(row["label_verdict"], "the question was about the review answer (spec §8)")
    XCTAssertNil(row["part"])
    XCTAssertNil(row["part_source"])
    XCTAssertNil(row["candidate_source"], "no tiles on step 1")
    XCTAssertEqual(try rowsOfKind("annotation-amend").count, 0, "amendments are no longer sent")
  }

  // Pair screen v2.2 (2026-11-19, PAIR-SCREEN-SPEC §9): Forgot names a part, as Near Miss does.
  func testAForgotCarriesItsPartAndAKeptReflectionRepeatsIt() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "あ", accepted: "ぶっそう")
    capture.recordAnnotation(attemptId: attempt.attemptId, subject: kanji(), chosen: [],
                             offered: [], candidateSource: "none", collapsed: false,
                             category: "drew_a_blank", note: nil, weakPart: [4], now: t0)
    let annotation = try XCTUnwrap(rowsOfKind("annotation").first)
    XCTAssertEqual(annotation["route"] as? [String], ["drew_a_blank"])
    XCTAssertEqual(annotation["weak_part"] as? [Int], [4])
    XCTAssertEqual(annotation["chosen"] as? [Int], [], "a Forgot names no item")

    let annotated = try XCTUnwrap(capture.reviewedAttempts.last)
    let account = try XCTUnwrap(annotated.annotation)
    XCTAssertEqual(account.weakPart, [4])
    capture.recordReflection(annotated, route: account.route, chosen: account.chosen, note: nil,
                             systemLabel: nil, verdict: nil, labelText: nil,
                             weakPart: account.weakPart, chosenVia: account.chosenVia,
                             reviewAnswer: "kept", now: t0)
    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["route"] as? [String], ["drew_a_blank"])
    XCTAssertEqual(row["weak_part"] as? [Int], [4])
    XCTAssertEqual(row["chosen"] as? [Int], [])
  }

  func testYesToTheLabelRecordsItAsTheAccountWithTheItemItNames() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "たば", accepted: "は")
    capture.recordReflection(attempt, route: ["as_labelled"], chosen: [21140], note: nil,
                             systemLabel: attempt.systemLabel, verdict: "agree",
                             labelText: "Same reading as 束", chosenVia: ["label"], now: t0)
    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["route"] as? [String], ["as_labelled"])
    XCTAssertEqual(row["chosen"] as? [Int], [21140])
    XCTAssertEqual(row["chosen_via"] as? [String], ["label"])
    XCTAssertEqual(row["label_verdict"] as? String, "agree")
    XCTAssertEqual(row["labels_shown"] as? Bool, true, "every Yes is anchored")
    XCTAssertNil(row["review_answer"], "no in-review account")
  }

  func testAnAccountAfterNoRecordsThePartTheTwinAndTheTiles() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "たば", accepted: "は")
    let tiles = [
      PairTile(candidate: Candidate(subjectId: 21140, sources: [.readingExact]), twinId: 22240),
      PairTile(candidate: Candidate(subjectId: 21020, sources: [.visuallySimilar]), twinId: nil),
    ]
    let screen = CaptureSession.TileScreen(candidateSource: CandidateProvider.pairSourceTag,
                                           tiles: tiles)
    capture.recordReflection(attempt, route: ["another_character"], chosen: [21140], note: nil,
                             systemLabel: attempt.systemLabel, verdict: "disagree",
                             labelText: "Same reading as 束", tiles: screen, searched: false,
                             now: t0)
    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["candidate_source"] as? String, "rung1_local_v9")
    XCTAssertEqual(row["chosen_via"] as? [String], ["offered"])
    XCTAssertEqual(row["chosen_twins"] as? [Int], [22240])
    XCTAssertEqual(row["chosen_positions"] as? [Int], [0])
    XCTAssertEqual(row["label_verdict"] as? String, "disagree")
    // A pick that was not a twin tile records no twins.
    capture.recordReflection(attempt, route: ["another_character"], chosen: [21020], note: nil,
                             systemLabel: nil, verdict: nil, tiles: screen, searched: false,
                             now: t0)
    XCTAssertNil(try rowsOfKind("reflection")[1]["chosen_twins"])
  }

  func testAPrefilledPartAnchorsAndAnAskedOneSaysSo() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "ゆやけ", accepted: "ゆうやけ")
    capture.recordReflection(attempt, route: ["typo"], chosen: [], note: nil, systemLabel: nil,
                             verdict: nil, labelsShown: true, reviewAnswer: "changed",
                             part: "夕", partSource: "prefilled", now: t0)
    capture.recordReflection(attempt, route: ["near_miss"], chosen: [], note: nil,
                             systemLabel: nil, verdict: nil, weakPart: [], part: "whole",
                             partSource: "asked", now: t0)
    capture.recordReflection(attempt, route: ["typo"], chosen: [], note: nil, systemLabel: nil,
                             verdict: nil, partSource: "asked", now: t0)
    let rows = try rowsOfKind("reflection")
    XCTAssertEqual(rows[0]["labels_shown"] as? Bool, true, "a pre-filled part is an opinion too")
    XCTAssertNil(rows[0]["label_source"], "but no label was on screen")
    XCTAssertEqual(rows[0]["part"] as? String, "夕")
    XCTAssertEqual(rows[0]["part_source"] as? String, "prefilled")
    XCTAssertEqual(rows[0]["review_answer"] as? String, "changed")
    XCTAssertEqual(rows[1]["part"] as? String, "whole")
    XCTAssertEqual(rows[1]["part_source"] as? String, "asked")
    XCTAssertEqual(rows[1]["labels_shown"] as? Bool, false)
    XCTAssertEqual(rows[1]["weak_part"] as? [Int], [])
    XCTAssertNil(rows[2]["part_source"], "no source without a part")
  }

  // MARK: - Pair screen v2.1 (2026-11-18): the label's chips, a No kept, the pre-fill kept

  func testTheLabelsChipsSetItsVerdictBesideTheReviewAnswer() {
    var answers = CaptureSession.PairAnswers(asked: .inReview, labelUnderInReview: true)
    XCTAssertEqual(answers.onAccount().verdict, nil, "no chip, no verdict")
    answers.tapChip("disagree")
    XCTAssertEqual(answers.onAccount(),
                   .init(reviewAnswer: "kept", verdict: "disagree", part: nil, partSource: nil,
                         partPrefilled: nil), "Still right? stays about the account")
    answers.tapChip("disagree")
    XCTAssertNil(answers.labelChip, "tapping the chosen chip again clears it")
    answers.tapChip("agree")
    answers.answeredNo = true
    XCTAssertEqual(answers.onAccount().reviewAnswer, "changed")
    XCTAssertEqual(answers.onAccount().verdict, "agree", "a chip survives a No to the account")

    var noLabel = CaptureSession.PairAnswers(asked: .inReview, labelUnderInReview: false)
    noLabel.tapChip("agree")
    XCTAssertNil(noLabel.labelChip, "no label, no chips")
    var labelOnly = CaptureSession.PairAnswers(asked: .label, labelUnderInReview: true)
    labelOnly.tapChip("disagree")
    XCTAssertNil(labelOnly.labelChip, "the label's own question is its verdict")
    XCTAssertEqual(labelOnly.onAccount().verdict, "agree")
  }

  func testLeavingAfterANoStillSaysIt() {
    var inReview = CaptureSession.PairAnswers(asked: .inReview, labelUnderInReview: true)
    XCTAssertNil(inReview.onLeaving(), "nothing said, nothing recorded")
    inReview.answeredNo = true
    XCTAssertEqual(inReview.onLeaving(),
                   .init(reviewAnswer: "changed", verdict: nil, part: nil, partSource: nil,
                         partPrefilled: nil))

    var label = CaptureSession.PairAnswers(asked: .label, labelUnderInReview: false)
    XCTAssertNil(label.onLeaving())
    label.answeredNo = true
    XCTAssertEqual(label.onLeaving()?.verdict, "disagree")
    XCTAssertNil(label.onLeaving()?.reviewAnswer)

    var chipOnly = CaptureSession.PairAnswers(asked: .inReview, labelUnderInReview: true)
    chipOnly.tapChip("agree")
    XCTAssertEqual(chipOnly.onLeaving(),
                   .init(reviewAnswer: nil, verdict: "agree", part: nil, partSource: nil,
                         partPrefilled: nil), "a chip alone, with \"Still right?\" unanswered")

    var none = CaptureSession.PairAnswers(asked: .none, labelUnderInReview: false)
    none.part = "whole"
    none.partSource = "asked"
    XCTAssertNil(none.onLeaving(), "no question was asked, so there is no No to keep")
  }

  func testThePrefilledKanjiIsKeptWhenChangedAndAPrefillLeftStandingIsNotTheLearnersWord() {
    var answers = CaptureSession.PairAnswers(asked: .label, labelUnderInReview: false)
    answers.answeredNo = true
    answers.part = "夕"
    answers.partSource = "prefilled"
    answers.prefilledShown = "夕"
    XCTAssertEqual(answers.onAccount(),
                   .init(reviewAnswer: nil, verdict: "disagree", part: "夕",
                         partSource: "prefilled", partPrefilled: "夕"))
    XCTAssertEqual(answers.onLeaving(),
                   .init(reviewAnswer: nil, verdict: "disagree", part: nil, partSource: nil,
                         partPrefilled: "夕"))
    // Change: 焼 asked. The pre-fill is still recorded, so the split can be checked against him.
    answers.part = "焼"
    answers.partSource = "asked"
    XCTAssertEqual(answers.onAccount().part, "焼")
    XCTAssertEqual(answers.onAccount().partPrefilled, "夕")
    XCTAssertEqual(answers.onLeaving()?.part, "焼")
    XCTAssertEqual(answers.onLeaving()?.partSource, "asked")
  }

  func testANoLeftWithoutAnAccountIsAReflectionWithAnEmptyRoute() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "ゆやけ", accepted: "ゆうやけ")
    capture.recordReflection(attempt, route: [], chosen: [], note: nil,
                             systemLabel: attempt.systemLabel, verdict: "disagree",
                             labelText: "Vowel shortened", reviewAnswer: "changed",
                             partPrefilled: "夕", now: t0)
    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["route"] as? [String], [])
    XCTAssertEqual(row["chosen"] as? [Int], [])
    XCTAssertEqual(row["review_answer"] as? String, "changed")
    XCTAssertEqual(row["label_verdict"] as? String, "disagree")
    XCTAssertEqual(row["part_prefilled"] as? String, "夕")
    XCTAssertNil(row["part"])
    XCTAssertNil(row["candidate_source"], "no tiles on a No left without an account")
    XCTAssertEqual(row["labels_shown"] as? Bool, true)
  }

  func testWithCaptureOffThePostReviewPassWritesNothing() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "とおさん")
    CaptureSettings.enabled = false
    capture.recordObservation(scale: 3, now: t0)
    capture.recordReflection(attempt, route: ["typo"], chosen: [], note: nil, systemLabel: nil,
                             verdict: nil, now: t0)
    XCTAssertEqual(try rowsOfKind("observation").count + rowsOfKind("reflection").count, 0)
  }

  func testTheDevicesLabelIsTheDiffAgainstTheNearestAcceptedReading() throws {
    let capture = session()
    let label = try XCTUnwrap(wrongReading(capture, typed: "とざん").systemLabel)
    XCTAssertEqual(label.against, "とうさん")
    XCTAssertTrue(label.near)
    XCTAssertEqual(label.summary, "う dropped: vowel length · さ→ざ: voicing")

    let far = try XCTUnwrap(wrongReading(capture, typed: "たば", accepted: "は").systemLabel)
    XCTAssertEqual(far.summary, "not close to は")
  }

  func testMeaningsHaveNoDeviceLabelYet() throws {
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    capture.recordSubmitted(rawText: "end", normalizedText: "end", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    XCTAssertNil(try XCTUnwrap(capture.reviewedAttempts.first).systemLabel)
  }

  func testTheLabelSwitchIsRecordedAtSessionStartAndOnChange() throws {
    let saved = CaptureSettings.showSystemLabels
    defer { CaptureSettings.showSystemLabels = saved }
    CaptureSettings.showSystemLabels = false
    let capture = session()
    capture.taskPresented(item: item(kanji()), taskType: .reading, now: t0)
    CaptureSettings.setShowSystemLabels(true, store: store)

    let states = try rowsOfKind("capture-state")
    XCTAssertEqual(states.map { $0["show_system_labels"] as? Bool }, [false, true])
    XCTAssertEqual(states.map { $0["trigger"] as? String }, ["session_start", "changed"])
    XCTAssertTrue(CaptureSettings.showSystemLabels)
  }

  // MARK: - Labels on the summary (2026-09-24)

  func testAReadingsLabelIsAFewWords() throws {
    let capture = session()
    let longer = try wrongReading(capture, typed: "ちょうどう", accepted: "ちょうど")
    XCTAssertEqual(ShownLabel.make(for: longer, asked: kanji(), provider: nil)?.text,
                   "Vowel extension (+う)")
    let shorter = try wrongReading(capture, typed: "とさん")
    XCTAssertEqual(ShownLabel.make(for: shorter, asked: kanji(), provider: nil)?.text,
                   "Vowel shortened (−う)")
    let vowel = try wrongReading(capture, typed: "げんえん", accepted: "がんえん")
    XCTAssertEqual(ShownLabel.make(for: vowel, asked: kanji(), provider: nil)?.text,
                   "Different vowel (が → げ)", "a vowel changed, not lengthened")
    let far = try wrongReading(capture, typed: "やま")
    let label = try XCTUnwrap(ShownLabel.make(for: far, asked: kanji(), provider: nil))
    XCTAssertEqual(label.text, "Different reading")
    XCTAssertEqual(label.kana, far.systemLabel, "the kana diff is kept for the sink's check")
  }

  func testAGiveUpHasNoLabel() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "あ")
    XCTAssertNil(ShownLabel.make(for: attempt, asked: kanji(), provider: nil))
  }

  func testAWordGivenItsKanjisMeaningIsLabelledSo() throws {
    // 資本 answered "resources", 資's meaning.
    func subject(_ id: Int64, _ japanese: String, _ meaning: String,
                 kanji isKanji: Bool) -> TKMSubject {
      var s = TKMSubject()
      s.id = id
      s.japanese = japanese
      if isKanji { s.kanji = TKMKanji() } else { s.vocabulary = TKMVocabulary() }
      var m = TKMMeaning()
      m.meaning = meaning
      m.type = .primary
      s.meanings = [m]
      return s
    }
    let shi = subject(21450, "資", "Resources", kanji: true)
    let shihon = subject(23170, "資本", "Capital", kanji: false)
    let provider = CandidateProvider(subjects: [shi, shihon])
    let attempt = CaptureSession.ReviewedAttempt(attemptId: UUID(), encounterId: "e",
                                                 subjectId: 23170, axis: .meaning,
                                                 submittedText: "resources",
                                                 rawText: "resources",
                                                 accepted: AcceptedAnswersSnapshot(),
                                                 annotation: nil)
    XCTAssertEqual(ShownLabel.make(for: attempt, asked: shihon, provider: provider)?.text,
                   "Kanji's meaning (資)")
  }

  func testOneAttemptInFiveIsLeftUnlabelledAndAlwaysTheSameOne() {
    let ids = (0 ..< 2000).map { _ in UUID() }
    let unlabelled = ids.filter(ShownLabel.isInUnlabelledSample).count
    XCTAssertEqual(Double(unlabelled) / 2000, 0.2, accuracy: 0.04)
    XCTAssertEqual(ids.map(ShownLabel.isInUnlabelledSample),
                   ids.map(ShownLabel.isInUnlabelledSample))
  }

  func testMarkingCorrectFlagsTheAttemptForTheSummary() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "ちょうどう", accepted: "ちょうど")
    XCTAssertFalse(attempt.overridden)
    capture.recordOverride(how: "mark_correct", subject: kanji(), now: t0)
    XCTAssertEqual(capture.reviewedAttempts.last?.overridden, true)
  }

  func testAForgivenTypoIsFlaggedAndNamesTheForgivenAttempt() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "ちょうどう", accepted: "ちょうど")
    capture.recordOverride(how: "typo_retyped", subject: kanji(), attemptId: attempt.attemptId,
                           now: t0)
    XCTAssertEqual(capture.reviewedAttempts.last?.forgiven, true)
    XCTAssertEqual(capture.reviewedAttempts.last?.overridden, false, "not the marked-correct case")
    let row = try XCTUnwrap(rows().last { $0["kind"] as? String == "override" })
    XCTAssertEqual(row["how"] as? String, "typo_retyped")
    XCTAssertEqual(row["attempt_id"] as? String, attempt.attemptId.captureString)
  }

  func testAReflectionWithALabelRecordsItsWords() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "ちょうどう", accepted: "ちょうど")
    let shown = try XCTUnwrap(ShownLabel.make(for: attempt, asked: kanji(), provider: nil))
    capture.recordReflection(attempt, route: [], chosen: [], note: nil, systemLabel: shown.kana,
                             verdict: "agree", labelText: shown.text, now: t0)
    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["labels_shown"] as? Bool, true)
    XCTAssertEqual(row["label_text"] as? String, "Vowel extension (+う)")
    XCTAssertEqual(row["label_source"] as? String, "device")
    XCTAssertEqual(row["label_verdict"] as? String, "agree")
    XCTAssertNotNil(row["system_label"])
  }

  func testAMeaningLabelIsRecordedAsShownWithoutAKanaDiff() throws {
    let capture = session()
    let attempt = try wrongReading(capture, typed: "とおさん")
    capture.recordReflection(attempt, route: [], chosen: [], note: nil, systemLabel: nil,
                             verdict: "disagree", labelText: "Same English as 域", now: t0)
    let row = try XCTUnwrap(rowsOfKind("reflection").first)
    XCTAssertEqual(row["labels_shown"] as? Bool, true)
    XCTAssertEqual(row["label_verdict"] as? String, "disagree")
    XCTAssertNil(row["system_label"])
  }

  // MARK: - Learnt, as the lists see it (2026-09-25)

  func testEverySubjectPresentedThisSessionCountsAsLearnt() {
    // The local cache deletes an answered item's assignment until the next sync; the session
    // remembers what it presented, so 復習 stays offerable right after it was answered.
    let capture = session()
    let subject = kanji()
    capture.taskPresented(item: item(subject), taskType: .meaning, now: t0)
    XCTAssertTrue(capture.presentedSubjectIds.contains(subject.id))
  }

  func testAnAnswerNamesItsSubjectForTheSink() throws {
    let capture = session()
    var subject = kanji()
    subject.level = 22
    capture.taskPresented(item: item(subject), taskType: .reading, now: t0)
    capture.recordSubmitted(rawText: "x", normalizedText: "x", result: .Incorrect,
                            subject: subject, studyMaterials: nil, now: t0)
    let ref = try XCTUnwrap(answers().first?["subject_ref"] as? [String: Any])
    XCTAssertEqual(ref["characters"] as? String, subject.japanese)
    XCTAssertEqual(ref["type"] as? String, "kanji")
    XCTAssertEqual(ref["level"] as? Int, 22)
  }
}
