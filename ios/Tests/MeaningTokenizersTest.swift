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

import Foundation
import XCTest

// FORK-ONLY. The on-device meaning models' tokenizers (MeaningTokenizers.swift) against the Python
// tokenizers library: Fixtures/tokenizer-cases.json holds the ids it gives. The tokenizer.json
// files themselves come with the models, so the cases are run against the copies on this Mac
// (kanji-terrain's dist/distil/base and the Qwen port's download), and skipped without them.
class MeaningTokenizersTest: XCTestCase {
  private static let here = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
  private static let apps = here.deletingLastPathComponent() // ios
    .deletingLastPathComponent() // the repository
    .deletingLastPathComponent() // tsurukame
    .deletingLastPathComponent() // Japanese Apps

  private func cases(_ key: String) throws -> (sha: String, prefix: String, cases: [(String,
                                                                                     [Int])]) {
    let data = try Data(contentsOf: Self.here
      .appendingPathComponent("Fixtures/tokenizer-cases.json"))
    let json = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
    let part = try XCTUnwrap(json[key] as? [String: Any])
    let list = try XCTUnwrap(part["cases"] as? [[String: Any]]).map {
      ($0["text"] as? String ?? "", $0["ids"] as? [Int] ?? [])
    }
    return (part["tokenizer_sha256"] as? String ?? "", part["prefix"] as? String ?? "", list)
  }

  private func check(_ tokenizer: MeaningTokenizer, _ cases: [(String, [Int])],
                     prefix: String = "") {
    var wrong = 0
    for (text, ids) in cases {
      let got = tokenizer.encode(prefix + text)
      if got != ids {
        wrong += 1
        if wrong <= 5 { XCTFail("\(text.debugDescription): \(got) != \(ids)") }
      }
    }
    XCTAssertEqual(wrong, 0, "\(wrong) of \(cases.count) differ")
  }

  func testWordPieceMatchesPython() throws {
    let file = Self.apps
      .appendingPathComponent("kanji-terrain/dist/distil/base/bge-small-en-v1.5/tokenizer.json")
    guard FileManager.default.fileExists(atPath: file.path) else {
      throw XCTSkip("bge-small-en-v1.5's tokenizer.json is not on this Mac")
    }
    let c = try cases("bert")
    try check(WordPieceTokenizer(tokenizerJSON: file), c.cases)
  }

  func testByteLevelBPEMatchesPython() throws {
    // The simulator runs on the Mac: its home is the first part of this file's own path.
    let home = URL(fileURLWithPath: "/" + Self.here.pathComponents.dropFirst().prefix(2)
      .joined(separator: "/"))
    let file = home.appendingPathComponent("tmp/qwen3-port-test/downloads/B/tokenizer.json")
    guard FileManager.default.fileExists(atPath: file.path) else {
      throw XCTSkip("the Qwen port's tokenizer.json is not on this Mac")
    }
    let c = try cases("qwen")
    try check(ByteLevelBPETokenizer(tokenizerJSON: file), c.cases, prefix: c.prefix)
  }
}
