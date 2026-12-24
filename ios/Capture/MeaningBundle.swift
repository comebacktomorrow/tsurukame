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

import Accelerate
import FMDB
import Foundation

// FORK-ONLY. The meaning bundle (practice-sink src/meaningbundle.js): the terrain data the device's
// own meaning labels read (MeaningLabels.swift). Fetched from the paired sink with the push token
// (GET /v1/meaning-bundle) and kept in Application Support, out of backups; fetched again only
// when the sink's ETag changes (a new terrain or a new version of the label rules). Derived from
// WaniKani, like the labels: it stays on the learner's own phone and sink.
//
// A bundle can also come with the app (PackedData/README.md), so that the labels need no sink. It
// is
// read where it is, inside the app, and never changed. `fileURL` says which of the two is used, and
// everything that reads the bundle goes through it.
//
// No bundle at all (none packed, and never fetched or capture push off) means the summary asks the
// sink for every meaning label, as before.
enum MeaningBundle {
  static let format = "meaning_bundle_v1"
  /// SQLITE_OPEN_READONLY.
  private static let readOnly: Int32 = 0x0000_0001

  /// The copy fetched from the sink, there or not. Only for fetching: readers use `fileURL`.
  static var downloadedURL: URL? {
    try? FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask,
                                 appropriateFor: nil, create: true)
      .appendingPathComponent("capture/meaning-bundle.sqlite")
  }

  /// The copy that came with the app; nil when none was packed. Tests replace it.
  static var packedURL: URL? = Bundle.main.resourceURL
    .map { $0.appendingPathComponent("PackedData/meaning-bundle.sqlite") }
    .flatMap { FileManager.default.fileExists(atPath: $0.path) ? $0 : nil }

  enum Source { case downloaded, packed }

  /// The bundle in use.
  static var fileURL: URL? { source == .packed ? packedURL : downloadedURL }

  static var source: Source { choose(downloaded: downloadedURL, packed: packedURL) }

  /// Which bundle to use. With none packed, the downloaded one, there or not. Otherwise the
  /// downloaded one wins, being the sink's own and perhaps newer, unless it lacks something this
  /// build reads and the packed one has: so an old download can't hide newer packed data.
  static func choose(downloaded: URL?, packed: URL?) -> Source {
    guard let packed = packed else { return .downloaded }
    guard let downloaded = downloaded,
          FileManager.default.fileExists(atPath: downloaded.path) else { return .packed }
    return parts(of: downloaded).isSuperset(of: parts(of: packed)) ? .downloaded : .packed
  }

  /// What a bundle holds that this build can read.
  enum Part { case labels, readingSplit, links }

  /// The settings' words: where the meaning data came from, and what happens to what it can't
  /// label.
  static func footer(packed: Bool, sending: Bool) -> String {
    let what = "Lets the phone label most wrong meanings itself, and brings mix-ups and links to " +
      "Item history."
    guard packed || sending else {
      return what + " It comes from a server, and is downloaded while Sync is on. Wrong meanings " +
        "it can't label need an offline model or the server."
    }
    guard packed else {
      return what + " Fetched from your server after a review, and only again when it changes. " +
        "Wrong meanings it can't label go to the server."
    }
    return what + " It came with the app. " + (sending
      ? "The rest go to the server, and newer data is fetched from it after a review."
      : "The rest need an offline model or a server.")
  }

  private static let partsLock = NSLock()
  private static var knownParts = [String: Set<Part>]()

  static func parts(of url: URL) -> Set<Part> {
    // Asked for each time something is read, so kept until the file changes.
    let file = try? FileManager.default.attributesOfItem(atPath: url.path)
    let saved = (file?[.modificationDate] as? Date)?.timeIntervalSince1970 ?? 0
    let number = (file?[.systemFileNumber] as? NSNumber)?.intValue ?? 0
    let key = "\(url.path)|\(saved)|\(number)|\((file?[.size] as? NSNumber)?.intValue ?? 0)"
    partsLock.lock()
    defer { partsLock.unlock() }
    if let known = knownParts[key] { return known }
    var out = Set<Part>()
    let db = FMDatabase(url: url)
    if db.open(withFlags: readOnly) {
      func meta(_ key: String) -> String? {
        firstValue(db, "SELECT value FROM meta WHERE key = '\(key)'") as? String
      }
      if meta("format") == format {
        if meta("label_version") == MeaningLabels.version { out.insert(.labels) }
        if meta("split_data") == ReadingSplitData.format { out.insert(.readingSplit) }
      }
      db.close()
      // The lens's reader knows its own table (ItemLensReader.swift).
      if hasLinkTypes(url: url) { out.insert(.links) }
    }
    knownParts[key] = out
    return out
  }

  private static let etagKey = "captureMeaningBundleETag"
  static var etag: String? {
    get { UserDefaults.standard.string(forKey: etagKey) }
    set { UserDefaults.standard.set(newValue, forKey: etagKey) }
  }

  static var isAvailable: Bool {
    fileURL.map { FileManager.default.fileExists(atPath: $0.path) } ?? false
  }

  private static let refreshing = NSLock()
  private static var inFlight = false

  /// What a refresh came to.
  enum Outcome: Equatable {
    case updated
    case unchanged
    case failed(String)
  }

  // What Capture settings shows (MeaningBundle.Status): when the bundle was last saved, and why
  // the last try failed, if it did.
  private static let updatedKey = "captureMeaningBundleUpdatedAt"
  private static let errorKey = "captureMeaningBundleLastError"
  static var updatedAt: Date? {
    get { UserDefaults.standard.object(forKey: updatedKey) as? Date }
    set { UserDefaults.standard.set(newValue, forKey: updatedKey) }
  }

  static var lastError: String? {
    get { UserDefaults.standard.string(forKey: errorKey) }
    set { UserDefaults.standard.set(newValue, forKey: errorKey) }
  }

  /// Posted on the main thread as the bundle downloads and when it ends, so Capture settings
  /// shows it as it goes (David, 2026-11-29).
  static let didChange = Notification.Name("MeaningBundle.didChange")

  /// While a download runs: the share arrived and roughly how long the rest will take
  /// (`.infinity`: nothing has come for a while). Nil otherwise.
  static var progress: (fraction: Double, eta: TimeInterval?)? {
    refreshing.lock()
    defer { refreshing.unlock() }
    return current
  }

  private static var current: (fraction: Double, eta: TimeInterval?)?
  private static var waiting = [(Outcome) -> Void]()

  static func report(_ fraction: Double, eta: TimeInterval?) {
    refreshing.lock()
    current = (fraction, eta)
    refreshing.unlock()
    DispatchQueue.main.async { NotificationCenter.default.post(name: didChange, object: nil) }
  }

  /// Asks the sink for a newer bundle (with the ETag held, so an unchanged one costs a 304).
  /// It comes down in the models' background session (`ModelDownloader`): it keeps coming while
  /// the phone is locked, and a cut-off download resumes. On failure the old bundle, or none,
  /// stays, and `lastError` says why. `completion` runs off the main thread.
  static func refresh(force: Bool = false, completion: ((Outcome) -> Void)? = nil) {
    refreshing.lock()
    if let completion = completion { waiting.append(completion) }
    if inFlight || ModelDownloader.shared.isRunning(ModelDownloader.bundleName) {
      refreshing.unlock()
      return
    }
    inFlight = true
    current = (0, nil)
    refreshing.unlock()
    guard CaptureSettings.pushEnabled else { return finish(.failed("Sending is off")) }
    guard let token = PushToken.read() else { return finish(.failed("No token")) }
    guard let url = CapturePush.meaningBundleURL(CaptureSettings.pushAddress) else {
      return finish(.failed("No address"))
    }
    var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: 120)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    // Only against a copy fetched before: the packed one has no ETag.
    if !force, let file = downloadedURL, FileManager.default.fileExists(atPath: file.path),
       let etag = etag {
      request.setValue(etag, forHTTPHeaderField: "If-None-Match")
    }
    if force, let url = resumeURL { try? FileManager.default.removeItem(at: url) }
    DispatchQueue.main.async { NotificationCenter.default.post(name: didChange, object: nil) }
    ModelDownloader.shared.startBundle(request)
  }

  /// Where a part-downloaded bundle's resume data waits for the next refresh.
  static var resumeURL: URL? {
    downloadedURL?.deletingLastPathComponent().appendingPathComponent(".meaning-bundle.resume")
  }

  /// What the download came to (from `ModelDownloader`, after the app was relaunched too): a
  /// file to check and keep, a 304, or why it failed.
  static func arrived(status: Int, file: URL?, etag newTag: String?) {
    switch status {
    case 304:
      finish(.unchanged)
    case 200, 206:
      guard let file = file, let target = downloadedURL else {
        return finish(.failed("Download lost"))
      }
      do {
        try save(download: file, to: target)
        etag = newTag
        finish(.updated)
      } catch {
        finish(.failed("Not a bundle this app can read"))
      }
    case 401:
      finish(.failed("The server refused the token"))
    case 503:
      finish(.failed("The server has no meaning data"))
    default:
      finish(.failed("The server answered \(status)"))
    }
  }

  static func finish(_ outcome: Outcome) {
    switch outcome {
    case .updated:
      updatedAt = Date()
      lastError = nil
    case .unchanged:
      lastError = nil
    case let .failed(why):
      lastError = why
    }
    refreshing.lock()
    inFlight = false
    current = nil
    let callbacks = waiting
    waiting = []
    refreshing.unlock()
    callbacks.forEach { $0(outcome) }
    DispatchQueue.main.async { NotificationCenter.default.post(name: didChange, object: nil) }
  }

  /// The bundle on the phone, as Capture settings shows it, without loading it: its terrain,
  /// label rules and size, or nil when there is none.
  static func storedInfo() -> (info: Info, bytes: Int64)? {
    guard let url = fileURL, FileManager.default.fileExists(atPath: url.path) else { return nil }
    let db = FMDatabase(url: url)
    guard db.open(withFlags: readOnly) else { return nil }
    defer { db.close() }
    guard let terrain = firstValue(db, "SELECT value FROM meta WHERE key = 'terrain'") as? String,
          let labels = firstValue(db,
                                  "SELECT value FROM meta WHERE key = 'label_version'") as? String
    else { return nil }
    let bytes = (try? FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber)?
      .int64Value ?? 0
    return (Info(terrain: terrain, labelVersion: labels), bytes)
  }

  /// One line for Capture settings: "v1-d4fadf3eea74 · labels v5 · 58 MB · 23 Nov 2026", or
  /// "Not downloaded yet", with the last failure when there was one.
  static func statusLine() -> String {
    var parts = [String]()
    if let stored = storedInfo() {
      parts.append(stored.info.terrain)
      parts.append("labels " + stored.info.labelVersion
        .replacingOccurrences(of: "meaning_labels_", with: ""))
      parts.append(ByteCountFormatter.string(fromByteCount: stored.bytes, countStyle: .file))
      if source == .packed {
        parts.append("came with the app")
      } else if let at = updatedAt {
        parts.append(DateFormatter.localizedString(from: at, dateStyle: .medium, timeStyle: .none))
      }
    } else {
      parts.append("Not downloaded yet")
    }
    // With data that came with the app and no sink, there was nothing to try.
    if let error = lastError, CaptureSettings.pushEnabled || source == .downloaded {
      parts.append("last try: \(error)")
    }
    return parts.joined(separator: " · ")
  }

  /// Checks a downloaded file is a bundle this build can read, then puts it in place.
  static func save(download: URL, to target: URL) throws {
    let db = FMDatabase(url: download)
    guard db.open(withFlags: readOnly) else { throw BundleError("not a database") }
    let fmt = firstValue(db, "SELECT value FROM meta WHERE key = 'format'") as? String
    db.close()
    guard fmt == format else { throw BundleError("format \(fmt ?? "none")") }
    let fm = FileManager.default
    try fm.createDirectory(at: target.deletingLastPathComponent(),
                           withIntermediateDirectories: true)
    if fm.fileExists(atPath: target.path) { try fm.removeItem(at: target) }
    try fm.moveItem(at: download, to: target)
    var url = target
    var values = URLResourceValues()
    values.isExcludedFromBackup = true
    try? url.setResourceValues(values)
  }

  struct BundleError: Error {
    let message: String
    init(_ message: String) { self.message = message }
  }

  /// What the bundle says it is for.
  struct Info: Equatable {
    let terrain: String
    let labelVersion: String
  }

  /// The terrain the label rules read, from the bundle at `url` (the saved one by default), or nil
  /// when there is none, it can't be read, or it was made for other rules than this build's.
  static func load(from url: URL? = fileURL) -> (terrain: MeaningLabels.Terrain, info: Info)? {
    guard let url = url, FileManager.default.fileExists(atPath: url.path) else { return nil }
    let db = FMDatabase(url: url)
    guard db.open(withFlags: readOnly) else { return nil }
    var meta = [String: String]()
    if let rows = db.executeQuery("SELECT key, value FROM meta", withArgumentsIn: []) {
      while rows.next() {
        if let k = rows.string(forColumn: "key"),
           let v = rows.string(forColumn: "value") { meta[k] = v }
      }
      rows.close()
    }
    guard meta["format"] == format, meta["label_version"] == MeaningLabels.version,
          meta["dtype"] == "float16le", let dims = meta["dims"].flatMap(Int.init),
          let count = meta["count"].flatMap(Int.init), let terrainVersion = meta["terrain"] else {
      db.close()
      return nil
    }

    var texts = [String]()
    texts.reserveCapacity(count)
    if let rows = db.executeQuery("SELECT text FROM text ORDER BY row", withArgumentsIn: []) {
      while rows.next() { texts.append(rows.string(forColumnIndex: 0) ?? "") }
      rows.close()
    }
    guard texts.count == count,
          let data = firstValue(db, "SELECT data FROM matrix WHERE id = 1") as? Data,
          data.count == count * dims * 2 else {
      db.close()
      return nil
    }
    let matrix = halfToFloat(data, count: count * dims)

    var meanings = [Int64: [(meaning: String, normalized: String)]]()
    if let rows = db
      .executeQuery("SELECT subject, meaning, normalized FROM meaning ORDER BY subject, position",
                    withArgumentsIn: []) {
      while rows.next() {
        meanings[rows.longLongInt(forColumn: "subject"), default: []]
          .append((rows.string(forColumn: "meaning") ?? "",
                   rows.string(forColumn: "normalized") ?? ""))
      }
      rows.close()
    }
    var characters = [Int64: String]()
    if let rows = db.executeQuery("SELECT id, characters FROM subject", withArgumentsIn: []) {
      while rows.next() {
        if let c = rows
          .string(forColumn: "characters") { characters[rows.longLongInt(forColumn: "id")] = c }
      }
      rows.close()
    }
    var partners = [Int64: Set<Int64>]()
    if let rows = db.executeQuery("SELECT a, b FROM partner", withArgumentsIn: []) {
      while rows.next() {
        let a = rows.longLongInt(forColumn: "a"), b = rows.longLongInt(forColumn: "b")
        partners[a, default: []].insert(b)
        partners[b, default: []].insert(a)
      }
      rows.close()
    }
    var valency = [Int64: [String]]()
    if let rows = db.executeQuery("SELECT subject, valency FROM valency", withArgumentsIn: []) {
      while rows.next() {
        let json = rows.string(forColumn: "valency")?.data(using: .utf8)
        valency[rows.longLongInt(forColumn: "subject")] =
          json.flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String] } ?? []
      }
      rows.close()
    }
    // Relations are looked up as the rules need them (a few per label) rather than all loaded.
    let relations = RelationLookup(db: db)
    let vectors = InMemoryMeaningVectors(texts: texts, dims: dims, matrix: matrix)
    let terrain = MeaningLabels.Terrain(meanings: meanings, characters: characters,
                                        vectors: vectors,
                                        relatedRank: { relations.rank($0) }, partners: partners,
                                        valency: valency)
    return (terrain, Info(terrain: terrainVersion, labelVersion: meta["label_version"] ?? ""))
  }

  /// The first column of the first row of `sql`, or nil.
  private static func firstValue(_ db: FMDatabase, _ sql: String) -> Any? {
    guard let rows = db.executeQuery(sql, withArgumentsIn: []) else { return nil }
    defer { rows.close() }
    guard rows.next() else { return nil }
    return rows.object(forColumnIndex: 0)
  }

  /// Little-endian half precision to Float.
  static func halfToFloat(_ data: Data, count: Int) -> [Float] {
    var out = [Float](repeating: 0, count: count)
    data.withUnsafeBytes { raw in
      out.withUnsafeMutableBytes { dst in
        var src = vImage_Buffer(data: UnsafeMutableRawPointer(mutating: raw.baseAddress!),
                                height: 1,
                                width: vImagePixelCount(count), rowBytes: count * 2)
        var dest = vImage_Buffer(data: dst.baseAddress!, height: 1,
                                 width: vImagePixelCount(count), rowBytes: count * 4)
        vImageConvert_Planar16FtoPlanarF(&src, &dest, 0)
      }
    }
    return out
  }

  /// The strongest relation the bundle keeps between each pair (its `related` table), by name
  /// (MeaningLabels.relationOrder); a pair it holds none for is left out. Empty with no bundle.
  static func strongestRelations(_ pairs: [MeaningLabels.Terrain.Pair])
    -> [MeaningLabels.Terrain.Pair: String] {
    guard let url = fileURL, FileManager.default.fileExists(atPath: url.path) else { return [:] }
    let db = FMDatabase(url: url)
    guard db.open(withFlags: readOnly) else { return [:] }
    defer { db.close() }
    let lookup = RelationLookup(db: db, closes: false)
    var out = [MeaningLabels.Terrain.Pair: String]()
    for p in pairs {
      if let r = lookup.rank(p), MeaningLabels.relationOrder.indices.contains(r) {
        out[p] = MeaningLabels.relationOrder[r]
      }
    }
    return out
  }

  /// The bundle's `related` table, read a pair at a time; holds the database open.
  final class RelationLookup {
    private let db: FMDatabase
    private let closes: Bool
    private var cache = [MeaningLabels.Terrain.Pair: Int?]()
    init(db: FMDatabase, closes: Bool = true) {
      self.db = db
      self.closes = closes
    }

    deinit { if closes { db.close() } }

    func rank(_ pair: MeaningLabels.Terrain.Pair) -> Int? {
      if let hit = cache[pair] { return hit }
      var rank: Int?
      if let rows = db.executeQuery("SELECT rank FROM related WHERE a = ? AND b = ?",
                                    withArgumentsIn: [pair.a, pair.b]) {
        if rows.next() { rank = Int(rows.int(forColumnIndex: 0)) }
        rows.close()
      }
      cache[pair] = rank
      return rank
    }
  }
}
