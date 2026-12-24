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

class PracticeSessionTest: XCTestCase {
  private let index = PracticeWorld.index()
  private var directory: URL!
  private var store: CaptureStore!
  private var savedCaptureEnabled = true
  private let t0 = Date(timeIntervalSince1970: 1_796_000_000)

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("practice-session-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
    savedCaptureEnabled = CaptureSettings.enabled
    CaptureSettings.enabled = true
  }

  override func tearDownWithError() throws {
    CaptureSettings.enabled = savedCaptureEnabled
    try? FileManager.default.removeItem(at: directory)
  }

  private func runner(_ subjectId: Int64, sides: [TaskType], steps: [PracticeQuestionType],
                      planId: String? = nil) -> PracticeRunner {
    var rng = PracticeRandom(seed: 3)
    return PracticeRunner(plan: PracticePlan(planId: planId, subjectId: subjectId,
                                             failedSides: sides, steps: steps)) {
      self.index.question($0, for: subjectId, using: &rng)
    }
  }

  private func rows() throws -> [[String: Any]] {
    let url = directory.appendingPathComponent("all.jsonl")
    _ = try store.writeEverything(to: url)
    return try String(contentsOf: url, encoding: .utf8).split(separator: "\n").map {
      try XCTUnwrap(JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any])
    }
  }

  // MARK: - The axis is never crossed

  func testAReadingFailureIsWorkedOnlyWithReadingTypes() {
    let r = runner(202, sides: [.reading], steps: [.whichKanjiMeans, .whichWordReads,
                                                   .missingKanji, .composition])
    XCTAssertEqual(r.steps.map { $0.type }, [.whichWordReads, .typedRecall])
    XCTAssertEqual(r.steps.last, .typed(.reading))
    XCTAssertEqual(r.refused, [.whichKanjiMeans, .missingKanji, .composition])
  }

  func testAMeaningFailureIsWorkedOnlyWithMeaningTypesAndCompositionJoinsIt() {
    let r = runner(100, sides: [.meaning], steps: [.whichWordReads, .whichKanjiMeans,
                                                   .composition])
    XCTAssertEqual(r.steps.map { $0.type }, [.whichKanjiMeans, .composition, .typedRecall])
    XCTAssertEqual(r.refused, [.whichWordReads])
    for step in r.steps {
      if case let .chosen(q) = step { XCTAssertEqual(q.type.side, .meaning) }
    }
  }

  func testBothSidesRunBothSetsThenRecallEachSideLast() {
    let r = runner(200, sides: [.meaning, .reading], steps: [.missingKanji, .whichWordReads])
    XCTAssertEqual(r.steps.map { $0.type },
                   [.missingKanji, .whichWordReads, .typedRecall, .typedRecall])
    XCTAssertEqual(Array(r.steps.suffix(2)), [.typed(.meaning), .typed(.reading)])
  }

  func testATypeTheItemCannotHaveIsSkippedAndSaid() {
    let r = runner(100, sides: [.meaning], steps: [.missingKanji])
    XCTAssertEqual(r.steps, [.typed(.meaning)])
    XCTAssertEqual(r.unavailable, [.missingKanji])
    XCTAssertEqual(r.refused, [])
  }

  func testTypedRecallInThePlanIsTheRunnersToPlace() {
    let r = runner(100, sides: [.meaning], steps: [.typedRecall, .whichKanjiMeans])
    XCTAssertEqual(r.steps.map { $0.type }, [.whichKanjiMeans, .typedRecall])
  }

  // MARK: - Only typed recall counts

  func testAWrongPickStillLetsTheSessionFinishOnTheTypedRecall() throws {
    let r = runner(100, sides: [.meaning], steps: [.whichKanjiMeans])
    guard case let .chosen(q)? = r.current?.step else { return XCTFail("a chosen step first") }
    let wrong = try XCTUnwrap(q.options.first { $0.rule != .answer }).subjectId
    XCTAssertFalse(r.answerChosen([wrong]))
    XCTAssertEqual(r.current?.step, .typed(.meaning), "a chosen step is asked once")
    XCTAssertFalse(r.outcome.done)
    r.answerTyped(correct: true, marked: true)
    XCTAssertTrue(r.isFinished)
    XCTAssertEqual(r.outcome, PracticeOutcome(steps: [.whichKanjiMeans, .typedRecall],
                                              attempts: [.meaning: 1], escalated: false,
                                              done: true, chosenMissed: true),
                   "the wrong pick is kept for the ring's amber")
  }

  func testARightPickCountsForNothingWithoutTheRecall() throws {
    let r = runner(100, sides: [.meaning], steps: [.whichKanjiMeans])
    XCTAssertTrue(r.answerChosen([100]))
    XCTAssertFalse(r.outcome.done)
    r.answerTyped(correct: false, marked: true)
    XCTAssertFalse(r.isFinished, "a missed recall comes back")
    XCTAssertEqual(r.current?.step, .typed(.meaning))
    XCTAssertFalse(r.outcome.done)
    XCTAssertEqual(r.outcome.attempts, [.meaning: 1])
  }

  func testAMissedRecallComesBackAfterTheOtherSideUntilRight() {
    let r = runner(200, sides: [.meaning, .reading], steps: [])
    XCTAssertEqual(r.current?.number, 1)
    r.answerTyped(correct: false, marked: true) // meaning, missed
    XCTAssertEqual(r.current?.step, .typed(.reading))
    XCTAssertEqual(r.current?.number, 2)
    r.answerTyped(correct: true, marked: true) // reading
    XCTAssertEqual(r.current?.step, .typed(.meaning))
    XCTAssertEqual(r.current?.number, 1, "asked again under its own number")
    XCTAssertEqual(r.currentAttemptIndex, 1)
    r.answerTyped(correct: false, marked: true)
    r.answerTyped(correct: true, marked: true)
    XCTAssertTrue(r.isFinished)
    XCTAssertEqual(r.outcome.attempts, [.meaning: 3, .reading: 1])
    XCTAssertTrue(r.outcome.done)
    XCTAssertFalse(r.outcome.escalated)
  }

  func testAShakeIsNoAttemptAndKeepsTheRecallOnScreen() {
    let r = runner(100, sides: [.reading], steps: [])
    r.answerTyped(correct: false, marked: false)
    XCTAssertEqual(r.current?.step, .typed(.reading))
    XCTAssertEqual(r.outcome.attempts, [:])
    XCTAssertEqual(r.currentAttemptIndex, 1, "the shake is still a go")
    r.answerTyped(correct: true, marked: true)
    XCTAssertEqual(r.outcome.attempts, [.reading: 1])
    XCTAssertTrue(r.outcome.done)
  }

  func testMoreThanThreeAttemptsAtASideEscalates() {
    let r = runner(100, sides: [.meaning], steps: [])
    for _ in 0 ..< 3 { r.answerTyped(correct: false, marked: true) }
    r.answerTyped(correct: true, marked: true)
    XCTAssertEqual(r.outcome.attempts, [.meaning: 4])
    XCTAssertTrue(r.outcome.escalated)
  }

  func testAnAbandonedSessionIsNotDone() {
    let r = runner(100, sides: [.meaning, .reading], steps: [])
    r.answerTyped(correct: true, marked: true)
    XCTAssertFalse(r.isFinished)
    XCTAssertFalse(r.outcome.done)
  }

  // MARK: - What is recorded

  func testAChosenAnswerIsAPracticeTrialWithTheS1Keys() throws {
    let r = runner(100, sides: [.meaning], steps: [.whichKanjiMeans], planId: "plan-1")
    guard case let .chosen(q)? = r.current?.step else { return XCTFail("a chosen step first") }
    let recorder = PracticeRecorder(store: store)
    let item = try XCTUnwrap(index.subject(100))
    let wrong = try XCTUnwrap(q.options.first { $0.rule == .lookAlike }).subjectId
    recorder.record(recorder.chosenTrial(q, step: 1, attemptIndex: 0, picked: [wrong],
                                         planId: "plan-1", item: item, assignment: nil,
                                         presentedAt: t0, pickedAt: t0.addingTimeInterval(2),
                                         subject: index.subject), at: t0.addingTimeInterval(2))
    let row = try XCTUnwrap(rows().first)
    XCTAssertEqual(row["kind"] as? String, "trial")
    XCTAssertEqual(row["context"] as? String, "practice")
    XCTAssertEqual(row["practice_session"] as? Bool, true)
    XCTAssertEqual(row["marked"] as? Bool, false, "nothing reaches WaniKani")
    XCTAssertEqual(row["is_correct"] as? Bool, false)
    XCTAssertEqual(row["correct"] as? Bool, false)
    XCTAssertEqual(row["question_type"] as? String, "which_kanji_means")
    XCTAssertEqual(row["step"] as? Int, 1)
    XCTAssertEqual(row["picked"] as? [Int], [Int(wrong)])
    XCTAssertEqual(row["plan_id"] as? String, "plan-1")
    XCTAssertEqual(row["floor"] as? Double, 0.25)
    XCTAssertEqual(row["link"] as? String, "meaning")
    XCTAssertEqual(row["direction"] as? String, "to-form")
    XCTAssertEqual(row["mode"] as? String, "chosen")
    XCTAssertEqual(row["submitted_text"] as? String, "堤")
    let rule = try XCTUnwrap(row["distractor_rule"] as? [String: Any])
    XCTAssertEqual(rule["name"] as? String, "which_kanji_means_v1")
    XCTAssertEqual(rule["padded"] as? Int, q.padded)
    let options = try XCTUnwrap(row["options"] as? [[String: Any]])
    XCTAssertEqual(options.map { $0["subject_id"] as? Int }, q.options.map { Int($0.subjectId) })
    XCTAssertEqual(options.map { $0["rule"] as? String }, q.options.map { $0.rule.rawValue })
    XCTAssertEqual((row["cue"] as? [String: Any])?["facet"] as? String, "meaning")
    XCTAssertEqual((row["target"] as? [String: Any])?["facet"] as? String, "form")
    try assertTrialContract(row)
  }

  func testATypedRecallIsAnAnswerInPracticeWithNullOptionsAndNoPlan() throws {
    let recorder = PracticeRecorder(store: store)
    let item = try XCTUnwrap(index.subject(100))
    recorder.record(recorder.typedTrial(side: .reading, step: 2, attemptIndex: 1, item: item,
                                        studyMaterials: nil, rawText: "てい",
                                        normalizedText: "てい",
                                        verdict: ("precise", true, true), planId: nil,
                                        assignment: nil, presentedAt: t0, firstInputAt: t0,
                                        editTrail: [EditTrailEntry(ms: 0, text: "てい")]),
                    at: t0.addingTimeInterval(3))
    let row = try XCTUnwrap(rows().first)
    XCTAssertEqual(row["question_type"] as? String, "typed_recall")
    XCTAssertEqual(row["step"] as? Int, 2)
    XCTAssertEqual(row["attempt_index"] as? Int, 1)
    for key in ["options", "picked", "distractor_rule", "floor", "plan_id"] {
      XCTAssertTrue(row.keys.contains(key), "\(key) is written")
      XCTAssertTrue(row[key] is NSNull, "\(key) is null")
    }
    XCTAssertEqual(row["link"] as? String, "reading")
    XCTAssertEqual(row["direction"] as? String, "from-form")
    XCTAssertEqual(row["mode"] as? String, "typed")
    XCTAssertEqual(row["context"] as? String, "practice")
    XCTAssertEqual(row["axis"] as? String, "reading")
    try assertTrialContract(row)
  }

  func testCompositionIsRecordedAsConstruction() throws {
    var rng = PracticeRandom(seed: 1)
    let q = try XCTUnwrap(index.question(.composition, for: 102, using: &rng))
    let recorder = PracticeRecorder(store: store)
    try recorder.record(recorder.chosenTrial(q, step: 1, attemptIndex: 0, picked: [4, 3],
                                             planId: nil, item: XCTUnwrap(index.subject(102)),
                                             assignment: nil, presentedAt: t0, pickedAt: t0,
                                             subject: index.subject), at: t0)
    let row = try XCTUnwrap(rows().first)
    XCTAssertEqual(row["link"] as? String, "construction")
    XCTAssertEqual(row["mode"] as? String, "assembled")
    XCTAssertEqual(row["axis"] as? String, "meaning", "the side it serves")
    XCTAssertEqual(row["correct"] as? Bool, true)
    XCTAssertEqual(row["picked"] as? [Int], [4, 3])
    XCTAssertEqual(row["submitted_text"] as? String, "頁 是")
    try assertTrialContract(row)
  }

  func testARadicalWithNoCharacterIsNamed() {
    XCTAssertEqual(PracticeRecorder.text([7, 6], index.subject), "[Pillar] 口")
  }

  func testNothingIsRecordedWithCaptureOff() throws {
    CaptureSettings.enabled = false
    let recorder = PracticeRecorder(store: store)
    let item = try XCTUnwrap(index.subject(100))
    XCTAssertNil(recorder.record(recorder.typedTrial(side: .meaning, step: 1, attemptIndex: 0,
                                                     item: item, studyMaterials: nil,
                                                     rawText: "x", normalizedText: "x",
                                                     verdict: ("incorrect", false, true),
                                                     planId: nil, assignment: nil,
                                                     presentedAt: t0, firstInputAt: nil,
                                                     editTrail: [])))
    XCTAssertEqual(try rows().count, 0)
  }

  /// The trial contract's enums (practice-sink trial-contract.json, the fork's copy).
  private func assertTrialContract(_ row: [String: Any], file: StaticString = #filePath,
                                   line: UInt = #line) throws {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Fixtures/trial-contract.json")
    let contract = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf: url))
      as? [String: Any])
    let enums = try XCTUnwrap(contract["enums"] as? [String: [String]])
    for key in ["link", "direction", "mode"] {
      XCTAssertTrue(enums[key]!.contains(row[key] as? String ?? ""), "\(key): \(row[key] ?? "")",
                    file: file, line: line)
    }
    XCTAssertEqual(row["trial_v"] as? Int, 1, file: file, line: line)
  }
}
