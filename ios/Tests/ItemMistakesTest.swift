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

// FORK-ONLY. History's "Mixed up with" and "Mistakes by type" held to the sink's vectors, every
// case. Fixtures/item-mistakes.json is a byte-identical copy of practice-sink's
// test/fixtures/item-mistakes.json, which test/itemmistakes.test.js runs there.
class ItemMistakesTest: XCTestCase {
  private static let sinkSHA256 = "a72fe141e0945799256554eae2440cf22662ba59bf9e68669e276e9ea3178cb3"

  private static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .appendingPathComponent("Fixtures")

  struct Vectors: Decodable {
    struct Confusion: Decodable {
      var s: Int64
      var tgt: Int64?
      var ax: String
      var day: String
      var enc: String
      var prov: String?
    }

    struct Pair: Decodable {
      var other: Int64
      var asked: Int
      var taken: Int
      var days: [String]
      var axes: [String]
      var provs: [String]
    }

    struct PairCase: Decodable {
      var name: String
      var id: Int64
      var list: [Confusion]
      var expect: [Pair]
    }

    struct Wrong: Decodable {
      var enc: String
      var ax: String
      var typed: String
      var accepted: [String]?
      var tgt: Int64?
      var route: String?
      var split: String?
    }

    struct Context: Decodable {
      var readings: [String]?
      var own: [String]?
    }

    struct Count: Decodable {
      var item: Int64?
      var name: String?
      var n: Int
    }

    struct Side: Decodable {
      var meaning: [Count]
      var reading: [Count]
    }

    struct TypeCase: Decodable {
      var name: String
      var wrongs: [Wrong]
      var context: Context
      var expect: Side
    }

    var rules_version: String
    var pairs: [PairCase]
    var types: [TypeCase]
  }

  private func vectors() throws -> Vectors {
    try JSONDecoder().decode(Vectors.self, from: Data(contentsOf: Self.fixtures
        .appendingPathComponent("item-mistakes.json")))
  }

  func testEveryPairCaseIsTheSinks() throws {
    let v = try vectors()
    XCTAssertEqual(v.rules_version, ItemMistakes.rulesVersion)
    XCTAssertGreaterThanOrEqual(v.pairs.count, 10)
    for c in v.pairs {
      let list = c.list.compactMap { x -> ItemMistakes.Confusion? in
        guard let t = x.tgt else { return nil }
        return ItemMistakes.Confusion(subject: x.s, target: t, axis: x.ax, day: x.day,
                                      encounter: x.enc, provenance: x.prov ?? "")
      }
      let got = ItemMistakes.pairs(list, id: c.id)
      let want = c.expect.map {
        ItemMistakes.Pair(other: $0.other, asked: $0.asked, taken: $0.taken, days: $0.days,
                          axes: $0.axes, provenances: $0.provs)
      }
      XCTAssertEqual(got, want, c.name)
    }
  }

  func testEveryTypeCaseIsTheSinks() throws {
    let v = try vectors()
    XCTAssertGreaterThanOrEqual(v.types.count, 14)
    for c in v.types {
      let wrongs = c.wrongs.map {
        ItemMistakes.Wrong(encounter: $0.enc, axis: $0.ax, typed: $0.typed,
                           accepted: $0.accepted ?? [], target: $0.tgt, route: $0.route,
                           split: $0.split)
      }
      let got = ItemMistakes.kinds(wrongs, readings: c.context.readings ?? [],
                                   own: c.context.own ?? [])
      let counts = { (xs: [Vectors.Count]) in
        xs
          .map {
            ItemMistakes.Count(kind: $0.item.map { .item($0) } ?? .name($0.name ?? ""), n: $0.n)
          }
      }
      XCTAssertEqual(got.meaning, counts(c.expect.meaning), "\(c.name): meaning")
      XCTAssertEqual(got.reading, counts(c.expect.reading), "\(c.name): reading")
    }
  }

  func testTheCopyIsTheSinks() throws {
    let data = try Data(contentsOf: Self.fixtures.appendingPathComponent("item-mistakes.json"))
    let hex = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    XCTAssertEqual(hex, Self.sinkSHA256, "Fixtures/item-mistakes.json is not the sink's")
  }

  func testTheRouteNamesAreTheSummarys() {
    // AccountWording.category is the app's; the rules carry their own copy for the tests' target.
    for r in ["misremembered", "typo", "near_miss", "drew_a_blank", "something_else",
              "another_character"] {
      XCTAssertFalse(ItemMistakes.routeName(r) == r, r)
    }
  }
}
