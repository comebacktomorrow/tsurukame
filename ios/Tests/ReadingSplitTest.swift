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

// FORK-ONLY. The reading split held to the sink's hand-edited vectors, every case.
// Fixtures/reading-split-golden.json and reading-split-bundle.sql are byte-identical copies of
// practice-sink's test/fixtures files of the same names, which its own tests run.
class ReadingSplitTest: XCTestCase {
  private struct Golden: Decodable {
    struct Vector: Decodable {
      var name: String
      var asked: Int64
      var typed: String
      var learnt: [Int64]?
      var expect: ReadingSplit.Label?
    }

    var version: String
    var vectors: [Vector]
  }

  private static let fixtures = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .appendingPathComponent("Fixtures")

  private func data() throws -> ReadingSplitData {
    let db = FMDatabase()
    XCTAssertTrue(db.open())
    let sql = try String(contentsOf: Self.fixtures
      .appendingPathComponent("reading-split-bundle.sql"),
      encoding: .utf8)
    XCTAssertTrue(db.executeStatements(sql))
    return try XCTUnwrap(ReadingSplitData(db: db))
  }

  private func golden() throws -> Golden {
    try JSONDecoder().decode(Golden.self, from: Data(contentsOf: Self.fixtures
        .appendingPathComponent("reading-split-golden.json")))
  }

  func testEveryVectorIsTheSinks() throws {
    let t = try data(), g = try golden()
    XCTAssertEqual(g.version, ReadingSplit.version)
    XCTAssertGreaterThanOrEqual(g.vectors.count, 58)
    for v in g.vectors {
      let learnt = v.learnt.map(Set.init)
      var got = ReadingSplit
        .label(t, asked: v.asked, typed: v.typed) { learnt?.contains($0) ?? true }
      // The vectors leave a piece's kanji id out, and `text` is only for joining.
      let pieces = got?.pieces?.map { piece -> ReadingSplit.Piece in
        var p = piece
        p.kanji = nil
        p.text = ""
        return p
      }
      got?.pieces = pieces
      XCTAssertEqual(got, v.expect, v.name)
    }
  }

  func testASourcedLabelHasANameAndNoOtherDoes() throws {
    for v in try golden().vectors {
      XCTAssertEqual(ReadingSplit.name(v.expect) != nil, v.expect?.sourced == true, v.name)
    }
  }

  func testABundleWithoutSplitDataHasNone() {
    let db = FMDatabase()
    XCTAssertTrue(db.open())
    XCTAssertTrue(db.executeStatements("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)"))
    XCTAssertNil(ReadingSplitData(db: db))
  }

  // MARK: - History's mix-ups (ItemTimelineReader.swift)

  /// Item 1 (いち) was asked. 2 and 3 are both に, 4 is よん, all learnt; 5 is known but not learnt.
  private func mixups(_ typed: String, axis: String = "reading",
                      account: (chosen: [Int64], route: String?)? = nil,
                      subjects named: [Int64] = [1, 99, 4], sourced: Bool = true,
                      asked: (() -> Void)? = nil) -> ItemTimeline.Mixups {
    let utc = TimeZone(identifier: "UTC")!
    let subjects = [(1, "いち"), (2, "に"), (3, "に"), (4, "よん"), (5, "ご")].map { id, kana in
      var s = TKMSubject()
      s.id = Int64(id)
      var r = TKMReading()
      r.reading = kana + "に"
      s.readings = [r]
      return s
    }
    let assignments = (1 ... 4).map { id -> TKMAssignment in
      var a = TKMAssignment()
      a.subjectID = Int64(id)
      a.startedAt = 1_760_000_000
      return a
    }
    let wrong = CaptureStore.TimelineWrong(id: "w", day: "2026-12-01", subjectId: 1, axis: axis,
                                           text: typed, encounter: "e", accepted: ["いちに"])
    let whole = ReadingSplit.Whole(subject: 4, relation: "looks_alike", relations: ["looks_alike"])
    return ItemTimeline.Mixups(wrongs: [wrong], accounts: account.map { ["w": $0] } ?? [:],
                               forgiven: [],
                               index: ItemTimeline.Index(subjects: subjects,
                                                         assignments: assignments, timeZone: utc),
                               split: { _ in
                                 asked?()
                                 return ReadingSplit.Label(text: "", cls: "R15", sourced: sourced,
                                                           subjects: named, whole: whole)
                               })
  }

  func testTheSplitNamesTheFirstOtherItemThePhoneKnows() {
    let m = mixups("のぞみ")
    XCTAssertEqual(m.asked[1]?.map(\.target), [4], "not itself, nor one the phone doesn't know")
    XCTAssertEqual(m.asked[1]?.map(\.provenance), ["lab"])
    XCTAssertEqual(m.takenFor[4]?.count, 1)
    XCTAssertEqual(m.wrongs[1]?.map(\.target), [4])
    XCTAssertEqual(m.wrongs[1]?.map(\.split), ["Looks alike"])
  }

  func testALabelWithNoSourceOrNoOtherItemNamesNone() {
    let unsourced = mixups("のぞみ", sourced: false)
    XCTAssertEqual(unsourced.asked[1]?.map(\.target), [nil])
    XCTAssertEqual(unsourced.wrongs[1]?.map(\.split), [nil])
    let own = mixups("のぞみ", subjects: [1, 99])
    XCTAssertEqual(own.asked[1]?.map(\.target), [nil])
    XCTAssertEqual(own.wrongs[1]?.map(\.split), ["Looks alike"], "still a type")
  }

  func testSeveralExactMatchesStayAmbiguous() {
    let m = mixups("にに")
    XCTAssertEqual(m.asked[1]?.map(\.target), [nil])
    XCTAssertEqual(m.asked[1]?.map(\.provenance), ["ambiguous"])
    XCTAssertEqual(m.wrongs[1]?.map(\.split), ["Looks alike"])
  }

  func testTheSplitIsOnlyAskedOfAReadingNothingElseExplains() {
    let never = { XCTFail("asked") }
    XCTAssertEqual(mixups("よんに", asked: never).asked[1]?.map(\.provenance), ["match"])
    XCTAssertEqual(mixups("のぞみ", account: ([2], nil), asked: never).asked[1]?
      .map(\.provenance), ["acc"])
    XCTAssertEqual(mixups("のぞみ", account: ([], "typo"), asked: never).asked[1]?
      .map(\.provenance), ["route"])
    _ = mixups("の", asked: never)
    _ = mixups("banana", axis: "meaning", asked: never)
  }

  func testAMixupTheSplitFoundIsLeftOutWhenItsItemIsHidden() {
    let all = mixups("のぞみ")
    let (left, marks) = all.leavingOut(for: 1) { $0 == 4 }
    XCTAssertEqual(left.asked[1]?.count, 0)
    XCTAssertEqual(left.wrongs[1]?.count, 0)
    XCTAssertEqual(marks, ItemTimeline.LeftOut(mixups: true, types: true))
    let (other, _) = all.leavingOut(for: 4) { $0 == 1 }
    XCTAssertEqual(other.takenFor[4]?.count, 0, "nor on the page of the item it was taken for")
  }
}
