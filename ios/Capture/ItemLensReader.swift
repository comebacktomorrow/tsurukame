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
import SQLite3
import WaniKaniAPI

// FORK-ONLY. Where the lens's links come from: one reader, whichever data the phone has
// (docs/ITEM-HISTORY.md, step 4).
//
//   1. Now: WaniKani's own data and the meaning bundle. From WaniKani, exactly as the terrain
//      builds them: its look-alikes (visually_similar), an item's parts and what it is part of
//      (has_component), kanji sharing a radical (shared_component), words sharing a kanji
//      (shared_kanji), and items with the same characters (twin). From the bundle: its one,
//      strongest link for each pair, which adds close meanings and the terrain's shape links where
//      they are the strongest.
//   2. The meaning bundle's link table, when it has one: every link of every kind.
//   3. The sink itself.
//
// A kind the reader can't fill at all is not available, and the lens says so rather than showing
// 0. Sounds alike (shared readings, readings a kana apart, sound parts) needs the terrain.
protocol ItemLensSource {
  /// "WaniKani and the meaning bundle", "the terrain".
  var name: String { get }
  /// The kinds it can fill at all.
  var available: Set<String> { get }
  /// The kinds it fills only in part: the lens notes it under them.
  var partial: Set<String> { get }
  /// Each item linked to `id`, with the relation types between them.
  func neighbours(of id: Int64) -> [Int64: Set<String>]
}

struct WaniKaniLensSource: ItemLensSource {
  let name = "WaniKani and the meaning bundle"
  let available: Set<String> = ["look", "parts", "meaning", "words", "twin"]
  let partial: Set<String> = ["look", "meaning", "words"]

  private let subjects: [Int64: TKMSubject]
  /// Items that list each item as a look-alike, the reverse of WaniKani's lists.
  private let similarTo: [Int64: Set<Int64>]
  /// Items by their characters, for twins.
  private let byCharacters: [String: [Int64]]
  /// Each pair's strongest link in the meaning bundle, read for one item at a time.
  private let bundle: (Int64) -> [Int64: String]

  init(subjects all: [TKMSubject], bundle: @escaping (Int64) -> [Int64: String]) {
    var subjects = [Int64: TKMSubject](), similarTo = [Int64: Set<Int64>]()
    var byCharacters = [String: [Int64]]()
    for s in all {
      subjects[s.id] = s
      for o in s.kanji.visuallySimilarKanjiIds { similarTo[o, default: []].insert(s.id) }
      if !s.japanese.isEmpty { byCharacters[s.japanese, default: []].append(s.id) }
    }
    self.subjects = subjects
    self.similarTo = similarTo
    self.byCharacters = byCharacters
    self.bundle = bundle
  }

  /// The kanji written with these characters: what a radical stands for (LensVia).
  func kanji(named characters: String) -> [Int64] {
    (byCharacters[characters] ?? []).filter { subjects[$0]?.subjectType == .kanji }
  }

  /// The bundle's types the lens takes: none of a kind this reader marks unavailable.
  private static let bundleTypes = Set(MeaningLabels.relationOrder)
    .subtracting(["shared_reading", "phonetic_series", "sounds_alike"])

  func neighbours(of id: Int64) -> [Int64: Set<String>] {
    guard let s = subjects[id] else { return [:] }
    var out = [Int64: Set<String>]()
    func add(_ o: Int64, _ type: String) {
      if o != id, subjects[o] != nil { out[o, default: []].insert(type) }
    }
    for o in s.componentSubjectIds { add(o, "has_component") }
    for o in s.amalgamationSubjectIds { add(o, "has_component") }
    if s.subjectType == .kanji {
      for o in s.kanji.visuallySimilarKanjiIds { add(o, "visually_similar") }
      for o in similarTo[id] ?? [] { add(o, "visually_similar") }
      for r in s.componentSubjectIds {
        guard let radical = subjects[r], radical.subjectType == .radical else { continue }
        for o in radical.amalgamationSubjectIds where subjects[o]?.subjectType == .kanji {
          add(o, "shared_component")
        }
      }
    }
    if s.subjectType == .vocabulary {
      for k in s.componentSubjectIds {
        guard let kanji = subjects[k], kanji.subjectType == .kanji else { continue }
        for o in kanji.amalgamationSubjectIds {
          if subjects[o]?.subjectType == .vocabulary {
            add(o, "shared_kanji")
          }
        }
      }
    }
    if !s.japanese.isEmpty { for o in byCharacters[s.japanese] ?? [] { add(o, "twin") } }
    for (o, type) in bundle(id) where Self.bundleTypes.contains(type) { add(o, type) }
    return out
  }
}

/// The terrain's own links, from the meaning bundle's `link_types` table (practice-sink
/// src/meaningbundle.js, links_version link_types_v1): every relation type between every pair,
/// so the lens's kinds and strengths are the sink's exactly, sounds alike included. Used whenever
/// the phone's bundle has the table; an older bundle without it falls back to WaniKaniLensSource.
struct BundleLensSource: ItemLensSource {
  let name = "the terrain's links, in the meaning bundle"
  let available: Set<String> = ["look", "parts", "sound", "meaning", "words", "twin"]
  let partial: Set<String> = []
  let links: (Int64) -> [Int64: Set<String>]

  func neighbours(of id: Int64) -> [Int64: Set<String>] { links(id) }
}

extension MeaningBundle {
  /// Every pair with `id` in the bundle's `link_types` table and its relation types, decoded by
  /// the bit order in meta `link_types`; nil when the bundle has no such table. For the lens, and
  /// Mixed up with's line about it, alone: the meaning labels read `related` (MeaningBundle.load),
  /// never this.
  static func linkTypes(of id: Int64, url: URL? = fileURL) -> [Int64: Set<String>]? {
    guard let url = url, FileManager.default.fileExists(atPath: url.path) else { return nil }
    let db = FMDatabase(url: url)
    guard db.open(withFlags: 0x0000_0001) else { return nil }
    defer { db.close() }
    var orderText: String?
    if let rows = db.executeQuery("SELECT value FROM meta WHERE key = 'link_types'",
                                  withArgumentsIn: []) {
      if rows.next() { orderText = rows.string(forColumnIndex: 0) }
      rows.close()
    }
    guard let order = orderText
      .flatMap({ try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String] }),
      db.tableExists("link_types") else { return nil }
    var out = [Int64: Set<String>]()
    if let rows = db.executeQuery("SELECT a, b, mask FROM link_types WHERE a = ? OR b = ?",
                                  withArgumentsIn: [id, id]) {
      while rows.next() {
        let a = rows.longLongInt(forColumnIndex: 0), b = rows.longLongInt(forColumnIndex: 1)
        out[a == id ? b : a] = decode(rows.longLongInt(forColumnIndex: 2), order)
      }
      rows.close()
    }
    return out
  }

  /// Whether the bundle has the lens's link table.
  static func hasLinkTypes(url: URL? = fileURL) -> Bool { linkTypes(of: -1, url: url) != nil }

  /// The types a mask names, bit i being `order[i]`.
  static func decode(_ mask: Int64, _ order: [String]) -> Set<String> {
    Set(order.indices.filter { (mask >> Int64($0)) & 1 == 1 }.map { order[$0] })
  }

  /// Every pair with `id` in the bundle's `related` table, and its strongest link by name. Empty
  /// with no bundle.
  static func strongestRelations(of id: Int64) -> [Int64: String] {
    guard let url = fileURL, FileManager.default.fileExists(atPath: url.path) else { return [:] }
    let db = FMDatabase(url: url)
    guard db.open(withFlags: 0x0000_0001) else { return [:] }
    defer { db.close() }
    var out = [Int64: String]()
    if let rows = db.executeQuery("SELECT a, b, rank FROM related WHERE a = ? OR b = ?",
                                  withArgumentsIn: [id, id]) {
      while rows.next() {
        let a = rows.longLongInt(forColumnIndex: 0), b = rows.longLongInt(forColumnIndex: 1)
        let r = Int(rows.int(forColumnIndex: 2))
        if MeaningLabels.relationOrder.indices.contains(r) {
          out[a == id ? b : a] = MeaningLabels.relationOrder[r]
        }
      }
      rows.close()
    }
    return out
  }
}

// MARK: - What LensVia's rules read

/// The bundle's links and meaning vectors for a few pairs at a time, held open while one page's
/// mix-ups are worked out. It reads only the rows it is asked for: never the whole matrix, which
/// the labels load. For the lens and Mixed up with alone.
final class LensViaBundle {
  private let db: FMDatabase
  private let linkOrder: [String]?
  private let dims: Int?
  private var blob: OpaquePointer?
  private var vectors = [Int64: [[Float]]]()

  /// Nil with no bundle, or one that can't be read.
  init?(url: URL? = MeaningBundle.fileURL) {
    guard let url = url, FileManager.default.fileExists(atPath: url.path) else { return nil }
    let db = FMDatabase(url: url)
    self.db = db
    guard db.open(withFlags: 0x0000_0001) else { return nil }
    var meta = [String: String]()
    if let rows = db.executeQuery("SELECT key, value FROM meta", withArgumentsIn: []) {
      while rows.next() {
        if let k = rows.string(forColumnIndex: 0) { meta[k] = rows.string(forColumnIndex: 1) }
      }
      rows.close()
    }
    let order = meta["link_types"]
      .flatMap { try? JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String] }
    linkOrder = db.tableExists("link_types") ? order : nil
    let whole = ["meaning", "text", "matrix"].allSatisfy { db.tableExists($0) }
    dims = whole && meta["dtype"] == "float16le" ? meta["dims"].flatMap(Int.init) : nil
  }

  deinit {
    if let blob = blob { sqlite3_blob_close(blob) }
    db.close()
  }

  /// The relation types between two items; nil when the bundle has no link table.
  var links: ((Int64, Int64) -> Set<String>)? {
    guard let order = linkOrder else { return nil }
    return { [self] a, b in
      guard let rows = db.executeQuery("SELECT mask FROM link_types WHERE a = ? AND b = ?",
                                       withArgumentsIn: [min(a, b), max(a, b)]) else { return [] }
      defer { rows.close() }
      return rows.next() ? MeaningBundle.decode(rows.longLongInt(forColumnIndex: 0), order) : []
    }
  }

  /// The best cosine between two items' accepted meanings; nil when the bundle has no vectors.
  var closeness: ((Int64, Int64) -> Float?)? {
    guard let dims = dims, dims > 0 else { return nil }
    return { [self] a, b in
      let va = meaningVectors(a, dims), vb = meaningVectors(b, dims)
      return va.flatMap { x in vb.map { y in zip(x, y).reduce(Float(0)) { $0 + $1.0 * $1.1 } } }
        .max()
    }
  }

  private func meaningVectors(_ id: Int64, _ dims: Int) -> [[Float]] {
    if let v = vectors[id] { return v }
    var texts = [Int]()
    if let rows = db.executeQuery("SELECT DISTINCT t.row FROM meaning m JOIN text t " +
      "ON t.text = m.normalized WHERE m.subject = ? ORDER BY t.row", withArgumentsIn: [id]) {
      while rows.next() { texts.append(Int(rows.int(forColumnIndex: 0))) }
      rows.close()
    }
    if blob == nil, !texts.isEmpty {
      let handle = OpaquePointer(db.sqliteHandle)
      if sqlite3_blob_open(handle, "main", "matrix", "data", 1, 0, &blob) != SQLITE_OK {
        if let b = blob { sqlite3_blob_close(b) }
        blob = nil
      }
    }
    let size = dims * 2
    let out = texts.compactMap { row -> [Float]? in
      guard let blob = blob, (row + 1) * size <= Int(sqlite3_blob_bytes(blob)) else { return nil }
      var data = Data(count: size)
      let ok = data.withUnsafeMutableBytes {
        sqlite3_blob_read(blob, $0.baseAddress, Int32(size), Int32(row * size)) == SQLITE_OK
      }
      return ok ? MeaningBundle.halfToFloat(data, count: dims) : nil
    }
    vectors[id] = out
    return out
  }
}

extension LensVia.Item {
  /// `lookup` gives a word's parts, for which of them are kanji.
  init(_ s: TKMSubject, lookup: (Int64) -> TKMSubject?) {
    let isKanji = s.subjectType == .kanji
    let parts = s.subjectType == .vocabulary
      ? s.componentSubjectIds.filter { lookup($0)?.subjectType == .kanji } : []
    // A kanji is marked right for its primary readings alone, a word for any.
    let readings = isKanji ? s.primaryReadings : s.readings
    self.init(id: s.id,
              type: isKanji ? .kanji : s.subjectType == .radical ? .radical : .word,
              characters: s.japanese, kanji: Set(parts),
              words: isKanji ? Set(s.amalgamationSubjectIds) : [],
              readings: readings.map { ItemTimeline.readingKey($0.reading) })
  }
}

extension LensVia.Source {
  /// The rules' data on the phone: its subjects, and the bundle's links and vectors where it has
  /// them.
  init(lookup: @escaping (Int64) -> TKMSubject?, kanjiNamed: @escaping (String) -> [Int64],
       bundle: LensViaBundle?) {
    var subjects = [Int64: TKMSubject?](), items = [Int64: LensVia.Item]()
    let subject = { (id: Int64) -> TKMSubject? in
      if let s = subjects[id] { return s }
      let s = lookup(id)
      subjects[id] = .some(s)
      return s
    }
    self.init(item: { id in
      if let i = items[id] { return i }
      guard let s = subject(id) else { return nil }
      let item = LensVia.Item(s, lookup: subject)
      items[id] = item
      return item
    }, kanjiNamed: kanjiNamed, links: bundle?.links, closeness: bundle?.closeness)
  }
}

extension ItemLens {
  /// The lens's input for `subject`: its neighbours from `source`, and every item the lens might
  /// draw, from the phone's subjects and assignments.
  static func input(subject: TKMSubject, source: ItemLensSource, mixups: ItemTimeline.Mixups,
                    lookup: (Int64) -> TKMSubject?,
                    assignment: (Int64) -> TKMAssignment?) -> Input {
    let id = subject.id
    let neighbours = source.neighbours(of: id)
    let list = ItemMistakes.confusions(mixups, id: id).map {
      Confusion(subject: $0.subject, target: $0.target, axis: $0.axis, day: $0.day,
                encounter: $0.encounter, provenance: $0.provenance)
    }
    var items = [Int64: Item]()
    for o in Set(neighbours.keys).union(list.flatMap { [$0.subject, $0.target] }).union([id]) {
      guard let s = lookup(o) else { continue }
      let a = assignment(o)
      items[o] = Item(characters: s.japanese.isEmpty ? (s.meanings.first?.meaning ?? "?") :
        s.japanese, isWord: s.subjectType == .vocabulary,
        level: Int(s.level), learnt: a?.hasStartedAt == true,
        stage: Int(a?.srsStageNumber ?? 0))
    }
    return Input(centre: id, items: items, neighbours: neighbours, list: list, close: true)
  }
}

extension WaniKaniLensSource {
  /// Built from every subject, which takes a moment: kept for ten minutes, as the timeline's index.
  private static var cached: (at: Date, source: WaniKaniLensSource)?

  static func fresh(now: Date = Date()) -> WaniKaniLensSource? {
    guard let c = cached, abs(now.timeIntervalSince(c.at)) < 600 else { return nil }
    return c.source
  }

  static func keep(_ source: WaniKaniLensSource, now: Date = Date()) { cached = (now, source) }
}
