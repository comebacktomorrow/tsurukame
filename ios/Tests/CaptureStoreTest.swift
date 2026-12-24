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

// FORK-ONLY. The log and its export (CAPTURE.md sections 4 and 7).
class CaptureStoreTest: XCTestCase {
  private var directory: URL!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("capture-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - Helpers

  private var databaseURL: URL { directory.appendingPathComponent("db/capture.sqlite") }
  private var exportURL: URL { directory.appendingPathComponent("export", isDirectory: true) }

  private func makeStore(seed: String? = "test-device") throws -> CaptureStore {
    try XCTUnwrap(CaptureStore(databaseURL: databaseURL, deviceSeed: seed))
  }

  private func answer(_ text: String = "まつ", subject: Int64 = 42) -> TrialPayload {
    TrialPayload(AnswerPayload(subjectId: subject, axis: "reading", submittedText: text,
                               rawText: text, checkerResult: "incorrect", isCorrect: false,
                               marked: true,
                               acceptedAnswersSnapshot: AcceptedAnswersSnapshot(primary: ["み"],
                                                                                alternate: ["び"]),
                               encounterId: "enc", sessionId: "sess", context: "normal",
                               practiceSession: false, attemptIndex: 0,
                               presentedAt: Date(timeIntervalSince1970: 1_790_000_000),
                               firstInputAt: nil, editTrail: [], editTrailTruncated: nil,
                               ankiCombined: nil))
  }

  /// Noon local time on a given day of September 2026, so the day file cannot be moved by a
  /// time zone or by a test run near midnight.
  private func noon(_ day: Int) -> Date {
    var c = DateComponents()
    c.year = 2026
    c.month = 9
    c.day = day
    c.hour = 12
    return Calendar(identifier: .gregorian).date(from: c)!
  }

  /// Every line the log holds, as Share everything writes them.
  private func everything(_ store: CaptureStore) throws -> [String] {
    let url = directory.appendingPathComponent("all.jsonl")
    let count = try store.writeEverything(to: url)
    let text = try String(contentsOf: url, encoding: .utf8)
    XCTAssertTrue(text.isEmpty || text.hasSuffix("\n"), "every line ends with a newline")
    let lines = text.split(separator: "\n").map(String.init)
    XCTAssertEqual(lines.count, count)
    return lines
  }

  private func object(_ line: String) throws -> [String: Any] {
    try XCTUnwrap(JSONSerialization.jsonObject(with: Data(line.utf8)) as? [String: Any])
  }

  // MARK: - The line format

  func testATrialLineIsTheEnvelopeAndPayloadFlattenedWithSortedSnakeCaseKeys() throws {
    let envelope = CaptureEnvelope(id: UUID(uuidString: "E621E1F8-C36C-495A-93FC-0C247A3E6E5F")!,
                                   ts: Date(timeIntervalSince1970: 1_790_000_003.25),
                                   device: "dev-1")
    var payload = answer("まつ")
    payload.answer.presentedAt = Date(timeIntervalSince1970: 1_790_000_000.5)
    payload.answer.firstInputAt = Date(timeIntervalSince1970: 1_790_000_001)
    payload.answer.editTrail = [EditTrailEntry(ms: 0, text: "ま"),
                                EditTrailEntry(ms: 250, text: "まつ")]

    let expected = "{" +
      "\"accepted_answers_snapshot\":{\"alternate\":[\"び\"],\"primary\":[\"み\"]}," +
      "\"attempt_index\":0," +
      "\"axis\":\"reading\"," +
      "\"checker_result\":\"incorrect\"," +
      "\"context\":\"normal\"," +
      "\"correct\":false," +
      "\"cue\":{\"facet\":\"form\",\"subject_id\":42}," +
      "\"device\":\"dev-1\"," +
      "\"direction\":\"from-form\"," +
      "\"edit_trail\":[{\"ms\":0,\"text\":\"ま\"},{\"ms\":250,\"text\":\"まつ\"}]," +
      "\"encounter_id\":\"enc\"," +
      "\"first_input_at\":\"2026-09-21T14:13:21.000Z\"," +
      "\"help\":null," +
      "\"id\":\"e621e1f8-c36c-495a-93fc-0c247a3e6e5f\"," +
      "\"is_correct\":false," +
      "\"kind\":\"trial\"," +
      "\"link\":\"reading\"," +
      "\"marked\":true," +
      "\"mode\":\"typed\"," +
      "\"practice_session\":false," +
      "\"presented_at\":\"2026-09-21T14:13:20.500Z\"," +
      "\"producer\":\"tsurukame\"," +
      "\"raw_text\":\"まつ\"," +
      "\"session_id\":\"sess\"," +
      "\"source\":null," +
      "\"subject_id\":42," +
      "\"submitted_text\":\"まつ\"," +
      "\"target\":{\"facet\":\"reading\",\"subject_id\":42}," +
      "\"timing\":{\"first_input\":500,\"t0\":\"2026-09-21T14:13:20.500Z\"}," +
      "\"trial_v\":1," +
      "\"ts\":\"2026-09-21T14:13:23.250Z\"," +
      "\"v\":1" +
      "}"
    XCTAssertEqual(try CaptureJSON.line(payload, envelope: envelope), expected)
  }

  func testCaptureStateLineOmitsWhatDoesNotApply() throws {
    let envelope = CaptureEnvelope(id: UUID(uuidString: "00000000-0000-0000-0000-00000000000A")!,
                                   ts: Date(timeIntervalSince1970: 1_790_000_000),
                                   device: "dev-1")
    let payload = CaptureStatePayload(trigger: "changed", sessionId: nil, captureEnabled: false,
                                      practiceSession: nil, settings: nil, appVersion: nil,
                                      appBuild: nil)
    let expected = "{\"capture_enabled\":false,\"device\":\"dev-1\"," +
      "\"id\":\"00000000-0000-0000-0000-00000000000a\",\"kind\":\"capture-state\"," +
      "\"producer\":\"tsurukame\",\"trigger\":\"changed\"," +
      "\"ts\":\"2026-09-21T14:13:20.000Z\",\"v\":1}"
    XCTAssertEqual(try CaptureJSON.line(payload, envelope: envelope), expected)
  }

  func testJapaneseSurvivesAsUTF8AndParsesBack() throws {
    let store = try makeStore()
    _ = store.append(answer("外れ"), at: noon(20))
    let line = try XCTUnwrap(everything(store).first)
    XCTAssertTrue(line.contains("外れ"), "written as UTF-8, not escaped")
    XCTAssertEqual(try object(line)["submitted_text"] as? String, "外れ")
  }

  // MARK: - Durability

  func testEventsAndDeviceSurviveClosingAndReopeningTheDatabase() throws {
    var store: CaptureStore? = try makeStore(seed: "Device-ABC")
    let first = try XCTUnwrap(store?.append(answer(), at: noon(20)))
    let device = store!.deviceId
    XCTAssertEqual(device, "device-abc", "lowercased, like every other id")
    store = nil // what a force-quit leaves behind: the file and nothing in memory

    let reopened = try makeStore(seed: "a-different-seed")
    XCTAssertEqual(reopened.stats().eventCount, 1)
    XCTAssertEqual(reopened.deviceId, device, "the device id is minted once")
    let object = try object(XCTUnwrap(everything(reopened).first))
    XCTAssertEqual(object["id"] as? String, first.captureString)
    XCTAssertEqual(object["device"] as? String, device)
  }

  func testAppendIsFastEnoughToDoOnTheSubmitPath() throws {
    let store = try makeStore()
    let start = Date()
    for i in 0 ..< 100 { store.append(answer("a\(i)"), at: noon(20)) }
    let each = Date().timeIntervalSince(start) / 100
    print(String(format: "capture append: %.2f ms each", each * 1000))
    XCTAssertLessThan(each, 0.05)
  }

  // MARK: - Sharing everything, and the old daily files

  func testShareEverythingRoundTripsEveryEventInOrder() throws {
    let store = try makeStore()
    var ids = [String]()
    for (day, text) in [(19, "a"), (20, "b"), (20, "c"), (21, "d")] {
      try ids.append(XCTUnwrap(store.append(answer(text), at: noon(day))).captureString)
    }
    let read = try everything(store).map { try object($0) }
    XCTAssertEqual(read.map { $0["id"] as? String }, ids)
    XCTAssertEqual(read.map { $0["submitted_text"] as? String }, ["a", "b", "c", "d"])
  }

  /// A daily file as the app used to write it.
  private func writeOldFile(_ name: String, _ lines: [String]) throws {
    try FileManager.default.createDirectory(at: exportURL, withIntermediateDirectories: true)
    try Data((lines.joined(separator: "\n") + "\n").utf8)
      .write(to: exportURL.appendingPathComponent(name))
  }

  func testOldDailyFilesAreDeletedOnceTheLogHoldsAllOfThem() throws {
    let store = try makeStore()
    store.append(answer("a"), at: noon(19))
    store.append(answer("b"), at: noon(20))
    let lines = try everything(store)
    try writeOldFile("capture-2026-09-19.jsonl", [lines[0]])
    try writeOldFile("capture-2026-09-20.jsonl", [lines[1]])
    try writeOldFile("notes.jsonl", ["mine"])
    XCTAssertEqual(OldExportFiles.all(in: exportURL).count, 2)
    XCTAssertEqual(OldExportFiles.delete(checking: store, in: exportURL), .deleted(2))
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: exportURL.path),
                   ["notes.jsonl"], "only the app's own files")
    XCTAssertEqual(try everything(store), lines, "the log is untouched")
  }

  func testOldDailyFilesStayWhenTheyHoldSomethingTheLogDoesNot() throws {
    let store = try makeStore()
    store.append(answer("a"), at: noon(19))
    let line = try everything(store)[0]
    let id = try XCTUnwrap(object(line)["id"] as? String)
    let other = line.replacingOccurrences(of: id, with: UUID().captureString)
    try writeOldFile("capture-2026-09-19.jsonl", [line, other])
    XCTAssertEqual(OldExportFiles.delete(checking: store, in: exportURL),
                   .kept("1 event in these files is not in the log, so nothing was deleted."))
    try writeOldFile("capture-2026-09-19.jsonl", [line, "{torn"])
    guard case .kept = OldExportFiles.delete(checking: store, in: exportURL) else {
      return XCTFail("deleted")
    }
    XCTAssertEqual(OldExportFiles.all(in: exportURL).count, 1)
  }

  func testNoOldFilesIsNothingToDelete() throws {
    XCTAssertEqual(OldExportFiles.all(in: exportURL), [])
  }

  func testWriteEverythingIsEveryEventOldestFirst() throws {
    let store = try makeStore()
    var ids = [String]()
    for (day, text) in [(21, "late"), (19, "early"), (20, "middle")] {
      // Appended out of calendar order: "oldest first" means the order they were written.
      try ids.append(XCTUnwrap(store.append(answer(text), at: noon(day))).captureString)
    }
    let url = directory.appendingPathComponent("all.jsonl")
    XCTAssertEqual(try store.writeEverything(to: url), 3)
    let read = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
      .map { try object(String($0))["id"] as? String }
    XCTAssertEqual(read, ids)
  }

  // MARK: - Days

  func testTheDayIsTheLocalCalendarDayInTheGivenTimeZone() throws {
    // 23:30 UTC on the 20th is already the 21st in Sydney, and still the 20th in Los Angeles.
    let date = Date(timeIntervalSince1970: 1_789_947_000) // 2026-09-20T23:30:00Z
    XCTAssertEqual(CaptureStore.day(for: date, timeZone: TimeZone(identifier: "UTC")!),
                   "2026-09-20")
    XCTAssertEqual(CaptureStore.day(for: date, timeZone: TimeZone(identifier: "Australia/Sydney")!),
                   "2026-09-21")
    XCTAssertEqual(CaptureStore
      .day(for: date, timeZone: TimeZone(identifier: "America/Los_Angeles")!),
      "2026-09-20")
  }

  func testTimestampIsUTCWithMilliseconds() {
    XCTAssertEqual(CaptureJSON.timestamp(Date(timeIntervalSince1970: 1_790_000_000.5)),
                   "2026-09-21T14:13:20.500Z")
  }
}
