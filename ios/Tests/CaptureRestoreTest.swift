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

import CryptoKit
import XCTest

/// The sink's `/v1/events`, answering from `handler`.
private final class SinkStub: URLProtocol {
  static var handler: ((URLRequest) -> (Int, Data))?
  static var seen = [URLRequest]()

  override class func canInit(with _: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    SinkStub.seen.append(request)
    let (status, data) = SinkStub.handler!(request)
    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                   headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

// FORK-ONLY. Restore from the sink (CaptureRestore.swift), held to the sink's own vectors.
class CaptureRestoreTest: XCTestCase {
  private static let sinkSHA256 = "4ebd6d2b380788e67c9125a0dcb6b4497d71055785f5303915856076c9a1f950"
  private static let fixture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("Fixtures/capture-history.json")

  private var directory: URL!
  private var store: CaptureStore!
  private var session: URLSession!
  private var vectors: [String: Any]!
  private let url = URL(string: "http://sink.test:8787/v1/events")!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("capture-restore-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "new-phone"))
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [SinkStub.self]
    session = URLSession(configuration: configuration)
    vectors = try XCTUnwrap(JSONSerialization
      .jsonObject(with: Data(contentsOf: Self.fixture)) as? [String: Any])
    SinkStub.seen = []
    try servePages()
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  private var lines: [String] { vectors["lines"] as! [String] }

  /// The fixture's pages, the second only for the cursor the first gave.
  private func servePages(secondStatus: Int = 200) throws {
    let pages = try XCTUnwrap(vectors["pages"] as? [[String: Any]])
    let bodies = try pages.map { try JSONSerialization.data(withJSONObject: $0) }
    let next = pages[0]["next"] as! String
    SinkStub.handler = { request in
      let after = URLComponents(url: request.url!, resolvingAgainstBaseURL: false)?
        .queryItems?.first { $0.name == "after" }?.value
      if after == nil { return (200, bodies[0]) }
      return after == next ? (secondStatus, bodies[1]) : (400, Data())
    }
  }

  @discardableResult private func restore() -> CaptureRestore.Outcome {
    let done = expectation(description: "restore")
    var outcome: CaptureRestore.Outcome?
    CaptureRestore.run(store: store, url: url, token: "t0ken", session: session) {
      outcome = $0
      done.fulfill()
    }
    wait(for: [done], timeout: 10)
    return outcome!
  }

  private func log() throws -> [String] {
    let file = directory.appendingPathComponent("all.jsonl")
    _ = try store.writeEverything(to: file)
    return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
  }

  private func observe() {
    store.append(ObservationPayload(sessionId: "here", scope: "session", scale: 3,
                                    scaleOf: "self_rated_sharpness", max: 5))
  }

  func testTheCopyIsTheSinks() throws {
    let hex = try SHA256.hash(data: Data(contentsOf: Self.fixture))
      .map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(hex, Self.sinkSHA256, "Fixtures/capture-history.json is not the sink's")
  }

  func testAnEmptyPhoneEndsWithTheSinksLinesExactly() throws {
    XCTAssertEqual(restore(), .restored(added: lines.count, total: lines.count))
    XCTAssertEqual(try log(), lines)
    XCTAssertEqual(SinkStub.seen.count, 2)
    XCTAssertEqual(SinkStub.seen[0].value(forHTTPHeaderField: "Authorization"), "Bearer t0ken")
    XCTAssertNil(CaptureRestore.progress)
    let first = LeechRules.date(LeechRules.parseInstant("2026-12-01T00:00:00.000Z")!)
    XCTAssertEqual(store.answerSpan()?.firstDay, CaptureStore.day(for: first),
                   "the log goes back as far as the history, so Health does not call it thin")
  }

  func testThePlansAndRecoverysSessionsAreWorkedOutFromTheLog() throws {
    restore()
    let rebuilt = try XCTUnwrap(vectors["rebuilt"] as? [String: Any])
    for expected in try XCTUnwrap(rebuilt["plans"] as? [[String: Any]]) {
      let id = expected["plan_id"] as! String
      let plan = try XCTUnwrap(store.plan(id: id), id)
      XCTAssertEqual(plan.subjectId, (expected["subject_id"] as! NSNumber).int64Value, id)
      XCTAssertEqual(plan.axes, expected["axes"] as? [String], id)
      XCTAssertEqual(plan.sessions, expected["sessions"] as? Int, id)
      XCTAssertEqual(plan.outcome, expected["outcome"] as? String, id)
      XCTAssertEqual(plan.primed, expected["primed"] as? Bool, id)
    }
    let sessions = store.custodySessions()
    for (id, value) in try XCTUnwrap(rebuilt["custody_sessions"] as? [String: [[String: Any]]]) {
      XCTAssertEqual(sessions[id], value.map {
        CaptureStore.CustodySession(at: LeechRules.parseInstant($0["at"] as! String)!,
                                    escalatedSides: $0["escalated_sides"] as! [String],
                                    result: $0["result"] as! String)
      })
    }
    XCTAssertEqual(store.custodyEnds(), rebuilt["custody_ends"] as? [String: String])
  }

  func testRestoredLinesAreNeverSentBackAndNewOnesStillAre() throws {
    observe() // recorded before the restore, not yet sent
    restore()
    observe() // and after
    XCTAssertEqual(store.stats().unpushedCount, 2)
    let batch = try XCTUnwrap(store.nextPushBatch(limit: 1000))
    XCTAssertEqual(batch.count, 2)
    XCTAssertFalse(String(decoding: batch.body, as: UTF8.self).contains("old-phone"))
    store.markPushed(through: batch.throughSeq)
    XCTAssertNil(store.nextPushBatch(limit: 1000))

    // Another sink has none of it.
    store.resetPushWatermark()
    XCTAssertEqual(store.nextPushBatch(limit: 1000)?.count, lines.count + 2)
  }

  func testRestoringAgainAddsNothing() throws {
    restore()
    XCTAssertEqual(restore(), .restored(added: 0, total: lines.count))
    XCTAssertEqual(try log(), lines)
    XCTAssertEqual(store.custodySessions()["c-1"]?.count, 3)
  }

  func testACutOffDownloadChangesNothing() throws {
    observe()
    let before = try log()
    try servePages(secondStatus: 500)
    XCTAssertEqual(restore(), .failed("The server answered 500. Nothing was changed."))
    XCTAssertEqual(try log(), before)
    XCTAssertNil(store.plan(id: "r-done"))
    try servePages()
    XCTAssertEqual(restore(), .restored(added: lines.count, total: lines.count))
  }

  func testARestoreCutOffByTheAppClosingLeavesNothingBehind() throws {
    XCTAssertTrue(store.stageRestored(lines))
    let reopened = try XCTUnwrap(CaptureStore(databaseURL: directory
        .appendingPathComponent("c.sqlite")))
    XCTAssertEqual(reopened.finishRestore(), 0, "the part download is gone")
  }

  func testALineThatIsNotThisAppsRefusesTheWholeRestore() throws {
    let body = try JSONSerialization.data(withJSONObject: [
      "api": "capture-history", "version": 1, "total": 2,
      "lines": [lines[0], lines[1].replacingOccurrences(of: "tsurukame", with: "sumi")],
    ])
    SinkStub.handler = { _ in (200, body) }
    guard case .failed = restore() else { return XCTFail("restored") }
    XCTAssertEqual(try log(), [])
  }

  func testWhatTheSinkSaysNoToIsSaidPlainly() {
    for (status, word) in [(401, "token"), (403, "Allow restore"), (404, "Update")] {
      SinkStub.handler = { _ in (status, Data("{}".utf8)) }
      guard case let .failed(message) = restore() else { return XCTFail("\(status)") }
      XCTAssertTrue(message.contains(word), message)
    }
    SinkStub.handler = { _ in (200, Data("{\"version\":2}".utf8)) }
    guard case .failed = restore() else { return XCTFail("a version this app does not know") }
  }
}
