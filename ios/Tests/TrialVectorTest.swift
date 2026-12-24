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

import XCTest

// FORK-ONLY. The fork's `trial` lines against the sink's hand-written golden vectors
// (japanese-apps docs/MIGRATION-PLAN.md section 2.1, and the gate of steps S0 and S2: "vectors
// pass in the sink, the fork and Sumi"). Each `answer` vector's legacy line is rebuilt as the
// fork's own `AnswerPayload` and written by the fork's own encoder (`CaptureJSON.line`, which
// `CaptureStore.append` calls with a fresh id); the line must equal the vector's expected
// conversion without `from_legacy`, which only a converted line carries. Compared as parsed
// JSON: key order is not part of the contract. The fixtures are byte-identical copies of the
// sink's (Fixtures/TRIAL-VECTORS.md).
class TrialVectorTest: XCTestCase {
  private static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .appendingPathComponent("Fixtures", isDirectory: true)

  /// Answer vectors the fork cannot write, and why. Asserted exactly, so a new vector is either
  /// written or explained here.
  private static let notWritable = [
    "answer that names no subject, axis or time":
      "AnswerPayload requires subject_id, axis and presented_at: every answer the fork writes " +
      "has a question on screen. Such a line exists only in the sink's history, for S3 to convert",
  ]

  /// Explicit nulls in a vector's legacy line that the fork writes by omitting the key, as it does
  /// every optional (CapturePayloads.swift: "an absent key means not applicable"). A stage-0
  /// assignment has no `started_at`. Producer fields only; no common field is affected. Asserted
  /// exactly, so the allowance cannot widen unnoticed.
  private static let omittedNulls: [String: [String]] = [
    "answer lesson_quiz": ["assignment.started_at"],
    "answer lesson_quiz:retry": ["assignment.started_at"],
    "answer lesson_quiz:primed": ["assignment.started_at"],
  ]

  private struct Vector {
    let name: String
    let legacy: [String: Any]
    let expected: [String: Any]
  }

  private static func json(_ file: String) throws -> [String: Any] {
    let data = try Data(contentsOf: fixtures.appendingPathComponent(file))
    return try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
  }

  private func answerVectors() throws -> [Vector] {
    let cases = try XCTUnwrap(Self.json("trial-vectors.json")["cases"] as? [[String: Any]])
    return try cases.compactMap { c in
      let text = try XCTUnwrap(c["legacy_line"] as? String)
      let legacy = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(text.utf8))
        as? [String: Any])
      guard legacy["kind"] as? String == "answer" else { return nil }
      return try Vector(name: XCTUnwrap(c["name"] as? String), legacy: legacy,
                        expected: XCTUnwrap(c["expected"] as? [String: Any]))
    }
  }

  // MARK: - Rebuilding an answer as the fork holds it

  private static let iso: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    return f
  }()

  private func date(_ value: Any?) throws -> Date? {
    guard let text = value as? String else { return nil }
    return try XCTUnwrap(Self.iso.date(from: text), text)
  }

  /// The legacy line's fields as the fork's own payload. Every key must be one the fork knows, so
  /// nothing in a vector is silently left out.
  private func answerPayload(_ l: [String: Any]) throws -> AnswerPayload {
    let known: Set = ["v", "id", "ts", "device", "producer", "kind", "subject_id", "axis",
                      "submitted_text", "raw_text", "checker_result", "is_correct", "marked",
                      "accepted_answers_snapshot", "encounter_id", "session_id", "context",
                      "practice_session", "attempt_index", "presented_at", "first_input_at",
                      "edit_trail", "edit_trail_truncated", "anki_combined", "skipped_via",
                      "subject_ref", "assignment"]
    XCTAssertEqual(Set(l.keys).subtracting(known), [], "a field the fork does not write")
    XCTAssertNil(l["subject_ref"], "no vector carries one; rebuild it here if one does")

    let s = l["accepted_answers_snapshot"] as? [String: [String]]
    let snapshot = s.map {
      AcceptedAnswersSnapshot(primary: $0["primary"], alternate: $0["alternate"],
                              meanings: $0["meanings"], synonyms: $0["synonyms"],
                              blacklist: $0["blacklist"])
    }
    var assignment: AssignmentSnapshot?
    if let a = l["assignment"] as? [String: Any] {
      assignment = try AssignmentSnapshot(srsStage: a["srs_stage"] as? Int,
                                          level: a["level"] as? Int,
                                          availableAt: date(a["available_at"]),
                                          startedAt: date(a["started_at"]),
                                          passedAt: date(a["passed_at"]),
                                          burnedAt: date(a["burned_at"]))
    }
    let trail = try XCTUnwrap(l["edit_trail"] as? [[String: Any]]).map {
      try EditTrailEntry(ms: XCTUnwrap($0["ms"] as? Int),
                         text: XCTUnwrap($0["text"] as? String))
    }
    return try AnswerPayload(subjectId: Int64(XCTUnwrap(l["subject_id"] as? Int)),
                             axis: XCTUnwrap(l["axis"] as? String),
                             submittedText: XCTUnwrap(l["submitted_text"] as? String),
                             rawText: XCTUnwrap(l["raw_text"] as? String),
                             checkerResult: l["checker_result"] as? String,
                             isCorrect: l["is_correct"] as? Bool,
                             marked: XCTUnwrap(l["marked"] as? Bool),
                             acceptedAnswersSnapshot: snapshot,
                             encounterId: XCTUnwrap(l["encounter_id"] as? String),
                             sessionId: XCTUnwrap(l["session_id"] as? String),
                             context: XCTUnwrap(l["context"] as? String),
                             practiceSession: XCTUnwrap(l["practice_session"] as? Bool),
                             attemptIndex: XCTUnwrap(l["attempt_index"] as? Int),
                             presentedAt: XCTUnwrap(date(l["presented_at"])),
                             firstInputAt: date(l["first_input_at"]),
                             editTrail: trail,
                             editTrailTruncated: l["edit_trail_truncated"] as? Bool,
                             ankiCombined: l["anki_combined"] as? Bool,
                             skippedVia: l["skipped_via"] as? String,
                             assignment: assignment)
  }

  /// The trial line the fork writes for this answer, under the legacy line's own envelope.
  private func trialLine(_ l: [String: Any]) throws -> [String: Any] {
    let id = try XCTUnwrap(UUID(uuidString: XCTUnwrap(l["id"] as? String)))
    let envelope = try CaptureEnvelope(id: id, ts: XCTUnwrap(date(l["ts"])),
                                       device: XCTUnwrap(l["device"] as? String))
    let line = try CaptureJSON.line(TrialPayload(answerPayload(l)), envelope: envelope)
    return try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
  }

  /// Dotted paths to every explicit null inside the legacy line's producer fields.
  private func nullPaths(_ object: [String: Any], prefix: String = "") -> [String] {
    object.flatMap { key, value -> [String] in
      if value is NSNull { return [prefix + key] }
      guard let nested = value as? [String: Any] else { return [] }
      return nullPaths(nested, prefix: prefix + key + ".")
    }.sorted()
  }

  private func removing(_ path: String, from object: [String: Any]) -> [String: Any] {
    var out = object
    let parts = path.split(separator: ".", maxSplits: 1).map(String.init)
    if parts.count == 1 {
      out.removeValue(forKey: parts[0])
    } else if let nested = out[parts[0]] as? [String: Any] {
      out[parts[0]] = removing(parts[1], from: nested)
    }
    return out
  }

  private func pretty(_ object: Any) -> String {
    guard let data = try? JSONSerialization.data(withJSONObject: object,
                                                 options: [.prettyPrinted, .sortedKeys]) else {
      return "\(object)"
    }
    return String(decoding: data, as: UTF8.self)
  }

  // MARK: - The vectors

  func testEveryAnswerVectorIsWrittenAsTheSinkConvertsIt() throws {
    let vectors = try answerVectors()
    XCTAssertEqual(vectors.count, 13, "the S0 vectors have thirteen answers")
    var unwritable = [String]()
    var omitted = [String: [String]]()
    for v in vectors {
      if Self.notWritable[v.name] != nil {
        unwritable.append(v.name)
        XCTAssertTrue(v.legacy["subject_id"] == nil || v.legacy["axis"] == nil ||
          v.legacy["presented_at"] == nil, "\(v.name) is listed as unwritable, but is not")
        continue
      }
      var expected = v.expected
      XCTAssertNotNil(expected.removeValue(forKey: "from_legacy"), v.name)
      let nulls = nullPaths(v.legacy)
      if !nulls.isEmpty { omitted[v.name] = nulls }
      for path in nulls { expected = removing(path, from: expected) }

      let written = try trialLine(v.legacy)
      XCTAssertNil(written["from_legacy"], v.name)
      for path in nulls {
        XCTAssertEqual(removing(path, from: written) as NSDictionary, written as NSDictionary,
                       "\(v.name): the fork omits \(path) rather than writing null")
      }
      XCTAssertEqual(written as NSDictionary, expected as NSDictionary,
                     "\(v.name)\nwritten:\n\(pretty(written))\nexpected:\n\(pretty(expected))")
    }
    XCTAssertEqual(unwritable, Array(Self.notWritable.keys))
    XCTAssertEqual(omitted, Self.omittedNulls)
  }

  /// The common fields alone, for every answer vector the fork can write: these are what the
  /// sink reads from a trial, so they must match with no allowance at all.
  func testTheCommonFieldsMatchExactlyWithNoAllowance() throws {
    for v in try answerVectors() where Self.notWritable[v.name] == nil {
      let written = try trialLine(v.legacy)
      for key in TrialPayload.commonKeys {
        let w = try XCTUnwrap(written[key], "\(v.name): \(key) is missing")
        let e = try XCTUnwrap(v.expected[key], "\(v.name): the vector has no \(key)")
        XCTAssertEqual([key: w] as NSDictionary, [key: e] as NSDictionary, v.name)
      }
    }
  }

  // MARK: - The contract

  /// trial-contract.json, held to the fork's lines: practice-sink's `trialProblem`, from the
  /// contract's own lists.
  private func trialProblem(_ t: [String: Any], _ contract: [String: Any]) throws -> String? {
    let enums = try XCTUnwrap(contract["enums"] as? [String: [String]])
    let reserved = try XCTUnwrap(contract["reserved"] as? [String])
    let envelope = try XCTUnwrap(contract["envelope"] as? [String: Any])
    for key in try XCTUnwrap(envelope["required"] as? [String]) where t[key] == nil {
      return "envelope \(key) is missing"
    }
    if t["kind"] as? String != envelope["kind"] as? String { return "kind" }
    if t["trial_v"] as? Int != contract["trial_v"] as? Int { return "trial_v" }
    for key in reserved where key != "from_legacy" && t[key] == nil { return "\(key) is missing" }
    if t["from_legacy"] != nil { return "from_legacy on a native trial" }
    func oneOf(_ key: String, _ list: String, nullable: Bool) throws -> Bool {
      if t[key] is NSNull { return nullable }
      return try XCTUnwrap(enums[list]).contains(t[key] as? String ?? "")
    }
    if try !oneOf("link", "link", nullable: true) { return "link" }
    if try !oneOf("direction", "direction", nullable: true) { return "direction" }
    if try !oneOf("mode", "mode", nullable: false) { return "mode" }
    if !(t["correct"] is NSNull),
       (t["correct"] as? NSNumber).map(CFGetTypeID) != CFBooleanGetTypeID() {
      return "correct is neither a boolean nor null"
    }
    if !(t["help"] is NSNull), !(t["help"] is NSNumber) { return "help" }
    for side in ["cue", "target"] where !(t[side] is NSNull) {
      guard let s = t[side] as? [String: Any], s["facet"] != nil,
            s["subject_id"] is NSNull || s["subject_id"] is Int else { return side }
    }
    if !(t["source"] is NSNull) {
      guard let kind = (t["source"] as? [String: Any])?["kind"] as? String,
            try XCTUnwrap(enums["source_kind"]).contains(kind) else { return "source.kind" }
    }
    if !(t["timing"] is NSNull) {
      guard let timing = t["timing"] as? [String: Any], let t0 = timing["t0"] as? String,
            Self.iso.date(from: t0) != nil else { return "timing needs a t0 instant" }
      for (key, value) in timing where key != "t0" && !(value is Int) {
        return "timing.\(key) is not ms"
      }
    }
    return nil
  }

  func testEveryTrialTheForkWritesKeepsTheContract() throws {
    let contract = try Self.json("trial-contract.json")
    let reserved = try Set(XCTUnwrap(contract["reserved"] as? [String]))
    XCTAssertEqual(Set(TrialPayload.commonKeys), reserved.subtracting(["from_legacy"]),
                   "the fork adds exactly the contract's common fields")
    for v in try answerVectors() where Self.notWritable[v.name] == nil {
      XCTAssertNil(try trialProblem(trialLine(v.legacy), contract), v.name)
    }
  }

  /// The answer's own fields never use a name the trial reserves: they would collide on the
  /// flat line. Encoded with every optional set, by the same encoder settings as a line.
  func testNoAnswerFieldUsesAReservedName() throws {
    let at = Date(timeIntervalSince1970: 1_790_000_000)
    let answer = AnswerPayload(subjectId: 1, axis: "reading", submittedText: "み", rawText: "み",
                               checkerResult: "precise", isCorrect: true, marked: true,
                               acceptedAnswersSnapshot: AcceptedAnswersSnapshot(primary: ["み"]),
                               encounterId: "e", sessionId: "s", context: "normal",
                               practiceSession: false, attemptIndex: 0, presentedAt: at,
                               firstInputAt: at, editTrail: [], editTrailTruncated: true,
                               ankiCombined: true, skippedVia: "menu",
                               assignment: AssignmentSnapshot(srsStage: 1))
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: encoder.encode(answer))
      as? [String: Any]).keys
    let contract = try Self.json("trial-contract.json")
    let reserved = try Set(XCTUnwrap(contract["reserved"] as? [String]))
    XCTAssertEqual(Set(keys).intersection(reserved), [])
  }

  // MARK: - The copies

  /// Fails when the sink is checked out beside this repository and a copy has drifted from it.
  func testTheCopiesAreTheSinksOwn() throws {
    let sink = Self.fixtures
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // ios
      .deletingLastPathComponent() // the repository
      .deletingLastPathComponent() // Japanese Apps/tsurukame
      .deletingLastPathComponent() // Japanese Apps
      .appendingPathComponent("practice-sink/test/fixtures", isDirectory: true)
    guard FileManager.default.fileExists(atPath: sink.path) else {
      throw XCTSkip("practice-sink is not checked out beside this repository")
    }
    for file in ["trial-vectors.json", "trial-contract.json"] {
      XCTAssertEqual(try Data(contentsOf: Self.fixtures.appendingPathComponent(file)),
                     try Data(contentsOf: sink.appendingPathComponent(file)),
                     "\(file) has drifted from the sink's; copy it again, unchanged")
    }
  }
}
