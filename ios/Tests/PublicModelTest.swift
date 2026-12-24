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

/// FORK-ONLY. Models from where they were published (Capture/PublicModel.swift): what it asks for,
/// that
/// it gives nothing away, and that a download cut off anywhere carries on. No test leaves the
/// phone: a stand-in answers every request, for files a few bytes long.
class PublicModelTest: XCTestCase {
  private var directory: URL!
  private var saved: (root: URL?, push: Bool, address: String, pin: String, choice: String?,
                      packed: URL?, large: Bool)!
  private let modelName = "made-up-model"
  private var staging: URL { directory.appendingPathComponent("staging") }
  private let big = Data((0 ..< 1000).map { UInt8($0 % 251) })
  private let words = Data("words".utf8)

  override func setUpWithError() throws {
    saved = (PublicModel.root, CaptureSettings.pushEnabled, CaptureSettings.pushAddress,
             CaptureSettings.pushCertificate, MeaningModels.choice, MeaningModels.packedRoot,
             MeaningModels.runsLargeModel)
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("public-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    StandIn.reset()
  }

  override func tearDownWithError() throws {
    PublicModel.root = saved.root
    CaptureSettings.pushEnabled = saved.push
    CaptureSettings.pushAddress = saved.address
    CaptureSettings.pushCertificate = saved.pin
    MeaningModels.choice = saved.choice
    MeaningModels.packedRoot = saved.packed
    MeaningModels.runsLargeModel = saved.large
    try? FileManager.default.removeItem(at: directory)
  }

  private func sha(_ d: Data) -> String {
    SHA256.hash(data: d).map { String(format: "%02x", $0) }.joined()
  }

  /// A model of two public files and one the app carries.
  private func madeUp() throws -> PublicModel {
    let folder = directory.appendingPathComponent("app/\(modelName)")
    try FileManager.default.createDirectory(at: folder.appendingPathComponent("small"),
                                            withIntermediateDirectories: true)
    try Data("graph".utf8).write(to: folder.appendingPathComponent("small/graph"))
    let manifest: [String: Any] = [
      "public": ["host": "files.example", "repo": "someone/model", "revision": "abc"],
      "files": [
        ["path": "small/graph", "size": 5, "sha256": sha(Data("graph".utf8))],
        ["path": "weights/big.bin", "size": 1000, "sha256": sha(big), "remote": "x/big.bin"],
        ["path": "words.json", "size": 5, "sha256": sha(words), "remote": "words.json"],
      ],
    ]
    try JSONSerialization.data(withJSONObject: manifest)
      .write(to: folder.appendingPathComponent("manifest.json"))
    PublicModel.root = directory.appendingPathComponent("app")
    StandIn.files = ["/someone/model/resolve/abc/x/big.bin": big,
                     "/someone/model/resolve/abc/words.json": words]
    return try XCTUnwrap(PublicModel.named(modelName))
  }

  /// Downloads with the stand-in until it ends; the last state it reported, or nil when finished.
  private func download(_ model: PublicModel) -> MeaningModels.State? {
    let config = URLSessionConfiguration.ephemeral
    config.protocolClasses = [StandIn.self]
    let ended = expectation(description: "ended")
    var last: MeaningModels.State?
    let d = PublicModelDownloader(configuration: config, pieceSize: 300,
                                  staging: { [staging] _ in staging },
                                  report: { _, s in
                                    if case .failed = s {
                                      last = s
                                      ended.fulfill()
                                    }
                                  },
                                  finished: { _ in ended.fulfill() })
    d.start(model)
    wait(for: [ended], timeout: 20)
    d.invalidate()
    return last
  }

  // MARK: - What the app carries

  func testTheManifestInTheAppNamesThePublicFilesAtOneRevision() throws {
    let qwen = try XCTUnwrap(PublicModel.named("qwen3-port-b"))
    let base = "https://huggingface.co/NomaDamas/qwen3-embedding-0.6b-ane/resolve/" +
      "7011f9648c165a57e0c305346e469461e985d8c1/"
    let fetched = qwen.files.filter { $0.url != nil }
    XCTAssertEqual(fetched.map { $0.url?.absoluteString }, [
      base + "Qwen3EmbeddingText.mlpackage/Data/com.apple.CoreML/weights/weight.bin",
      base + "embeddings.bf16", base + "tokenizer.json",
    ])
    let data = try XCTUnwrap(qwen.manifestData)
    let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let entries = try XCTUnwrap(manifest["files"] as? [[String: Any]])
    let shas = Dictionary(uniqueKeysWithValues: entries.compactMap { e in
      (e["path"] as? String).map { ($0, e["sha256"] as? String ?? "") }
    })
    XCTAssertEqual(fetched.map { shas[$0.path] }, [
      "ff21ddc5b00b9accf7b4ff7040abf4eaca9f6535e1fa32ab2b0a0e14d7a95e32",
      "a55b140d86852835bd18d8200222a9f302340730f0670eb7e23a4895e5489033",
      "def76fb086971c7867b829c23a26261e38d9d74e02139253b38aeb9df8b4b50a",
    ])
    // The small files in the app are the ones the manifest lists.
    let carried = qwen.files.filter { $0.url == nil }
    XCTAssertEqual(carried.count, 2)
    for f in carried {
      XCTAssertEqual(MeaningModels.sha256(of: qwen.folder.appendingPathComponent(f.path)),
                     shas[f.path], f.path)
    }
    XCTAssertEqual((manifest["selftest"] as? [[String: Any]])?.compactMap { $0["text"] as? String },
                   ["garden hose", "to butter toast", "squeaky hinge", "a slightly burnt pancake"])
    for notice in ["LICENSE", "NOTICE.md"] {
      XCTAssertTrue(FileManager.default
        .fileExists(atPath: qwen.folder.appendingPathComponent(notice).path), notice)
    }
    XCTAssertNil(PublicModel.named("bge-small-v2"), "the sink's own small model has no public copy")
  }

  func testTheSmallModelComesFromAGitHubRelease() throws {
    let small = try XCTUnwrap(PublicModel.named(MeaningModels.packedName))
    XCTAssertEqual(small.publisher, "GitHub")
    XCTAssertEqual(PublicModel.named("qwen3-port-b")?.publisher, "Hugging Face")
    XCTAssertEqual(small.files.compactMap { $0.url?.absoluteString },
                   ["https://github.com/comebacktomorrow/kanji-terrain/releases/download/" +
                     "bge-small-jmdict-v1/bge-small-jmdict-weights.bin"])
    let data = try XCTUnwrap(small.manifestData)
    let manifest = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let shas = Dictionary(uniqueKeysWithValues: (manifest["files"] as? [[String: Any]] ?? [])
      .compactMap { e in (e["path"] as? String).map { ($0, e["sha256"] as? String ?? "") } })
    XCTAssertEqual(small.files.first { $0.url != nil }.flatMap { shas[$0.path] },
                   "84dd63c428e7767b0f1d7cf96fd8ce5e64795e821ca92574d3daa56ff301b1f4")
    let carried = small.files.filter { $0.url == nil }
    XCTAssertEqual(carried.count, 3)
    for f in carried {
      XCTAssertEqual(MeaningModels.sha256(of: small.folder.appendingPathComponent(f.path)),
                     shas[f.path], f.path)
    }
    for notice in ["LICENSE", "NOTICE.md"] {
      XCTAssertTrue(FileManager.default
        .fileExists(atPath: small.folder.appendingPathComponent(notice).path), notice)
    }
  }

  // MARK: - What it sends

  func testARequestSaysOnlyWhichBytes() throws {
    let model = try madeUp()
    // A sink set up and in use, so that there is something to give away.
    CaptureSettings.pushEnabled = true
    CaptureSettings.pushAddress = "https://sink.example:9"
    CaptureSettings.pushCertificate = "00ff00ff"
    XCTAssertNil(download(model))
    XCTAssertFalse(StandIn.seen.isEmpty)
    for r in StandIn.seen {
      XCTAssertEqual(r.url?.scheme, "https")
      XCTAssertEqual(r.url?.host, "files.example")
      XCTAssertNil(r.url?.query)
      XCTAssertEqual(r.httpMethod, "GET")
      XCTAssertNil(r.httpBody)
      let headers = r.allHTTPHeaderFields ?? [:]
      XCTAssertTrue(Set(headers.keys)
        .isSubset(of: ["Range", "User-Agent", "Accept", "Accept-Language", "Accept-Encoding"]),
        "\(headers.keys)")
      XCTAssertEqual(headers["User-Agent"], "model-download")
      XCTAssertEqual(headers["Accept-Language"], "en")
      XCTAssertNil(headers["Authorization"])
      XCTAssertNil(headers["Cookie"])
    }
  }

  func testTheSystemDecidesWhomToTrustAndNothingIsKept() {
    let d = PublicModelDownloader(configuration: .ephemeral, staging: { _ in nil },
                                  report: { _, _ in }, finished: { _ in })
    defer { d.invalidate() }
    // Answering a challenge is how the sink's certificate is pinned: this one never does.
    for selector in ["URLSession:didReceiveChallenge:completionHandler:",
                     "URLSession:task:didReceiveChallenge:completionHandler:"] {
      XCTAssertFalse(d.responds(to: NSSelectorFromString(selector)), selector)
    }
    XCTAssertTrue(ModelDownloader.shared
      .responds(to: NSSelectorFromString("URLSession:didReceiveChallenge:completionHandler:")),
      "the names above are the ones a session looks for")
    let c = PublicModel.configure(.default)
    XCTAssertNil(c.httpCookieStorage)
    XCTAssertFalse(c.httpShouldSetCookies)
    XCTAssertNil(c.urlCredentialStorage)
    XCTAssertNil(c.urlCache)
    XCTAssertNil(c.httpAdditionalHeaders)
    XCTAssertFalse(c.allowsCellularAccess, "over a gigabyte: Wi-Fi only")
  }

  // MARK: - Arriving

  func testTheFilesArriveWhole() throws {
    let model = try madeUp()
    XCTAssertNil(download(model))
    XCTAssertTrue(MeaningModels.filesComplete(in: staging))
    XCTAssertTrue(MeaningModels.filesMatch(in: staging))
    XCTAssertEqual(StandIn.seen.count, 5, "four pieces and one")
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: staging.path)
      .filter { $0.hasPrefix(".") }, [], "no pieces left behind")
  }

  func testADownloadCutOffFetchesOnlyWhatIsMissing() throws {
    let model = try madeUp()
    StandIn.refuse = ["bytes=300-599"]
    guard case let .failed(why)? = download(model) else { return XCTFail("should have stopped") }
    XCTAssertTrue(why.hasPrefix("Hugging Face answered 503 at 70%"), why)
    StandIn.refuse = []
    StandIn.seen = []
    XCTAssertNil(download(model))
    XCTAssertEqual(StandIn.seen.map { $0.value(forHTTPHeaderField: "Range") }, ["bytes=300-599"])
    XCTAssertTrue(MeaningModels.filesMatch(in: staging))
  }

  func testAServerThatIgnoresTheRangeIsNotTakenForAPiece() throws {
    let model = try madeUp()
    StandIn.whole = true
    guard case .failed? = download(model) else { return XCTFail("should have stopped") }
    XCTAssertFalse(MeaningModels.filesComplete(in: staging))
  }

  func testJoiningCutOffCarriesOnWhereItWas() throws {
    let model = try madeUp()
    try model.stage(in: staging)
    let file = model.files[1]
    let pieces = PublicModel.pieces(file, size: 300)
    XCTAssertEqual(pieces.map { $0.range }, [0 ..< 300, 300 ..< 600, 600 ..< 900, 900 ..< 1000])
    // One piece is in and gone; the second was being written when the app stopped.
    try big[0 ..< 450].write(to: staging.appendingPathComponent(".joining-weights_big.bin"))
    for p in pieces.dropFirst() {
      try big[p.range].write(to: PublicModel.pieceURL(p, in: staging))
    }
    try words.write(to: staging.appendingPathComponent("words.json"))
    XCTAssertEqual(model.missing(in: staging, pieceSize: 300), [])
    try model.join(in: staging, pieceSize: 300)
    XCTAssertTrue(MeaningModels.filesMatch(in: staging))
  }

  func testJoiningWaitsForEveryPiece() throws {
    let model = try madeUp()
    try model.stage(in: staging)
    XCTAssertEqual(model.missing(in: staging, pieceSize: 300).count, 5)
    XCTAssertThrowsError(try model.join(in: staging, pieceSize: 300))
  }

  func testStagingKeepsItsOwnPartDownloadAndClearsAnothers() throws {
    let model = try madeUp()
    try model.stage(in: staging)
    let kept = staging.appendingPathComponent(".piece-words.json-0000")
    try words.write(to: kept)
    try model.stage(in: staging)
    XCTAssertTrue(FileManager.default.fileExists(atPath: kept.path))
    XCTAssertTrue(model.owns(staging))
    // The sink's manifest is another one, so what is there isn't this model's.
    try Data("{}".utf8).write(to: staging.appendingPathComponent("manifest.json"))
    XCTAssertFalse(model.owns(staging))
    try model.stage(in: staging)
    XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
  }

  // MARK: - Where a model comes from

  func testTheSinkIsTheSourceWhileSendingIsOn() throws {
    _ = try madeUp()
    CaptureSettings.pushEnabled = true
    XCTAssertNil(MeaningModels.publicSource(modelName))
    CaptureSettings.pushEnabled = false
    XCTAssertEqual(MeaningModels.publicSource(modelName)?.name, modelName)
    XCTAssertNil(MeaningModels.publicSource("bge-small-v2"))
    // A download begun from the public copy carries on there.
    CaptureSettings.pushEnabled = true
    let real = try XCTUnwrap(MeaningModels.staging(modelName))
    defer { try? FileManager.default.removeItem(at: real) }
    try XCTUnwrap(PublicModel.named(modelName)).stage(in: real)
    XCTAssertEqual(MeaningModels.publicSource(modelName)?.name, modelName)
  }

  // MARK: - What the settings offer

  private func titles() -> [String] { MeaningModels.options.map { $0.title } }

  func testWithNoServerTheSmallModelComesFromGitHub() {
    MeaningModels.packedRoot = nil
    MeaningModels.choice = nil
    CaptureSettings.pushEnabled = false
    MeaningModels.runsLargeModel = true
    XCTAssertEqual(MeaningModels.options.map { $0.name },
                   [MeaningModels.packedName, "qwen3-port-b"])
    XCTAssertEqual(titles(), ["Small model", "Qwen"])
    XCTAssertTrue(MeaningModels.options[0].detail.hasPrefix("From GitHub over Wi-Fi: about 65 MB."))
    XCTAssertTrue(MeaningModels.options[1].detail.contains("from Hugging Face"))
    // The server's small model, once it is in use here, keeps its row.
    MeaningModels.choice = "bge-small-v2"
    XCTAssertEqual(titles(), ["Small model", "Small model, from GitHub", "Qwen"])
  }

  func testWithAServerItsModelsReadAsBeforeAndTheOtherIsNamedApart() {
    MeaningModels.packedRoot = nil
    CaptureSettings.pushEnabled = true
    MeaningModels.runsLargeModel = true
    XCTAssertEqual(MeaningModels.options.filter { $0.name != MeaningModels.packedName },
                   MeaningModels.fromSink)
    XCTAssertEqual(titles(), ["Small model", "Small model, from GitHub", "Qwen"])
    XCTAssertNotNil(MeaningModels.publicSource(MeaningModels.packedName), "no sink has it")
    XCTAssertNil(MeaningModels.publicSource("bge-small-v2"))
    XCTAssertNil(MeaningModels.publicSource("qwen3-port-b"))
  }

  func testTheLargeModelIsOfferedOnlyWhereItRuns() {
    MeaningModels.runsLargeModel = false
    for push in [true, false] {
      CaptureSettings.pushEnabled = push
      XCTAssertFalse(MeaningModels.options.contains { $0.name == "qwen3-port-b" })
      XCTAssertTrue(MeaningModels.options.contains { $0.name == MeaningModels.packedName })
    }
  }

  func testTheFooterSpeaksOfAServerOnlyWhereThereIsOne() {
    let server = "until the server answers"
    XCTAssertTrue(MeaningModels.footer(sending: true, fetchedData: false, hasData: false)
      .contains(server))
    XCTAssertTrue(MeaningModels.footer(sending: false, fetchedData: true, hasData: true)
      .contains(server))
    let alone = MeaningModels.footer(sending: false, fetchedData: false, hasData: true)
    XCTAssertFalse(alone.contains("server"))
    XCTAssertFalse(alone.contains("doesn't have"))
    XCTAssertTrue(MeaningModels.footer(sending: false, fetchedData: false, hasData: false)
      .contains("does nothing without the meaning data"))
  }

  func testTheOffRowSpeaksOfAServerOnlyWhereThereIsOne() {
    let server = "Those few wait for the server"
    XCTAssertEqual(MeaningModels.offDetail(sending: true, fromServer: false), server)
    XCTAssertEqual(MeaningModels.offDetail(sending: false, fromServer: true), server)
    XCTAssertEqual(MeaningModels.offDetail(sending: false, fromServer: false),
                   "Those few get no label")
  }
}

/// Answers for the public server, by byte range.
private final class StandIn: URLProtocol {
  static var files = [String: Data]()
  static var refuse = Set<String>()
  static var whole = false
  private static let lock = NSLock()
  private static var requests = [URLRequest]()
  static var seen: [URLRequest] {
    get {
      lock.lock()
      defer { lock.unlock() }
      return requests
    }
    set {
      lock.lock()
      requests = newValue
      lock.unlock()
    }
  }

  static func reset() {
    files = [:]
    refuse = []
    whole = false
    seen = []
  }

  override class func canInit(with _: URLRequest) -> Bool { true }
  override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
  override func stopLoading() {}

  override func startLoading() {
    Self.lock.lock()
    Self.requests.append(request)
    Self.lock.unlock()
    let range = request.value(forHTTPHeaderField: "Range") ?? ""
    let ends = range.dropFirst("bytes=".count).split(separator: "-").compactMap { Int($0) }
    var (status, body) = (404, Data())
    if Self.refuse.contains(range) {
      status = 503
    } else if let file = Self.files[request.url?.path ?? ""], ends.count == 2 {
      (status, body) = Self.whole ? (200, file) : (206, file[ends[0] ... ends[1]])
    }
    guard let url = request.url,
          let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil,
                                         headerFields: ["Content-Length": "\(body.count)"])
    else { return }
    client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
    client?.urlProtocol(self, didLoad: body)
    client?.urlProtocolDidFinishLoading(self)
  }
}
