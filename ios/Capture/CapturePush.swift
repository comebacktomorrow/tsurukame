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
import Foundation
import Security

// FORK-ONLY. Stage 7 of PLAN.md (CAPTURE.md section 2.7): post the log's own
// lines to the sink's receiver (practice-sink `sink serve`).
//
// - **Off until it is an act.** It needs the switch, an address and the sink's token, all set by
//   the learner. Posting is the "explicit decision" section 4 asks for before `submitted_text`,
//   the edit trail and notes leave the device.
// - **Fire-and-forget.** Off the main thread, a short timeout, stops at the first failure, never
//   retries in a loop, never surfaces anything during a review. The settings screen shows how the
//   last push went.
// - **No queue.** Everything after the `pushed_through_seq` watermark is sent, oldest first, in
//   batches; the watermark moves only when the sink answers 2xx. A failed push is sent again next
//   time, which the sink's idempotent import makes harmless.
// - **Never a credential.** Each batch is checked the way the sink's own import guard checks a
//   line, and refused whole if anything looks like one. Nothing here ever should; this is the one
//   place a mistake would put it on a wire.
enum CapturePush {
  static let batchLimit = 1000
  static let timeout: TimeInterval = 15

  enum Outcome: Equatable {
    case off
    case busy
    case nothingToSend
    case sent(Int)
    case failed(String)
  }

  private static let queue = DispatchQueue(label: "capture.push")
  private static var inFlight = false

  /// Pushes if the learner has turned it on. `completion` runs off the main thread. Without a
  /// `session`, one that honours the accepted certificate (`CertificatePin`) is made for it.
  static func pushIfEnabled(store: CaptureStore, session: URLSession? = nil,
                            completion: ((Outcome) -> Void)? = nil) {
    guard CaptureSettings.pushEnabled, let token = PushToken.read(),
          let url = eventsURL(CaptureSettings.pushAddress) else {
      completion?(.off)
      return
    }
    let pinned = session == nil ? CertificatePin.session() : nil
    push(store: store, url: url, token: token, session: session ?? pinned!.session) { outcome in
      pinned?.session.finishTasksAndInvalidate()
      if case .failed = outcome, pinned?.delegate.refused != nil {
        let message = "The server's certificate is not the one accepted"
        store.recordPushError(message)
        completion?(.failed(message))
        return
      }
      completion?(outcome)
    }
  }

  /// The core, with everything passed in.
  static func push(store: CaptureStore, url: URL, token: String, session: URLSession,
                   completion: ((Outcome) -> Void)?) {
    queue.async {
      guard !inFlight else {
        completion?(.busy)
        return
      }
      inFlight = true
      sendNext(store: store, url: url, token: token, session: session, sent: 0) { outcome in
        queue.async { inFlight = false }
        completion?(outcome)
      }
    }
  }

  private static func sendNext(store: CaptureStore, url: URL, token: String, session: URLSession,
                               sent: Int, finish: @escaping (Outcome) -> Void) {
    guard let batch = store.nextPushBatch(limit: batchLimit) else {
      finish(sent == 0 ? .nothingToSend : .sent(sent))
      return
    }
    if containsCredential(batch.body) {
      let message = "Not sent: a line looked like it held a credential"
      store.recordPushError(message)
      finish(.failed(message))
      return
    }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/x-ndjson", forHTTPHeaderField: "Content-Type")
    request.httpBody = batch.body
    session.dataTask(with: request) { _, response, error in
      if let error = error {
        store.recordPushError(error.localizedDescription)
        finish(.failed(error.localizedDescription))
        return
      }
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      guard (200 ..< 300).contains(status) else {
        let message = status == 401 ? "The server refused the token" :
          "The server answered \(status)"
        store.recordPushError(message)
        finish(.failed(message))
        return
      }
      store.markPushed(through: batch.throughSeq)
      sendNext(store: store, url: url, token: token, session: session, sent: sent + batch.count,
               finish: finish)
    }.resume()
  }

  // MARK: - Addresses

  /// `http://host:port` as typed, with or without a trailing slash; nil unless it is http(s)
  /// with a host.
  static func baseURL(_ typed: String) -> URL? {
    var text = typed.trimmingCharacters(in: .whitespacesAndNewlines)
    while text.hasSuffix("/") { text.removeLast() }
    guard let url = URL(string: text), let scheme = url.scheme?.lowercased(),
          scheme == "http" || scheme == "https", url.host?.isEmpty == false else { return nil }
    return url
  }

  static func eventsURL(_ typed: String) -> URL? {
    baseURL(typed)?.appendingPathComponent("v1/events")
  }

  static func pingURL(_ typed: String) -> URL? {
    baseURL(typed)?.appendingPathComponent("v1/ping")
  }

  static func labelsURL(_ typed: String) -> URL? {
    baseURL(typed)?.appendingPathComponent("v1/labels")
  }

  /// On-device meaning models (MeaningModel.swift).
  static func meaningModelsURL(_ typed: String) -> URL? {
    baseURL(typed)?.appendingPathComponent("v1/meaning-models")
  }

  /// The terrain data the device's own meaning labels read (MeaningBundle.swift).
  static func meaningBundleURL(_ typed: String) -> URL? {
    baseURL(typed)?.appendingPathComponent("v1/meaning-bundle")
  }

  /// The learner's kanji swaps, for the tile finder (`KanjiSwaps`, batch 3 C).
  static func kanjiSwapsURL(_ typed: String) -> URL? {
    baseURL(typed)?.appendingPathComponent("v1/kanji-swaps")
  }

  /// The sink's pacing rates, for a thin capture log (`LessonPacing`, D67).
  static func pacingURL(_ typed: String) -> URL? {
    baseURL(typed)?.appendingPathComponent("v1/pacing")
  }

  /// The open custody plans for this device (`CustodyPlans`, F4).
  static func planURL(_ typed: String) -> URL? {
    baseURL(typed)?.appendingPathComponent("v1/plan")
  }

  // MARK: - Labels from the sink

  /// One wrong answer to ask the sink about.
  struct LabelRequest {
    let attemptId: UUID
    let subjectId: Int64
    let typed: String
    /// `meaning` (nearness in English, by the labels service's model) or `reading` (where each
    /// kanji's sound came from, by the terrain; practice-sink READING-SPLIT.md). The sink treats
    /// an item without one as a meaning, as builds before 2026-09-26 sent them.
    let axis: TaskType

    var axisName: String { axis == .reading ? "reading" : "meaning" }
  }

  /// The request body, as practice-sink test/fixtures/labels-contract.json has it.
  static func labelsBody(_ requests: [LabelRequest], learnt: [Int64]) -> [String: Any] {
    [
      "learnt": learnt,
      "items": requests.map { ["id": $0.attemptId.captureString, "subject_id": $0.subjectId,
                               "typed": $0.typed, "axis": $0.axisName] },
    ]
  }

  /// Asks the sink for labels the device cannot make: a meaning's nearness in English (the
  /// labels service's model), and where a reading's sound came from (the terrain). Only with
  /// sending on; nothing is asked otherwise, and any failure is silent: the summary keeps the
  /// device's own labels. `completion` runs off the main thread, with a label (or none) per
  /// attempt id.
  static func requestLabels(_ requests: [LabelRequest], learnt: [Int64],
                            completion: @escaping ([UUID: SinkLabel]) -> Void) {
    requestLabels(requests, learnt: learnt) { labels, _, _ in completion(labels) }
  }

  /// The same, also saying whether the sink answered at all: when it didn't, the summary may ask
  /// the on-device model instead (offline meaning labels). When it did, the third value is the
  /// attempts it could not ask about (its labels service or terrain down: `unavailable`,
  /// 2026-11-30), which are not the same as "nothing to say".
  static func requestLabels(_ requests: [LabelRequest], learnt: [Int64],
                            reached completion: @escaping ([UUID: SinkLabel], Bool, Set<UUID>)
                              -> Void) {
    guard !requests.isEmpty, CaptureSettings.pushEnabled, let token = PushToken.read(),
          let url = labelsURL(CaptureSettings.pushAddress) else {
      completion([:], false, [])
      return
    }
    let body = labelsBody(requests, learnt: learnt)
    guard let data = try? JSONSerialization.data(withJSONObject: body),
          !containsCredential(data) else {
      completion([:], false, [])
      return
    }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: timeout)
    request.httpMethod = "POST"
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    request.setValue("application/json", forHTTPHeaderField: "Content-Type")
    request.httpBody = data
    let pinned = CertificatePin.session()
    pinned.session.dataTask(with: request) { data, response, _ in
      pinned.session.finishTasksAndInvalidate()
      guard (response as? HTTPURLResponse)?.statusCode == 200, let data = data else {
        completion([:], false, [])
        return
      }
      completion(parseLabels(data), true, parseUnavailable(data))
    }.resume()
  }

  /// One label from the sink.
  struct SinkLabel: Equatable {
    let text: String
    let version: String?
    /// Whether it names where the answer came from (a reading label's `sourced`,
    /// READING-SPLIT.md §5). A meaning label does not say, and counts as sourced.
    let sourced: Bool
    /// The label's class: `other_direction` is a verb answered as its transitivity partner
    /// (meaning labels v3), which the device's own exact-English label cannot say.
    var labelClass: String? = nil
    /// For a reading (2026-11-17, pair screen v2): the character of the one kanji the sink's
    /// reading split blames for the whole error (practice-sink READING-SPLIT.md), or nil when it
    /// blames more than one or none. The pair screen pre-fills "which part" from it.
    var part: String? = nil

    /// What the summary shows in its place: for a reading, the device's kana diff stays
    /// recorded beside the sink's words, so the sink's label check still has it. `names` is the
    /// item the device's own label named, kept when the sink's words still name it.
    func shown(kana: SystemLabel?, names: Int64? = nil) -> ShownLabel {
      ShownLabel(text: text, kana: kana, source: "sink", version: version, names: names)
    }

    /// Whether this replaces what the device shows. A meaning label fills a row the device left
    /// empty, and replaces the device's "Same English as 倒す" when it says that is the other
    /// direction. A reading label replaces the device's own only when it names a source: a shape,
    /// a dropped kanji or another item's reading the device already says by itself.
    func replaces(_ device: ShownLabel?, axis: TaskType) -> Bool {
      axis == .reading ? sourced : device == nil || labelClass == "other_direction"
    }
  }

  /// The sink's answer: {"labels": {attempt id: {text, version, sourced, class, part} or null}}.
  static func parseLabels(_ data: Data) -> [UUID: SinkLabel] {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let labels = json["labels"] as? [String: Any] else { return [:] }
    var out = [UUID: SinkLabel]()
    for (key, value) in labels {
      guard let id = UUID(uuidString: key), let label = value as? [String: Any],
            let text = label["text"] as? String, !text.isEmpty else { continue }
      out[id] = SinkLabel(text: text, version: label["version"] as? String,
                          sourced: label["sourced"] as? Bool ?? true,
                          labelClass: label["class"] as? String,
                          part: (label["part"] as? String).flatMap { $0.isEmpty ? nil : $0 })
    }
    return out
  }

  /// The attempts the offline model is asked about after the sink's answer: meanings only, and
  /// only with a model ready. Every meaning when the sink could not be reached; otherwise the ones
  /// it listed as `unavailable` (its labels service down), which are not "nothing to say".
  static func offlineMeanings(_ asks: [(attemptId: UUID, axis: TaskType)], reached: Bool,
                              unavailable: Set<UUID>, modelReady: Bool) -> Set<UUID> {
    guard modelReady else { return [] }
    return Set(asks
      .filter { $0.axis == .meaning && (!reached || unavailable.contains($0.attemptId)) }
      .map { $0.attemptId })
  }

  /// The attempts the sink could not ask about (2026-11-30): {"unavailable": [attempt id]},
  /// absent when it answered for every one.
  static func parseUnavailable(_ data: Data) -> Set<UUID> {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let ids = json["unavailable"] as? [String] else { return [] }
    return Set(ids.compactMap(UUID.init(uuidString:)))
  }

  /// Capture settings' word for where syncing stands. `stats` are those of the copy at `place`;
  /// `stopped` is iCloud waiting for the learner to decide (`CaptureCloud.Stop`).
  static func syncSummary(place: CaptureSettings.SyncPlace, stats: CaptureStore.Stats,
                          importing: Bool, stopped: Bool = false) -> String {
    if importing { return "Importing" }
    guard place != .phone else { return "This phone only" }
    if stopped { return "Stopped" }
    if stats.lastPushError != nil { return "Failed" }
    return stats.unpushedCount == 0 ? "Up to date" : "\(stats.unpushedCount) waiting"
  }

  // MARK: - Test connection

  /// What the sink's ping says.
  struct Connection: Equatable {
    let events: Int
    /// Whether this phone may import its history now. An older sink doesn't say, which is no.
    let mayRestore: Bool
  }

  static func parsePing(_ data: Data) -> Connection? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          json["ok"] as? Bool == true else { return nil }
    return Connection(events: json["events"] as? Int ?? 0,
                      mayRestore: json["restore"] as? Bool ?? false)
  }

  /// Asks the sink whether it knows this token. Succeeds with what its ping says. When the
  /// server's certificate is neither trusted by the system nor the accepted one, the failure
  /// carries its fingerprint, so the learner can compare it and accept it.
  static func testConnection(address: String, token: String,
                             completion: @escaping (Result<Connection, PushError>) -> Void) {
    guard let url = pingURL(address) else {
      completion(.failure(PushError("That is not an http:// or https:// address")))
      return
    }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: timeout)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    let pinned = CertificatePin.session()
    pinned.session.dataTask(with: request) { data, response, error in
      pinned.session.finishTasksAndInvalidate()
      if let error = error {
        if let presented = pinned.delegate.refused {
          completion(.failure(PushError("The server's certificate has not been accepted",
                                        certificate: presented)))
        } else {
          completion(.failure(PushError(error.localizedDescription)))
        }
        return
      }
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      guard status == 200, let connection = data.flatMap(parsePing) else {
        completion(.failure(PushError(status == 401 ? "The server refused the token"
            : "The server answered \(status)")))
        return
      }
      completion(.success(connection))
    }.resume()
  }

  struct PushError: Error, Equatable {
    let message: String
    /// The fingerprint of a certificate that was refused, to offer for accepting.
    var certificate: String?
    init(_ message: String, certificate: String? = nil) {
      self.message = message
      self.certificate = certificate
    }
  }

  // MARK: - The credential guard

  /// The same test as practice-sink's import guard (src/ingest.js): an Authorization-looking
  /// text anywhere, or a credential-looking key at any depth of any line.
  static func containsCredential(_ body: Data) -> Bool {
    guard let text = String(data: body, encoding: .utf8) else { return true }
    if text.range(of: #"token\s+token=|authorization\s*:"#,
                  options: [.regularExpression, .caseInsensitive]) != nil { return true }
    for line in text.split(separator: "\n") where !line.isEmpty {
      guard let json = try? JSONSerialization.jsonObject(with: Data(line.utf8)) else { return true }
      if hasCredentialKey(json) { return true }
    }
    return false
  }

  private static func hasCredentialKey(_ value: Any) -> Bool {
    if let array = value as? [Any] { return array.contains(where: hasCredentialKey) }
    if let object = value as? [String: Any] {
      return object.contains { key, value in
        key.range(of: #"token|password|secret|authorization|api[_-]?key"#,
                  options: [.regularExpression, .caseInsensitive]) != nil || hasCredentialKey(value)
      }
    }
    return false
  }
}

/// The sink's push token, in the Keychain: it is a credential, and UserDefaults is a plist.
/// Never WaniKani's token, which the sink neither needs nor accepts.
enum PushToken {
  private static let service = "com.comebacktomorrow.capture-push"
  private static let account = "sink"

  static func read() -> String? {
    let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: service,
                                kSecAttrAccount as String: account,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
    var item: CFTypeRef?
    guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess,
          let data = item as? Data, let token = String(data: data, encoding: .utf8),
          !token.isEmpty else { return nil }
    return token
  }

  /// Stores `token`, or removes it when empty.
  @discardableResult static func write(_ token: String) -> Bool {
    let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                               kSecAttrService as String: service,
                               kSecAttrAccount as String: account]
    SecItemDelete(base as CFDictionary)
    let trimmed = token.trimmingCharacters(in: .whitespacesAndNewlines)
    guard !trimmed.isEmpty else { return true }
    var add = base
    add[kSecValueData as String] = Data(trimmed.utf8)
    add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
    return SecItemAdd(add as CFDictionary, nil) == errSecSuccess
  }
}

/// The sink's own certificate, accepted once by the learner and required from then on (David,
/// 2026-09-24: "https with an unsigned accepted switch"). The sink's certificate is self-signed,
/// so the system cannot vouch for it; instead the learner compares its fingerprint with the one
/// the sink prints when it starts, and accepts it. After that only that exact certificate is
/// trusted for pushing, which is stronger than trusting any certificate authority. A certificate
/// the system does trust is accepted as usual while nothing is pinned.
enum CertificatePin {
  /// SHA-256 of the certificate's DER bytes, as upper-case hex pairs joined by colons: the form
  /// the sink prints (Node's `fingerprint256`) and `openssl x509 -fingerprint -sha256` shows.
  static func fingerprint(_ certificate: SecCertificate) -> String {
    let der = SecCertificateCopyData(certificate) as Data
    return SHA256.hash(data: der).map { String(format: "%02X", $0) }.joined(separator: ":")
  }

  /// Whether to go ahead. With a pin, only that certificate, whatever the system thinks of it.
  static func accept(pinned: String?, presented: String, systemTrusted: Bool) -> Bool {
    if let pinned = pinned, !pinned.isEmpty { return presented == pinned }
    return systemTrusted
  }

  final class Delegate: NSObject, URLSessionDelegate {
    let pinned: String?
    /// The fingerprint of a certificate this session refused, if it refused one.
    private(set) var refused: String?

    init(pinned: String?) {
      self.pinned = pinned
    }

    func urlSession(_: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition,
                                                  URLCredential?) -> Void) {
      guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            let trust = challenge.protectionSpace.serverTrust,
            let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
        completionHandler(.performDefaultHandling, nil)
        return
      }
      let presented = CertificatePin.fingerprint(leaf)
      let systemTrusted = SecTrustEvaluateWithError(trust, nil)
      if CertificatePin.accept(pinned: pinned, presented: presented, systemTrusted: systemTrusted) {
        completionHandler(.useCredential, URLCredential(trust: trust))
      } else {
        refused = presented
        completionHandler(.cancelAuthenticationChallenge, nil)
      }
    }
  }

  /// A session for one push or test, honouring the accepted certificate. Invalidate it after use.
  static func session() -> (session: URLSession, delegate: Delegate) {
    let pin = CaptureSettings.pushCertificate
    let delegate = Delegate(pinned: pin.isEmpty ? nil : pin)
    let configuration = URLSessionConfiguration.ephemeral
    configuration.timeoutIntervalForRequest = CapturePush.timeout
    return (URLSession(configuration: configuration, delegate: delegate, delegateQueue: nil),
            delegate)
  }
}

// MARK: - Kanji swaps (batch 3, section C)

/// FORK-ONLY. The learner's kanji swaps (batch 3, section C): the kanji a word's wrong reading went
/// wrong on, and the kanji given in its place (脱衣 typed だつふく: 衣 → 服), as the sink works them
/// out from every captured answer and every pick's part (practice-sink `swaps.js`,
/// `GET /v1/kanji-swaps`). The tile finder offers them as `swapped_before`.
///
/// Kept in Application Support (out of backups) as the sink sent it, with its ETag, and fetched
/// again
/// at most once a session, only with sending on. Without it, or before it arrives, the finder is
/// as it was.
enum KanjiSwaps {
  /// One swap: `given` was given in place of `meant`, in `word`. `named` when it came from a pick
  /// rather than the typed reading (the only ones a meaning answer reads).
  struct Swap: Equatable {
    let meant: Int64
    let given: Int64
    let word: Int64
    let named: Bool
  }

  static var fileURL: URL? {
    FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first?
      .appendingPathComponent("capture/kanji-swaps.json")
  }

  private static let etagKey = "kanjiSwapsETag"
  private static let lock = NSLock()
  private static var fetchedThisRun = false

  /// The saved swaps by the kanji that went wrong, or empty when there are none.
  static func load(from url: URL? = fileURL) -> [Int64: [Swap]] {
    guard let url = url, let data = try? Data(contentsOf: url) else { return [:] }
    return parse(data) ?? [:]
  }

  /// `{version, terrain, swaps: [{meant, given, word, via, source, day}]}`, by `meant`, oldest
  /// first. Nil when it is not that.
  static func parse(_ data: Data) -> [Int64: [Swap]]? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let rows = json["swaps"] as? [[String: Any]] else { return nil }
    var out = [Int64: [Swap]]()
    for row in rows {
      guard let meant = (row["meant"] as? NSNumber)?.int64Value,
            let given = (row["given"] as? NSNumber)?.int64Value, meant != given,
            let word = (row["word"] as? NSNumber)?.int64Value else { continue }
      out[meant, default: []].append(Swap(meant: meant, given: given, word: word,
                                          named: row["source"] as? String == "named"))
    }
    return out
  }

  /// Asks the sink for the swaps, once per run of the app, with the ETag held (an unchanged set
  /// costs a 304). Silent on any failure: the saved swaps, or none, stay.
  static func refresh() {
    lock.lock()
    if fetchedThisRun {
      lock.unlock()
      return
    }
    fetchedThisRun = true
    lock.unlock()
    guard CaptureSettings.pushEnabled, let token = PushToken.read(),
          let url = CapturePush.kanjiSwapsURL(CaptureSettings.pushAddress),
          let target = fileURL else { return }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: 30)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    if FileManager.default.fileExists(atPath: target.path),
       let etag = UserDefaults.standard.string(forKey: etagKey) {
      request.setValue(etag, forHTTPHeaderField: "If-None-Match")
    }
    let pinned = CertificatePin.session()
    pinned.session.dataTask(with: request) { data, response, _ in
      pinned.session.finishTasksAndInvalidate()
      guard let http = response as? HTTPURLResponse, http.statusCode == 200, let data = data,
            parse(data) != nil else { return }
      try? FileManager.default.createDirectory(at: target.deletingLastPathComponent(),
                                               withIntermediateDirectories: true)
      var url = target
      guard (try? data.write(to: url, options: .atomic)) != nil else { return }
      var values = URLResourceValues()
      values.isExcludedFromBackup = true
      try? url.setResourceValues(values)
      UserDefaults.standard.set(http.value(forHTTPHeaderField: "Etag"), forKey: etagKey)
    }.resume()
  }
}
