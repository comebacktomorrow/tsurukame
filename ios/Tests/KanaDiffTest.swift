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

import XCTest

// FORK-ONLY. Stage 6: the kana diff (practice-sink KANA-DIFF.md).
class KanaDiffTest: XCTestCase {
  // MARK: - David's first annotated review (2026-09-23), so this file stands alone

  /// The naming chips' grading (David, 2026-12-01): big or small kana is Length, as the chip's
  /// example says; 血圧 けっあつ had gone red under Length.
  func testSmallKanaSlipsCountAsLengthOnTheChips() {
    for (target, typed) in [("けつあつ", "けっあつ"), ("きょう", "きよう"), ("ゆうやけ", "ゆやけ")] {
      let edits = KanaDiff.diff(target: target, typed: typed).edits
      XCTAssertFalse(edits.isEmpty, typed)
      XCTAssertTrue(edits.contains { $0.namingChip == "length" }, "\(typed): \(edits)")
    }
    // Voicing stays voicing (れんじゅう for れんちゅう).
    let voiced = KanaDiff.diff(target: "れんちゅう", typed: "れんじゅう").edits
    XCTAssertTrue(voiced.contains { $0.namingChip == "voicing" }, "\(voiced)")
  }

  func testADroppedVowelIsVowelLength() {
    let d = KanaDiff.diff(target: "ゆうやけ", typed: "ゆやけ")
    XCTAssertEqual(d.targetMorae, ["ゆ", "う", "や", "け"])
    XCTAssertEqual(d.edits, [KanaDiff.Edit(op: "del", t: 1, y: 1, target: "う", typed: "",
                                           labels: ["dropped_mora", "vowel_length"])])
    XCTAssertTrue(d.near)
  }

  func testLongOSpelledWithOIsTheSameSoundNotLength() {
    let d = KanaDiff.diff(target: "とうさん", typed: "とおさん")
    XCTAssertEqual(d.edits.map { $0.labels }, [["same_sound"]])
  }

  func testTwoLabelledEditsInFourMoraAreNear() {
    let d = KanaDiff.diff(target: "とうさん", typed: "とざん")
    XCTAssertEqual(d.edits.map { $0.labels }, [["dropped_mora", "vowel_length"], ["voicing"]])
    XCTAssertTrue(d.near)
  }

  func testTwoEditsAgainstOneMoraExplainNothing() {
    XCTAssertFalse(KanaDiff.diff(target: "は", typed: "たば").near)
    let neighbour = KanaDiff.diff(target: "たび", typed: "たば")
    XCTAssertEqual(neighbour.edits.map { $0.labels }, [["vowel_quality"]])
    XCTAssertTrue(neighbour.near)
  }

  func testTheCheapestAcceptedReadingIsChosen() {
    let d = KanaDiff.diff(accepted: ["せい", "しょう"], typed: "しょお")
    XCTAssertEqual(d?.target, "しょう")
    XCTAssertNil(KanaDiff.diff(accepted: [], typed: "しょお"))
  }

  // MARK: - The golden vectors, shared with practice-sink's src/kanadiff.js

  private struct Golden: Decodable {
    let labelVersion: String
    let cases: [Case]
    let against: [Against]

    struct Case: Decodable {
      let why: String
      let target: String
      let typed: String
      let targetMorae: [String]
      let typedMorae: [String]
      let edits: [KanaDiff.Edit]
      let cost: Int
      let near: Bool
    }

    struct Against: Decodable {
      let why: String
      let accepted: [String]
      let typed: String
      let against: String
      let targetMorae: [String]
      let typedMorae: [String]
      let edits: [KanaDiff.Edit]
      let cost: Int
      let near: Bool
    }
  }

  /// The same file the JS copy's test reads. It lives in the sink's repository beside the
  /// specification; this test is skipped on a machine without it checked out alongside.
  private func golden() throws -> Golden {
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // ios
      .deletingLastPathComponent() // the repository
      .deletingLastPathComponent() // ~/Development/Japanese Projects/Japanese Apps/tsurukame
      .deletingLastPathComponent() // ~/Development/Japanese Projects/Japanese Apps
      .appendingPathComponent("practice-sink/test/fixtures/kana-diff-golden.json")
    guard let data = try? Data(contentsOf: url) else {
      throw XCTSkip("practice-sink is not checked out beside this repository")
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(Golden.self, from: data)
  }

  func testTheGoldenVectorsAreForThisVersion() throws {
    let version = try golden().labelVersion
    XCTAssertEqual(version, KanaDiff.labelVersion)
  }

  func testEveryGoldenCase() throws {
    let cases = try golden().cases
    XCTAssertGreaterThan(cases.count, 50)
    for c in cases {
      let d = KanaDiff.diff(target: c.target, typed: c.typed)
      let name = "\(c.target) typed \(c.typed): \(c.why)"
      XCTAssertEqual(d.targetMorae, c.targetMorae, name)
      XCTAssertEqual(d.typedMorae, c.typedMorae, name)
      XCTAssertEqual(d.edits, c.edits, name)
      XCTAssertEqual(d.cost, c.cost, name)
      XCTAssertEqual(d.near, c.near, name)
    }
  }

  func testEveryGoldenChoiceOfReading() throws {
    for c in try golden().against {
      let d = try XCTUnwrap(KanaDiff.diff(accepted: c.accepted, typed: c.typed))
      let name = "\(c.accepted) typed \(c.typed): \(c.why)"
      XCTAssertEqual(d.target, c.against, name)
      XCTAssertEqual(d.targetMorae, c.targetMorae, name)
      XCTAssertEqual(d.typedMorae, c.typedMorae, name)
      XCTAssertEqual(d.edits, c.edits, name)
      XCTAssertEqual(d.cost, c.cost, name)
      XCTAssertEqual(d.near, c.near, name)
    }
  }
}
