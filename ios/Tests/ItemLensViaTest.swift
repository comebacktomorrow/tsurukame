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
import WaniKaniAPI
import XCTest

// FORK-ONLY. Where the lens puts a mix-up with no link (LensVia, via_label_v1). The rules' cases
// are in Fixtures/via-label.json, written so that another copy of them (the sink's, one day) can
// run
// the same ones. Every item, reading, link and vector here and there is made up: none of it is
// WaniKani's or the terrain's.
class ItemLensViaTest: XCTestCase {
  // MARK: - The rules

  private struct Vectors: Decodable {
    struct Item: Decodable {
      var id: Int64
      var type: String
      var characters: String
      var kanji: Set<Int64>?
      var words: Set<Int64>?
      var readings: [String]?
    }

    struct Link: Decodable {
      var a: Int64, b: Int64
      var types: Set<String>
    }

    struct Cosine: Decodable {
      var a: Int64, b: Int64
      var cosine: Float
    }

    struct Expect: Decodable {
      var reason: String
      var wedge: String
    }

    struct Case: Decodable {
      var name: String
      var a: Int64, b: Int64
      var items: [Item]
      var links: [Link]?
      var cosines: [Cosine]?
      var expect: Expect?
    }

    var rules_version: String
    var wedges: [String: String]
    var cases: [Case]
  }

  private func vectors() throws -> Vectors {
    let url = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .appendingPathComponent("Fixtures/via-label.json")
    return try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: url))
  }

  private func source(_ c: Vectors.Case) throws -> LensVia.Source {
    var items = [Int64: LensVia.Item]()
    for i in c.items {
      items[i.id] = try LensVia.Item(id: i.id, type: XCTUnwrap(LensVia.ItemType(rawValue: i.type)),
                                     characters: i.characters, kanji: i.kanji ?? [],
                                     words: i.words ?? [], readings: i.readings ?? [])
    }
    let named = { (s: String) in
      items.values.filter { $0.type == .kanji && $0.characters == s }.map(\.id)
    }
    return LensVia.Source(item: { items[$0] }, kanjiNamed: named, links: c.links.map { links in
      { a, b in links.first { Set([$0.a, $0.b]) == [a, b] }?.types ?? [] }
    }, closeness: c.cosines.map { cosines in
      { a, b in cosines.first { Set([$0.a, $0.b]) == [a, b] }?.cosine }
    })
  }

  func testEveryCaseEitherWayRound() throws {
    let v = try vectors()
    XCTAssertEqual(v.rules_version, LensVia.rulesVersion)
    XCTAssertGreaterThanOrEqual(v.cases.count, 36)
    for c in v.cases {
      let source = try source(c)
      for (a, b) in [(c.a, c.b), (c.b, c.a)] {
        let got = LensVia.reason(a, b, source)
        XCTAssertEqual(got?.rawValue, c.expect?.reason, "\(c.name), \(a) on \(b)")
        XCTAssertEqual(got?.wedge, c.expect?.wedge, c.name)
        XCTAssertEqual(LensVia.wedges(for: [b], on: a, source)[b], c.expect?.wedge, c.name)
      }
    }
  }

  func testEveryReasonHasAWedgeOfTheLens() throws {
    let v = try vectors()
    XCTAssertEqual(Dictionary(uniqueKeysWithValues: LensVia.Reason.allCases
        .map { ($0.rawValue, $0.wedge) }), v.wedges)
    XCTAssertTrue(v.wedges.values.allSatisfy(ItemLens.kindKeys.contains))
    XCTAssertEqual(Set(v.cases.compactMap { $0.expect?.reason }), Set(v.wedges.keys))
  }

  // MARK: - The bundle

  /// A bundle of made-up links and three-number vectors, without the tables named in `without`.
  private func bundle(without: Set<String> = []) throws -> LensViaBundle {
    let url = FileManager.default.temporaryDirectory
      .appendingPathComponent("via-\(UUID().uuidString).sqlite")
    addTeardownBlock { try? FileManager.default.removeItem(at: url) }
    let db = FMDatabase(url: url)
    XCTAssertTrue(db.open())
    XCTAssertTrue(db.executeStatements("""
      CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT NOT NULL);
      INSERT INTO meta VALUES ('dtype', 'float16le'), ('dims', '3'),
        ('link_types', '["visually_similar","shape_neighbour"]');
      CREATE TABLE link_types (a INTEGER, b INTEGER, mask INTEGER, PRIMARY KEY (a, b));
      INSERT INTO link_types VALUES (1, 2, 1), (1, 3, 3);
      CREATE TABLE meaning (subject INTEGER, position INTEGER, meaning TEXT, normalized TEXT);
      INSERT INTO meaning VALUES (1, 0, 'P', 'p'), (2, 0, 'Q', 'q'), (2, 1, 'R', 'r'), (3, 0, 'S', 's');
      CREATE TABLE text (row INTEGER PRIMARY KEY, text TEXT);
      INSERT INTO text VALUES (0, 'p'), (1, 'q'), (2, 'r'), (3, 's');
      CREATE TABLE matrix (id INTEGER PRIMARY KEY, data BLOB);
    """))
    // 1, 0.5 and 0 in half precision, little-endian: p = x, q = z, r = (0.5, 0.5, 0), s = y.
    let one: [UInt8] = [0x00, 0x3C], half: [UInt8] = [0x00, 0x38], zero: [UInt8] = [0, 0]
    let rows = one + zero + zero + zero + zero + one + half + half + zero + zero + one + zero
    XCTAssertTrue(db.executeUpdate("INSERT INTO matrix VALUES (1, ?)",
                                   withArgumentsIn: [Data(rows)]))
    for t in without { XCTAssertTrue(db.executeStatements("DROP TABLE \(t)")) }
    db.close()
    return try XCTUnwrap(LensViaBundle(url: url))
  }

  func testTheBundlesLinksEitherWayRound() throws {
    let links = try XCTUnwrap(bundle().links)
    XCTAssertEqual(links(1, 2), ["visually_similar"])
    XCTAssertEqual(links(3, 1), ["visually_similar", "shape_neighbour"])
    XCTAssertEqual(links(2, 3), [])
  }

  func testTheBundlesClosestMeanings() throws {
    let close = try XCTUnwrap(bundle().closeness)
    XCTAssertEqual(try XCTUnwrap(close(1, 2)), 0.5, accuracy: 1e-6, "the best pair of meanings")
    XCTAssertEqual(try XCTUnwrap(close(3, 1)), 0, accuracy: 1e-6)
    XCTAssertNil(close(1, 99), "no meanings")
  }

  func testAnOlderBundleGivesWhatItHas() throws {
    let noTable = try bundle(without: ["link_types"])
    XCTAssertNil(noTable.links)
    XCTAssertNotNil(noTable.closeness)
    let noVectors = try bundle(without: ["matrix"])
    XCTAssertNotNil(noVectors.links)
    XCTAssertNil(noVectors.closeness)
    XCTAssertNil(LensViaBundle(url: URL(fileURLWithPath: "/nowhere/bundle.sqlite")))
  }

  // MARK: - On the lens

  private struct Links: ItemLensSource {
    let name = "made up"
    var available = Set(ItemLens.kindKeys)
    let partial = Set<String>()
    var linked = [Int64: Set<String>]()
    func neighbours(of _: Int64) -> [Int64: Set<String>] { linked }
  }

  private func subject(_ id: Int64) -> TKMSubject {
    var s = TKMSubject()
    s.id = id
    s.japanese = id == 1 ? "甲" : "乙\(id)"
    s.level = 1
    s.kanji = TKMKanji()
    return s
  }

  /// 甲's lens, taken for each of `others`, where `via` says which wedge each belongs to; `hidden`
  /// are the items a running test hides. `asked` is what the rules were asked about.
  private func lens(_ others: [Int64], via: [Int64: String] = [:], hidden: Set<Int64> = [],
                    source: Links = Links()) -> (pie: ItemLens.PieLayout, asked: [[Int64]]) {
    var mixups = ItemTimeline.Mixups(wrongs: [], accounts: [:], forgiven: [],
                                     index: ItemTimeline.Index(subjects: [], assignments: [],
                                                               timeZone: .current))
    mixups.asked[1] = others.map {
      ItemTimeline.Mixup(asked: true, day: "2026-12-01", axis: "meaning", target: $0, typed: "x",
                         accounted: true, provenance: "acc", subject: 1, encounter: "1-\($0)")
    }
    var started = TKMAssignment()
    started.startedAt = 1
    let input = ItemLens.input(subject: subject(1), source: source,
                               mixups: mixups.leavingOut(for: 1) { hidden.contains($0) }.mixups,
                               lookup: { self.subject($0) }, assignment: { _ in started })
    var asked = [[Int64]]()
    let pie = ItemLens.pie(input, available: source.available) {
      asked.append($0)
      return via
    }
    return (pie, asked)
  }

  private func inside(_ n: ItemLens.PieNode, _ pie: ItemLens.PieLayout) throws -> Bool {
    let w = try XCTUnwrap(pie.wedges.first { $0.key == n.kind })
    return ItemLens.inPie(ItemLens.Box(x: n.x, y: n.y, w: n.w, h: n.h), w, ItemLens.Pie.rIn,
                          ItemLens.Pie.rOut)
  }

  func testEachReasonLandsInItsWedgeOutermost() throws {
    for r in LensVia.Reason.allCases {
      let pie = lens([2], via: [2: r.wedge]).pie
      let n = try XCTUnwrap(pie.nodes.first)
      XCTAssertEqual(pie.nodes.count, 1)
      XCTAssertEqual([n.shape, n.kind, String(n.ring)], ["pill", r.wedge, "1"], r.rawValue)
      let (r0, r1) = ItemLens.Pie.band(1)
      let from = hypot(n.x - ItemLens.Pie.cx, n.y - ItemLens.Pie.cy)
      XCTAssertTrue(from >= r0 && from <= r1, "\(r): in the outermost band")
      XCTAssertTrue(try inside(n, pie), r.rawValue)
      XCTAssertEqual(pie.arrows.map(\.other), [2], "with its arrow")
      XCTAssertEqual(pie.wedges.map(\.key), [r.wedge], "the empty wedge appears")
      XCTAssertNil(pie.silentY, "no row when every mix-up is explained")
    }
  }

  func testItIsCountedAndListedWithTheLinkedOnes() throws {
    let source = Links(linked: [5: ["visually_similar"], 6: ["visually_similar"],
                                7: ["shared_component"]])
    let pie = lens([2, 5], via: [2: "look"], source: source).pie
    XCTAssertEqual(pie.totals, ["look": 3, "parts": 1])
    XCTAssertEqual(pie.wedges.first { $0.key == "look" }?.total, 3)
    let list = try XCTUnwrap(pie.byKind["look"])
    XCTAssertEqual(list.map(\.id), [2, 5, 6], "mix-ups first")
    XCTAssertEqual(list.map(\.confused), [true, true, false])
    XCTAssertEqual(list.map(\.kinds), [1, 1, 1])
    XCTAssertEqual(pie.nodes.filter(\.tile).map(\.id).sorted(), [2, 5])
  }

  func testOneWithNoReasonStaysInTheRow() {
    let some = lens([2, 3], via: [2: "meaning"]).pie
    XCTAssertEqual(some.nodes.filter { $0.kind == "silent" }.map(\.id), [3])
    XCTAssertEqual(some.totals, ["meaning": 1])
    XCTAssertNotNil(some.silentY)
    let none = lens([2, 3]).pie
    XCTAssertEqual(none.nodes.filter { $0.kind == "silent" }.map(\.id), [2, 3])
    XCTAssertTrue(none.wedges.isEmpty)
    XCTAssertEqual(none.height, some.height)
  }

  func testOnlyMixupsWithNoLinkAreAskedAbout() {
    let source = Links(linked: [2: ["visually_similar"], 5: ["shared_component"]])
    XCTAssertEqual(lens([2], source: source).asked, [], "nothing is read without one")
    let l = lens([2, 3], via: [2: "sound", 3: "sound", 5: "sound", 9: "sound"], source: source)
    XCTAssertEqual(l.asked, [[3]])
    XCTAssertEqual(l.pie.totals, ["look": 1, "parts": 1, "sound": 1],
                   "a linked item keeps its place, and one never mixed up is not added")
  }

  func testAMixupATestHidesIsNowhere() {
    let l = lens([2, 3], via: [2: "look", 3: "look"], hidden: [2])
    XCTAssertEqual(l.asked, [[3]])
    XCTAssertEqual(l.pie.totals, ["look": 1])
    XCTAssertEqual(l.pie.byKind["look"]?.map(\.id), [3])
    XCTAssertEqual(l.pie.nodes.map(\.id), [3])
    let none = lens([2], via: [2: "look"], hidden: [2])
    XCTAssertEqual(none.asked, [])
    XCTAssertTrue(none.pie.wedges.isEmpty && none.pie.nodes.isEmpty && none.pie.byKind.isEmpty)
  }

  /// Without the bundle's link table "sound" is not available, but a rule can still fill it.
  func testAKindThePhoneCantFillStillTakesOne() {
    let source = Links(available: ["look", "parts"], linked: [5: ["shared_component"]])
    let pie = lens([2], via: [2: "sound"], source: source).pie
    XCTAssertEqual(pie.wedges.map(\.key), ["parts", "sound"])
    XCTAssertFalse(pie.quiet.contains { $0.key == "sound" })
    XCTAssertTrue(pie.quiet.contains { $0.key == "meaning" && !$0.available })
  }
}
