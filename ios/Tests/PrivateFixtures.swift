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

/// FORK-ONLY. Test files that must not be in a public copy of this repository: made from WaniKani's
/// subjects, or from David's own answers and tests. Each is read from the private folder
/// (`FORK_PRIVATE_DIR`, BuildConfigs/Fork.xcconfig) if it is there, else from its old place in this
/// repository, and a test whose file is in neither is skipped and says which.
///
/// To move one: put it in the private folder under the name below, then delete it here.
enum PrivateFixtures {
  /// Every such file, by its name in the private folder, and its place here until it moves.
  /// One that is only ever in the private folder isn't listed: "item-lens.json", the lens's
  /// vectors for real items (ItemLensTest), is an extra to the made-up ones here.
  static let here = ["test-plan.json": "TestPlan/test-plan.json"]

  private static let ios = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .deletingLastPathComponent() // ios

  /// The private folder this build was given, or nil.
  static let directory: URL? = {
    let path = Bundle(for: PrivateFixturesTest.self)
      .object(forInfoDictionaryKey: "ForkPrivateDir") as? String ?? ""
    return path.isEmpty ? nil : URL(fileURLWithPath: path, isDirectory: true)
  }()

  static func url(_ name: String) throws -> URL {
    try url(name, in: directory, ios: ios)
  }

  static func url(_ name: String, in directory: URL?, ios: URL) throws -> URL {
    let places = [directory?.appendingPathComponent(name),
                  here[name].map { ios.appendingPathComponent($0) }].compactMap { $0 }
    guard let found = places.first(where: { FileManager.default.fileExists(atPath: $0.path) })
    else {
      throw XCTSkip("\(name) is a private test file, not in this repository: set " +
        "FORK_PRIVATE_DIR in BuildConfigs/Local.xcconfig to a folder that has it")
    }
    return found
  }

  static func data(_ name: String) throws -> Data { try Data(contentsOf: url(name)) }

  /// The running tests' plan, for a test of the days it holds.
  static func plan() throws -> TestPlan {
    let data = try self
      .data("test-plan.json") // on its own: a skip inside an XCTUnwrap is a failure
    return try XCTUnwrap(TestPlan.parse(data), "the plan is invalid")
  }

  /// The made-up plan that shows the format.
  static func examplePlan() throws -> TestPlan {
    let data = try Data(contentsOf: ios.appendingPathComponent("TestPlan/example-test-plan.json"))
    return try XCTUnwrap(TestPlan.parse(data), "the example is invalid")
  }
}

extension XCTestCase {
  /// For a test of what a running test holds back, in an app that has none: David's plan until the
  /// test ends, or a skip where it isn't. `anyPlan`: the made-up one will do. An app with a plan of
  /// its own keeps it.
  func needsPlan(anyPlan: Bool = false) throws {
    guard TestPlan.hasNoTests else { return }
    let saved = TestPlan.current
    let plan = try anyPlan ? PrivateFixtures.examplePlan() : PrivateFixtures.plan()
    addTeardownBlock { TestPlan.current = saved }
    TestPlan.current = plan
  }
}

class PrivateFixturesTest: XCTestCase {
  func testThePrivateFolderComesFirstThenThisRepositoryThenASkip() throws {
    let root = FileManager.default.temporaryDirectory
      .appendingPathComponent("private-fixtures-\(UUID().uuidString)")
    addTeardownBlock { try? FileManager.default.removeItem(at: root) }
    let own = root.appendingPathComponent("own"), ios = root.appendingPathComponent("ios")
    let name = "test-plan.json"
    let old = ios.appendingPathComponent("TestPlan/\(name)")
    for folder in [own, old.deletingLastPathComponent()] {
      try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }
    XCTAssertThrowsError(try PrivateFixtures.url(name, in: own, ios: ios)) {
      XCTAssertTrue($0 is XCTSkip, "skipped, not failed")
    }
    try Data().write(to: old)
    XCTAssertEqual(try PrivateFixtures.url(name, in: own, ios: ios).path, old.path)
    XCTAssertEqual(try PrivateFixtures.url(name, in: nil, ios: ios).path, old.path)
    try Data().write(to: own.appendingPathComponent(name))
    XCTAssertEqual(try PrivateFixtures.url(name, in: own, ios: ios).path,
                   own.appendingPathComponent(name).path)
    // One with no place here is found in the private folder alone.
    let extra = "item-lens.json"
    XCTAssertThrowsError(try PrivateFixtures.url(extra, in: own, ios: ios)) {
      XCTAssertTrue($0 is XCTSkip, "skipped, not failed")
    }
    try Data().write(to: own.appendingPathComponent(extra))
    XCTAssertEqual(try PrivateFixtures.url(extra, in: own, ios: ios).path,
                   own.appendingPathComponent(extra).path)
  }
}
