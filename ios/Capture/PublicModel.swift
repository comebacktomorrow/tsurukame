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

/// FORK-ONLY. A meaning model whose large files are public, fetched from where they were published
/// (Hugging Face, or a GitHub release) for an app with no sink. The app carries the model's
/// manifest and small files (PublicModels/); the manifest names each large file's place, size and
/// sha256.
///
/// Kept apart from the sink's downloader on purpose. Nothing here knows of the sink's token,
/// address
/// or certificate, and nothing about the learner is sent: a request is a plain GET for a byte
/// range,
/// with the system's own trust, no cookies and no stored credentials. PublicModelTest checks both.
struct PublicModel {
  struct File: Equatable {
    let path: String
    let size: Int
    /// Where it is published; nil for a small file the app carries.
    let url: URL?
  }

  /// One byte range of a file: what one request fetches.
  struct Piece: Equatable {
    let file: File
    let index: Int
    let range: Range<Int>
  }

  let name: String
  /// Who publishes it, as the settings and errors say it.
  let publisher: String
  /// The app's folder with the manifest and the small files.
  let folder: URL
  let files: [File]

  /// Tests replace it.
  static var root = Bundle.main.resourceURL?.appendingPathComponent("PublicModels")

  /// The public source of a model, or nil when it has none.
  static func named(_ name: String) -> PublicModel? {
    root.flatMap { PublicModel(name: name, folder: $0.appendingPathComponent(name)) }
  }

  init?(name: String, folder: URL) {
    guard let data = try? Data(contentsOf: folder.appendingPathComponent("manifest.json")),
          let manifest = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          let source = manifest["public"] as? [String: String], let host = source["host"],
          let repo = source["repo"], let place = Self.place(source),
          let base = URL(string: "https://\(host)/\(repo)/\(place)"),
          let entries = manifest["files"] as? [[String: Any]] else { return nil }
    var files = [File]()
    for e in entries {
      guard let path = e["path"] as? String, !path.contains(".."), let size = e["size"] as? Int,
            size > 0, e["sha256"] is String else { return nil }
      files.append(File(path: path, size: size,
                        url: (e["remote"] as? String).map { base.appendingPathComponent($0) }))
    }
    self.name = name
    publisher = source["release"] == nil ? "Hugging Face" : "GitHub"
    self.folder = folder
    self.files = files
  }

  /// Where a repository keeps the files: GitHub under a release's tag, Hugging Face under a
  /// revision.
  private static func place(_ source: [String: String]) -> String? {
    source["release"].map { "releases/download/\($0)" } ?? source["revision"]
      .map { "resolve/\($0)" }
  }

  var manifestData: Data? {
    try? Data(contentsOf: folder.appendingPathComponent("manifest.json"))
  }

  // MARK: - Pieces

  /// Files come in pieces this long. What has arrived stays across a stop: an address that has
  /// expired by the time a download carries on costs one piece, not the file.
  static let pieceSize = 64 << 20

  static func pieces(_ file: File, size: Int = pieceSize) -> [Piece] {
    stride(from: 0, to: file.size, by: size).enumerated().map { index, start in
      Piece(file: file, index: index, range: start ..< min(start + size, file.size))
    }
  }

  static func pieceURL(_ piece: Piece, in staging: URL) -> URL {
    let flat = piece.file.path.replacingOccurrences(of: "/", with: "_")
    return staging.appendingPathComponent(String(format: ".piece-%@-%04d", flat, piece.index))
  }

  /// The whole of what is asked of the outside world.
  static func request(_ piece: Piece) -> URLRequest? {
    guard let url = piece.file.url else { return nil }
    var r = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 120)
    r.httpShouldHandleCookies = false
    r.setValue("bytes=\(piece.range.lowerBound)-\(piece.range.upperBound - 1)",
               forHTTPHeaderField: "Range")
    // A name for the server's log that says nothing of the phone or its owner.
    r.setValue("model-download", forHTTPHeaderField: "User-Agent")
    r.setValue("*/*", forHTTPHeaderField: "Accept")
    r.setValue("en", forHTTPHeaderField: "Accept-Language")
    return r
  }

  /// Nothing kept and nothing offered: no cookies, no credentials, no cache.
  static func configure(_ c: URLSessionConfiguration) -> URLSessionConfiguration {
    c.httpCookieStorage = nil
    c.httpShouldSetCookies = false
    c.httpCookieAcceptPolicy = .never
    c.urlCredentialStorage = nil
    c.urlCache = nil
    // Up to more than a gigabyte: never over the phone's own data plan.
    c.allowsCellularAccess = false
    c.timeoutIntervalForResource = 24 * 3600
    return c
  }

  // MARK: - On disk

  /// Whether `staging` holds this model's download, and not another source's.
  func owns(_ staging: URL) -> Bool {
    manifestData != nil &&
      (try? Data(contentsOf: staging.appendingPathComponent("manifest.json"))) == manifestData
  }

  /// Makes `staging` this model's, with the files the app carries. Another source's part-download
  /// goes; its own is kept.
  func stage(in staging: URL) throws {
    let fm = FileManager.default
    if !owns(staging) { try? fm.removeItem(at: staging) }
    try fm.createDirectory(at: staging, withIntermediateDirectories: true)
    for path in ["manifest.json"] + files.filter({ $0.url == nil }).map({ $0.path }) {
      let to = staging.appendingPathComponent(path)
      try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? fm.removeItem(at: to)
      try fm.copyItem(at: folder.appendingPathComponent(path), to: to)
    }
    var url = staging
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
  }

  private static func joiningURL(_ file: File, in staging: URL) -> URL {
    staging
      .appendingPathComponent(".joining-" + file.path.replacingOccurrences(of: "/", with: "_"))
  }

  /// How many of a file's pieces are already joined: whole ones, if joining was cut off.
  private static func joined(_ file: File, in staging: URL, pieceSize: Int) -> Int {
    let size = MeaningModels.fileSize(joiningURL(file, in: staging)) ?? 0
    return size >= file.size ? pieces(file, size: pieceSize).count : size / pieceSize
  }

  /// The pieces still to fetch.
  func missing(in staging: URL, pieceSize: Int = PublicModel.pieceSize) -> [Piece] {
    files.filter {
      $0.url != nil && MeaningModels.fileSize(staging.appendingPathComponent($0.path)) != $0.size
    }.flatMap { file -> [Piece] in
      let joined = Self.joined(file, in: staging, pieceSize: pieceSize)
      return Self.pieces(file, size: pieceSize).filter {
        $0.index >= joined &&
          MeaningModels.fileSize(Self.pieceURL($0, in: staging)) != $0.range.count
      }
    }
  }

  /// Joins each file's pieces, once they are all there. A piece goes as soon as it is in, so this
  /// never needs room for the file twice; stopped part-way, it carries on where it was.
  func join(in staging: URL, pieceSize: Int = PublicModel.pieceSize) throws {
    let fm = FileManager.default
    guard missing(in: staging, pieceSize: pieceSize).isEmpty else {
      throw CocoaError(.fileReadCorruptFile)
    }
    for file in files where file.url != nil {
      let to = staging.appendingPathComponent(file.path)
      if MeaningModels.fileSize(to) == file.size { continue }
      let joining = Self.joiningURL(file, in: staging)
      let joined = Self.joined(file, in: staging, pieceSize: pieceSize)
      if !fm.fileExists(atPath: joining.path) {
        fm.createFile(atPath: joining.path, contents: nil)
      }
      let out = try FileHandle(forWritingTo: joining)
      defer { try? out.close() }
      for piece in Self.pieces(file, size: pieceSize) {
        let from = Self.pieceURL(piece, in: staging)
        if piece.index >= joined {
          // Cuts off a piece that was only partly written.
          try out.truncate(atOffset: UInt64(piece.range.lowerBound))
          try autoreleasepool {
            try out.write(contentsOf: Data(contentsOf: from, options: .mappedIfSafe))
          }
        }
        try? fm.removeItem(at: from)
      }
      try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
      try? fm.removeItem(at: to)
      try fm.moveItem(at: joining, to: to)
    }
  }
}

/// FORK-ONLY. Fetches a public model's pieces in a background session of its own, so they keep
/// coming while the phone is locked. It answers no authentication challenge: the system decides
/// whom
/// to trust.
final class PublicModelDownloader: NSObject, URLSessionDownloadDelegate {
  static let shared =
    PublicModelDownloader(configuration: .background(withIdentifier: "tsurukame-capture.public-models"))

  private let configuration: URLSessionConfiguration
  private let pieceSize: Int
  private let stagingFor: (String) -> URL?
  private let report: (String, MeaningModels.State) -> Void
  /// Called with a model's name when all its files are in place.
  private let finished: (String) -> Void

  init(configuration: URLSessionConfiguration, pieceSize: Int = PublicModel.pieceSize,
       staging: @escaping (String) -> URL? = MeaningModels.staging,
       report: @escaping (String, MeaningModels.State) -> Void = MeaningModels.report,
       finished: @escaping (String) -> Void = MeaningModels.finish) {
    self.configuration = PublicModel.configure(configuration)
    self.pieceSize = pieceSize
    stagingFor = staging
    self.report = report
    self.finished = finished
    super.init()
    session = URLSession(configuration: self.configuration, delegate: self, delegateQueue: nil)
    // Pieces from before a relaunch carry on.
    session.getAllTasks { [weak self] tasks in
      guard let self = self else { return }
      self.locked {
        for task in tasks where task.state == .running {
          guard let name = self.parts(task)?.name, let tag = task.taskDescription else { continue }
          self.running.insert(name)
          self.outstanding[name, default: []].insert(tag)
        }
      }
    }
  }

  /// For a downloader made by a test: a session holds on to its delegate until told to stop.
  func invalidate() { session.invalidateAndCancel() }

  private var session: URLSession!
  private let lock = NSLock()
  private var models = [String: PublicModel]()
  /// Models whose files are all here and being joined or checked, so that only one of the last
  /// pieces to end goes on to that.
  private var handedOver = Set<String>()
  private var running = Set<String>()
  /// Per model, the pieces not ended yet: the last to end decides what comes next, and only it.
  private var outstanding = [String: Set<String>]()
  private var failed = [String: String]()
  private var inFlight = [String: [String: Int64]]()
  private var began = [String: (at: Date, bytes: Int64)]()
  private var lastReported = Date.distantPast

  private func locked<T>(_ body: () -> T) -> T {
    lock.lock()
    defer { lock.unlock() }
    return body()
  }

  func isRunning(_ name: String) -> Bool {
    locked { running.contains(name) }
  }

  /// Starts a model's download, or carries on with what is missing.
  func start(_ model: PublicModel) {
    let name = model.name
    guard let staging = stagingFor(name) else { return report(name, .failed("No model folder")) }
    do { try model.stage(in: staging) } catch {
      return report(name, .failed("Couldn't save the model"))
    }
    session.getAllTasks { [self] tasks in
      let busy = Set(tasks.filter { $0.state == .running }.compactMap { $0.taskDescription })
      let wanted = model.missing(in: staging, pieceSize: pieceSize)
      let got = bytes(model, staging)
      locked {
        failed[name] = nil
        handedOver.remove(name)
        running.insert(name)
        began[name] = (Date(), got)
      }
      report(name, .downloading(fraction(model), eta: nil))
      guard !wanted.isEmpty else { return complete(model) }
      func tag(_ piece: PublicModel.Piece) -> String {
        "\(name)|\(piece.index)|\(piece.file.path)"
      }
      locked { outstanding[name] = Set(wanted.map(tag)) }
      for piece in wanted {
        let tag = tag(piece)
        guard !busy.contains(tag), let request = PublicModel.request(piece) else { continue }
        let task = session.downloadTask(with: request)
        task.taskDescription = tag
        task.countOfBytesClientExpectsToReceive = Int64(piece.range.count)
        task.resume()
      }
    }
  }

  func cancel(_ name: String) {
    session.getAllTasks { [self] tasks in
      tasks.filter { parts($0)?.name == name }.forEach { $0.cancel() }
    }
    locked {
      running.remove(name)
      inFlight[name] = nil
      outstanding[name] = nil
    }
  }

  private func parts(_ task: URLSessionTask) -> (name: String, index: Int, path: String)? {
    let p = (task.taskDescription ?? "").split(separator: "|", maxSplits: 2).map(String.init)
    guard p.count == 3, let index = Int(p[1]) else { return nil }
    return (p[0], index, p[2])
  }

  private func model(_ name: String) -> PublicModel? {
    if let known = locked({ models[name] }) { return known }
    guard let found = PublicModel.named(name) else { return nil }
    locked { models[name] = found }
    return found
  }

  private func piece(_ task: URLSessionTask) -> (model: PublicModel, piece: PublicModel.Piece)? {
    guard let p = parts(task), let model = model(p.name),
          let file = model.files.first(where: { $0.path == p.path }) else { return nil }
    let pieces = PublicModel.pieces(file, size: pieceSize)
    return pieces.indices.contains(p.index) ? (model, pieces[p.index]) : nil
  }

  private func bytes(_ model: PublicModel, _ staging: URL) -> Int64 {
    let missing = model.missing(in: staging, pieceSize: pieceSize)
      .reduce(0) { $0 + $1.range.count }
    let flying = locked { inFlight[model.name]?.values.reduce(0, +) ?? 0 }
    return Int64(model.files.reduce(0) { $0 + $1.size } - missing) + flying
  }

  func fraction(_ model: PublicModel) -> Double {
    guard let staging = stagingFor(model.name) else { return 0 }
    let total = model.files.reduce(0) { $0 + $1.size }
    return min(1, Double(bytes(model, staging)) / Double(max(total, 1)))
  }

  private func complete(_ model: PublicModel) {
    let name = model.name
    guard let staging = stagingFor(name), locked({ handedOver.insert(name).inserted }) else {
      return
    }
    // Joining a gigabyte takes a few seconds.
    report(name, .preparing)
    do { try model.join(in: staging, pieceSize: pieceSize) } catch {
      locked {
        running.remove(name)
        handedOver.remove(name)
      }
      return report(name, .failed("Couldn't save the model: tap to try again"))
    }
    locked { _ = running.remove(name) }
    finished(name)
  }

  // MARK: URLSessionDownloadDelegate

  func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                  totalBytesWritten: Int64, totalBytesExpectedToWrite _: Int64) {
    guard let (model, _) = piece(downloadTask), let tag = downloadTask.taskDescription else {
      return
    }
    let due: Bool = locked {
      inFlight[model.name, default: [:]][tag] = totalBytesWritten
      guard Date().timeIntervalSince(lastReported) > 0.5 else { return false }
      lastReported = Date()
      return true
    }
    guard due, let staging = stagingFor(model.name) else { return }
    let got = bytes(model, staging)
    var eta: TimeInterval?
    if let from = locked({ began[model.name] }) {
      let span = Date().timeIntervalSince(from.at)
      let total = Int64(model.files.reduce(0) { $0 + $1.size })
      if span >= 3, got > from.bytes { eta = span * Double(total - got) / Double(got - from.bytes) }
    }
    report(model.name, .downloading(fraction(model), eta: eta))
  }

  func urlSession(_: URLSession, downloadTask: URLSessionDownloadTask,
                  didFinishDownloadingTo location: URL) {
    guard let (model, piece) = piece(downloadTask), let staging = stagingFor(model.name) else {
      return
    }
    // The system removes `location` when this returns.
    let status = (downloadTask.response as? HTTPURLResponse)?.statusCode ?? 0
    var why: String?
    if status != 206 || MeaningModels.fileSize(location) != piece.range.count {
      why = "\(model.publisher) answered \(status)"
    } else {
      let to = PublicModel.pieceURL(piece, in: staging)
      try? FileManager.default.removeItem(at: to)
      do { try FileManager.default.moveItem(at: location, to: to) } catch {
        why = "Couldn't save the model"
      }
    }
    if let why = why { locked { failed[model.name] = why } }
  }

  func urlSession(_ session: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
    guard let (model, _) = piece(task), let tag = task.taskDescription else { return }
    let name = model.name
    let last: Bool = locked {
      inFlight[name]?[tag] = nil
      outstanding[name]?.remove(tag)
      if error != nil, failed[name] == nil { failed[name] = "The download stopped" }
      return outstanding[name]?.isEmpty ?? true
    }
    // Only `cancel` cancels, when the model is removed.
    if (error as NSError?)?.code == NSURLErrorCancelled {
      return locked { failed[name] = nil }
    }
    guard last else { return }
    session.getAllTasks { [self] tasks in
      let left = tasks.contains { $0.state == .running && parts($0)?.name == name }
      guard !left, let staging = stagingFor(name), model.owns(staging),
            !locked({ handedOver.contains(name) }) else { return }
      if model.missing(in: staging, pieceSize: pieceSize).isEmpty { return complete(model) }
      let why = locked { () -> String in
        running.remove(name)
        return failed.removeValue(forKey: name) ?? "The download stopped"
      }
      let percent = Int((fraction(model) * 100).rounded())
      report(name, .failed("\(why) at \(percent)%: tap to resume"))
    }
  }
}
