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

/// Answers every request from `handler`, and remembers what was asked.
private final class StubProtocol: URLProtocol {
  static var handler: ((URLRequest, Data) -> (Int, Data))?
  static var seen = [(request: URLRequest, body: Data)]()

  override class func canInit(with _: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

  override func startLoading() {
    var body = request.httpBody ?? Data()
    if body.isEmpty, let stream = request.httpBodyStream {
      stream.open()
      var buffer = [UInt8](repeating: 0, count: 65536)
      while stream.hasBytesAvailable {
        let n = stream.read(&buffer, maxLength: buffer.count)
        if n <= 0 { break }
        body.append(buffer, count: n)
      }
      stream.close()
    }
    StubProtocol.seen.append((request, body))
    let (status, data) = StubProtocol.handler?(request, body) ?? (200, Data("{}".utf8))
    let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil,
                                   headerFields: nil)!
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: data)
    client?.urlProtocolDidFinishLoading(self)
  }

  override func stopLoading() {}
}

/// A payload that carries a credential-looking key, which no real one ever does.
private struct LeakyPayload: CapturePayload {
  static let kind = "leaky"
  var apiToken: String
}

// FORK-ONLY. Stage 7: pushing to the sink (PLAN.md, stage 7; CAPTURE.md section 2.7).
class CapturePushTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!
  private var session: URLSession!
  private let url = URL(string: "http://sink.test:8787/v1/events")!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("capture-push-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
    let configuration = URLSessionConfiguration.ephemeral
    configuration.protocolClasses = [StubProtocol.self]
    session = URLSession(configuration: configuration)
    StubProtocol.handler = nil
    StubProtocol.seen = []
  }

  override func tearDownWithError() throws {
    try? FileManager.default.removeItem(at: directory)
  }

  private func appendEvents(_ n: Int) {
    for i in 0 ..< n {
      store.append(ObservationPayload(sessionId: "s\(i)", scope: "session", scale: 3,
                                      scaleOf: "self_rated_sharpness", max: 5))
    }
  }

  private func push() -> CapturePush.Outcome {
    let done = expectation(description: "push")
    var outcome: CapturePush.Outcome?
    CapturePush.push(store: store, url: url, token: "t0ken", session: session) {
      outcome = $0
      done.fulfill()
    }
    wait(for: [done], timeout: 10)
    return outcome!
  }

  func testEverythingIsSentAsTheLogsOwnLinesAndTheWatermarkMoves() throws {
    appendEvents(3)
    XCTAssertEqual(push(), .sent(3))
    XCTAssertEqual(StubProtocol.seen.count, 1)
    let (request, body) = StubProtocol.seen[0]
    XCTAssertEqual(request.httpMethod, "POST")
    XCTAssertEqual(request.url, url)
    XCTAssertEqual(request.value(forHTTPHeaderField: "Authorization"), "Bearer t0ken")
    XCTAssertEqual(request.value(forHTTPHeaderField: "Content-Type"), "application/x-ndjson")

    // Byte for byte what Share everything writes: the sink imports both the same way.
    let everything = directory.appendingPathComponent("all.jsonl")
    _ = try store.writeEverything(to: everything)
    XCTAssertEqual(body, try Data(contentsOf: everything))
    XCTAssertEqual(store.stats().unpushedCount, 0)
    XCTAssertNotNil(store.stats().lastPushAt)

    XCTAssertEqual(push(), .nothingToSend, "nothing is sent twice after a success")
    XCTAssertEqual(StubProtocol.seen.count, 1)
  }

  func testAFailureKeepsTheWatermarkSoTheSameEventsGoNextTime() {
    appendEvents(2)
    StubProtocol.handler = { _, _ in (500, Data()) }
    XCTAssertEqual(push(), .failed("The server answered 500"))
    XCTAssertEqual(store.stats().unpushedCount, 2)
    XCTAssertEqual(store.stats().lastPushError, "The server answered 500")

    StubProtocol.handler = nil
    appendEvents(1)
    XCTAssertEqual(push(), .sent(3), "the unsent two again, and the new one")
    XCTAssertEqual(StubProtocol.seen.count, 2)
    XCTAssertEqual(StubProtocol.seen[0].body,
                   StubProtocol.seen[1].body.prefix(StubProtocol.seen[0].body.count))
    XCTAssertNil(store.stats().lastPushError)
  }

  func testAWrongTokenIsSaidPlainly() {
    appendEvents(1)
    StubProtocol.handler = { _, _ in (401, Data()) }
    XCTAssertEqual(push(), .failed("The server refused the token"))
    XCTAssertEqual(store.stats().unpushedCount, 1)
  }

  func testBatchesAreOldestFirstAndBounded() {
    appendEvents(5)
    let first = store.nextPushBatch(limit: 2)!
    XCTAssertEqual(first.count, 2)
    store.markPushed(through: first.throughSeq)
    let second = store.nextPushBatch(limit: 2)!
    XCTAssertEqual(second.count, 2)
    XCTAssertGreaterThan(second.throughSeq, first.throughSeq)
    store.markPushed(through: first.throughSeq) // an older push finishing late
    XCTAssertEqual(store.nextPushBatch(limit: 10)?.count, 3, "the watermark never moves back")
  }

  func testNothingThatLooksLikeACredentialIsEverSent() {
    appendEvents(1)
    store.append(LeakyPayload(apiToken: "secret"))
    XCTAssertEqual(push(), .failed("Not sent: a line looked like it held a credential"))
    XCTAssertTrue(StubProtocol.seen.isEmpty, "nothing reached the wire")
    XCTAssertEqual(store.stats().unpushedCount, 2)
  }

  func testTheGuardMatchesTheSinks() {
    let ok = Data(#"{"kind":"answer","raw_text":"たば","edit_trail":[{"ms":0,"text":"た"}]}"#.utf8)
    XCTAssertFalse(CapturePush.containsCredential(ok))
    XCTAssertTrue(CapturePush.containsCredential(Data(#"{"nested":{"Password":"x"}}"#.utf8)))
    XCTAssertTrue(CapturePush.containsCredential(Data(#"{"note":"Authorization: Bearer x"}"#.utf8)))
    XCTAssertTrue(CapturePush.containsCredential(Data("not json".utf8)))
  }

  func testOffByDefaultAndNothingIsSent() {
    let saved = (CaptureSettings.pushEnabled, CaptureSettings.pushAddress)
    defer { (CaptureSettings.pushEnabled, CaptureSettings.pushAddress) = saved }
    CaptureSettings.pushEnabled = false
    appendEvents(1)
    let done = expectation(description: "push")
    CapturePush.pushIfEnabled(store: store, session: session) {
      XCTAssertEqual($0, .off)
      done.fulfill()
    }
    wait(for: [done], timeout: 5)
    XCTAssertTrue(StubProtocol.seen.isEmpty)
  }

  func testOnlyTheAcceptedCertificateIsTrustedOnceOneIsAccepted() {
    let accepted = "AB:CD"
    XCTAssertTrue(CertificatePin.accept(pinned: accepted, presented: "AB:CD", systemTrusted: false),
                  "the sink's own certificate, which no authority signed")
    XCTAssertFalse(CertificatePin.accept(pinned: accepted, presented: "EF:01", systemTrusted: true),
                   "another certificate, even one the system trusts")
    XCTAssertTrue(CertificatePin.accept(pinned: nil, presented: "EF:01", systemTrusted: true))
    XCTAssertFalse(CertificatePin.accept(pinned: nil, presented: "EF:01", systemTrusted: false),
                   "nothing accepted yet: only what the system trusts")
    XCTAssertFalse(CertificatePin.accept(pinned: "", presented: "EF:01", systemTrusted: false))
  }

  func testTheFingerprintIsTheFormTheSinkPrints() throws {
    // A throwaway self-signed certificate, test-only, and the fingerprint Node's
    // X509Certificate.fingerprint256 gives for it.
    let der = try XCTUnwrap(Data(base64Encoded: Self.testCertificate))
    let certificate = try XCTUnwrap(SecCertificateCreateWithData(nil, der as CFData))
    XCTAssertEqual(CertificatePin.fingerprint(certificate), Self.testFingerprint)
  }

  // MARK: - Pairing from the sink's token page

  private let fp = (0 ..< 32).map { String(format: "%02X", $0) }.joined(separator: ":")

  private func link(_ query: String) -> URL {
    URL(string: "tsurukame-capture://pair?" + query)!
  }

  func testAPairingLinkFromTheSinksPageIsRead() throws {
    let token = String(repeating: "ab", count: 32)
    let request = try XCTUnwrap(CapturePairing
      .parse(link("address=https%3A%2F%2Fsink.example.com%3A8787&token=\(token)&certificate=\(fp)")))
    XCTAssertEqual(request.address, "https://sink.example.com:8787")
    XCTAssertEqual(request.token, token)
    XCTAssertEqual(request.certificate, fp)
    XCTAssertEqual(request.displayHost, "sink.example.com:8787")
  }

  func testAPairingLinkSaysWhetherHistoryIsToBeImported() throws {
    let query =
      "address=https%3A%2F%2Fsink.test%3A8787&token=\(String(repeating: "ab", count: 32))" +
      "&certificate=\(fp)"
    XCTAssertFalse(try XCTUnwrap(CapturePairing.parse(link(query))).importsHistory)
    XCTAssertTrue(try XCTUnwrap(CapturePairing.parse(link(query + "&history=1"))).importsHistory)
  }

  func testAPingThatDoesNotSayWhetherToRestoreMeansNo() {
    func ping(_ json: String) -> CapturePush.Connection? { CapturePush.parsePing(Data(json.utf8)) }
    XCTAssertEqual(ping(#"{"ok":true,"schema":9,"events":5}"#),
                   CapturePush.Connection(events: 5, mayRestore: false))
    XCTAssertEqual(ping(#"{"ok":true,"events":5,"restore":true}"#),
                   CapturePush.Connection(events: 5, mayRestore: true))
    XCTAssertNil(ping(#"{"error":"unauthorised"}"#))
  }

  func testTheSyncRowSaysWhereSyncingStands() {
    func summary(_ place: CaptureSettings.SyncPlace = .server, waiting: Int = 0,
                 error: String? = nil, importing: Bool = false, stopped: Bool = false) -> String {
      CapturePush.syncSummary(place: place,
                              stats: CaptureStore.Stats(eventCount: 20, unpushedCount: waiting,
                                                        lastPushError: error),
                              importing: importing, stopped: stopped)
    }
    XCTAssertEqual(summary(.phone, waiting: 20), "This phone only")
    XCTAssertEqual(summary(.phone, error: "No answer"), "This phone only")
    XCTAssertEqual(summary(.cloud, waiting: 3), "3 waiting")
    XCTAssertEqual(summary(.cloud, error: "Deleted", stopped: true), "Stopped")
    XCTAssertEqual(summary(), "Up to date")
    XCTAssertEqual(summary(waiting: 12), "12 waiting")
    XCTAssertEqual(summary(waiting: 12, error: "No answer"), "Failed")
    XCTAssertEqual(summary(importing: true), "Importing")
  }

  func testAMalformedPairingLinkIsRefused() {
    let token = String(repeating: "ab", count: 32)
    let address = "address=https%3A%2F%2Fsink.test%3A8787"
    XCTAssertNil(CapturePairing.parse(link("\(address)&certificate=\(fp)")), "no token")
    XCTAssertNil(CapturePairing.parse(link("\(address)&token=short&certificate=\(fp)")))
    XCTAssertNil(CapturePairing.parse(link("\(address)&token=\(token)")),
                 "https without a certificate to pin")
    XCTAssertNil(CapturePairing.parse(link("\(address)&token=\(token)&certificate=AB:CD")))
    XCTAssertNil(CapturePairing.parse(link("address=ftp%3A%2F%2Fx&token=\(token)")))
    XCTAssertNil(CapturePairing.parse(URL(string: "tsurukame-capture://other?token=\(token)")!))
    XCTAssertNil(CapturePairing.parse(URL(string: "tsurukame://pair?token=\(token)")!))
  }

  func testPairingKeepsEverythingAndSendsOnlyWhenAsked() {
    let saved = (CaptureSettings.pushAddress, CaptureSettings.pushCertificate,
                 CaptureSettings.pushEnabled, PushToken.read())
    defer {
      (CaptureSettings.pushAddress, CaptureSettings.pushCertificate, CaptureSettings.pushEnabled) =
        (saved.0, saved.1, saved.2)
      PushToken.write(saved.3 ?? "")
    }
    let request = CapturePairing.Request(address: "https://sink.test:8787",
                                         token: String(repeating: "cd", count: 32),
                                         certificate: fp, displayHost: "sink.test:8787")
    CapturePairing.apply(request, send: false)
    XCTAssertEqual(CaptureSettings.pushAddress, "https://sink.test:8787")
    XCTAssertEqual(CaptureSettings.pushCertificate, fp)
    XCTAssertEqual(PushToken.read(), String(repeating: "cd", count: 32))
    XCTAssertFalse(CaptureSettings.pushEnabled)
    CapturePairing.apply(request, send: true)
    XCTAssertTrue(CaptureSettings.pushEnabled)
  }

  func testPairingWithAnotherSinkSendsItEverything() {
    let saved = (CaptureSettings.pushAddress, CaptureSettings.pushCertificate,
                 CaptureSettings.pushEnabled, PushToken.read())
    defer {
      (CaptureSettings.pushAddress, CaptureSettings.pushCertificate, CaptureSettings.pushEnabled) =
        (saved.0, saved.1, saved.2)
      PushToken.write(saved.3 ?? "")
    }
    appendEvents(3)
    store.markPushed(through: 3) // all sent to the old sink
    XCTAssertEqual(store.stats().unpushedCount, 0)
    let request = CapturePairing.Request(address: "https://new-sink.test:8787",
                                         token: String(repeating: "cd", count: 32),
                                         certificate: fp, displayHost: "new-sink.test:8787")
    CaptureSettings.pushAddress = "https://old-sink.test:8787"
    CapturePairing.apply(request, send: false, store: store)
    XCTAssertEqual(store.stats().unpushedCount, 3)
    store.markPushed(through: 3)
    CapturePairing.apply(request, send: false, store: store)
    XCTAssertEqual(store.stats().unpushedCount, 0, "the same sink again: nothing to resend")
  }

  func testAddressesAreReadAsTyped() {
    XCTAssertEqual(CapturePush.eventsURL("http://192.0.2.20:8787")?.absoluteString,
                   "http://192.0.2.20:8787/v1/events")
    XCTAssertEqual(CapturePush.pingURL(" http://sink.local:8787/ ")?.absoluteString,
                   "http://sink.local:8787/v1/ping")
    XCTAssertNil(CapturePush.baseURL(""))
    XCTAssertNil(CapturePush.baseURL("192.0.2.20:8787"), "a scheme is required")
    XCTAssertNil(CapturePush.baseURL("ftp://sink"))
  }

  /// A self-signed certificate made for this test only; its key was never kept.
  private static let testCertificate =
    "MIIBeTCCAR+gAwIBAgIUYfMotZORlk8+WqxuHsj+I1HqnGswCgYIKoZIzj0EAwIwEjEQMA4GA1UEAwwH" +
    "Zml4dHVyZTAeFw0yNjA5MjMyMzM3NTFaFw0zNjA5MjAyMzM3NTFaMBIxEDAOBgNVBAMMB2ZpeHR1cmUw" +
    "WTATBgcqhkjOPQIBBggqhkjOPQMBBwNCAATePxypMXHracpCu6+qs8fzQVq3Rmklu+DPAVzYIa+C1jIY" +
    "1B8xv15Q9qWrm/MI2FhanWNfFtRfR7MrLuM4rmwVo1MwUTAdBgNVHQ4EFgQUwqj6qXiwIXbddkLpSD3c" +
    "Jv/bhgcwHwYDVR0jBBgwFoAUwqj6qXiwIXbddkLpSD3cJv/bhgcwDwYDVR0TAQH/BAUwAwEB/zAKBggq" +
    "hkjOPQQDAgNIADBFAiBbhl6BGyNXXXqTM4cAB5bitlX93/e84xzdobG+6B3xgAIhAMazzg8uOG2XigLR" +
    "JjxJpPGvntCtoTujhUzdljyEcubi"
  private static let testFingerprint =
    "B2:F9:84:A2:03:3A:AF:2A:0B:36:B9:89:BE:01:9D:0C:D0:68:B1:4B:0D:64:7C:A8:30:F3:20:E1:33:8F:02:F4"

  // MARK: - Labels from the sink (2026-09-25)

  func testTheSinksLabelsAreReadPerAttempt() throws {
    let near = UUID(), none = UUID(), shape = UUID()
    let body = """
    {"labels": {"\(near.captureString)": {"text": "Near meaning (Territory)", "class": "M9",
                 "version": "meaning_labels_v1"},
                "\(shape.captureString)": {"text": "倒: vowel shortened", "class": "split",
                 "sourced": false, "version": "reading_split_v1"},
                "\(none.captureString)": null,
                "not-a-uuid": {"text": "x"}}}
    """
    let labels = CapturePush.parseLabels(Data(body.utf8))
    XCTAssertEqual(labels.count, 2)
    let label = try XCTUnwrap(labels[near])
    XCTAssertEqual(label.text, "Near meaning (Territory)")
    XCTAssertEqual(label.version, "meaning_labels_v1")
    XCTAssertTrue(label.sourced, "a meaning label does not say, and counts as sourced")
    XCTAssertEqual(labels[shape]?.sourced, false)
    XCTAssertNil(label.part, "no part unless the sink names one")
    let shown = label.shown(kana: nil)
    XCTAssertEqual(shown.source, "sink")
    XCTAssertEqual(shown.version, "meaning_labels_v1")
    XCTAssertNil(shown.kana)
  }

  func testAReadingLabelsPartIsTheOneKanjiTheSplitBlames() throws {
    let one = UUID(), several = UUID(), empty = UUID()
    let body = """
    {"labels": {"\(one.captureString)": {"text": "夕: vowel shortened", "sourced": false,
                 "version": "reading_split_v2", "part": "夕"},
                "\(several.captureString)": {"text": "Several sounds", "sourced": false,
                 "version": "reading_split_v2"},
                "\(empty.captureString)": {"text": "x", "part": ""}}}
    """
    let labels = CapturePush.parseLabels(Data(body.utf8))
    XCTAssertEqual(labels[one]?.part, "夕")
    XCTAssertNil(labels[several]?.part, "absent when the split blames more than one")
    XCTAssertNil(labels[empty]?.part)
    // The item a device label named stays with it when the sink's words replace it.
    let shown = try XCTUnwrap(labels[one]).shown(kana: nil, names: 42)
    XCTAssertEqual(shown.names, 42)
  }

  /// practice-sink's test/fixtures/labels-contract.json: the request exactly as this encodes it,
  /// every field filled in, and the keys read from each label. The sink's test/serve.test.js
  /// sends the same request and checks its answer has those keys.
  func testTheLabelsRequestMatchesTheSinksContract() throws {
    let contractURL = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // ios
      .deletingLastPathComponent() // the repository
      .deletingLastPathComponent() // ~/Development/Japanese Projects/Japanese Apps/tsurukame
      .deletingLastPathComponent() // ~/Development/Japanese Projects/Japanese Apps
      .appendingPathComponent("practice-sink/test/fixtures/labels-contract.json")
    guard let data = try? Data(contentsOf: contractURL) else {
      throw XCTSkip("practice-sink is not checked out beside this repository")
    }
    let contract = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let request = try XCTUnwrap(contract["request"] as? [String: Any])
    let items = try XCTUnwrap(request["items"] as? [[String: Any]])
    let learnt = try XCTUnwrap(request["learnt"] as? [Int64])

    let requests = try items.map { item in
      try CapturePush
        .LabelRequest(attemptId: XCTUnwrap(UUID(uuidString: item["id"] as? String ?? "")),
                      subjectId: XCTUnwrap(item["subject_id"] as? Int64),
                      typed: XCTUnwrap(item["typed"] as? String),
                      axis: item["axis"] as? String == "reading" ? .reading : .meaning)
    }
    let body = CapturePush.labelsBody(requests, learnt: learnt)
    XCTAssertEqual(body as NSDictionary, request as NSDictionary,
                   "The labels request changed. If intended, update practice-sink's " +
                     "labels-contract.json to match, and its serve test.")

    // Every key the phone reads from a label is one the contract lists, and the sink sends.
    let keys = try XCTUnwrap(contract["label_keys"] as? [String])
    // `part` since pair screen v2 (2026-11-17): the sink adds it on practice-sink's branch for
    // the labels change; until that is merged, this fails against the sink's main.
    XCTAssertEqual(Set(keys), ["text", "version", "sourced", "class", "part"])
    let id = requests[0].attemptId
    let answer = try JSONSerialization.data(withJSONObject: [
      "labels": [id.captureString: ["text": "t", "version": "v", "sourced": false,
                                    "class": "other_direction", "part": "倒"]],
    ])
    XCTAssertEqual(CapturePush.parseLabels(answer)[id],
                   CapturePush.SinkLabel(text: "t", version: "v", sourced: false,
                                         labelClass: "other_direction", part: "倒"))

    // The answer's own keys (2026-11-30): `unavailable` lists what could not be asked about.
    // A sink checkout from before then has no `answer_keys`.
    if let answerKeys = contract["answer_keys"] as? [String] {
      XCTAssertEqual(Set(answerKeys), ["labels", "unavailable"])
    }
  }

  func testMeaningsTheSinkCouldNotAskAboutGoToTheOfflineModel() {
    let meaning = UUID(), dropped = UUID(), reading = UUID(), droppedReading = UUID()
    let asks: [(attemptId: UUID, axis: TaskType)] = [
      (meaning, .meaning), (dropped, .meaning), (reading, .reading), (droppedReading, .reading),
    ]
    // The sink answered, but its labels service was down for one meaning: only that one.
    XCTAssertEqual(CapturePush.offlineMeanings(asks, reached: true,
                                               unavailable: [dropped, droppedReading],
                                               modelReady: true), [dropped])
    // The sink answered for everything: nothing.
    XCTAssertEqual(CapturePush.offlineMeanings(asks, reached: true, unavailable: [],
                                               modelReady: true), [])
    // Not reached: every meaning, as before.
    XCTAssertEqual(CapturePush.offlineMeanings(asks, reached: false, unavailable: [],
                                               modelReady: true), [meaning, dropped])
    // No model ready: nothing, so the card says the label is unavailable.
    XCTAssertEqual(CapturePush.offlineMeanings(asks, reached: true, unavailable: [dropped],
                                               modelReady: false), [])
  }

  func testTheSinksUnavailableListIsReadApartFromNothingToSay() throws {
    let asked = UUID(), dropped = UUID()
    let body = """
    {"labels": {"\(asked.captureString)": null},
     "unavailable": ["\(dropped.captureString)", "not-a-uuid"]}
    """
    XCTAssertEqual(CapturePush.parseUnavailable(Data(body.utf8)), [dropped])
    XCTAssertTrue(CapturePush.parseLabels(Data(body.utf8)).isEmpty)
    XCTAssertEqual(CapturePush.parseUnavailable(Data(#"{"labels": {}}"#.utf8)), [])
  }

  func testASinkReadingLabelReplacesTheDevicesOnlyWhenItNamesASource() {
    let device = ShownLabel(text: "Vowel", kana: nil)
    let sourced = CapturePush.SinkLabel(text: "嫌 as in 機嫌 · 感 → 想 (感想)",
                                        version: "reading_split_v1", sourced: true)
    let shape = CapturePush.SinkLabel(text: "倒: vowel shortened", version: "reading_split_v1",
                                      sourced: false)
    XCTAssertTrue(sourced.replaces(device, axis: .reading))
    XCTAssertTrue(sourced.replaces(nil, axis: .reading))
    XCTAssertFalse(shape.replaces(device, axis: .reading))
    // A meaning label fills only an empty row, as before.
    XCTAssertTrue(shape.replaces(nil, axis: .meaning))
    XCTAssertFalse(sourced.replaces(device, axis: .meaning))
    // ... and replaces the device's exact English when it is a verb's other direction.
    let direction = CapturePush.SinkLabel(text: "Other direction: 倒す (transitive)",
                                          version: "meaning_labels_v3", sourced: true,
                                          labelClass: "other_direction")
    XCTAssertTrue(direction.replaces(ShownLabel(text: "Same English as 倒す", kana: nil),
                                     axis: .meaning))
    let sameEnglish = CapturePush.SinkLabel(text: "Same English as 倒す",
                                            version: "meaning_labels_v3", sourced: true,
                                            labelClass: "other_item")
    XCTAssertFalse(sameEnglish.replaces(ShownLabel(text: "Same English as 倒す", kana: nil),
                                        axis: .meaning))
    // The device's kana diff stays recorded under the sink's words.
    let kana = SystemLabel(against: "けんおかん", near: false, edits: [])
    let shown = sourced.shown(kana: kana)
    XCTAssertEqual(shown.text, "嫌 as in 機嫌 · 感 → 想 (感想)")
    XCTAssertEqual(shown.kana, kana)
    XCTAssertEqual(shown.source, "sink")
    XCTAssertEqual(shown.version, "reading_split_v1")
  }

  func testNothingIsAskedWithSendingOff() {
    let was = CaptureSettings.pushEnabled
    CaptureSettings.pushEnabled = false
    defer { CaptureSettings.pushEnabled = was }
    let done = expectation(description: "answered")
    CapturePush.requestLabels([CapturePush.LabelRequest(attemptId: UUID(), subjectId: 1,
                                                        typed: "region", axis: .meaning)],
                              learnt: []) {
      XCTAssertTrue($0.isEmpty)
      done.fulfill()
    }
    wait(for: [done], timeout: 1)
  }
}
