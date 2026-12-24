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

import FMDB
import Foundation

// FORK-ONLY. The durable log of captured events, and its export to JSON lines.
//
// This is its own SQLite file rather than a table in `local-cache.db`, deliberately. That file
// is a cache: the app deletes it and starts over when its schema is too old, empties it on
// logout and on a full sync, and upstream will keep adding schema versions to it, each a merge
// conflict for the fork and a silent version collision if the numbers ever meet. The log is
// the one thing in this app that cannot be re-downloaded. Nothing in this file may crash the
// process: a failure to record is reported to the caller and logged, and a review carries on.
final class CaptureStore {
  struct Stats: Equatable {
    var eventCount: Int
    /// Stage 7: events not yet accepted by the sink, and how the last push went.
    var unpushedCount: Int = 0
    var lastPushAt: Date?
    var lastPushError: String?
  }

  private static let schemas = [
    // Version 1.
    """
    CREATE TABLE events (
      seq INTEGER PRIMARY KEY AUTOINCREMENT,
      id TEXT NOT NULL UNIQUE,
      day TEXT NOT NULL,
      kind TEXT NOT NULL,
      ts REAL NOT NULL,
      json TEXT NOT NULL
    );
    CREATE INDEX idx_events_day ON events (day, seq);
    CREATE TABLE meta (
      key TEXT PRIMARY KEY,
      value TEXT NOT NULL
    );
    """,
    // Version 2 (F3): the review stacks' state. Derived from what the phone saw, but not
    // re-derivable (leech membership is sticky, a plan's window was fixed when it was made), so
    // it lives beside the log rather than in the cache. Nothing in it is sent: the events are.
    """
    CREATE TABLE leech_members (
      subject_id INTEGER PRIMARY KEY,
      member INTEGER NOT NULL,
      stage INTEGER NOT NULL
    );
    CREATE TABLE leech_waits (
      subject_id INTEGER PRIMARY KEY,
      available_at REAL NOT NULL,
      first_day TEXT NOT NULL
    );
    CREATE TABLE plans (
      plan_id TEXT PRIMARY KEY,
      subject_id INTEGER NOT NULL,
      track TEXT NOT NULL,
      axes TEXT NOT NULL,
      opens_at INTEGER NOT NULL,
      closes_at INTEGER NOT NULL,
      sessions INTEGER NOT NULL DEFAULT 0,
      outcome TEXT,
      primed INTEGER NOT NULL DEFAULT 0
    );
    CREATE INDEX idx_plans_subject ON plans (subject_id);
    CREATE INDEX idx_events_kind ON events (kind, day);
    """,
    // Version 3 (F4): custody on the phone. The sessions done here, which the sink may not have
    // seen yet (merged with the sink's own at each queue build, so holds and the clock work
    // offline), each with the sides it escalated; and the custody ends this phone has written a
    // plan-outcome for, so each is written once.
    """
    CREATE TABLE custody_sessions (
      plan_id TEXT NOT NULL,
      at INTEGER NOT NULL,
      escalated_sides TEXT NOT NULL DEFAULT '',
      PRIMARY KEY (plan_id, at)
    );
    CREATE TABLE custody_ends (
      plan_id TEXT PRIMARY KEY,
      outcome TEXT NOT NULL,
      at INTEGER NOT NULL
    );
    """,
    // Version 4 (Dave, 2026-12-21): how each custody session went, for its ring segment:
    // `clean`, `practice` (a practice pick wrong) or `recall` (the typed recall wrong at least
    // once). Empty for a session done before this.
    """
    ALTER TABLE custody_sessions ADD COLUMN result TEXT NOT NULL DEFAULT '';
    """,
    // Version 5 (Dave, 2026-12-23): Restore from the sink (CaptureRestore.swift). `restored` marks
    // a line that came from a copy, by which one (`Copy.restoredMark`: 1 the sink, 2 iCloud), which
    // already has it, so it is never sent back there. 0 is a line recorded here. `restoring`
    // holds a download until it is whole: half a history would make Health and the pace wrong.
    """
    ALTER TABLE events ADD COLUMN restored INTEGER NOT NULL DEFAULT 0;
    CREATE TABLE restoring (
      id TEXT PRIMARY KEY,
      day TEXT NOT NULL,
      kind TEXT NOT NULL,
      ts REAL NOT NULL,
      json TEXT NOT NULL
    );
    """,
  ]

  private enum MetaKey {
    static let deviceId = "device_id"
    static let pushedThroughSeq = "pushed_through_seq"
    static let lastPushAt = "last_push_at"
    static let lastPushError = "last_push_error"
    static let leechesSeeded = "leeches_seeded"
    static let heldFalls = "d26_held_falls"
    static let syncedFalls = "health_synced_falls"
    static let leechesRecorded = "leeches_recorded"
    static let leechesFromLog = "leeches_from_log"
    static let cloudAccount = "cloud_account"
    static let cloudCopyId = "cloud_copy_id"
    static let cloudStopped = "cloud_stopped"
  }

  /// Where a copy of the log goes (`CaptureSettings.syncPlace`). Each has its own marker for how
  /// far it has got, so going back to one sends only what was recorded since.
  enum Copy: Int {
    /// The learner's own sink (CapturePush.swift).
    case server = 1
    /// Their own iCloud (CaptureCloud.swift).
    case cloud = 2

    /// `events.restored` on a line that came from this copy, which already has it.
    var restoredMark: Int { rawValue }

    fileprivate var throughKey: String {
      self == .server ? MetaKey.pushedThroughSeq : "cloud_through_seq"
    }

    fileprivate var lastAtKey: String { self == .server ? MetaKey.lastPushAt : "cloud_last_at" }

    fileprivate var lastErrorKey: String {
      self == .server ? MetaKey.lastPushError : "cloud_last_error"
    }
  }

  let deviceId: String
  private let db: FMDatabaseQueue

  /// Returns nil, having logged why, if the database cannot be opened or brought up to date.
  init?(databaseURL: URL, deviceSeed: String? = nil) {
    do {
      try FileManager.default.createDirectory(at: databaseURL.deletingLastPathComponent(),
                                              withIntermediateDirectories: true)
    } catch {
      NSLog("Capture: cannot create the database directory: \(error)")
      return nil
    }
    guard let db = FMDatabaseQueue(url: databaseURL) else {
      NSLog("Capture: cannot open \(databaseURL.path)")
      return nil
    }
    guard CaptureStore.migrate(db) else { return nil }
    self.db = db

    var id = CaptureStore.meta(MetaKey.deviceId, in: db)
    if id == nil {
      id = (deviceSeed ?? UUID().uuidString).lowercased()
      CaptureStore.setMeta(MetaKey.deviceId, id!, in: db)
    }
    deviceId = id!
    beginRestore() // what a restore cut off by the app closing left behind
  }

  private static func migrate(_ queue: FMDatabaseQueue) -> Bool {
    var ok = true
    queue.inTransaction { db, rollback in
      let current = Int(db.userVersion)
      // A database written by a newer build is left exactly as it is.
      guard current < schemas.count else { return }
      for version in current ..< schemas.count {
        if !db.executeStatements(schemas[version]) {
          NSLog("Capture: schema \(version + 1) failed: \(db.lastErrorMessage())")
          ok = false
          rollback.pointee = true
          return
        }
      }
      db.userVersion = UInt32(schemas.count)
    }
    return ok
  }

  // MARK: - Meta

  private static func meta(_ key: String, in db: FMDatabaseQueue) -> String? {
    var value: String?
    db.inDatabase { db in
      if let rs = db.executeQuery("SELECT value FROM meta WHERE key = ?", withArgumentsIn: [key]) {
        if rs.next() { value = rs.string(forColumn: "value") }
        rs.close()
      }
    }
    return value
  }

  private static func setMeta(_ key: String, _ value: String, in db: FMDatabaseQueue) {
    db.inDatabase { db in
      if !db.executeUpdate("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
                           withArgumentsIn: [key, value]) {
        NSLog("Capture: cannot write meta \(key): \(db.lastErrorMessage())")
      }
    }
  }

  private static func meta(_ key: String, in db: FMDatabase) -> String? {
    guard let rs = db.executeQuery("SELECT value FROM meta WHERE key = ?",
                                   withArgumentsIn: [key]) else { return nil }
    defer { rs.close() }
    return rs.next() ? rs.string(forColumn: "value") : nil
  }

  // MARK: - Writing

  /// The local calendar day an event belongs to, as `YYYY-MM-DD`. Stored with the event, so a
  /// later change of time zone cannot move it between day files.
  static func day(for date: Date, timeZone: TimeZone = .current) -> String {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = timeZone
    let c = calendar.dateComponents([.year, .month, .day], from: date)
    return String(format: "%04d-%02d-%02d", c.year!, c.month!, c.day!)
  }

  /// Appends one event and returns its id, or nil if it could not be written. Synchronous on
  /// purpose: an answer is durable before the review moves on, so a force-quit loses nothing.
  @discardableResult
  func append<P: CapturePayload>(_ payload: P, at date: Date = Date()) -> UUID? {
    let id = UUID()
    let line: String
    do {
      line = try CaptureJSON.line(payload, envelope: CaptureEnvelope(id: id, ts: date,
                                                                     device: deviceId))
    } catch {
      NSLog("Capture: cannot encode a \(P.kind) event: \(error)")
      return nil
    }

    var written = false
    db.inDatabase { db in
      written = db.executeUpdate("INSERT OR IGNORE INTO events (id, day, kind, ts, json) " +
        "VALUES (?, ?, ?, ?, ?)",
        withArgumentsIn: [id.captureString, CaptureStore.day(for: date),
                          P.kind,
                          date.timeIntervalSince1970, line])
      if !written { NSLog("Capture: cannot append a \(P.kind) event: \(db.lastErrorMessage())") }
    }
    return written ? id : nil
  }

  // MARK: - Reading back

  /// A wrong answer the log holds, for the post-review flag's repeat check.
  struct WrongAnswer {
    let id: String
    let subjectId: Int64
    let axis: String
    let submittedText: String
    let encounterId: String?
    let ts: Double
  }

  /// Every wrong answer (an `answer` or `trial` the checker called wrong) to these subjects,
  /// newest first.
  func wrongAnswers(subjectIds: [Int64]) -> [WrongAnswer] {
    guard !subjectIds.isEmpty else { return [] }
    var out = [WrongAnswer]()
    let marks = subjectIds.map { _ in "?" }.joined(separator: ", ")
    db.inDatabase { db in
      guard let rs = db
        .executeQuery("SELECT id, json_extract(json, '$.subject_id'), json_extract(json, '$.axis'), " +
          "json_extract(json, '$.submitted_text'), json_extract(json, '$.encounter_id'), ts " +
          "FROM events WHERE kind IN ('trial', 'answer') AND json_extract(json, '$.is_correct') = 0 " +
          "AND json_extract(json, '$.subject_id') IN (\(marks)) ORDER BY ts DESC, seq DESC",
          withArgumentsIn: subjectIds) else { return }
      while rs.next() {
        out.append(WrongAnswer(id: rs.string(forColumnIndex: 0) ?? "",
                               subjectId: rs.longLongInt(forColumnIndex: 1),
                               axis: rs.string(forColumnIndex: 2) ?? "",
                               submittedText: rs.string(forColumnIndex: 3) ?? "",
                               encounterId: rs.string(forColumnIndex: 4),
                               ts: rs.double(forColumnIndex: 5)))
      }
      rs.close()
    }
    return out
  }

  /// Wrong answers typed in reviews (normal and primed; no lesson quiz, retry or practice), by
  /// item and axis, newest first, with when (EVIDENCE-DISTRACTORS.md): the wrong options a
  /// practice question builds from your own answers.
  func reviewWrongs() -> [NamedBeforeKey: [PracticeIndex.Wrong]] {
    var out = [NamedBeforeKey: [PracticeIndex.Wrong]]()
    db.inDatabase { db in
      guard let rs = db
        .executeQuery("SELECT json_extract(json, '$.subject_id'), json_extract(json, '$.axis'), " +
          "json_extract(json, '$.submitted_text'), ts FROM events " +
          "WHERE kind IN ('trial', 'answer') AND json_extract(json, '$.is_correct') = 0 " +
          "AND json_extract(json, '$.context') IN ('normal', 'primed') " +
          "AND COALESCE(json_extract(json, '$.practice_session'), 0) = 0 " +
          "AND COALESCE(json_extract(json, '$.mode'), 'typed') = 'typed' " +
          "ORDER BY ts DESC, seq DESC", withArgumentsIn: []) else { return }
      while rs.next() {
        let axis: TaskType = rs.string(forColumnIndex: 1) == "reading" ? .reading : .meaning
        guard let text = rs.string(forColumnIndex: 2), !text.isEmpty else { continue }
        out[NamedBeforeKey(rs.longLongInt(forColumnIndex: 0), axis), default: []]
          .append(PracticeIndex.Wrong(text: text, at: rs.double(forColumnIndex: 3)))
      }
      rs.close()
    }
    return out
  }

  /// What this phone's accounts (annotations and reflections) have named for each asked item and
  /// axis: the tile finder's "mixed up before" (v10). The attempt's envelope id is its answer's.
  func namedBefore() -> [NamedBeforeKey: Set<Int64>] {
    var out = [NamedBeforeKey: Set<Int64>]()
    db.inDatabase { db in
      guard let rs = db
        .executeQuery("SELECT json_extract(w.json, '$.subject_id'), json_extract(w.json, '$.axis'), " +
          "json_extract(a.json, '$.chosen') FROM events a " +
          "JOIN events w ON w.id = json_extract(a.json, '$.attempt_id') " +
          "WHERE a.kind IN ('annotation', 'reflection') AND w.kind IN ('trial', 'answer') " +
          "AND json_array_length(json_extract(a.json, '$.chosen')) > 0",
          withArgumentsIn: []) else { return }
      while rs.next() {
        let axis: TaskType = rs.string(forColumnIndex: 1) == "reading" ? .reading : .meaning
        let chosen = rs.string(forColumnIndex: 2)
          .flatMap { $0.data(using: .utf8) }
          .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [NSNumber] } ?? []
        out[NamedBeforeKey(rs.longLongInt(forColumnIndex: 0), axis), default: []]
          .formUnion(chosen.map(\.int64Value))
      }
      rs.close()
    }
    return out
  }

  /// The route of the latest in-review annotation of each of these attempts, where there is one.
  func annotationRoutes(attemptIds: [String]) -> [String: [String]] {
    guard !attemptIds.isEmpty else { return [:] }
    var out = [String: [String]]()
    let marks = attemptIds.map { _ in "?" }.joined(separator: ", ")
    db.inDatabase { db in
      guard let rs = db
        .executeQuery("SELECT json_extract(json, '$.attempt_id'), json_extract(json, '$.route') FROM events " +
          "WHERE kind = 'annotation' AND json_extract(json, '$.attempt_id') IN (\(marks)) " +
          "ORDER BY ts, seq",
          withArgumentsIn: attemptIds) else { return }
      while rs.next() {
        guard let id = rs.string(forColumnIndex: 0) else { continue }
        let route = rs.string(forColumnIndex: 1)
          .flatMap { $0.data(using: .utf8) }
          .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String] } ?? []
        out[id] = route // the latest wins
      }
      rs.close()
    }
    return out
  }

  /// `unpushedCount` and the last push are those of `copy`.
  func stats(_ copy: Copy = .server) -> Stats {
    var stats = Stats(eventCount: 0)
    db.inDatabase { db in
      if let rs = db.executeQuery("SELECT COUNT(*) FROM events", withArgumentsIn: []) {
        if rs.next() { stats.eventCount = Int(rs.int(forColumnIndex: 0)) }
        rs.close()
      }
      let pushed = Int64(CaptureStore.meta(copy.throughKey, in: db) ?? "0") ?? 0
      if let rs = db.executeQuery("SELECT COUNT(*) FROM events WHERE seq > ? " +
        "AND restored != ?",
        withArgumentsIn: [pushed, copy.restoredMark]) {
        if rs.next() { stats.unpushedCount = Int(rs.int(forColumnIndex: 0)) }
        rs.close()
      }
      if let at = CaptureStore.meta(copy.lastAtKey, in: db), let t = Double(at) {
        stats.lastPushAt = Date(timeIntervalSince1970: t)
      }
      let pushError = CaptureStore.meta(copy.lastErrorKey, in: db)
      stats.lastPushError = (pushError ?? "").isEmpty ? nil : pushError
    }
    return stats
  }

  // MARK: - The old daily files

  /// The ids of the events these files hold that the log does not: empty when every line of theirs
  /// is here too. Nil when a file cannot be read as lines of events.
  func eventsOnly(in files: [URL]) -> [String]? {
    var known = Set<String>()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT id FROM events", withArgumentsIn: []) else { return }
      while rs.next() { known.insert(rs.string(forColumnIndex: 0) ?? "") }
      rs.close()
    }
    var out = [String]()
    for file in files {
      guard let text = try? String(contentsOf: file, encoding: .utf8) else { return nil }
      for line in text.split(separator: "\n") {
        guard let event = try? JSONSerialization
          .jsonObject(with: Data(line.utf8)) as? [String: Any],
          let id = event["id"] as? String else { return nil }
        if !known.contains(id) { out.append(id) }
      }
    }
    return out
  }

  // MARK: - Push (stage 7)

  /// The exact lines the log holds, for the events after the push watermark.
  struct PushBatch {
    let body: Data
    let count: Int
    /// The last event in the batch: the watermark once the sink has accepted it.
    let throughSeq: Int64
  }

  /// One event a copy doesn't have yet.
  struct Unsent: Equatable {
    let seq: Int64
    let id: String
    let line: String
  }

  /// The next events `copy` doesn't have, oldest first, at most `limit`.
  func unsent(_ copy: Copy, limit: Int) -> [Unsent] {
    var out = [Unsent]()
    db.inDatabase { db in
      let watermark = Int64(CaptureStore.meta(copy.throughKey, in: db) ?? "0") ?? 0
      guard let rs = db
        .executeQuery("SELECT seq, id, json FROM events WHERE seq > ? AND restored != ? " +
          "ORDER BY seq LIMIT ?",
          withArgumentsIn: [watermark, copy.restoredMark, limit]) else { return }
      while rs.next() {
        out.append(Unsent(seq: rs.longLongInt(forColumn: "seq"),
                          id: rs.string(forColumn: "id") ?? "",
                          line: rs.string(forColumn: "json") ?? ""))
      }
      rs.close()
    }
    return out
  }

  /// The next events to push, oldest first, at most `limit`; nil when the sink has them all.
  func nextPushBatch(limit: Int) -> PushBatch? {
    let events = unsent(.server, limit: limit)
    guard let last = events.last else { return nil }
    var body = Data()
    for event in events {
      body.append(Data(event.line.utf8))
      body.append(0x0A)
    }
    return PushBatch(body: body, count: events.count, throughSeq: last.seq)
  }

  /// `copy` has everything through `seq`. Only ever moves forward, so two pushes that overlap can
  /// at worst send something twice, which both copies ignore.
  func markPushed(_ copy: Copy = .server, through seq: Int64, at date: Date = Date()) {
    let current = Int64(CaptureStore.meta(copy.throughKey, in: db) ?? "0") ?? 0
    if seq > current { CaptureStore.setMeta(copy.throughKey, String(seq), in: db) }
    CaptureStore.setMeta(copy.lastAtKey, String(date.timeIntervalSince1970), in: db)
    CaptureStore.setMeta(copy.lastErrorKey, "", in: db)
  }

  /// A new copy: another sink, or an iCloud that was emptied. It has none of this device's events,
  /// so the next push sends them all. A copy ignores any it already holds, so starting over is
  /// always safe. That includes what was restored from the old one.
  func resetPushWatermark(_ copy: Copy = .server) {
    db.inDatabase { db in
      if !db.executeUpdate("UPDATE events SET restored = 0 WHERE restored = ?",
                           withArgumentsIn: [copy.restoredMark]) {
        NSLog("Capture: cannot unmark restored events: \(db.lastErrorMessage())")
      }
    }
    CaptureStore.setMeta(copy.throughKey, "0", in: db)
    CaptureStore.setMeta(copy.lastErrorKey, "", in: db)
  }

  /// The last push failed; the watermark stays, so the next one sends the same events again.
  func recordPushError(_ message: String, _ copy: Copy = .server) {
    CaptureStore.setMeta(copy.lastErrorKey, message, in: db)
  }

  /// The iCloud account this phone's copy is in, as CloudKit names it to this app alone; nil when
  /// there is no copy.
  var cloudAccount: String? {
    get { CaptureStore.meta(MetaKey.cloudAccount, in: db).flatMap { $0.isEmpty ? nil : $0 } }
    set { CaptureStore.setMeta(MetaKey.cloudAccount, newValue ?? "", in: db) }
  }

  /// Which copy in that account: the id it was given when it was made.
  var cloudCopyId: String? {
    get { CaptureStore.meta(MetaKey.cloudCopyId, in: db).flatMap { $0.isEmpty ? nil : $0 } }
    set { CaptureStore.setMeta(MetaKey.cloudCopyId, newValue ?? "", in: db) }
  }

  /// Why sending to iCloud has stopped until the learner decides (`CaptureCloud.Stop`), or nil.
  var cloudStopped: String? {
    get { CaptureStore.meta(MetaKey.cloudStopped, in: db).flatMap { $0.isEmpty ? nil : $0 } }
    set { CaptureStore.setMeta(MetaKey.cloudStopped, newValue ?? "", in: db) }
  }

  /// Writes every event ever captured, oldest first, to one file: what the manual share sheet
  /// hands over. Returns the number of events written.
  func writeEverything(to url: URL) throws -> Int {
    FileManager.default.createFile(atPath: url.path, contents: nil)
    let handle = try FileHandle(forWritingTo: url)
    defer { try? handle.close() }

    var count = 0
    var failure: Error?
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT json FROM events ORDER BY seq", withArgumentsIn: [])
      else { return }
      var chunk = Data()
      while rs.next() {
        chunk.append(Data((rs.string(forColumn: "json") ?? "").utf8))
        chunk.append(0x0A)
        count += 1
        if chunk.count > 1 << 20 {
          do { try handle.write(contentsOf: chunk) } catch { failure = error
            break
          }
          chunk.removeAll(keepingCapacity: true)
        }
      }
      rs.close()
      if failure == nil, !chunk.isEmpty {
        do { try handle.write(contentsOf: chunk) } catch { failure = error }
      }
    }
    if let failure = failure { throw failure }
    return count
  }

  // MARK: - Restore from a copy (CaptureRestore.swift, CaptureCloud.swift)

  /// Empties whatever an unfinished restore left.
  func beginRestore() {
    db.inDatabase { db in _ = db.executeUpdate("DELETE FROM restoring", withArgumentsIn: []) }
  }

  /// Sets aside one page of a copy's lines. False, with none of the page kept, when a line is not
  /// one of this app's events or cannot be written.
  func stageRestored(_ lines: [String]) -> Bool {
    var ok = true
    db.inTransaction { db, rollback in
      for line in lines {
        guard let event = try? JSONSerialization
          .jsonObject(with: Data(line.utf8)) as? [String: Any],
          event["producer"] as? String == CaptureEnvelope.producer,
          let id = event["id"] as? String, let kind = event["kind"] as? String,
          let at = (event["ts"] as? String).flatMap(LeechRules.parseInstant),
          db.executeUpdate("INSERT OR REPLACE INTO restoring (id, day, kind, ts, json) " +
            "VALUES (?, ?, ?, ?, ?)",
            withArgumentsIn: [id, CaptureStore.day(for: LeechRules.date(at)), kind,
                              Double(at) / 1000, line]) else {
          ok = false
          rollback.pointee = true
          return
        }
      }
    }
    return ok
  }

  /// The download is whole: puts it in the log and works out the tables kept beside it, all or
  /// nothing. An event the log already has is left as it is. Returns how many were new, or nil when
  /// it could not be done.
  func finishRestore(from copy: Copy = .server) -> Int? {
    var added: Int?
    db.inTransaction { db, rollback in
      guard db.executeUpdate("INSERT OR IGNORE INTO events (id, day, kind, ts, json, restored) " +
        "SELECT id, day, kind, ts, json, ? FROM restoring ORDER BY ts, id",
        withArgumentsIn: [copy.restoredMark])
      else {
        NSLog("Capture: cannot restore: \(db.lastErrorMessage())")
        rollback.pointee = true
        return
      }
      let n = Int(db.changes)
      guard CaptureStore.rebuildFromLog(db), CaptureStore.leechesFromLog(db),
            db.executeUpdate("DELETE FROM restoring", withArgumentsIn: []) else {
        NSLog("Capture: cannot rebuild from the log: \(db.lastErrorMessage())")
        rollback.pointee = true
        return
      }
      added = n
    }
    return added
  }

  /// The reinforcement plans and Recovery's sessions and ends, from the events that recorded them.
  /// Only fills gaps: a plan or session this phone already keeps stays, except that a plan the log
  /// says is finished is closed.
  ///
  /// Not in the log, so not brought back: today's holds from recent mistakes, and falls only a sync
  /// saw. Leech membership is `leechesFromLog`'s.
  private static func rebuildFromLog(_ db: FMDatabase) -> Bool {
    func rows(_ sql: String) -> [[String: Any]]? {
      guard let rs = db.executeQuery(sql, withArgumentsIn: []) else { return nil }
      defer { rs.close() }
      var out = [[String: Any]]()
      while rs.next() {
        var row = [String: Any]()
        for i in 0 ..< rs.columnCount where !rs.columnIndexIsNull(i) {
          row[rs.columnName(for: i) ?? ""] = rs.object(forColumnIndex: i)
        }
        out.append(row)
      }
      return out
    }
    func text(_ row: [String: Any], _ key: String) -> String { row[key] as? String ?? "" }
    func int(_ row: [String: Any], _ key: String) -> Int64 {
      (row[key] as? NSNumber)?.int64Value ?? 0
    }
    func json(_ row: [String: Any], _ key: String) -> Any? {
      (row[key] as? String).flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) }
    }

    guard let items = rows("SELECT json_extract(json, '$.plan_id') AS plan, " +
      "json_extract(json, '$.subject_id') AS subject, json_extract(json, '$.track') AS track, " +
      "json_extract(json, '$.axes') AS axes, json_extract(json, '$.opens_at') AS opens, " +
      "json_extract(json, '$.closes_at') AS closes FROM events WHERE kind = 'plan-item' " +
      "AND json_extract(json, '$.made_by') = 'phone' ORDER BY ts, id"),
      let outcomes = rows("SELECT json_extract(json, '$.plan_id') AS plan, " +
        "json_extract(json, '$.track') AS track, json_extract(json, '$.outcome') AS outcome, " +
        "json_extract(json, '$.session_index') AS sessions, " +
        "json_extract(json, '$.session_id') AS session, " +
        "json_extract(json, '$.attempts') AS attempts, json_extract(json, '$.ts') AS at " +
        "FROM events WHERE kind = 'plan-outcome' ORDER BY ts, id"),
      // Each session's answers on a plan: when the last was, and whether a practice pick was wrong.
      let answers = rows("SELECT json_extract(json, '$.plan_id') AS plan, " +
        "json_extract(json, '$.session_id') AS session, " +
        "json_extract(json, '$.subject_id') AS subject, MAX(ts) AS last, " +
        "MAX(json_extract(json, '$.is_correct') = 0 " +
        "AND COALESCE(json_extract(json, '$.mode'), 'typed') != 'typed') AS missed " +
        "FROM events WHERE kind = 'trial' AND json_extract(json, '$.plan_id') IS NOT NULL " +
        "GROUP BY plan, session, subject"),
      let reviews = rows("SELECT json_extract(json, '$.subject_id') AS subject, MAX(ts) AS last " +
        "FROM events WHERE kind = 'encounter' AND json_extract(json, '$.is_lesson') = 0 " +
        "GROUP BY subject") else { return false }

    var lastReview = [Int64: Double]()
    for row in reviews {
      lastReview[int(row, "subject")] = (row["last"] as? NSNumber)?.doubleValue ?? 0
    }
    var missed = Set<[String]>()
    var primed = Set<String>()
    for row in answers {
      if int(row, "missed") != 0 { missed.insert([text(row, "plan"), text(row, "session")]) }
      // The item's next ordinary review is primed by practice, until it is done.
      let last = (row["last"] as? NSNumber)?.doubleValue ?? 0
      if last > lastReview[int(row, "subject")] ?? 0 { primed.insert(text(row, "plan")) }
    }

    for row in items {
      guard let opens = LeechRules.parseInstant(text(row, "opens")),
            let closes = LeechRules.parseInstant(text(row, "closes")) else { continue }
      let plan = text(row, "plan")
      let axes = json(row, "axes") as? [String] ?? []
      let sessions = outcomes.filter { text($0, "plan") == plan }.map { int($0, "sessions") }.max()
      guard db.executeUpdate("INSERT OR IGNORE INTO plans (plan_id, subject_id, track, axes, " +
        "opens_at, closes_at, sessions, primed) VALUES (?, ?, ?, ?, ?, ?, ?, ?)",
        withArgumentsIn: [plan, int(row, "subject"), text(row, "track"),
                          axes.joined(separator: ","), opens, closes,
                          sessions ?? 0,
                          primed.contains(plan)]) else { return false }
    }
    for row in outcomes {
      let plan = text(row, "plan")
      let outcome = text(row, "outcome")
      guard text(row, "track") == CustodyPlans.track else {
        guard db.executeUpdate("UPDATE plans SET outcome = ? WHERE plan_id = ? " +
          "AND outcome IS NULL", withArgumentsIn: [outcome, plan]) else { return false }
        continue
      }
      guard let at = LeechRules.parseInstant(text(row, "at")) else { continue }
      if outcome == "done" {
        let attempts = (json(row, "attempts") as? [String: NSNumber] ?? [:])
          .mapValues { $0.intValue }
        let escalated = attempts.filter { $0.value > PracticeRunner.escalationAttempts }.keys
          .sorted()
        let result: CustodyPlans.SessionResult = attempts.values.contains { $0 > 1 } ? .recall
          : missed.contains([plan, text(row, "session")]) ? .practice : .clean
        guard db.executeUpdate("INSERT OR IGNORE INTO custody_sessions (plan_id, at, " +
          "escalated_sides, result) VALUES (?, ?, ?, ?)",
          withArgumentsIn: [
            plan,
            at,
            escalated.joined(separator: ","),
            result.rawValue,
          ])
        else { return false }
      } else {
        guard db.executeUpdate("INSERT OR IGNORE INTO custody_ends (plan_id, outcome, at) " +
          "VALUES (?, ?, ?)", withArgumentsIn: [plan, outcome, at]) else { return false }
      }
    }
    return true
  }

  /// Which items are leeches, from the events that recorded it (`leech-seed`, `leech-change`). The
  /// log's first seed is where membership starts, and each join or leave since then, on any phone,
  /// is applied in order. A later seed is another phone's own guess from WaniKani's statistics,
  /// made before it had this history, and is passed over. So every phone with the same log agrees.
  ///
  /// A log with no seed, from before they were recorded, changes nothing: this phone keeps what it
  /// has, or seeds itself as before.
  private static func leechesFromLog(_ db: FMDatabase) -> Bool {
    guard let seeds = db.executeQuery("SELECT json, ts, id FROM events WHERE kind = 'leech-seed' " +
      "ORDER BY ts, id LIMIT 1", withArgumentsIn: []) else { return false }
    var first: (members: [Int64], ts: Double, id: String)?
    if seeds.next() {
      let json = (seeds.string(forColumnIndex: 0)?.data(using: .utf8))
        .flatMap { try? JSONSerialization.jsonObject(with: $0) as? [String: Any] }
      first = ((json?["members"] as? [NSNumber] ?? []).map(\.int64Value),
               seeds.double(forColumnIndex: 1), seeds.string(forColumnIndex: 2) ?? "")
    }
    seeds.close()
    guard let seed = first else { return true }

    var members = [Int64: ReviewStacks.Membership]()
    var seenAt = [Int64: Double]()
    // What this phone last saw of each item's stage, for the items it knows.
    guard let rows = db.executeQuery("SELECT subject_id, stage FROM leech_members",
                                     withArgumentsIn: []) else { return false }
    while rows.next() {
      members[rows.longLongInt(forColumnIndex: 0)] =
        ReviewStacks.Membership(member: false, stage: Int(rows.int(forColumnIndex: 1)))
    }
    rows.close()
    for id in seed.members {
      members[id] = ReviewStacks.Membership(member: true,
                                            stage: members[id]?.stage ?? LeechRules.guru1)
    }
    guard let changes = db.executeQuery("SELECT json_extract(json, '$.subject_id'), " +
      "json_extract(json, '$.member'), json_extract(json, '$.stage'), ts FROM events " +
      "WHERE kind = 'leech-change' AND (ts, id) > (?, ?) ORDER BY ts, id",
      withArgumentsIn: [seed.ts, seed.id]) else { return false }
    while changes.next() {
      let id = changes.longLongInt(forColumnIndex: 0)
      members[id] = ReviewStacks.Membership(member: changes.bool(forColumnIndex: 1),
                                            stage: Int(changes.int(forColumnIndex: 2)))
      seenAt[id] = changes.double(forColumnIndex: 3)
    }
    changes.close()
    // The stage each item was last left at, where a review has moved it since: whether that made it
    // a leech was decided then, so it must not look like a move to decide again.
    guard let reviews = db.executeQuery("SELECT json_extract(json, '$.subject_id'), " +
      "json_extract(json, '$.after.srs_stage') AS stage, ts FROM events " +
      "WHERE kind = 'encounter-result' AND stage IS NOT NULL ORDER BY ts, id",
      withArgumentsIn: []) else { return false }
    while reviews.next() {
      let id = reviews.longLongInt(forColumnIndex: 0)
      guard reviews.double(forColumnIndex: 2) >= seenAt[id] ?? 0 else { continue }
      members[id] = ReviewStacks.Membership(member: members[id]?.member ?? false,
                                            stage: Int(reviews.int(forColumnIndex: 1)))
    }
    reviews.close()

    guard db.executeUpdate("DELETE FROM leech_members", withArgumentsIn: []) else { return false }
    for (id, m) in members {
      // An item left below Guru 1, or burned, is out, whether or not a queue build had said so yet.
      let member = m.member && m.stage >= LeechRules.guru1 && m.stage < LeechRules.burned
      guard db.executeUpdate("INSERT INTO leech_members (subject_id, member, stage) " +
        "VALUES (?, ?, ?)", withArgumentsIn: [id, member, m.stage]) else { return false }
    }
    for key in [MetaKey.leechesSeeded, MetaKey.leechesRecorded, MetaKey.leechesFromLog] {
      guard db.executeUpdate("INSERT OR REPLACE INTO meta (key, value) VALUES (?, '1')",
                             withArgumentsIn: [key]) else { return false }
    }
    return true
  }

  // MARK: - Review stacks (F3)

  /// Whether leech membership has been seeded: once, the first time the Leeches stack is on.
  var leechesSeeded: Bool { CaptureStore.meta(MetaKey.leechesSeeded, in: db) == "1" }

  /// A fall in the D26 test, either arm, whose next ordinary WaniKani review has not been
  /// answered yet. While the Fallen stack is on, stock recent mistakes leaves these out
  /// (`Reinforcement.heldFromRecentMistakes`; David, 2026-12-06).
  struct HeldFall: Codable, Equatable {
    var subjectId: Int64
    /// `reinforce` or `none`.
    var arm: String
    var missAt: LeechRules.Millis
    /// WaniKani's next review after the miss, when the answer carried it.
    var nextReviewAt: LeechRules.Millis?
  }

  /// Kept as one JSON value in `meta`: a handful of items at most, and no schema version to
  /// clash with F4's.
  var heldFalls: [Int64: HeldFall] {
    get {
      guard let json = CaptureStore.meta(MetaKey.heldFalls, in: db),
            let list = try? JSONDecoder().decode([HeldFall].self, from: Data(json.utf8))
      else { return [:] }
      return Dictionary(list.map { ($0.subjectId, $0) }, uniquingKeysWith: { _, last in last })
    }
    set {
      let list = newValue.values.sorted { $0.subjectId < $1.subjectId }
      guard let data = try? JSONEncoder().encode(list),
            let json = String(data: data, encoding: .utf8) else { return }
      CaptureStore.setMeta(MetaKey.heldFalls, json, in: db)
    }
  }

  func leechMembership() -> [Int64: ReviewStacks.Membership] {
    var out = [Int64: ReviewStacks.Membership]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT subject_id, member, stage FROM leech_members",
                                     withArgumentsIn: []) else { return }
      while rs.next() {
        out[rs.longLongInt(forColumnIndex: 0)] =
          ReviewStacks.Membership(member: rs.bool(forColumnIndex: 1),
                                  stage: Int(rs.int(forColumnIndex: 2)))
      }
      rs.close()
    }
    return out
  }

  /// Whether the log says which items are leeches: true once it holds a `leech-seed`, this phone's
  /// or an imported one.
  var leechesRecorded: Bool { CaptureStore.meta(MetaKey.leechesRecorded, in: db) == "1" }

  /// Membership was just worked out from an imported log, and no queue has been built since. An
  /// item it doesn't mention is then known not to be a leech, rather than not looked at yet.
  var leechesFromLog: Bool { CaptureStore.meta(MetaKey.leechesFromLog, in: db) == "1" }

  /// Keeps the membership a queue build worked out, with the events that say so, all or nothing:
  /// the table and the log can't then disagree. The first time it is every member, as one
  /// `leech-seed`; after that, each item that joined or left.
  func recordLeeches(_ members: [Int64: ReviewStacks.Membership], threshold: Double,
                     at date: Date = Date()) {
    let previous = leechMembership()
    let recorded = leechesRecorded
    guard members != previous || !recorded || leechesFromLog || !leechesSeeded else { return }
    var lines = [(id: String, kind: String, line: String)]()
    func add<P: CapturePayload>(_ payload: P) -> Bool {
      let id = UUID()
      guard let line = try? CaptureJSON.line(payload, envelope: CaptureEnvelope(id: id, ts: date,
                                                                                device: deviceId))
      else { return false }
      lines.append((id.captureString, P.kind, line))
      return true
    }
    if recorded {
      for id in Set(members.keys).union(previous.keys).sorted() {
        let was = previous[id]?.member ?? false, now = members[id]?.member ?? false
        guard was != now else { continue }
        guard add(LeechChangePayload(subjectId: id, member: now,
                                     stage: members[id]?.stage ?? previous[id]?.stage ?? 0,
                                     threshold: threshold,
                                     rulesVersion: LeechRules.rulesVersion)) else { return }
      }
    } else {
      guard add(LeechSeedPayload(members: members.filter { $0.value.member }.keys.sorted(),
                                 threshold: threshold,
                                 rulesVersion: LeechRules.rulesVersion)) else { return }
    }
    db.inTransaction { db, rollback in
      func fail() {
        NSLog("Capture: cannot write leech membership: \(db.lastErrorMessage())")
        rollback.pointee = true
      }
      guard db.executeUpdate("DELETE FROM leech_members", withArgumentsIn: []) else {
        return fail()
      }
      for (id, m) in members {
        guard db.executeUpdate("INSERT INTO leech_members (subject_id, member, stage) " +
          "VALUES (?, ?, ?)", withArgumentsIn: [id, m.member, m.stage]) else { return fail() }
      }
      for event in lines {
        guard db.executeUpdate("INSERT INTO events (id, day, kind, ts, json) " +
          "VALUES (?, ?, ?, ?, ?)", withArgumentsIn: [event.id, CaptureStore.day(for: date),
                                                      event.kind, date.timeIntervalSince1970,
                                                      event.line]) else { return fail() }
      }
      for (key, value) in [(MetaKey.leechesSeeded, "1"), (MetaKey.leechesRecorded, "1"),
                           (MetaKey.leechesFromLog, "0")] {
        guard db.executeUpdate("INSERT OR REPLACE INTO meta (key, value) VALUES (?, ?)",
                               withArgumentsIn: [key, value]) else { return fail() }
      }
    }
  }

  /// A leech review waiting in the Leeches stack: the review (by its due time) and the local day
  /// it was first shown there, from which overflow counts.
  struct LeechWait: Equatable {
    var availableAt: Double
    var firstDay: String
  }

  func leechWaits() -> [Int64: LeechWait] {
    var out = [Int64: LeechWait]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT subject_id, available_at, first_day FROM leech_waits",
                                     withArgumentsIn: []) else { return }
      while rs.next() {
        out[rs.longLongInt(forColumnIndex: 0)] =
          LeechWait(availableAt: rs.double(forColumnIndex: 1),
                    firstDay: rs.string(forColumnIndex: 2) ?? "")
      }
      rs.close()
    }
    return out
  }

  func setLeechWaits(_ waits: [Int64: LeechWait]) {
    db.inTransaction { db, rollback in
      guard db.executeUpdate("DELETE FROM leech_waits", withArgumentsIn: []) else {
        rollback.pointee = true
        return
      }
      for (id, w) in waits {
        if !db.executeUpdate("INSERT INTO leech_waits (subject_id, available_at, first_day) " +
          "VALUES (?, ?, ?)", withArgumentsIn: [id, w.availableAt, w.firstDay]) {
          rollback.pointee = true
          return
        }
      }
    }
  }

  /// The local days that had a review session: an encounter that was not a lesson.
  func reviewSessionDays() -> [String] {
    var out = [String]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT DISTINCT day FROM events WHERE kind = 'encounter' " +
        "AND json_extract(json, '$.is_lesson') = 0", withArgumentsIn: []) else { return }
      while rs.next() {
        if let day = rs.string(forColumnIndex: 0) { out.append(day) }
      }
      rs.close()
    }
    return out
  }

  /// The encounter a review result belongs to, joined as the sink joins them: by assignment and
  /// `created_at` (CAPTURE.md section 4.6). The latest, should there be two.
  func encounter(assignmentId: Int64,
                 createdAt: Date?) -> (encounterId: String, sessionId: String)? {
    var out: (String, String)?
    let created: Any = createdAt.map { CaptureJSON.timestamp($0) as Any } ?? NSNull()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT json_extract(json, '$.encounter_id'), " +
        "json_extract(json, '$.session_id') FROM events WHERE kind = 'encounter' " +
        "AND json_extract(json, '$.assignment_id') = ? " +
        "AND json_extract(json, '$.created_at') IS ? ORDER BY seq DESC LIMIT 1",
        withArgumentsIn: [assignmentId, created]) else { return }
      if rs.next(), let e = rs.string(forColumnIndex: 0), let s = rs.string(forColumnIndex: 1) {
        out = (e, s)
      }
      rs.close()
    }
    return out
  }

  /// A plan item as the phone keeps it. `outcome` nil is owed.
  struct Plan: Equatable {
    var planId: String
    var subjectId: Int64
    var track: String
    var axes: [String]
    var opensAt: LeechRules.Millis
    var closesAt: LeechRules.Millis
    var sessions: Int = 0
    var outcome: String?
    var primed: Bool = false
  }

  func insertPlan(_ plan: Plan) {
    db.inDatabase { db in
      if !db.executeUpdate("INSERT OR IGNORE INTO plans (plan_id, subject_id, track, axes, " +
        "opens_at, closes_at, sessions, outcome, primed) VALUES (?, ?, ?, ?, ?, ?, ?, ?, ?)",
        withArgumentsIn: [plan.planId, plan.subjectId, plan.track,
                          plan.axes.joined(separator: ","), plan.opensAt,
                          plan.closesAt,
                          plan.sessions, plan.outcome as Any, plan.primed]) {
        NSLog("Capture: cannot write a plan: \(db.lastErrorMessage())")
      }
    }
  }

  /// Owed plans (no outcome yet), soonest-closing first; one subject's only, if given.
  func owedPlans(subjectId: Int64? = nil) -> [Plan] {
    plans(where: "outcome IS NULL" + (subjectId == nil ? "" : " AND subject_id = ?"),
          args: subjectId.map { [$0] } ?? [])
  }

  func plan(id: String) -> Plan? {
    plans(where: "plan_id = ?", args: [id]).first
  }

  private func plans(where clause: String, args: [Any]) -> [Plan] {
    var out = [Plan]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT plan_id, subject_id, track, axes, opens_at, " +
        "closes_at, sessions, outcome, primed FROM plans WHERE \(clause) " +
        "ORDER BY closes_at, plan_id", withArgumentsIn: args) else { return }
      while rs.next() {
        let axes = rs.string(forColumnIndex: 3) ?? ""
        out.append(Plan(planId: rs.string(forColumnIndex: 0) ?? "",
                        subjectId: rs.longLongInt(forColumnIndex: 1),
                        track: rs.string(forColumnIndex: 2) ?? "",
                        axes: axes.isEmpty ? [] : axes.components(separatedBy: ","),
                        opensAt: rs.longLongInt(forColumnIndex: 4),
                        closesAt: rs.longLongInt(forColumnIndex: 5),
                        sessions: Int(rs.int(forColumnIndex: 6)),
                        outcome: rs.string(forColumnIndex: 7),
                        primed: rs.bool(forColumnIndex: 8)))
      }
      rs.close()
    }
    return out
  }

  /// Closes an owed plan. Returns false if it was already closed, so an outcome is written once.
  @discardableResult
  func closePlan(_ planId: String, outcome: String) -> Bool {
    var changed = false
    db.inDatabase { db in
      changed = db.executeUpdate("UPDATE plans SET outcome = ? WHERE plan_id = ? " +
        "AND outcome IS NULL", withArgumentsIn: [outcome, planId]) && db.changes > 0
    }
    return changed
  }

  /// Counts a session opened on a plan, and whether anything in it was answered (the item's next
  /// ordinary review is then primed). Returns the session's number.
  @discardableResult
  func recordPlanSession(_ planId: String, answered: Bool) -> Int {
    var index = 0
    db.inTransaction { db, _ in
      db.executeUpdate("UPDATE plans SET sessions = sessions + 1, primed = MAX(primed, ?) " +
        "WHERE plan_id = ?", withArgumentsIn: [answered, planId])
      if let rs = db.executeQuery("SELECT sessions FROM plans WHERE plan_id = ?",
                                  withArgumentsIn: [planId]) {
        if rs.next() { index = Int(rs.int(forColumnIndex: 0)) }
        rs.close()
      }
    }
    return index
  }

  /// Items whose next ordinary review follows reinforcement practice: its answers are `primed`.
  func primedSubjects() -> Set<Int64> {
    var out = Set<Int64>()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT DISTINCT subject_id FROM plans WHERE primed = 1",
                                     withArgumentsIn: []) else { return }
      while rs.next() { out.insert(rs.longLongInt(forColumnIndex: 0)) }
      rs.close()
    }
    return out
  }

  /// That review has been done: the priming is spent.
  func clearPrimed(subjectId: Int64) {
    db.inDatabase { db in
      db.executeUpdate("UPDATE plans SET primed = 0 WHERE subject_id = ? AND primed = 1",
                       withArgumentsIn: [subjectId])
    }
  }

  // MARK: - Custody (F4)

  /// A custody session done on this phone: its instant (the plan-outcome's) and the sides whose
  /// typed recall took more than 3 attempts.
  struct CustodySession: Equatable {
    var at: LeechRules.Millis
    var escalatedSides: [String] = []
    /// `clean`, `practice` or `recall` (`CustodyPlans.SessionResult`); empty if not known.
    var result: String = ""
  }

  func insertCustodySession(planId: String, _ session: CustodySession) {
    db.inDatabase { db in
      if !db.executeUpdate("INSERT OR IGNORE INTO custody_sessions (plan_id, at, " +
        "escalated_sides, result) VALUES (?, ?, ?, ?)",
        withArgumentsIn: [planId, session.at,
                          session.escalatedSides.joined(separator: ","),
                          session.result]) {
        NSLog("Capture: cannot write a custody session: \(db.lastErrorMessage())")
      }
    }
  }

  /// Every custody session done here, by plan, oldest first.
  func custodySessions() -> [String: [CustodySession]] {
    var out = [String: [CustodySession]]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT plan_id, at, escalated_sides, result " +
        "FROM custody_sessions ORDER BY plan_id, at", withArgumentsIn: []) else { return }
      while rs.next() {
        let sides = rs.string(forColumnIndex: 2) ?? ""
        out[rs.string(forColumnIndex: 0) ?? "", default: []]
          .append(CustodySession(at: rs.longLongInt(forColumnIndex: 1),
                                 escalatedSides: sides.isEmpty ? []
                                   : sides.components(separatedBy: ","),
                                 result: rs.string(forColumnIndex: 3) ?? ""))
      }
      rs.close()
    }
    return out
  }

  /// Records that a custody end (released or lapsed) was written for a plan. Returns false if
  /// one already was, so the outcome is written once.
  @discardableResult
  func markCustodyEnd(planId: String, outcome: String, at: LeechRules.Millis) -> Bool {
    var changed = false
    db.inDatabase { db in
      changed = db.executeUpdate("INSERT OR IGNORE INTO custody_ends (plan_id, outcome, at) " +
        "VALUES (?, ?, ?)", withArgumentsIn: [planId, outcome, at]) && db.changes > 0
    }
    return changed
  }

  /// The custody ends written, by plan.
  func custodyEnds() -> [String: String] {
    var out = [String: String]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT plan_id, outcome FROM custody_ends",
                                     withArgumentsIn: []) else { return }
      while rs.next() {
        out[rs.string(forColumnIndex: 0) ?? ""] = rs.string(forColumnIndex: 1) ?? ""
      }
      rs.close()
    }
    return out
  }

  // MARK: - An item's health and history (ItemHealth.swift, ItemHistory.swift)

  /// How far back the log goes: its first and last local days with an answer, and how many
  /// answers it holds. nil when it holds none.
  func answerSpan() -> ItemHealth.LogSpan? {
    var span: ItemHealth.LogSpan?
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT MIN(day), MAX(day), COUNT(*) FROM events " +
        "WHERE kind IN ('trial', 'answer')", withArgumentsIn: []) else { return }
      if rs.next(), let first = rs.string(forColumnIndex: 0),
         let last = rs.string(forColumnIndex: 1) {
        span = ItemHealth.LogSpan(firstDay: first, lastDay: last,
                                  answers: Int(rs.int(forColumnIndex: 2)))
      }
      rs.close()
    }
    return span
  }

  /// The item's right and wrong answers in normal reviews, by day and side, as the sink's
  /// `answer_day` counts them for its health rule: typed or self-graded, from the form. A lesson
  /// quiz runs as a normal review of an item still at stage 0 and is not one; retries, primed
  /// answers and practice have contexts of their own.
  func healthAnswers(subjectId: Int64) -> [ItemHealth.Answers] {
    healthAnswers("AND subject = ?", [subjectId])[subjectId] ?? []
  }

  private func healthAnswers(_ clause: String, _ args: [Any]) -> [Int64: [ItemHealth.Answers]] {
    var out = [Int64: [ItemHealth.Answers]]()
    db.inDatabase { db in
      guard let rs = db
        .executeQuery("SELECT day, json_extract(json, '$.axis') AS axis, " +
          "json_extract(json, '$.is_correct') AS correct, COUNT(*), " +
          "json_extract(json, '$.subject_id') AS subject FROM events " +
          "WHERE kind IN ('trial', 'answer') \(clause) " +
          "AND json_extract(json, '$.context') = 'normal' AND correct IS NOT NULL " +
          "AND COALESCE(json_extract(json, '$.direction'), 'from-form') = 'from-form' " +
          "AND COALESCE(json_extract(json, '$.mode'), 'typed') IN ('typed', 'reported') " +
          "AND COALESCE(json_extract(json, '$.assignment.srs_stage'), 1) != 0 " +
          "GROUP BY subject, day, axis, correct ORDER BY day, axis, correct",
          withArgumentsIn: args) else { return }
      while rs.next() {
        out[rs.longLongInt(forColumnIndex: 4), default: []]
          .append(ItemHealth.Answers(day: rs.string(forColumnIndex: 0) ?? "",
                                     axis: rs.string(forColumnIndex: 1) ?? "",
                                     correct: rs.bool(forColumnIndex: 2),
                                     count: Int(rs.int(forColumnIndex: 3))))
      }
      rs.close()
    }
    return out
  }

  /// What `ItemHealth` reads of the log, for every item at once (HomeHealth.swift): the answers of
  /// `healthAnswers`, and `loggedReviews`' `healthStages`. Item by item is two scans of the log
  /// each.
  struct HealthLog {
    var answers = [Int64: [ItemHealth.Answers]]()
    var stages = [Int64: [ItemHealth.StageAfter]]()
  }

  func healthLog() -> HealthLog {
    var out = HealthLog(answers: healthAnswers("", []))
    db.inDatabase { db in
      guard let rs = db
        .executeQuery("SELECT json_extract(json, '$.subject_id') AS subject, day, " +
          "MIN(json_extract(json, '$.after.srs_stage')) FROM events " +
          "WHERE kind = 'encounter-result' " +
          "AND json_extract(json, '$.status') IN ('submitted', 'lesson_started') " +
          "AND json_extract(json, '$.after.srs_stage') IS NOT NULL " +
          "GROUP BY subject, day ORDER BY day", withArgumentsIn: []) else { return }
      while rs.next() {
        out.stages[rs.longLongInt(forColumnIndex: 0), default: []]
          .append(ItemHealth.StageAfter(day: rs.string(forColumnIndex: 1) ?? "",
                                        stage: Int(rs.int(forColumnIndex: 2))))
      }
      rs.close()
    }
    return out
  }

  /// Every review of the item WaniKani took, oldest first: its answer (`encounter-result`), with
  /// the stage before from the encounter it answers (joined by assignment and `created_at`).
  func loggedReviews(subjectId: Int64) -> [LoggedReview] {
    loggedReviews("json_extract(json, '$.subject_id') = ?", [subjectId])[subjectId] ?? []
  }

  /// The same for every item at once, from the reviews WaniKani answered on local day `since` or
  /// later.
  func loggedReviews(since day: String) -> [Int64: [LoggedReview]] {
    loggedReviews("day >= ?", [day])
  }

  private func loggedReviews(_ clause: String, _ args: [Any]) -> [Int64: [LoggedReview]] {
    func instant(_ text: String?) -> Date? {
      text.flatMap(LeechRules.parseInstant).map(LeechRules.date)
    }
    var before = [String: Int]()
    var out = [Int64: [LoggedReview]]()
    db.inDatabase { db in
      if let rs = db
        .executeQuery("SELECT json_extract(json, '$.assignment_id') || '|' || " +
          "json_extract(json, '$.created_at') AS review, " +
          "json_extract(json, '$.srs_stage_before') AS stage FROM events " +
          "WHERE kind = 'encounter' AND \(clause) " +
          "AND review IS NOT NULL AND stage IS NOT NULL", withArgumentsIn: args) {
        while rs.next() {
          before[rs.string(forColumnIndex: 0) ?? ""] = Int(rs.int(forColumnIndex: 1))
        }
        rs.close()
      }
      guard let rs = db
        .executeQuery("SELECT day, ts, json_extract(json, '$.created_at'), " +
          "json_extract(json, '$.assignment_id'), json_extract(json, '$.after.srs_stage'), " +
          "json_extract(json, '$.after.passed_at') IS NOT NULL, " +
          "json_extract(json, '$.meaning_wrong_count') + " +
          "json_extract(json, '$.reading_wrong_count') > 0, " +
          "json_extract(json, '$.status') AS status, " +
          "json_extract(json, '$.subject_id') FROM events " +
          "WHERE kind = 'encounter-result' AND \(clause) " +
          "AND status IN ('submitted', 'lesson_started') ORDER BY ts, seq",
          withArgumentsIn: args) else { return }
      while rs.next() {
        let created = rs.string(forColumnIndex: 2)
        let review = "\(rs.longLongInt(forColumnIndex: 3))|\(created ?? "")"
        out[rs.longLongInt(forColumnIndex: 8), default: []]
          .append(LoggedReview(at: instant(created) ??
              Date(timeIntervalSince1970: rs.double(forColumnIndex: 1)),
            day: rs.string(forColumnIndex: 0) ?? "",
            stageBefore: before[review],
            stageAfter: rs.columnIndexIsNull(4) ? nil : Int(rs.int(forColumnIndex: 4)),
            passed: rs.bool(forColumnIndex: 5),
            missed: rs.bool(forColumnIndex: 6),
            isLesson: rs.string(forColumnIndex: 7) == "lesson_started"))
      }
      rs.close()
    }
    return out
  }

  /// FORK-ONLY (D67). One taken result in the log, for the pacing rules' rates: a review
  /// (`submitted`) or a lesson start (`lesson_started`).
  struct PacingResult: Equatable {
    var subjectId: Int64
    var at: LeechRules.Millis
    var isLesson: Bool
    var stageBefore: Int?
    var stageAfter: Int
    var availableAt: LeechRules.Millis?
  }

  /// FORK-ONLY (D67). How many lessons were started on a local day (`lesson_started` results).
  func lessonsStarted(day: String) -> Int {
    var n = 0
    db.inDatabase { db in
      guard let rs = db
        .executeQuery("SELECT COUNT(*) FROM events WHERE kind = 'encounter-result' AND day = ? " +
          "AND json_extract(json, '$.status') = 'lesson_started'", withArgumentsIn: [day])
      else { return }
      if rs.next() { n = Int(rs.int(forColumnIndex: 0)) }
      rs.close()
    }
    return n
  }

  /// Every taken result, oldest first, with the stage before from the encounter it answers (by
  /// assignment and `created_at`), as practice-sink's `pacing.js` `captureResults` reads them.
  func pacingResults() -> [PacingResult] {
    var before = [String: Int]()
    var out = [PacingResult]()
    db.inDatabase { db in
      if let rs = db
        .executeQuery("SELECT json_extract(json, '$.assignment_id') || '|' || " +
          "json_extract(json, '$.created_at') AS review, " +
          "json_extract(json, '$.srs_stage_before') AS stage FROM events " +
          "WHERE kind = 'encounter' AND review IS NOT NULL AND stage IS NOT NULL",
          withArgumentsIn: []) {
        while rs.next() {
          before[rs.string(forColumnIndex: 0) ?? ""] = Int(rs.int(forColumnIndex: 1))
        }
        rs.close()
      }
      guard let rs = db
        .executeQuery("SELECT ts, json_extract(json, '$.created_at'), " +
          "json_extract(json, '$.assignment_id'), json_extract(json, '$.subject_id'), " +
          "json_extract(json, '$.after.srs_stage') AS stage, " +
          "json_extract(json, '$.after.available_at'), " +
          "json_extract(json, '$.status') AS status FROM events " +
          "WHERE kind = 'encounter-result' AND status IN ('submitted', 'lesson_started') " +
          "AND stage IS NOT NULL ORDER BY ts, seq", withArgumentsIn: []) else { return }
      while rs.next() {
        let created = rs.string(forColumnIndex: 1)
        let review = "\(rs.longLongInt(forColumnIndex: 2))|\(created ?? "")"
        let at = created.flatMap(LeechRules.parseInstant) ??
          LeechRules.millis(Date(timeIntervalSince1970: rs.double(forColumnIndex: 0)))
        out.append(PacingResult(subjectId: rs.longLongInt(forColumnIndex: 3), at: at,
                                isLesson: rs.string(forColumnIndex: 6) == "lesson_started",
                                stageBefore: before[review],
                                stageAfter: Int(rs.int(forColumnIndex: 4)),
                                availableAt: rs.string(forColumnIndex: 5)
                                  .flatMap(LeechRules.parseInstant)))
      }
      rs.close()
    }
    return out.sorted { $0.at != $1.at ? $0.at < $1.at : $0.subjectId < $1.subjectId }
  }

  /// The stage each item's last logged review left it at.
  func lastLoggedStages() -> [Int64: Int] {
    var out = [Int64: Int]()
    db.inDatabase { db in
      guard let rs = db
        .executeQuery("SELECT json_extract(json, '$.subject_id'), " +
          "json_extract(json, '$.after.srs_stage') AS stage FROM events " +
          "WHERE kind = 'encounter-result' AND stage IS NOT NULL ORDER BY ts, seq",
          withArgumentsIn: []) else { return }
      while rs.next() { out[rs.longLongInt(forColumnIndex: 0)] = Int(rs.int(forColumnIndex: 1)) }
      rs.close()
    }
    return out
  }

  /// Falls to Apprentice 1 or 2 that only a sync showed (`HealthHold.noteSyncedFalls`): reviews
  /// done outside this app, or whose answer came without a stage. By item, when each happened, in
  /// seconds since 1970. One JSON value in `meta`, like `heldFalls`: a few items, and no schema
  /// version. Kept because the item climbs away and nothing else on the phone remembers.
  var syncedFalls: [Int64: [Double]] {
    get {
      guard let json = CaptureStore.meta(MetaKey.syncedFalls, in: db) else { return [:] }
      return (try? JSONDecoder().decode([Int64: [Double]].self, from: Data(json.utf8))) ?? [:]
    }
    set {
      guard let data = try? JSONEncoder().encode(newValue) else { return }
      CaptureStore.setMeta(MetaKey.syncedFalls, String(decoding: data, as: UTF8.self), in: db)
    }
  }
}

// MARK: - The item timeline (ItemTimelineReader.swift)

extension CaptureStore {
  /// An answer as the sink's `answer_day` counts one: typed or self-graded, from the form, on the
  /// meaning or the reading.
  private static let answerLike = "kind IN ('trial', 'answer') " +
    "AND COALESCE(json_extract(json, '$.direction'), 'from-form') = 'from-form' " +
    "AND COALESCE(json_extract(json, '$.mode'), 'typed') IN ('typed', 'reported') " +
    "AND json_extract(json, '$.axis') IN ('meaning', 'reading') " +
    "AND json_extract(json, '$.context') IS NOT NULL"

  /// The context as `answer_day` counts it: a first answer on an item still at stage 0 is a
  /// lesson quiz (the sink's rollups.js `answerContext`).
  private static let answerContext = "CASE WHEN json_extract(json, '$.assignment.srs_stage') = 0 " +
    "THEN CASE WHEN json_extract(json, '$.context') = 'normal' THEN 'lesson_quiz' " +
    "ELSE 'lesson_quiz:' || json_extract(json, '$.context') END " +
    "ELSE json_extract(json, '$.context') END"

  /// The first and last days anything was answered: the capture's span, as the sink's model days.
  func timelineSpan() -> (first: String, last: String)? {
    var out: (String, String)?
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT MIN(day), MAX(day) FROM events WHERE " +
        Self.answerLike, withArgumentsIn: []) else { return }
      if rs.next(), let a = rs.string(forColumnIndex: 0), let b = rs.string(forColumnIndex: 1) {
        out = (a, b)
      }
      rs.close()
    }
    return out
  }

  /// One item's answers by day, side, context and outcome. Recovery's sessions (a trial with a
  /// plan) are left out: they are columns of their own.
  func timelineAnswers(subjectId: Int64) -> [ItemTimeline.Answer] {
    var out = [ItemTimeline.Answer]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT day, json_extract(json, '$.axis'), " +
        "\(Self.answerContext) AS ctx, " +
        "CASE WHEN json_extract(json, '$.context') = 'skipped' THEN 'skip' " +
        "WHEN json_extract(json, '$.is_correct') = 1 THEN 'ok' " +
        "WHEN json_extract(json, '$.is_correct') = 0 THEN 'wrong' END AS o, COUNT(*) " +
        "FROM events WHERE \(Self.answerLike) AND json_extract(json, '$.subject_id') = ? " +
        "AND json_extract(json, '$.plan_id') IS NULL " +
        "GROUP BY day, 2, ctx, o HAVING o IS NOT NULL ORDER BY day", withArgumentsIn: [subjectId])
      else { return }
      while rs.next() {
        guard let outcome = rs.string(forColumnIndex: 3)
          .flatMap(ItemTimeline.Answer.Outcome.init(rawValue:)) else { continue }
        out.append(ItemTimeline.Answer(day: rs.string(forColumnIndex: 0) ?? "",
                                       axis: rs.string(forColumnIndex: 1) ?? "",
                                       context: rs.string(forColumnIndex: 2) ?? "",
                                       outcome: outcome, count: Int(rs.int(forColumnIndex: 4))))
      }
      rs.close()
    }
    return out
  }

  /// The lowest stage each day's reviews left an item at, oldest first, as the sink's `stages`.
  func timelineStages(subjectId: Int64) -> [(day: String, stage: Int)] {
    var out = [(day: String, stage: Int)]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT day, MIN(json_extract(json, '$.after.srs_stage')) " +
        "FROM events WHERE kind = 'encounter-result' " +
        "AND json_extract(json, '$.status') IN ('submitted', 'lesson_started') " +
        "AND json_extract(json, '$.after.srs_stage') IS NOT NULL " +
        "AND json_extract(json, '$.subject_id') = ? GROUP BY day ORDER BY day",
        withArgumentsIn: [subjectId]) else { return }
      while rs.next() {
        out.append((rs.string(forColumnIndex: 0) ?? "", Int(rs.int(forColumnIndex: 1))))
      }
      rs.close()
    }
    return out
  }

  /// A wrong answer, as the sink's `wrong_answer` keeps it.
  struct TimelineWrong: Equatable {
    var id: String
    var day: String
    var subjectId: Int64
    var axis: String
    var text: String
    /// The encounter it was given in (the attempt's own id when there is none): a retry in the
    /// same encounter counts once.
    var encounter: String = ""
    /// The readings it was marked against, primary first (`accepted_answers_snapshot`); none for a
    /// meaning.
    var accepted: [String] = []
  }

  /// Every wrong answer the checker marked, of any item, oldest first; Recovery's left out.
  func timelineWrongs() -> [TimelineWrong] {
    var out = [TimelineWrong]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT id, day, json_extract(json, '$.subject_id'), " +
        "json_extract(json, '$.axis'), " +
        "COALESCE(json_extract(json, '$.submitted_text'), json_extract(json, '$.raw_text'), ''), " +
        "json_extract(json, '$.encounter_id'), " +
        "json_extract(json, '$.accepted_answers_snapshot.primary'), " +
        "json_extract(json, '$.accepted_answers_snapshot.alternate') " +
        "FROM events WHERE \(Self.answerLike) " +
        "AND json_extract(json, '$.checker_result') = 'incorrect' " +
        "AND json_extract(json, '$.subject_id') > 0 AND json_extract(json, '$.plan_id') IS NULL " +
        "ORDER BY day, id", withArgumentsIn: []) else { return }
      let strings = { (i: Int32) -> [String] in
        rs.string(forColumnIndex: i)
          .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String] } ?? []
      }
      while rs.next() {
        let id = rs.string(forColumnIndex: 0) ?? ""
        let axis = rs.string(forColumnIndex: 3) ?? ""
        out.append(TimelineWrong(id: id,
                                 day: rs.string(forColumnIndex: 1) ?? "",
                                 subjectId: rs.longLongInt(forColumnIndex: 2),
                                 axis: axis,
                                 text: rs.string(forColumnIndex: 4) ?? "",
                                 encounter: rs.string(forColumnIndex: 5) ?? id,
                                 accepted: axis == "reading" ? strings(6) + strings(7) : []))
      }
      rs.close()
    }
    return out
  }

  /// Each answer's latest account that names something (an item, or a route), as the sink's
  /// `accountsOf`: annotations, reflections and their amendments, in the order made.
  func timelineAccounts() -> [String: (chosen: [Int64], route: String?)] {
    var out = [String: (chosen: [Int64], route: String?)]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT json_extract(json, '$.attempt_id'), " +
        "json_extract(json, '$.chosen'), json_extract(json, '$.route') FROM events " +
        "WHERE kind IN ('annotation', 'reflection', 'annotation-amend') " +
        "AND json_extract(json, '$.attempt_id') IS NOT NULL ORDER BY ts, id",
        withArgumentsIn: []) else { return }
      while rs.next() {
        guard let attempt = rs.string(forColumnIndex: 0) else { continue }
        let chosen = rs.string(forColumnIndex: 1)
          .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [NSNumber] }?
          .map { $0.int64Value } ?? []
        // A route counts when its first entry is a name, as the sink's account keeps `route[0]`.
        let route = rs.string(forColumnIndex: 2)
          .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [Any] }?
          .first as? String
        let named = route?.isEmpty == false ? route : nil
        guard !chosen.isEmpty || named != nil else { continue }
        out[attempt] = (chosen, named)
      }
      rs.close()
    }
    return out
  }

  /// The answers undone or forgiven (the sink's TAXONOMY B7): never a mix-up.
  func timelineForgiven() -> Set<String> {
    var out = Set<String>()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT json_extract(json, '$.attempt_id') FROM events " +
        "WHERE kind = 'override' AND json_extract(json, '$.attempt_id') IS NOT NULL " +
        "AND json_extract(json, '$.how') IN ('mark_correct', 'typo_retyped')",
        withArgumentsIn: []) else { return }
      while rs.next() { if let a = rs.string(forColumnIndex: 0) { out.insert(a) } }
      rs.close()
    }
    return out
  }
}

extension CaptureStore {
  /// A Recovery plan's answers by local day: right and wrong, from its trials.
  func timelineSessionAnswers(planId: String) -> [String: (right: Int, wrong: Int)] {
    var out = [String: (right: Int, wrong: Int)]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT day, " +
        "SUM(json_extract(json, '$.is_correct') = 1), SUM(json_extract(json, '$.is_correct') = 0) " +
        "FROM events WHERE kind = 'trial' AND json_extract(json, '$.plan_id') = ? GROUP BY day",
        withArgumentsIn: [planId]) else { return }
      while rs.next() {
        out[rs.string(forColumnIndex: 0) ?? ""] = (Int(rs.int(forColumnIndex: 1)),
                                                   Int(rs.int(forColumnIndex: 2)))
      }
      rs.close()
    }
    return out
  }
}
