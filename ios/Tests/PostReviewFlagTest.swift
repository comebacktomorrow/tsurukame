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

/// The post-review flag rule against practice-sink's golden vectors, the same file its own copy
/// (src/postreview.js) runs. Skipped on a machine without practice-sink checked out alongside.
final class PostReviewFlagTest: XCTestCase {
  private struct Golden: Decodable {
    let flagVersion: String
    let thresholds: Thresholds
    let cases: [Case]

    struct Thresholds: Decodable {
      let close: Double
      let far: Double
      let hesitantMs: Int
    }

    struct Case: Decodable {
      let why: String
      let input: Input
      let mark: String
      let gap: String?
      let similarity: Double
    }

    struct Input: Decodable {
      let axis: String
      let typed: String
      let accepted: [String]
      let firstInputMs: Int?
      let trail: [String]
      let route: [String]
      let `repeat`: Repeat?
      let overridden: Bool?
    }

    struct Repeat: Decodable {
      let route: [String]
    }
  }

  private func golden() throws -> Golden {
    let url = URL(fileURLWithPath: #filePath)
      .deletingLastPathComponent() // Tests
      .deletingLastPathComponent() // ios
      .deletingLastPathComponent() // the repository
      .deletingLastPathComponent() // .../Japanese Apps/tsurukame
      .deletingLastPathComponent() // .../Japanese Apps
      .appendingPathComponent("practice-sink/test/fixtures/postreview-flag.json")
    guard let data = try? Data(contentsOf: url) else {
      throw XCTSkip("practice-sink is not checked out beside this repository")
    }
    let decoder = JSONDecoder()
    decoder.keyDecodingStrategy = .convertFromSnakeCase
    return try decoder.decode(Golden.self, from: data)
  }

  func testTheVectorsAreForThisVersionAndThresholds() throws {
    let g = try golden()
    XCTAssertEqual(g.flagVersion, PostReviewFlag.version)
    XCTAssertEqual(g.thresholds.close, PostReviewFlag.close)
    XCTAssertEqual(g.thresholds.far, PostReviewFlag.far)
    XCTAssertEqual(g.thresholds.hesitantMs, PostReviewFlag.hesitantMs)
  }

  func testEveryGoldenVector() throws {
    let g = try golden()
    XCTAssertFalse(g.cases.isEmpty)
    for c in g.cases {
      let i = c.input
      let input = PostReviewFlag.Input(axis: i.axis == "reading" ? .reading : .meaning,
                                       typed: i.typed, accepted: i.accepted,
                                       firstInputMs: i.firstInputMs, trail: i.trail,
                                       route: i.route, repeatRoute: i.repeat?.route,
                                       overridden: i.overridden ?? false)
      let got = PostReviewFlag.flag(input)
      XCTAssertEqual(got.mark.rawValue, c.mark, c.why)
      XCTAssertEqual(got.gap?.rawValue, c.gap, c.why)
      XCTAssertEqual(got.similarity, c.similarity, accuracy: 0.0005, c.why)
    }
  }

  func testTheAuditShareIsByteTwo() {
    var bytes = UUID().uuid
    bytes.2 = 10
    XCTAssertTrue(PostReviewFlag.isInAuditShare(UUID(uuid: bytes)))
    bytes.2 = 11
    XCTAssertFalse(PostReviewFlag.isInAuditShare(UUID(uuid: bytes)))
  }
}
