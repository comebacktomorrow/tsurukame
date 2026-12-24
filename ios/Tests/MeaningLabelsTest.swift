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
import XCTest

// FORK-ONLY. The device's copy of practice-sink's meaning-label rules (MeaningLabels.swift).
class MeaningLabelsTest: XCTestCase {
  func testTheCheckersToleranceAndDistance() {
    XCTAssertEqual([3, 4, 5, 6, 7, 8, 14].map { MeaningLabels.tolerance(String(repeating: "a",
                                                                               count: $0)) },
    [0, 1, 1, 2, 2, 3, 4])
    XCTAssertEqual(MeaningLabels.osa("territoru", "territory"), 1)
    XCTAssertEqual(MeaningLabels.osa("teritroy", "territory"), 2)
    XCTAssertEqual(MeaningLabels.normalize("  To Self-Lower. "), "to self lower")
  }

  func testAWordInAnotherFormIsStillAWord() {
    let words: Set<String> = ["to", "lower", "be", "cover", "use", "stop"]
    XCTAssertTrue(MeaningLabels.knownWord(words, "lowered"))
    XCTAssertTrue(MeaningLabels.knownWord(words, "used"))
    XCTAssertTrue(MeaningLabels.knownWord(words, "stopped"))
    XCTAssertFalse(MeaningLabels.knownWord(words, "lowr"))
  }

  /// practice-sink's test/fixtures/meaning-labels.json: every case gives the label labels.py gives.
  func testTheSharedCases() throws {
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // ios
      .deletingLastPathComponent() // the repository
      .deletingLastPathComponent() // ~/Development/Japanese Projects/Japanese Apps/tsurukame
      .deletingLastPathComponent() // ~/Development/Japanese Projects/Japanese Apps
      .appendingPathComponent("practice-sink/test/fixtures/meaning-labels.json")
    guard let data = try? Data(contentsOf: url) else {
      throw XCTSkip("practice-sink is not checked out beside this repository")
    }
    let fixture = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    XCTAssertEqual(fixture["version"] as? String, MeaningLabels.version,
                   "the sink's rules moved on: port the change, then regenerate nothing here")
    let t = try XCTUnwrap(fixture["terrain"] as? [String: Any])

    var meanings = [Int64: [(meaning: String, normalized: String)]]()
    for (key, value) in try XCTUnwrap(t["meanings"] as? [String: [[String]]]) {
      meanings[Int64(key)!] = value.map { ($0[0], $0[1]) }
    }
    var characters = [Int64: String]()
    for (key, value) in try XCTUnwrap(t["characters"] as? [String: String]) {
      characters[Int64(key)!] = value
    }
    var vectors = [String: [Float]]()
    for (key, value) in try XCTUnwrap(t["vectors"] as? [String: [Double]]) {
      vectors[key] = value.map { Float($0) }
    }
    var related = [MeaningLabels.Terrain.Pair: Int]()
    for row in try XCTUnwrap(t["related"] as? [[Int64]]) {
      related[MeaningLabels.Terrain.Pair(row[0], row[1])] = Int(row[2])
    }
    var partners = [Int64: Set<Int64>]()
    for row in try XCTUnwrap(t["partners"] as? [[Int64]]) {
      partners[row[0], default: []].insert(row[1])
      partners[row[1], default: []].insert(row[0])
    }
    var valency = [Int64: [String]]()
    for (key, value) in try XCTUnwrap(t["valency"] as? [String: [String]]) {
      valency[Int64(key)!] = value
    }
    XCTAssertEqual(t["relation_order"] as? [String], MeaningLabels.relationOrder)
    let terrain = MeaningLabels.Terrain(meanings: meanings, characters: characters,
                                        vectors: InMemoryMeaningVectors(vectors), related: related,
                                        partners: partners, valency: valency)

    let cases = try XCTUnwrap(fixture["cases"] as? [[String: Any]])
    XCTAssertGreaterThan(cases.count, 10)
    for c in cases {
      let why = c["why"] as? String ?? "?"
      let model = (c["model"] as? [String: [Double]] ?? [:]).mapValues { $0.map { Float($0) } }
      let got = try MeaningLabels.label(terrain, subject: XCTUnwrap(c["subject"] as? Int64),
                                        typed: XCTUnwrap(c["typed"] as? String),
                                        learnt: Set(XCTUnwrap(c["learnt"] as? [Int64])),
                                        embed: { text in
                                          if model[text] ==
                                            nil {
                                            XCTFail("\(why): the model was asked about \(text)")
                                          }
                                          return model[text]
                                        })
      guard let want = c["expected"] as? [String: Any] else {
        XCTAssertEqual(got, .nothing, why)
        continue
      }
      guard case let .label(label) = got else {
        XCTFail("\(why): got \(got)")
        continue
      }
      XCTAssertEqual(label.text, want["text"] as? String, why)
      XCTAssertEqual(label.labelClass, want["class"] as? String, why)
      XCTAssertEqual(label.subject, want["subject"] as? Int64, why)
      XCTAssertEqual(label.snapped, want["snapped"] as? String, why)
      XCTAssertEqual(label.exact, want["exact"] as? Bool ?? false, why)
      XCTAssertEqual(label.typo, want["typo"] as? Bool ?? false, why)
      XCTAssertEqual(label.flip, want["flip"] as? String, why)
      if let margin = want["margin"] as? Double {
        XCTAssertEqual(try Double(XCTUnwrap(label.margin, why)), margin, accuracy: 0.0002, why)
      } else {
        XCTAssertNil(label.margin, why)
      }
    }
  }

  func testWithNoModelAnAnswerThatNeedsOneWaits() {
    let vectors = InMemoryMeaningVectors(["region": [1, 0], "crime": [0, 1]])
    let terrain = MeaningLabels
      .Terrain(meanings: [1: [("Region", "region")], 2: [("Crime", "crime")]],
               characters: [1: "域", 2: "犯"], vectors: vectors,
               related: [:], partners: [:], valency: [:])
    XCTAssertEqual(MeaningLabels.label(terrain, subject: 1, typed: "border zone", learnt: [2],
                                       embed: { _ in nil }), .needsModel)
    if case let .label(l) = MeaningLabels.label(terrain, subject: 1, typed: "Crime", learnt: [2],
                                                embed: { _ in nil }) {
      XCTAssertEqual(l.text, "Same English as 犯")
    } else {
      XCTFail("an exact match needs no model")
    }
  }

  // MARK: - The meaning bundle (practice-sink src/meaningbundle.js)

  /// A bundle laid out as the sink writes it, for a small terrain: 域 Region, 領 Territory,
  /// 犯 Crime, 下げる/下がる a transitivity pair.
  private func writeBundle(format: String = "meaning_bundle_v1",
                           labelVersion: String = MeaningLabels.version) throws -> URL {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("meaning-bundle-\(UUID().uuidString).sqlite")
    let db = FMDatabase(url: url)
    XCTAssertTrue(db.open())
    defer { db.close() }
    let texts = ["crime", "region", "territory", "to go down", "to lower"]
    let dims = 4
    for sql in ["CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL)",
                "CREATE TABLE subject (id INTEGER PRIMARY KEY, characters TEXT)",
                "CREATE TABLE meaning (subject INTEGER, position INTEGER, meaning TEXT, normalized TEXT)",
                "CREATE TABLE text (row INTEGER PRIMARY KEY, text TEXT NOT NULL UNIQUE)",
                "CREATE TABLE matrix (id INTEGER PRIMARY KEY, data BLOB NOT NULL)",
                "CREATE TABLE related (a INTEGER, b INTEGER, rank INTEGER, PRIMARY KEY (a, b))",
                "CREATE TABLE partner (a INTEGER, b INTEGER, PRIMARY KEY (a, b))",
                "CREATE TABLE valency (subject INTEGER PRIMARY KEY, valency TEXT)"] {
      XCTAssertTrue(db.executeUpdate(sql, withArgumentsIn: []))
    }
    for (k, v) in ["format": format, "terrain": "v1-test", "label_version": labelVersion,
                   "model": "m", "dims": "\(dims)", "count": "\(texts.count)",
                   "dtype": "float16le"] {
      db.executeUpdate("INSERT INTO meta VALUES (?, ?)", withArgumentsIn: [k, v])
    }
    for (id, c) in [(21510, "域"), (21490, "領"), (21390, "犯"), (21800, "下げる"), (21790, "下がる")] {
      db.executeUpdate("INSERT INTO subject VALUES (?, ?)", withArgumentsIn: [id, c])
    }
    for (s, p, m, n) in [(21510, 0, "Region", "region"), (21490, 0, "Territory", "territory"),
                         (21390, 0, "Crime", "crime"), (21800, 0, "To Lower", "to lower"),
                         (21790, 0, "To Go Down", "to go down")] as [(Int, Int, String,
                                                                      String)] {
      db.executeUpdate("INSERT INTO meaning VALUES (?, ?, ?, ?)", withArgumentsIn: [s, p, m, n])
    }
    // Each English its own direction, except "to go down" close to "to lower".
    let rows: [[Float]] = [[0, 0, 1, 0], [1, 0, 0, 0], [0, 1, 0, 0], [0, 0, 0.6, 0.8], [0, 0, 0, 1]]
    var data = Data()
    for row in rows {
      for x in row {
        withUnsafeBytes(of: Float16(x).bitPattern.littleEndian) { data.append(contentsOf: $0) }
      }
    }
    for (i, t) in texts.enumerated() { db.executeUpdate("INSERT INTO text VALUES (?, ?)",
                                                        withArgumentsIn: [i, t]) }
    db.executeUpdate("INSERT INTO matrix VALUES (1, ?)", withArgumentsIn: [data])
    db.executeUpdate("INSERT INTO related VALUES (21490, 21510, 2)", withArgumentsIn: [])
    db.executeUpdate("INSERT INTO partner VALUES (21790, 21800)", withArgumentsIn: [])
    db.executeUpdate("INSERT INTO valency VALUES (21800, '[\"transitive\"]')", withArgumentsIn: [])
    db.executeUpdate("INSERT INTO valency VALUES (21790, '[\"intransitive\"]')",
                     withArgumentsIn: [])
    return url
  }

  func testABundleLoadsAndTheRulesReadIt() throws {
    let url = try writeBundle()
    let loaded = try XCTUnwrap(MeaningBundle.load(from: url))
    XCTAssertEqual(loaded.info,
                   MeaningBundle.Info(terrain: "v1-test", labelVersion: MeaningLabels.version))
    let t = loaded.terrain
    XCTAssertEqual(t.vectors.texts.count, 5)
    XCTAssertEqual(t.vectors.vector("to go down"), [0, 0, 0.6, 0.8].map { Float(Float16($0)) })
    XCTAssertEqual(t.closeness(21510, 21490), 2)
    XCTAssertEqual(t.closeness(21510, 21390), MeaningLabels.relationOrder.count)
    // A likely typo snaps, with no model.
    guard case let .label(snapped) = MeaningLabels.label(t, subject: 21510, typed: "territoru",
                                                         learnt: [21490, 21390],
                                                         embed: { _ in nil })
    else { return XCTFail("territoru should snap") }
    XCTAssertEqual(snapped.text, "Same English as 領")
    XCTAssertEqual(snapped.snapped, "territory")
    // The partner's exact English is the other direction, with its valency.
    guard case let .label(other) = MeaningLabels.label(t, subject: 21800, typed: "to go down",
                                                       learnt: [21790], embed: { _ in nil })
    else { return XCTFail("the partner's English") }
    XCTAssertEqual(other.text, "Other direction: 下がる (intransitive)")
  }

  func testABundleForOtherRulesOrAnotherFormatIsNotRead() throws {
    XCTAssertNil(try MeaningBundle.load(from: writeBundle(labelVersion: "meaning_labels_v4")))
    XCTAssertNil(try MeaningBundle.load(from: writeBundle(format: "meaning_bundle_v0")))
    XCTAssertNil(MeaningBundle.load(from: FileManager.default.temporaryDirectory
        .appendingPathComponent("no-such-bundle.sqlite")))
  }

  func testADownloadIsCheckedBeforeItReplacesTheBundle() throws {
    let target = FileManager.default.temporaryDirectory
      .appendingPathComponent("saved-\(UUID().uuidString)/meaning-bundle.sqlite")
    XCTAssertThrowsError(try MeaningBundle.save(download: writeBundle(format: "nope"), to: target))
    XCTAssertFalse(FileManager.default.fileExists(atPath: target.path))
    try MeaningBundle.save(download: writeBundle(), to: target)
    XCTAssertNotNil(MeaningBundle.load(from: target))
  }
}
