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

// FORK-ONLY. The lens held to the sink's vectors, every case. Fixtures/item-lens.json is a
// byte-identical copy of practice-sink's test/fixtures/item-lens.json, which test/lens.test.js
// runs. Every item in it is made up; real ones run too where the private folder has them.
class ItemLensTest: XCTestCase {
  private static let sinkSHA256 = "ded4b525c0c7501373ffdf56143542f5e29c9ac39e67f8d69e7b3e73549759c7"

  struct Vectors: Decodable {
    struct Subject: Decodable {
      var id: Int64
      var c: String
      var t: String
      var l: Int
      var st: Int?
      var learnt: Bool?
    }

    struct Conf: Decodable {
      var at: String
      var enc: String?
      var day: String
      var s: Int64
      var ax: String
      var tgt: Int64
      var prov: String?
    }

    struct Sector: Decodable {
      var key: String
      var n: Int
      var drawn: Int
      var mode: String
      var total: Int?
    }

    struct Node: Decodable {
      var id: Int64
      var x: Double
      var y: Double
      var shape: String
      var sector: String
      var ring: Int
      var w: Double
      var h: Double
      var text: String
      var font: Double
    }

    struct More: Decodable {
      var sector: String
      var ring: Int
      var n: Int
      var x: Double
      var y: Double
    }

    struct Silent: Decodable {
      var n: Int
      var y: Double
    }

    struct Arrow: Decodable {
      var other: Int64
      var dir: String
      var ax: String
      var enc: Int
      var acc: Bool
      var width: Double
      var mx: Double
      var my: Double
    }

    struct Counts: Decodable {
      var neighbours: Int
    }

    struct Expect: Decodable {
      var sectors: [Sector]
      var nodes: [Node]
      var more: [More]
      var guides: [Double]
      var silent: Silent?
      var arrows: [Arrow]
      var height: Double
      var counts: Counts
    }

    struct Case: Decodable {
      var name: String
      var id: Int64
      var close: Bool?
      var real: Bool?
      var subjects: [Subject]
      var relations: [String: [Int64]]
      var list: [Conf]
      var expect: Expect
    }

    var rules_version: String
    var cases: [Case]
  }

  private static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .appendingPathComponent("Fixtures")

  static func vectors() throws -> Vectors {
    try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: fixtures
        .appendingPathComponent("item-lens.json")))
  }

  static func input(_ c: Vectors.Case) -> ItemLens.Input {
    var items = [Int64: ItemLens.Item]()
    for s in c.subjects {
      items[s.id] = ItemLens.Item(characters: s.c, isWord: s.t == "vocabulary" ||
        s.t == "kana_vocabulary", level: s.l, learnt: s.learnt != false, stage: s.st ?? 0)
    }
    var neighbours = [Int64: Set<String>]()
    for (type, flat) in c.relations {
      var i = 0
      while i + 1 < flat.count {
        let a = flat[i], b = flat[i + 1]
        if a == c.id { neighbours[b, default: []].insert(type) }
        else if b == c.id { neighbours[a, default: []].insert(type) }
        i += 2
      }
    }
    let list = c.list.map {
      ItemLens.Confusion(subject: $0.s, target: $0.tgt, axis: $0.ax, day: $0.day,
                         encounter: $0.enc ?? $0.at, provenance: $0.prov ?? "")
    }
    return ItemLens.Input(centre: c.id, items: items, neighbours: neighbours, list: list,
                          close: c.close == true)
  }

  private func near(_ a: Double, _ b: Double) -> Bool { abs(a - b) < 0.01 }

  func testEveryCaseIsTheSinks() throws {
    let v = try Self.vectors()
    XCTAssertEqual(v.rules_version, ItemLens.rulesVersion)
    XCTAssertGreaterThanOrEqual(v.cases.count, 9)
    XCTAssertFalse(v.cases.contains { $0.real == true }, "no real item in the shared file")
    try check(v.cases)
  }

  /// The same with David's own items, which hold WaniKani's data: outside this repository.
  func testTheRealItemsTooWhereTheyAreKept() throws {
    let data = try PrivateFixtures.data("item-lens.json") // skips where there are none
    let v = try JSONDecoder().decode(Vectors.self, from: data)
    let real = v.cases.filter { $0.real == true }
    XCTAssertGreaterThanOrEqual(real.count, 8)
    try check(real)
  }

  private func check(_ cases: [Vectors.Case]) throws {
    for c in cases {
      let got = ItemLens.layout(Self.input(c))
      let want = c.expect
      let name = c.name
      XCTAssertEqual(got.sectors
        .map { "\($0.key) \($0.n) \($0.drawn) \($0.mode) \($0.total ?? -1)" },
        want.sectors
          .map { "\($0.key) \($0.n) \($0.drawn) \($0.mode) \($0.total ?? -1)" },
        name)
      XCTAssertEqual(got.nodes.count, want.nodes.count, "\(name): nodes")
      for (g, w) in zip(got.nodes, want.nodes) {
        let at = "\(name) node \(w.id)"
        XCTAssertEqual([String(g.id), g.shape, g.sector, String(g.ring), g.text],
                       [String(w.id), w.shape, w.sector, String(w.ring), w.text], at)
        XCTAssertTrue(near(g.x, w.x) && near(g.y, w.y) && near(g.w, w.w) && near(g.h, w.h) &&
          near(g.font, w.font), "\(at): (\(g.x), \(g.y)) want (\(w.x), \(w.y))")
      }
      XCTAssertEqual(got.more.count, want.more.count, "\(name): more")
      for (g, w) in zip(got.more, want.more) {
        XCTAssertTrue(g.sector == w.sector && g.ring == w.ring && g.n == w.n && near(g.x, w.x) &&
          near(g.y, w.y), "\(name): +\(w.n) in \(w.sector)")
      }
      XCTAssertEqual(got.guides.count, want.guides.count, "\(name): guides")
      for (g, w) in zip(got.guides, want.guides) { XCTAssertTrue(near(g, w), "\(name): guide") }
      XCTAssertEqual(got.silent?.n, want.silent?.n, "\(name): silent")
      XCTAssertEqual(got.arrows.count, want.arrows.count, "\(name): arrows")
      for (g, w) in zip(got.arrows, want.arrows) {
        XCTAssertTrue(g.other == w.other && (g.out ? "out" : "in") == w.dir && g.axis == w.ax &&
          g.encounters == w.enc && g.accounted == w.acc && near(g.width, w.width) &&
          near(g.control.x, w.mx) && near(g.control.y, w.my), "\(name): arrow to \(w.other)")
      }
      XCTAssertTrue(near(got.height, want.height), "\(name): height")
      XCTAssertEqual(got.neighbours, want.counts.neighbours, "\(name): neighbours")
    }
  }

  func testTheCopyIsTheSinks() throws {
    let data = try Data(contentsOf: Self.fixtures.appendingPathComponent("item-lens.json"))
    let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(hex, Self.sinkSHA256, "Fixtures/item-lens.json is not the sink's")
  }

  func testThePieGivesEachKindWithLinksAnEqualWedge() throws {
    let v = try Self.vectors()
    let c = try XCTUnwrap(v.cases
      .first {
        $0.name == "two hundred parts, a few look-alikes, mix-ups both ways and one with no link"
      })
    var input = Self.input(c)
    input.close = false
    let pie = ItemLens.pie(input, available: ["look", "parts", "meaning", "words", "twin"])
    XCTAssertEqual(pie.wedges.map(\.key), ["look", "parts"], "only the kinds with links")
    XCTAssertEqual(pie.quiet.map(\.key), ["sound", "meaning", "words", "twin"])
    XCTAssertEqual(pie.quiet.first { $0.key == "sound" }?.available, false)
    let parts = try XCTUnwrap(pie.wedges.first { $0.key == "parts" })
    XCTAssertEqual(parts.mid, -Double.pi / 2, accuracy: 1e-9, "parts at the top")
    XCTAssertEqual(parts.half, Double.pi / 2 - 3.5 * Double.pi / 180, accuracy: 1e-9)
    // Every mix-up is a pill, the one with no link in the row below, and pills never overlap.
    let tiles = pie.nodes.filter(\.tile)
    XCTAssertTrue([2, 3].allSatisfy { id in tiles.contains { $0.id == id && $0.kind == "look" } })
    XCTAssertEqual(tiles.first { $0.id == 4 }?.kind, "silent")
    XCTAssertNotNil(pie.silentY)
    XCTAssertEqual(tiles.first { $0.id == 2 }?.ring, 2,
                   "a mix-up keeps its strength's band, as on the web")
    for (i, a) in tiles.enumerated() {
      for b in tiles[(i + 1)...] {
        XCTAssertFalse(abs(a.x - b.x) * 2 < a.w + b.w - 0.01 && abs(a.y - b.y) * 2 < a.h + b
          .h - 0.01,
          "\(a.id) and \(b.id) overlap")
      }
    }
    // Each kind's every item is drawn or counted.
    let partsDrawn = pie.nodes.filter { $0.kind == "parts" }.count
    let partsCounted = pie.more.filter { $0.kind == "parts" }.reduce(0) { $0 + $1.n }
    XCTAssertEqual(partsDrawn + partsCounted, 200)
    XCTAssertEqual(pie.totals["parts"], 205)
  }

  // MARK: - The bundle's link table (practice-sink test/fixtures/bundle-links.json)

  private static let linksSHA256 =
    "6021d575a4c19ed8b48e9c24b9a53828206797b9de597d885aa9a74241677d6c"

  struct Links: Decodable {
    struct Item: Decodable {
      var word: Bool
      var learnt: Bool
    }

    struct Want: Decodable {
      var id: Int64
      var kinds: [String]
      var ring: Int
    }

    struct Case: Decodable {
      var name: String
      var id: Int64
      var word: Bool
      var pairs: [[Int64]]
      var items: [String: Item]
      var expect: [Want]
    }

    var links_version: String
    var link_types: [String]
    var cases: [Case]
  }

  func testTheBundlesLinksGiveTheSinksKindsAndRings() throws {
    let data = try Data(contentsOf: Self.fixtures.appendingPathComponent("bundle-links.json"))
    let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(hex, Self.linksSHA256, "Fixtures/bundle-links.json is not the sink's")
    let v = try JSONDecoder().decode(Links.self, from: data)
    XCTAssertEqual(v.links_version, "link_types_v1")
    XCTAssertEqual(v.cases.count, 3)
    for c in v.cases {
      var items = [Int64: ItemLens.Item]()
      items[c.id] = ItemLens.Item(characters: "c", isWord: c.word, level: 1, learnt: true, stage: 5)
      var neighbours = [Int64: Set<String>]()
      for p in c.pairs {
        neighbours[p[0]] = MeaningBundle.decode(p[1], v.link_types)
        let it = c.items[String(p[0])]
        items[p[0]] = ItemLens.Item(characters: "x", isWord: it?.word ?? false, level: 1,
                                    learnt: it?.learnt ?? false, stage: 5)
      }
      let input = ItemLens.Input(centre: c.id, items: items, neighbours: neighbours, list: [],
                                 close: false)
      let got = ItemLens.neighbours(input, confused: []).sorted { $0.id < $1.id }
      XCTAssertEqual(got.map(\.id), c.expect.map(\.id), c.name)
      for (g, w) in zip(got, c.expect) {
        XCTAssertEqual(g.kinds, w.kinds, "\(c.name) \(w.id)")
        XCTAssertEqual(g.ring, w.ring, "\(c.name) \(w.id)")
      }
    }
  }

  /// kanji-terrain's link for readings one kana apart, which a bundle names last.
  func testABundlesSoundsAlikeLinkGoesInTheSoundWedge() throws {
    let types = ["visually_similar", "shared_reading", "sounds_alike"]
    let masks: [Int64: Int64] = [2: 0b100, 3: 0b001]
    let source = BundleLensSource { _ in masks.mapValues { MeaningBundle.decode($0, types) } }
    var items = [Int64: ItemLens.Item]()
    for (id, c) in [(1, "甲"), (2, "乙"), (3, "丙")] as [(Int64, String)] {
      items[id] = ItemLens.Item(characters: c, isWord: false, level: 1, learnt: true, stage: 5)
    }
    let pie = ItemLens.pie(ItemLens.Input(centre: 1, items: items,
                                          neighbours: source.neighbours(of: 1), list: [],
                                          close: false), available: source.available)
    XCTAssertEqual(pie.wedges.map(\.key), ["look", "sound"])
    XCTAssertEqual(pie.nodes.first { $0.id == 2 }?.kind, "sound")
    XCTAssertEqual(pie.totals["sound"], 1)
    XCTAssertFalse(MeaningLabels.relationOrder.contains("sounds_alike"), "never a label's")
  }

  func testTheBundleMaskDecodesBitByBit() {
    let order = ["a", "b", "c", "d"]
    XCTAssertEqual(MeaningBundle.decode(0b1010, order), ["b", "d"])
    XCTAssertEqual(MeaningBundle.decode(0, order), [])
  }

  /// The labels must never read link_types: it is for the lens alone.
  func testTheLabelsNeverReadTheLinkTable() throws {
    let capture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Capture")
    let files = try FileManager.default.contentsOfDirectory(atPath: capture.path)
      .filter { $0.hasSuffix(".swift") }
    var readers = [String]()
    for f in files where try String(contentsOf: capture.appendingPathComponent(f), encoding: .utf8)
      .contains("link_types") { readers.append(f) }
    XCTAssertEqual(readers, ["ItemLensReader.swift"], "only the lens's reader knows the table")
    let bundle = try String(contentsOf: capture.appendingPathComponent("MeaningBundle.swift"),
                            encoding: .utf8)
    XCTAssertFalse(bundle.contains("link_types"),
                   "MeaningBundle.load, the labels' loader, never reads it")
  }
}
