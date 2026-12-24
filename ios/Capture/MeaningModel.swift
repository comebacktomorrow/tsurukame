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

import CoreML
import CryptoKit
import Foundation
import UIKit
import UserNotifications

// FORK-ONLY. Offline meaning labels (Japanese Apps "Meaning labels on the phone: snap first
// (plan)", build step 4): a language model on the phone for the few wrong meanings that need one
// when the sink can't be reached. Off by default; the learner picks one in Capture settings:
// - the distilled small model (bge-small v2, about 64 MB), or
// - the stock Qwen3-Embedding port the terrain's own vectors come from (about 1.15 GB, and a
//   Neural Engine cache of about 2 GB that iOS builds on first load).
// Both are fetched from the paired sink (practice-sink src/meaningmodels.js). A third, the small
// model
// trained on JMdict alone, can come with the app (PackedData/README.md) and is read where it is.
// Each is checked file by file against its manifest's sha256, compiled for this phone, and
// self-tested against known vectors before it counts as ready. Each gives a unit vector in the
// terrain's Qwen space for a typed
// answer, which the label rules (MeaningLabels.swift) read as they read the sink's.
enum MeaningModels {
  /// The models a learner can choose, in the order shown.
  struct Option: Equatable {
    let name: String
    let title: String
    let detail: String
  }

  /// Our own small model that anyone may have (trained on JMdict alone). It can come with the app;
  /// otherwise the app fetches it from GitHub. No sink has it.
  static let packedName = "bge-small-jmdict"

  private static let sinkSmall = "bge-small-v2"
  private static let large = "qwen3-port-b"

  /// Whether this iOS can read the large model's file (Core ML specification 8). Tests replace it.
  static var runsLargeModel: Bool = {
    if #available(iOS 17.0, *) { return true }
    return false
  }()

  /// What the learner can choose from: with a packed model, that first. The sink's own small model
  /// is left out only when nothing here could supply it, and the large one where it can't run.
  static var options: [Option] {
    let sinkSmallHere = CaptureSettings.pushEnabled || choice == sinkSmall ||
      state(sinkSmall) != .notDownloaded
    var fetched = fromSink.map { o in
      publicSource(o.name) == nil ? o : Option(name: o.name, title: o.title, detail: publicDetail)
    }.filter { ($0.name != sinkSmall || sinkSmallHere) && ($0.name != large || runsLargeModel) }
    if packed(packedName) != nil {
      return [Option(name: packedName, title: "Small model, in the app",
                     detail: "Nothing to download. Labels most of the few meanings the data " +
                       "can't.")] + fetched
    }
    if PublicModel.named(packedName) != nil {
      // Beside the sink's own small model, the title says which is which.
      fetched.insert(Option(name: packedName,
                            title: sinkSmallHere ? "Small model, from GitHub" : "Small model",
                            detail: CaptureSettings.pushEnabled ? githubBesideSink : githubDetail),
                     at: sinkSmallHere ? 1 : 0)
    }
    return fetched
  }

  static let fromSink = [
    Option(name: "bge-small-v2", title: "Small model",
           detail: "About 64 MB. Agrees with the server on most answers; close calls wait for it."),
    Option(name: "qwen3-port-b", title: "Qwen",
           detail: "The server's own model: about 1.15 GB, plus about 2 GB that iOS builds on " +
             "first use."),
  ]

  private static let publicDetail = "The larger model, from Hugging Face over Wi-Fi: about " +
    "1.2 GB, plus about 2 GB that iOS builds on first use."

  /// Below the choices. `fetchedData`: the meaning data came from a server, so there is one, though
  /// sending may be off.
  static func footer(sending: Bool, fetchedData: Bool, hasData: Bool) -> String {
    if sending || fetchedData {
      return "Only used when the server can't be reached, for the few wrong meanings " +
        "that need a language model (most are labelled from the meaning data alone). " +
        "Labels this model isn't sure of show as \"close call\" until the server answers."
    }
    let what =
      "For the few wrong meanings that need a language model (most are labelled from the " +
      "meaning data alone). Labels this model isn't sure of show as \"close call\"."
    return hasData ? what :
      what + " A model does nothing without the meaning data, which this app doesn't have."
  }

  /// The Off row's second line. `fromServer`: the meaning data here came from a server, so there is
  /// one, though sending may be off.
  static func offDetail(sending: Bool, fromServer: Bool) -> String {
    sending || fromServer ? "Those few wait for the server" : "Those few get no label"
  }

  private static let githubDetail = "From GitHub over Wi-Fi: about 65 MB. Labels most of the few " +
    "meanings the data can't."
  private static let githubBesideSink = "For a server without a small model of its own. About " +
    "65 MB over Wi-Fi."

  /// The public copy a tap on `name` would fetch: with sending off, for one no sink has, or once
  /// its download was begun there. Otherwise the sink is the source, unless the learner asks for
  /// the public one.
  static func publicSource(_ name: String) -> PublicModel? {
    guard let model = PublicModel.named(name) else { return nil }
    if !CaptureSettings.pushEnabled || name == packedName { return model }
    return staging(name).map(model.owns) == true ? model : nil
  }

  /// An offline label whose deciding cosines sit this close to a cut-off is a close call.
  static let closeCall: Float = 0.01

  private static let choiceKey = "captureOfflineMeaningModel"
  /// The chosen model's name, or nil when offline meaning labels are off.
  static var choice: String? {
    get { UserDefaults.standard.string(forKey: choiceKey) }
    set { UserDefaults.standard.set(newValue, forKey: choiceKey) }
  }

  static var root: URL? {
    try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true)
      .appendingPathComponent("capture/models", isDirectory: true)
  }

  /// Where a downloaded model lives, there or not.
  static func directory(_ name: String) -> URL? { root?.appendingPathComponent(name) }

  /// The folder of models that came with the app. Tests replace it.
  static var packedRoot: URL? = Bundle.main.resourceURL?.appendingPathComponent("PackedData")

  /// A model that came with the app, or nil. Read-only.
  static func packed(_ name: String) -> URL? {
    packedRoot?.appendingPathComponent(name).existing(with: "manifest.json")
  }

  /// The folder a model's files are read from: a downloaded copy if there is one, else the app's.
  static func folder(_ name: String) -> URL? {
    directory(name)?.existing(with: "manifest.json") ?? packed(name)
  }

  /// Where the compiled model goes: beside a downloaded one's files; for one in the app, which
  /// can't
  /// be written to, a folder of its own.
  static func compiledURL(_ name: String, in dir: URL) -> URL? {
    guard let app = packed(name), dir.standardizedFileURL == app.standardizedFileURL else {
      return dir.appendingPathComponent("compiled.mlmodelc")
    }
    return root?.appendingPathComponent("\(name).prepared/compiled.mlmodelc")
  }

  // MARK: - State

  enum State: Equatable {
    case notDownloaded
    /// The share arrived, and roughly how long the rest will take once that can be told.
    case downloading(Double, eta: TimeInterval?)
    case preparing
    case ready
    case failed(String)
  }

  private static let lock = NSLock()
  private static var working = [String: State]()
  private static var loaded: (name: String, embedder: MeaningEmbedder)?

  private static func readyKey(_ name: String) -> String { "captureMeaningModelReady.\(name)" }

  /// Why the last install failed, per model, while the app runs.
  static var lastError = [String: String]()

  /// Where a model stands on this phone.
  static func state(_ name: String) -> State {
    lock.lock()
    defer { lock.unlock() }
    if let s = working[name] { return s }
    if UserDefaults.standard.string(forKey: readyKey(name)) == readyStamp(name) { return .ready }
    if let staging = staging(name),
       FileManager.default
       .fileExists(atPath: staging.appendingPathComponent("manifest.json").path) {
      if let model = PublicModel.named(name), model.owns(staging) {
        let fraction = PublicModelDownloader.shared.fraction(model)
        return PublicModelDownloader.shared.isRunning(name) ? .downloading(fraction, eta: nil)
          : .failed("Paused at \(Int((fraction * 100).rounded()))%: tap to resume")
      }
      // A download this app run didn't start: still going in the background session, or stopped.
      let fraction = ModelDownloader.shared.fraction(name)
      return ModelDownloader.shared.isRunning(name) ? .downloading(fraction, eta: nil)
        : .failed("Paused at \(Int((fraction * 100).rounded()))%: tap to resume")
    }
    if let dir = directory(name),
       FileManager.default.fileExists(atPath: dir.appendingPathComponent("manifest.json").path) {
      return .failed("Downloaded, not prepared yet: tap to prepare")
    }
    if packed(name) != nil { return .failed("Came with the app: tap to prepare") }
    return .notDownloaded
  }

  private static func set(_ name: String, _ s: State?) {
    lock.lock()
    working[name] = s
    lock.unlock()
  }

  /// A prepared model stays ready for one iOS build: a new one may drop the compiled cache.
  private static func readyStamp(_ name: String) -> String {
    let os = ProcessInfo.processInfo.operatingSystemVersionString
    let manifest = folder(name)
      .flatMap { try? Data(contentsOf: $0.appendingPathComponent("manifest.json")) }
    let digest = manifest
      .map { SHA256.hash(data: $0).map { String(format: "%02x", $0) }.joined() } ?? ""
    return "\(os) \(digest.prefix(16))"
  }

  static func manifest(_ name: String) -> [String: Any]? {
    guard let url = folder(name)?.appendingPathComponent("manifest.json"),
          let data = try? Data(contentsOf: url) else { return nil }
    return try? JSONSerialization.jsonObject(with: data) as? [String: Any]
  }

  static func bytesOnPhone(_ name: String) -> Int64 {
    guard let dir = directory(name),
          let e = FileManager.default
          .enumerator(at: dir, includingPropertiesForKeys: [.fileSizeKey]) else { return 0 }
    var total: Int64 = 0
    for case let url as URL in e {
      total += Int64((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
    }
    return total
  }

  /// Removes a model and everything prepared from it.
  static func remove(_ name: String) {
    lock.lock()
    if loaded?.name == name { loaded = nil }
    working[name] = nil
    lock.unlock()
    UserDefaults.standard.removeObject(forKey: readyKey(name))
    ModelDownloader.shared.cancel(name)
    if PublicModel.named(name) != nil { PublicModelDownloader.shared.cancel(name) }
    if let dir = directory(name) { try? FileManager.default.removeItem(at: dir) }
    if let dir = root?.appendingPathComponent("\(name).prepared") {
      try? FileManager.default.removeItem(at: dir)
    }
    if let dir = staging(name) { try? FileManager.default.removeItem(at: dir) }
  }

  // MARK: - Download and prepare

  /// Posted on the main thread whenever a model's state changes, so every screen showing it
  /// updates as it goes (David, 2026-11-29: the percentage didn't move).
  static let didChange = Notification.Name("MeaningModels.didChange")

  /// The folder a download fills before it becomes the model. Kept across attempts: a lost
  /// download resumes from the files it has and the part-file iOS kept (David, 2026-11-29).
  static func staging(_ name: String) -> URL? {
    root?.appendingPathComponent("\(name).partial", isDirectory: true)
  }

  private static var lastPosted = [String: Date]()

  /// Records a state and tells every screen. Progress at most twice a second.
  static func report(_ name: String, _ s: State) {
    switch s {
    case .ready, .failed: set(name, nil) // `state` reads the files and the ready stamp again
    default: set(name, s)
    }
    if case let .failed(why) = s { lastError[name] = why }
    DispatchQueue.main.async {
      if case .downloading = s, let last = lastPosted[name], Date().timeIntervalSince(last) < 0.5 {
        return
      }
      lastPosted[name] = Date()
      NotificationCenter.default.post(name: didChange, object: name)
    }
  }

  /// Fetches the model from the sink (its manifest, then each file, checked against its sha256),
  /// compiles it for this phone and self-tests it. Files come down in a background session, so
  /// they keep coming while the phone is locked or in another app; what has arrived is kept, and
  /// a part-file resumes where it stopped. Progress and the end come through `didChange`, and a
  /// notification says when it is ready.
  ///
  /// `fromPublic`: from where it was published instead (PublicModel.swift), though sending is on.
  static func install(_ name: String, fromPublic: Bool = false) {
    // It came with the app, and no copy was downloaded: only check and prepare it.
    if let app = packed(name), folder(name) == app {
      // A part-download from before the app carried it is of no use now.
      if PublicModel.named(name) != nil { PublicModelDownloader.shared.cancel(name) }
      if let part = staging(name) { try? FileManager.default.removeItem(at: part) }
      return finish(name)
    }
    if let model = publicSource(name) ?? (fromPublic ? PublicModel.named(name) : nil) {
      if case .failed = state(name),
         [staging(name), directory(name)].compactMap({ $0 }).contains(where: filesComplete) {
        return finish(name)
      }
      ModelNotice.askOnce()
      return PublicModelDownloader.shared.start(model)
    }
    guard CaptureSettings.pushEnabled, let token = PushToken.read(),
          let base = CapturePush.meaningModelsURL(CaptureSettings.pushAddress),
          let staging = staging(name) else {
      return report(name, .failed("Sending to the server is off"))
    }
    // Downloaded already, only not prepared (the app stopped first): just prepare it.
    if case .failed = state(name),
       let dir = [staging, directory(name)].compactMap({ $0 }).first(where: {
         FileManager.default.fileExists(atPath: $0.path)
       }), filesComplete(in: dir) {
      return finish(name)
    }
    report(name, .downloading(ModelDownloader.shared.fraction(name), eta: nil))
    ModelNotice.askOnce()
    fetch(base.appendingPathComponent(name).appendingPathComponent("manifest.json"),
          token: token) { data, error in
      guard let data = data,
            let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let files = manifest["files"] as? [[String: Any]] else {
        return report(name, .failed(error ?? "The server has no such model"))
      }
      let fm = FileManager.default
      // A different model on the sink: start again.
      let kept = try? Data(contentsOf: staging.appendingPathComponent("manifest.json"))
      if kept != data { try? fm.removeItem(at: staging) }
      do {
        try fm.createDirectory(at: staging, withIntermediateDirectories: true)
        try data.write(to: staging.appendingPathComponent("manifest.json"))
        var url = staging
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? url.setResourceValues(values)
      } catch {
        return report(name, .failed("Couldn't save the model"))
      }
      for entry in files {
        guard let path = entry["path"] as? String, !path.contains(".."),
              entry["sha256"] is String, entry["size"] is Int else {
          return report(name, .failed("The model's manifest is not one this app can read"))
        }
      }
      ModelDownloader.shared.start(name, base: base.appendingPathComponent(name), token: token)
    }
  }

  /// Every file the staged manifest lists is there at its size.
  static func filesComplete(in dir: URL) -> Bool {
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
          let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let files = manifest["files"] as? [[String: Any]] else { return false }
    return files.allSatisfy { entry in
      guard let path = entry["path"] as? String, let size = entry["size"] as? Int else {
        return false
      }
      return fileSize(dir.appendingPathComponent(path)) == size
    }
  }

  /// Every file the manifest lists is the one it lists, by sha256.
  static func filesMatch(in dir: URL) -> Bool {
    guard let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
          let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let files = manifest["files"] as? [[String: Any]], !files.isEmpty else { return false }
    return files.allSatisfy { entry in
      guard let path = entry["path"] as? String, let sha = entry["sha256"] as? String else {
        return false
      }
      return sha256(of: dir.appendingPathComponent(path)) == sha
    }
  }

  static func fileSize(_ url: URL) -> Int? {
    (try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int
  }

  /// Every file arrived: check each against its sha256, make it the model, prepare it, say so.
  static func finish(_ name: String) {
    report(name, .preparing)
    var background = UIBackgroundTaskIdentifier.invalid
    DispatchQueue.main.async {
      background = UIApplication.shared.beginBackgroundTask(withName: "prepare \(name)") {
        UIApplication.shared.endBackgroundTask(background)
      }
    }
    DispatchQueue.global(qos: .userInitiated).async {
      defer { DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(background) } }
      let fm = FileManager.default
      guard let target = directory(name) else { return report(name, .failed("No model folder")) }
      if let app = packed(name), folder(name) == app {
        guard filesMatch(in: app) else {
          return report(name, .failed("The app's copy is damaged: install the app again"))
        }
        return report(name, prepare(name))
      }
      if let staging = staging(name), fm.fileExists(atPath: staging.path) {
        guard let data = try? Data(contentsOf: staging.appendingPathComponent("manifest.json")),
              let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let files = manifest["files"] as? [[String: Any]] else {
          return report(name, .failed("The model's manifest is not one this app can read"))
        }
        for entry in files {
          guard let path = entry["path"] as? String, let sha = entry["sha256"] as? String,
                sha256(of: staging.appendingPathComponent(path)) == sha else {
            // Only the damaged file goes; the rest stay for the next try.
            if let path = entry["path"] as? String {
              try? fm.removeItem(at: staging.appendingPathComponent(path))
            }
            ModelNotice.post(name, ready: false)
            return report(name, .failed("A file arrived damaged: tap to fetch it again"))
          }
        }
        do {
          if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
          try fm.moveItem(at: staging, to: target)
        } catch {
          return report(name, .failed("Couldn't save the model"))
        }
      }
      let result = prepare(name)
      ModelNotice.post(name, ready: result == .ready)
      report(name, result)
    }
  }

  /// Compiles the downloaded package, loads it and runs the manifest's self-test.
  static func prepare(_ name: String, in folder: URL? = nil, remember: Bool = true) -> State {
    guard let dir = folder ?? self.folder(name),
          let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
          let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let packageName = manifest["model"] as? String,
          let compiled = compiledURL(name, in: dir)
    else { return .failed("No model on this phone") }
    do {
      var home = compiled.deletingLastPathComponent()
      if !FileManager.default.fileExists(atPath: home.path) {
        try FileManager.default.createDirectory(at: home, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? home.setResourceValues(values)
      }
      let temp = try MLModel.compileModel(at: dir.appendingPathComponent(packageName))
      try? FileManager.default.removeItem(at: compiled)
      try FileManager.default.moveItem(at: temp, to: compiled)
    } catch {
      return .failed("Core ML couldn't compile it")
    }
    guard let embedder = try? makeEmbedder(name, manifest: manifest, in: dir) else {
      return .failed("Core ML couldn't load it")
    }
    let floor = Float(manifest["selftest_min"] as? Double ?? 0.99)
    for test in manifest["selftest"] as? [[String: Any]] ?? [] {
      guard let text = test["text"] as? String, let want = test["vector"] as? [Double],
            let got = embedder.embed(text) else { return .failed("Self-test couldn't run") }
      let cos = zip(got, want).reduce(Float(0)) { $0 + $1.0 * Float($1.1) }
      if cos < floor { return .failed(String(format: "Self-test failed (%.4f on %@)", cos, text)) }
    }
    guard remember else { return .ready }
    UserDefaults.standard.set(readyStamp(name), forKey: readyKey(name))
    lock.lock()
    loaded = (name, embedder)
    lock.unlock()
    return .ready
  }

  /// The chosen model, ready and loaded (loading it if need be), or nil. Call off the main thread.
  static func readyEmbedder() -> (name: String, embedder: MeaningEmbedder)? {
    guard let name = choice, state(name) == .ready else { return nil }
    lock.lock()
    if let hit = loaded, hit.name == name {
      lock.unlock()
      return hit
    }
    lock.unlock()
    guard let manifest = manifest(name),
          let embedder = try? makeEmbedder(name, manifest: manifest) else {
      return nil
    }
    lock.lock()
    loaded = (name, embedder)
    lock.unlock()
    return (name, embedder)
  }

  /// Lets go of a loaded model (after a summary), so it doesn't hold memory between sessions.
  static func unload() {
    lock.lock()
    loaded = nil
    lock.unlock()
  }

  static func makeEmbedder(_ name: String, manifest: [String: Any],
                           in folder: URL? = nil) throws -> MeaningEmbedder {
    guard let dir = folder ?? self.folder(name), let compiled = compiledURL(name, in: dir) else {
      throw TokenizerError.unreadable(name)
    }
    let config = MLModelConfiguration()
    if #available(iOS 16.0, *) {
      config.computeUnits = .cpuAndNeuralEngine
    }
    let model = try MLModel(contentsOf: compiled, configuration: config)
    let tokenizerURL = dir
      .appendingPathComponent(manifest["tokenizer"] as? String ?? "tokenizer.json")
    switch manifest["kind"] as? String {
    case "student":
      return try StudentEmbedder(model: model,
                                 tokenizer: WordPieceTokenizer(tokenizerJSON: tokenizerURL),
                                 tokens: manifest["tokens"] as? Int ?? 34)
    case "qwen":
      guard #available(iOS 17.0, *) else { throw TokenizerError.unreadable("needs iOS 17") }
      guard let table = manifest["table"] as? [String: Any], let file = table["file"] as? String,
            let rows = table["rows"] as? Int, let dims = table["dims"] as? Int else {
        throw TokenizerError.unreadable("table")
      }
      return try QwenPortEmbedder(model: model,
                                  tokenizer: ByteLevelBPETokenizer(tokenizerJSON: tokenizerURL),
                                  prefix: manifest["prefix"] as? String ?? "",
                                  table: dir.appendingPathComponent(file), rows: rows, dims: dims,
                                  tokens: manifest["tokens"] as? Int ?? 64,
                                  slots: manifest["slots"] as? Int ?? 8)
    default:
      throw TokenizerError.unreadable("kind")
    }
  }

  // MARK: - Network

  private static func request(_ url: URL, token: String) -> URLRequest {
    var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
    r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    return r
  }

  private static func fetch(_ url: URL, token: String,
                            completion: @escaping (Data?, String?) -> Void) {
    let pinned = CertificatePin.session()
    pinned.session.dataTask(with: request(url, token: token)) { data, response, _ in
      pinned.session.finishTasksAndInvalidate()
      let status = (response as? HTTPURLResponse)?.statusCode ?? 0
      completion(status == 200 ? data : nil,
                 status == 0 ? "Server unreachable" : "The server answered \(status)")
    }.resume()
  }

  static func sha256(of url: URL) -> String? {
    guard let handle = try? FileHandle(forReadingFrom: url) else { return nil }
    defer { try? handle.close() }
    var hasher = SHA256()
    while true {
      let chunk = handle.readData(ofLength: 4 << 20)
      if chunk.isEmpty { break }
      hasher.update(data: chunk)
    }
    return hasher.finalize().map { String(format: "%02x", $0) }.joined()
  }
}

extension URL {
  /// This folder, if it holds `file`.
  func existing(with file: String) -> URL? {
    FileManager.default.fileExists(atPath: appendingPathComponent(file).path) ? self : nil
  }
}

/// FORK-ONLY (David, 2026-11-29). A model's files, fetched in one background URLSession: they keep
/// coming while the phone is locked or the app is in the background, each file that arrives is
/// kept in the staging folder, and a file cut off part-way resumes from iOS's resume data (the
/// sink serves byte ranges). Stateless beyond the disk: a task names its model and file, so events
/// that arrive after the app was relaunched land in the right place.
final class ModelDownloader: NSObject, URLSessionDownloadDelegate {
  static let shared = ModelDownloader()
  static let identifier = "com.comebacktomorrow.capture.meaning-models"

  private let lock = NSLock()
  /// Per model: bytes written per file path for the files in flight.
  private var inFlight = [String: [String: Int64]]()
  private var tokens = [String: String]()
  private var failed = [String: String]()
  /// Per model: recent (time, bytes) samples, for the rate behind the ETA.
  private var samples = [String: [(at: Date, bytes: Int64)]]()
  private var running = Set<String>()
  private var ticker: Timer?

  private lazy var session: URLSession = {
    let c = URLSessionConfiguration.background(withIdentifier: Self.identifier)
    c.isDiscretionary = false
    c.sessionSendsLaunchEvents = true
    c.timeoutIntervalForResource = 24 * 3600
    c.requestCachePolicy = .reloadIgnoringLocalCacheData
    let s = URLSession(configuration: c, delegate: self, delegateQueue: nil)
    // Tasks from before a relaunch carry on: note which models they belong to.
    s.getAllTasks { [weak self] tasks in
      guard let self = self else { return }
      self.lock.lock()
      for task in tasks where task.state == .running {
        if let name = task.taskDescription?.components(separatedBy: "|").first {
          self.running.insert(name)
        }
      }
      let names = self.running
      self.lock.unlock()
      names.filter { $0 != Self.bundleName }
        .forEach { MeaningModels.report($0, .downloading(self.fraction($0), eta: nil)) }
      if !names.isEmpty { self.tick() }
    }
    return s
  }()

  // MARK: The meaning bundle (David, 2026-11-29: the same for the meaning data)

  /// The bundle's tasks go by this name, with one "file".
  static let bundleName = "meaning-bundle"
  private var bundleBytes: (got: Int64, total: Int64) = (0, 1)
  private var bundleFile: URL?
  private var bundleStatus = 0
  private var bundleETag: String?

  /// Starts the bundle's download, or resumes the one that was cut off.
  func startBundle(_ request: URLRequest) {
    lock.lock()
    running.insert(Self.bundleName)
    samples[Self.bundleName] = []
    bundleBytes = (0, 1)
    bundleFile = nil
    bundleStatus = 0
    lock.unlock()
    let task: URLSessionDownloadTask
    if let url = MeaningBundle.resumeURL, let data = try? Data(contentsOf: url) {
      try? FileManager.default.removeItem(at: url)
      task = session.downloadTask(withResumeData: data)
    } else {
      task = session.downloadTask(with: request)
    }
    task.taskDescription = "\(Self.bundleName)|bundle"
    task.resume()
    tick()
  }

  func isRunning(_ name: String) -> Bool {
    _ = session
    lock.lock()
    defer { lock.unlock() }
    return running.contains(name)
  }

  private func files(_ name: String) -> [(path: String, size: Int)] {
    guard let dir = MeaningModels.staging(name),
          let data = try? Data(contentsOf: dir.appendingPathComponent("manifest.json")),
          let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let files = manifest["files"] as? [[String: Any]] else { return [] }
    return files.compactMap { e in
      guard let p = e["path"] as? String, let n = e["size"] as? Int else { return nil }
      return (p, n)
    }
  }

  /// Bytes on disk (whole files) and in flight, against the model's total.
  private func progress(_ name: String) -> (got: Int64, total: Int64) {
    guard let dir = MeaningModels.staging(name) else { return (0, 1) }
    let list = files(name)
    lock.lock()
    let flying = inFlight[name] ?? [:]
    lock.unlock()
    var got: Int64 = 0
    var total: Int64 = 0
    for f in list {
      total += Int64(f.size)
      if MeaningModels.fileSize(dir.appendingPathComponent(f.path)) == f.size {
        got += Int64(f.size)
      } else {
        got += min(flying[f.path] ?? 0, Int64(f.size))
      }
    }
    return (got, max(total, 1))
  }

  func fraction(_ name: String) -> Double {
    let p = progress(name)
    return Double(p.got) / Double(p.total)
  }

  /// Starts (or resumes) every file not yet on disk.
  func start(_ name: String, base: URL, token: String) {
    guard let dir = MeaningModels.staging(name) else { return }
    let list = files(name)
    session.getAllTasks { [self] tasks in
      let busy = Set(tasks.filter { $0.state == .running }.compactMap { $0.taskDescription })
      lock.lock()
      tokens[name] = token
      failed[name] = nil
      running.insert(name)
      lock.unlock()
      lock.lock()
      samples[name] = []
      lock.unlock()
      tick()
      var queued = 0
      for f in list where MeaningModels.fileSize(dir.appendingPathComponent(f.path)) != f.size {
        let tag = "\(name)|\(f.path)"
        if busy.contains(tag) {
          queued += 1
          continue
        }
        let resume = resumeURL(name, f.path)
        let task: URLSessionDownloadTask
        if let data = resume.flatMap({ try? Data(contentsOf: $0) }) {
          task = session.downloadTask(withResumeData: data)
          resume.map { try? FileManager.default.removeItem(at: $0) }
        } else {
          var r = URLRequest(url: base.appendingPathComponent(f.path))
          r.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
          task = session.downloadTask(with: r)
        }
        task.taskDescription = tag
        task.resume()
        queued += 1
      }
      if queued == 0 {
        lock.lock()
        running.remove(name)
        lock.unlock()
        MeaningModels.finish(name)
      }
    }
  }

  func cancel(_ name: String) {
    session.getAllTasks { tasks in
      tasks.filter { $0.taskDescription?.hasPrefix("\(name)|") ?? false }.forEach { $0.cancel() }
    }
    lock.lock()
    running.remove(name)
    inFlight[name] = nil
    lock.unlock()
  }

  private func resumeURL(_ name: String, _ path: String) -> URL? {
    MeaningModels.staging(name)?
      .appendingPathComponent(".resume-" + path.replacingOccurrences(of: "/", with: "_"))
  }

  private func parts(_ task: URLSessionTask) -> (name: String, path: String)? {
    guard let d = task.taskDescription, let bar = d.firstIndex(of: "|") else { return nil }
    return (String(d[..<bar]), String(d[d.index(after: bar)...]))
  }

  /// The ETA from the last 20 seconds' rate; `.infinity` when nothing has arrived for 10 seconds
  /// (the sink is away: the background session carries on by itself once it is back).
  private func reportProgress(_ name: String) {
    lock.lock()
    let bundle = bundleBytes
    lock.unlock()
    let p = name == Self.bundleName ? bundle : progress(name)
    let now = Date()
    lock.lock()
    var window = (samples[name] ?? []).filter { now.timeIntervalSince($0.at) <= 20 }
    if window.last?.bytes != p.got || window.isEmpty { window.append((now, p.got)) }
    samples[name] = window
    lock.unlock()
    var eta: TimeInterval?
    if let first = window.first, let last = window.last {
      let span = last.at.timeIntervalSince(first.at)
      let rate = Double(last.bytes - first.bytes) / max(span, 0.001)
      if now.timeIntervalSince(last.at) >= 10 {
        eta = .infinity
      } else if span >= 3, rate > 0 {
        eta = Double(p.total - p.got) / rate
      }
    }
    let fraction = min(1, Double(p.got) / Double(max(p.total, 1)))
    if name == Self.bundleName {
      MeaningBundle.report(fraction, eta: eta)
    } else {
      MeaningModels.report(name, .downloading(fraction, eta: eta))
    }
  }

  /// While anything downloads, a look every two seconds, so a stall shows even with no events.
  private func tick() {
    DispatchQueue.main.async { [self] in
      guard ticker == nil else { return }
      ticker = Timer.scheduledTimer(withTimeInterval: 2, repeats: true) { [weak self] timer in
        guard let self = self else { return timer.invalidate() }
        self.lock.lock()
        let names = self.running
        self.lock.unlock()
        if names.isEmpty {
          timer.invalidate()
          self.ticker = nil
        }
        names.forEach { self.reportProgress($0) }
      }
    }
  }

  /// Back in the foreground: a chosen model that arrived while the app was away but wasn't
  /// prepared (iOS stopped the app first) is prepared now.
  @objc private func becameActive() {
    guard let name = MeaningModels.choice, let dir = MeaningModels.folder(name),
          case .failed = MeaningModels.state(name), !isRunning(name),
          FileManager.default.fileExists(atPath: dir.path), MeaningModels.filesComplete(in: dir)
    else { return }
    MeaningModels.finish(name)
  }

  override init() {
    super.init()
    NotificationCenter.default.addObserver(self, selector: #selector(becameActive),
                                           name: UIApplication.didBecomeActiveNotification,
                                           object: nil)
  }

  // MARK: URLSessionDownloadDelegate

  func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                  totalBytesWritten: Int64, totalBytesExpectedToWrite: Int64) {
    guard let (name, path) = parts(downloadTask) else { return }
    lock.lock()
    if name == Self.bundleName {
      bundleBytes = (totalBytesWritten, max(totalBytesExpectedToWrite, totalBytesWritten, 1))
    } else {
      inFlight[name, default: [:]][path] = totalBytesWritten
    }
    lock.unlock()
    reportProgress(name)
  }

  func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {
    guard let (name, path) = parts(downloadTask) else { return }
    let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
    if name == Self.bundleName {
      // Kept until the task completes, when `MeaningBundle.arrived` checks and keeps it.
      let kept = FileManager.default.temporaryDirectory
        .appendingPathComponent("meaning-bundle-\(UUID().uuidString).sqlite")
      let moved = (try? FileManager.default.moveItem(at: location, to: kept)) != nil
      lock.lock()
      bundleStatus = status
      bundleFile = moved && (status == 200 || status == 206) ? kept : nil
      bundleETag = (downloadTask.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "ETag")
      lock.unlock()
      return
    }
    guard let dir = MeaningModels.staging(name) else { return }
    guard status == 200 || status == 206 else {
      lock.lock()
      failed[name] = "The server answered \(status)"
      lock.unlock()
      return
    }
    // The system removes `location` when this returns: move it now.
    let dest = dir.appendingPathComponent(path)
    do {
      try FileManager.default.createDirectory(at: dest.deletingLastPathComponent(),
                                              withIntermediateDirectories: true)
      try? FileManager.default.removeItem(at: dest)
      try FileManager.default.moveItem(at: location, to: dest)
    } catch {
      lock.lock()
      failed[name] = "Couldn't save the model"
      lock.unlock()
    }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let (name, path) = parts(task) else { return }
    if name == Self.bundleName {
      lock.lock()
      running.remove(name)
      var (status, file, tag) = (bundleStatus, bundleFile, bundleETag)
      lock.unlock()
      // A 304 may bring no file, so no didFinishDownloadingTo: its status is on the task.
      if status == 0, let http = task.response as? HTTPURLResponse {
        status = http.statusCode
        tag = tag ?? http.value(forHTTPHeaderField: "ETag")
      }
      if let error = error as NSError? {
        if let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
           let url = MeaningBundle.resumeURL {
          try? data.write(to: url)
        }
        return MeaningBundle.finish(.failed(error.code == NSURLErrorCancelled ? "Stopped"
            : "Server unreachable: carries on next time"))
      }
      MeaningBundle.arrived(status: status, file: file, etag: tag)
      if let file = file { try? FileManager.default.removeItem(at: file) }
      return
    }
    if let error = error as NSError? {
      if let data = error.userInfo[NSURLSessionDownloadTaskResumeData] as? Data,
         let url = resumeURL(name, path) {
        try? data.write(to: url)
      }
      lock.lock()
      if failed[name] == nil {
        failed[name] = error.code == NSURLErrorCancelled ? "Stopped" : "The download stopped"
      }
      lock.unlock()
    }
    lock.lock()
    inFlight[name]?[path] = nil
    lock.unlock()
    session.getAllTasks { [self] tasks in
      let left = tasks.contains {
        $0.state == .running && ($0.taskDescription?.hasPrefix("\(name)|") ?? false)
      }
      guard !left else { return }
      lock.lock()
      running.remove(name)
      let why = failed[name]
      failed[name] = nil
      lock.unlock()
      if let dir = MeaningModels.staging(name), MeaningModels.filesComplete(in: dir) {
        MeaningModels.finish(name)
      } else {
        let percent = Int((fraction(name) * 100).rounded())
        if why != "Stopped" { ModelNotice.post(name, ready: false) }
        MeaningModels.report(name, .failed("\(why ?? "The download stopped") at \(percent)%: " +
            "tap to resume"))
      }
    }
  }

  /// The sink's own certificate, pinned as for sending (`CertificatePin`).
  func urlSession(_: URLSession, didReceive challenge: URLAuthenticationChallenge,
                  completionHandler: @escaping (URLSession.AuthChallengeDisposition,
                                                URLCredential?) -> Void) {
    let pin = CaptureSettings.pushCertificate
    CertificatePin.Delegate(pinned: pin.isEmpty ? nil : pin)
      .urlSession(session, didReceive: challenge, completionHandler: completionHandler)
  }

  /// When iOS wakes the app for this session in the background, it has delivered everything.
  func urlSessionDidFinishEvents(forBackgroundURLSession _: URLSession) {}
}

/// FORK-ONLY. "Qwen is ready": a notification when a model finishes, or stops, while the app is
/// in the background. Permission is asked the first time a download starts.
enum ModelNotice {
  static func askOnce() {
    UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound]) { _, _ in }
  }

  static func post(_ name: String, ready: Bool) {
    DispatchQueue.main.async {
      guard UIApplication.shared.applicationState != .active else { return }
      let title = MeaningModels.options.first { $0.name == name }?.title ?? name
      let content = UNMutableNotificationContent()
      content.title = ready ? "\(title) is ready" : "\(title) download paused"
      content.body = ready ? "Offline meaning labels can use it now."
        : "Open Capture settings › Offline meaning labels to carry on."
      UNUserNotificationCenter.current()
        .add(UNNotificationRequest(identifier: "meaning-model-\(name)",
                                   content: content, trigger: nil))
    }
  }
}

/// A model that turns a normalized typed answer into a unit vector in the terrain's Qwen space.
protocol MeaningEmbedder {
  func embed(_ text: String) -> [Float]?
}

private func unit(_ v: [Float]) -> [Float] {
  let norm = sqrt(v.reduce(0) { $0 + $1 * $1 })
  return norm > 0 ? v.map { $0 / norm } : v
}

private func floats(_ array: MLMultiArray) -> [Float] {
  (0 ..< array.count).map { array[$0].floatValue }
}

/// The distilled small model (neural/distil/coreml.py): input_ids and attention_mask, int32,
/// 1 x 34, padded; embedding out.
final class StudentEmbedder: MeaningEmbedder {
  private let model: MLModel
  private let tokenizer: WordPieceTokenizer
  private let tokens: Int

  init(model: MLModel, tokenizer: WordPieceTokenizer, tokens: Int) {
    self.model = model
    self.tokenizer = tokenizer
    self.tokens = tokens
  }

  func embed(_ text: String) -> [Float]? {
    var ids = tokenizer.encode(text)
    if ids.count > tokens { ids = Array(ids.prefix(tokens - 1)) + [ids.last!] }
    guard let x = try? MLMultiArray(shape: [1, NSNumber(value: tokens)], dataType: .int32),
          let m = try? MLMultiArray(shape: [1, NSNumber(value: tokens)], dataType: .int32)
    else { return nil }
    for i in 0 ..< tokens {
      x[i] = NSNumber(value: i < ids.count ? ids[i] : 0)
      m[i] = NSNumber(value: i < ids.count ? 1 : 0)
    }
    guard let input = try? MLDictionaryFeatureProvider(dictionary: [
      "input_ids": MLFeatureValue(multiArray: x), "attention_mask": MLFeatureValue(multiArray: m),
    ]), let out = try? model.prediction(from: input),
    let e = out.featureValue(for: "embedding")?.multiArrayValue else { return nil }
    return unit(floats(e))
  }
}

/// The stock Qwen port (NomaDamas, port B, its one-function 64-token package): the host looks the
/// tokens up in the bf16 table, then one call with the causal bias and the one-hot pool row, as
/// its card says and the Mac and phone tests ran it.
@available(iOS 17.0, *)
final class QwenPortEmbedder: MeaningEmbedder {
  private let model: MLModel
  private let tokenizer: ByteLevelBPETokenizer
  private let prefix: String
  private let table: Data
  private let rows: Int, dims: Int, tokens: Int, slots: Int

  init(model: MLModel, tokenizer: ByteLevelBPETokenizer, prefix: String, table: URL, rows: Int,
       dims: Int, tokens: Int, slots: Int) throws {
    self.model = model
    self.tokenizer = tokenizer
    self.prefix = prefix
    self.table = try Data(contentsOf: table, options: .alwaysMapped)
    guard self.table.count == rows * dims * 2 else { throw TokenizerError.unreadable("table size") }
    self.rows = rows
    self.dims = dims
    self.tokens = tokens
    self.slots = slots
  }

  func embed(_ text: String) -> [Float]? {
    var ids = tokenizer.encode(prefix + text)
    if ids.count > tokens { ids = Array(ids.prefix(tokens - 1)) + [ids.last!] }
    let n = ids.count, s = tokens, d = dims
    guard n > 0, ids.allSatisfy({ $0 < rows }),
          let x = try? MLMultiArray(shape: [1, NSNumber(value: s), NSNumber(value: d)],
                                    dataType: .float16),
          let bias = try? MLMultiArray(shape: [1, 1, NSNumber(value: s), NSNumber(value: s)],
                                       dataType: .float16),
          let pool = try? MLMultiArray(shape: [NSNumber(value: slots), NSNumber(value: s)],
                                       dataType: .float16)
    else { return nil }
    let xp = x.dataPointer.bindMemory(to: Float16.self, capacity: s * d)
    table.withUnsafeBytes { raw in
      let t = raw.bindMemory(to: UInt16.self)
      for r in 0 ..< s {
        let dst = xp + r * d
        if r < n {
          let base = ids[r] * d
          for c in 0 ..<
            d {
            dst[c] = Float16(Float(bitPattern: UInt32(UInt16(littleEndian: t[base + c])) << 16))
          }
        } else {
          for c in 0 ..< d { dst[c] = 0 }
        }
      }
    }
    let bp = bias.dataPointer.bindMemory(to: Float16.self, capacity: s * s)
    for i in 0 ..< s {
      for j in 0 ..< s { bp[i * s + j] = (i < n && j <= i) || i == j ? 0 : Float16(-10000) }
    }
    let pp = pool.dataPointer.bindMemory(to: Float16.self, capacity: slots * s)
    for k in 0 ..< slots * s { pp[k] = 0 }
    pp[n - 1] = 1
    guard let input = try? MLDictionaryFeatureProvider(dictionary: [
      "inputs_embeds": MLFeatureValue(multiArray: x),
      "causal_bias": MLFeatureValue(multiArray: bias),
      "pool": MLFeatureValue(multiArray: pool),
    ]), let out = try? model.prediction(from: input),
    let e = out.featureValue(for: "embedding")?.multiArrayValue else { return nil }
    return unit(Array(floats(e).prefix(d)))
  }
}
