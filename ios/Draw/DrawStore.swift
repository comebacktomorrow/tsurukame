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

// FORK-ONLY. Every drawing made on the drawing screen, kept on this phone only, to tune the judge
// by. A database of its own, not the capture log: that one is sent to the sink, and drawings say
// nothing about reviews. Nothing reads it but the export (Capture > Development > Export drawings),
// so nothing here can reach the SRS, health, leeches, History or practice. In Application Support,
// so the phone's backup has it.
final class DrawStore {
  /// A point: x and y in points from the square's top left, and milliseconds from the first touch.
  typealias Point = [Double]

  struct Stroke: Codable, Equatable {
    /// `finger` or `pencil`.
    var touch: String
    var points: [Point]
  }

  struct Record: Codable, Equatable {
    var format = "drawing_v1"
    var id: String
    var at: String
    var day: String
    var subjectId: Int64
    var char: String
    /// Shared by the drawings of one time through the screen; `partner` is the pair's other kanji.
    var pairId: String
    var partnerId: Int64
    var partner: String
    /// `copy` or `memory`.
    var step: String
    var prompt: String
    var strokes: [Stroke]
    /// The square's side, in points and millimetres.
    var cellPoints: Double
    var cellMm: Double
    var judgeVersion: Int?
    /// The commit of Sumi the judge was taken from.
    var judgeSource: String?
    var tuning: [String: [String: Double]]
    var verdict: DrawVerdict
    var result: DrawJudge.Result?
    var gaveUp: Bool
    var undos: Int
    var clears: Int
    var judgeWrong: Bool
  }

  static let shared: DrawStore? = {
    guard let support = FileManager.default.urls(for: .applicationSupportDirectory,
                                                 in: .userDomainMask).first else { return nil }
    return DrawStore(url: support.appendingPathComponent("draw/drawings.sqlite"))
  }()

  private let db: FMDatabaseQueue

  init?(url: URL) {
    try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(),
                                             withIntermediateDirectories: true)
    guard let db = FMDatabaseQueue(url: url) else { return nil }
    var ok = false
    db.inDatabase {
      ok = $0.executeStatements("""
      CREATE TABLE IF NOT EXISTS drawings (
        id TEXT PRIMARY KEY,
        ts REAL NOT NULL,
        json TEXT NOT NULL
      );
      """)
    }
    guard ok else { return nil }
    self.db = db
  }

  private static let encoder: JSONEncoder = {
    let encoder = JSONEncoder()
    encoder.keyEncodingStrategy = .convertToSnakeCase
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    return encoder
  }()

  /// Writes a drawing, or writes it again with a change (the "judge got this wrong" switch).
  @discardableResult
  func save(_ record: Record, now: Date = Date()) -> Bool {
    guard let json = (try? Self.encoder.encode(record)).flatMap({ String(data: $0,
                                                                         encoding: .utf8) })
    else { return false }
    var ok = false
    db.inDatabase {
      ok = $0.executeUpdate("INSERT INTO drawings (id, ts, json) VALUES (?, ?, ?) " +
        "ON CONFLICT (id) DO UPDATE SET json = excluded.json",
        withArgumentsIn: [record.id, now.timeIntervalSince1970, json])
      if !ok { NSLog("Draw: cannot save a drawing: \($0.lastErrorMessage())") }
    }
    return ok
  }

  /// Every drawing as a line of JSON, oldest first.
  func lines() -> [String] {
    var out = [String]()
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT json FROM drawings ORDER BY ts, rowid",
                                     withArgumentsIn: []) else { return }
      while rs.next() { out.append(rs.string(forColumnIndex: 0) ?? "") }
      rs.close()
    }
    return out
  }

  var count: Int {
    var out = 0
    db.inDatabase { db in
      guard let rs = db.executeQuery("SELECT COUNT(*) FROM drawings", withArgumentsIn: [])
      else { return }
      if rs.next() { out = Int(rs.int(forColumnIndex: 0)) }
      rs.close()
    }
    return out
  }

  func writeEverything(to url: URL) throws {
    try (lines().joined(separator: "\n") + "\n").write(to: url, atomically: true, encoding: .utf8)
  }
}
