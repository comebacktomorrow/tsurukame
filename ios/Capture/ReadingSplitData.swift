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

// FORK-ONLY. What the reading split (ReadingSplit.swift) looks up, from the meaning bundle's
// `split_*` tables (practice-sink src/splitbundle.js, which says what each holds). Each answer is
// kept: the file never changes under a reader. Not thread safe: one queue uses one of these.
final class ReadingSplitData {
  /// The bundle's `split_data` this build reads.
  static let format = "split_data_v1"

  private let db: FMDatabase
  private var subjects = [Int64: ReadingSplit.Subject?]()
  private var readingsOf = [Int64: [ReadingSplit.Reading]]()
  private var segmentsOf = [String: [ReadingSplit.Segment]]()
  private var usesOf = [Int64: [ReadingSplit.Use]]()
  private var kanjiOf = [Int64: [Int64]]()
  private var linkedTo = [String: [Int64]]()

  /// Over an open database, which this closes when it goes. Nil when the database holds no split
  /// data, or another version's.
  init?(db: FMDatabase) {
    self.db = db
    let stored = Self.rows(db, "SELECT value FROM meta WHERE key = 'split_data'", []) {
      $0.string(forColumnIndex: 0)
    }.first
    guard stored == Self.format else {
      db.close()
      return nil
    }
  }

  deinit { db.close() }

  /// Over the saved meaning bundle (or the one at `url`), read-only. Nil when there is none, or it
  /// holds no split data.
  static func saved(url: URL? = MeaningBundle.fileURL) -> ReadingSplitData? {
    guard let url = url, FileManager.default.fileExists(atPath: url.path) else { return nil }
    let db = FMDatabase(url: url)
    guard db.open(withFlags: 0x0000_0001) else { return nil } // SQLITE_OPEN_READONLY
    return ReadingSplitData(db: db)
  }

  private static func rows<T>(_ db: FMDatabase, _ sql: String, _ args: [Any],
                              _ make: (FMResultSet) -> T?) -> [T] {
    guard let rs = db.executeQuery(sql, withArgumentsIn: args) else { return [] }
    defer { rs.close() }
    var out = [T]()
    while rs.next() { if let v = make(rs) { out.append(v) } }
    return out
  }

  private func ids(_ sql: String, _ args: [Any]) -> [Int64] {
    Self.rows(db, sql, args) { $0.longLongInt(forColumnIndex: 0) }
  }

  func subject(_ id: Int64) -> ReadingSplit.Subject? {
    if let hit = subjects[id] { return hit }
    let s = Self.rows(db, "SELECT type, level, characters FROM split_subject WHERE id = ?", [id]) {
      ReadingSplit.Subject(id: id, type: $0.string(forColumnIndex: 0) ?? "",
                           level: Int($0.int(forColumnIndex: 1)),
                           characters: $0.string(forColumnIndex: 2))
    }.first
    subjects[id] = .some(s)
    return s
  }

  func readings(_ id: Int64) -> [ReadingSplit.Reading] {
    if let hit = readingsOf[id] { return hit }
    let out = Self.rows(db, "SELECT position, reading, hiragana, is_primary, reading_type, " +
      "accepted FROM split_reading WHERE subject = ? ORDER BY position", [id]) {
        ReadingSplit.Reading(position: Int($0.int(forColumnIndex: 0)),
                             reading: $0.string(forColumnIndex: 1) ?? "",
                             hiragana: $0.string(forColumnIndex: 2) ?? "",
                             isPrimary: $0.int(forColumnIndex: 3) == 1,
                             type: $0.string(forColumnIndex: 4),
                             accepted: $0.int(forColumnIndex: 5) == 1)
      }
    readingsOf[id] = out
    return out
  }

  /// The items that accept `kana` as a reading.
  func accepting(_ kana: String) -> [Int64] {
    ids("SELECT DISTINCT subject FROM split_reading WHERE hiragana = ? AND accepted = 1 " +
      "ORDER BY subject", [kana])
  }

  /// A word reading's segments; none when it is unaligned.
  func segments(_ word: Int64, _ reading: String) -> [ReadingSplit.Segment] {
    let key = "\(word)|\(reading)"
    if let hit = segmentsOf[key] { return hit }
    let out = Self.rows(db, "SELECT position, characters, kana, kind, kanji, base_reading, " +
      "reading_type, changes FROM split_segment WHERE subject = ? AND reading = ? " +
      "ORDER BY position", [word, reading]) { r in
        ReadingSplit.Segment(position: Int(r.int(forColumnIndex: 0)),
                             characters: r.string(forColumnIndex: 1) ?? "",
                             kana: r.string(forColumnIndex: 2) ?? "",
                             kind: r.string(forColumnIndex: 3) ?? "",
                             kanji: r.columnIndexIsNull(4) ? nil : r.longLongInt(forColumnIndex: 4),
                             base: r.string(forColumnIndex: 5),
                             readingType: r.string(forColumnIndex: 6),
                             changes: r.string(forColumnIndex: 7).flatMap {
                               try? JSONDecoder().decode([String].self, from: Data($0.utf8))
                             })
      }
    segmentsOf[key] = out
    return out
  }

  /// Every word's segment of kanji `k`.
  func uses(_ k: Int64) -> [ReadingSplit.Use] {
    if let hit = usesOf[k] { return hit }
    let found = Self.rows(db, "SELECT subject, reading, position, kana, base_reading, " +
      "reading_type FROM split_segment WHERE kanji = ? AND kind = 'kanji' " +
      "ORDER BY subject, reading, position", [k]) { r in
        (word: r.longLongInt(forColumnIndex: 0), reading: r.string(forColumnIndex: 1) ?? "",
         position: Int(r.int(forColumnIndex: 2)), kana: r.string(forColumnIndex: 3) ?? "",
         base: r.string(forColumnIndex: 4), type: r.string(forColumnIndex: 5))
      }
    let out = found.map {
      ReadingSplit.Use(word: $0.word, position: $0.position, kana: $0.kana, base: $0.base,
                       readingType: $0.type, all: segments($0.word, $0.reading))
    }
    usesOf[k] = out
    return out
  }

  /// The kanji an item is written with: itself for a kanji, a word's own kanji in order.
  func kanji(of id: Int64) -> [Int64] {
    if subject(id)?.type == "kanji" { return [id] }
    if let hit = kanjiOf[id] { return hit }
    let out = ids("SELECT kanji FROM split_kanji WHERE word = ? ORDER BY ord", [id])
    kanjiOf[id] = out
    return out
  }

  func kanji(written characters: String) -> Int64? {
    ids("SELECT id FROM split_subject WHERE type = 'kanji' AND characters = ?", [characters]).first
  }

  /// The items a kind of link joins to `id`, in id order.
  func linked(_ link: ReadingSplit.Link, _ id: Int64) -> [Int64] {
    let key = "\(link.rawValue)|\(id)"
    if let hit = linkedTo[key] { return hit }
    let k = link.rawValue
    let out = ids("SELECT b AS other FROM split_link WHERE kind = ? AND a = ? UNION " +
      "SELECT a FROM split_link WHERE kind = ? AND b = ? ORDER BY other", [k, id, k, id])
    linkedTo[key] = out
    return out
  }

  func has(_ link: ReadingSplit.Link, _ a: Int64, _ b: Int64) -> Bool {
    linked(link, a).contains(b)
  }
}
