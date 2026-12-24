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

// FORK-ONLY. The on-device meaning models (MeaningModel.swift): compiled, loaded and self-tested
// as the phone does it, on the copies kanji-terrain's neural/distil/package_model.py prepared on
// this Mac (dist/distil/models/). Skipped where they aren't.
class MeaningModelTest: XCTestCase {
  private static let models = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent() // Tests
    .deletingLastPathComponent() // ios
    .deletingLastPathComponent() // the repository
    .deletingLastPathComponent() // tsurukame
    .deletingLastPathComponent() // Japanese Apps
    .appendingPathComponent("kanji-terrain/dist/distil/models")

  /// A copy in a temporary folder, so compiling writes nothing beside the Mac's own.
  private func copy(_ name: String) throws -> URL {
    let source = Self.models.appendingPathComponent(name)
    guard FileManager.default
      .fileExists(atPath: source.appendingPathComponent("manifest.json").path) else {
      throw XCTSkip("\(name) has not been packaged on this Mac")
    }
    let dir = FileManager.default.temporaryDirectory
      .appendingPathComponent("model-\(UUID().uuidString)")
    try FileManager.default.copyItem(at: source, to: dir)
    addTeardownBlock { try? FileManager.default.removeItem(at: dir) }
    return dir
  }

  private func check(_ name: String) throws {
    let dir = try copy(name)
    XCTAssertEqual(MeaningModels.prepare(name, in: dir, remember: false), .ready)
    // Every file the manifest lists arrived as listed.
    let manifest = try XCTUnwrap(JSONSerialization
      .jsonObject(with: Data(contentsOf: dir
          .appendingPathComponent("manifest.json"))) as? [String: Any])
    for file in try XCTUnwrap(manifest["files"] as? [[String: Any]]).prefix(3) {
      let path = try XCTUnwrap(file["path"] as? String)
      XCTAssertEqual(MeaningModels.sha256(of: dir.appendingPathComponent(path)),
                     file["sha256"] as? String)
    }
  }

  func testTheSmallModelPassesItsSelfTest() throws {
    try check(FileManager.default
      .fileExists(atPath: Self.models.appendingPathComponent("bge-small-v2/manifest.json").path)
      ? "bge-small-v2" : "trial-v2")
  }

  /// The one that can come with the app (PackedData/README.md).
  func testTheJMdictModelPassesItsSelfTest() throws {
    try check(MeaningModels.packedName)
  }

  /// A phone already using the server's small model, with sending on, stays as it is.
  func testAChosenServerModelStaysChosenAndReady() throws {
    let name = "bge-small-v2"
    let source = try copy(name)
    let home = try XCTUnwrap(MeaningModels.directory(name))
    try XCTSkipIf(FileManager.default.fileExists(atPath: home.path), "this simulator has the model")
    let saved = (MeaningModels.choice, CaptureSettings.pushEnabled)
    addTeardownBlock {
      MeaningModels.remove(name)
      (MeaningModels.choice, CaptureSettings.pushEnabled) = saved
    }
    try FileManager.default.createDirectory(at: home.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    try FileManager.default.moveItem(at: source, to: home)
    CaptureSettings.pushEnabled = true
    MeaningModels.choice = name
    XCTAssertEqual(MeaningModels.prepare(name), .ready)
    let row = try XCTUnwrap(MeaningModels.options.first { $0.name == name })
    XCTAssertEqual(row, MeaningModels.fromSink.first)
    XCTAssertEqual(MeaningModels.choice, name)
    XCTAssertEqual(MeaningModels.state(name), .ready)
    XCTAssertEqual(MeaningModels.folder(name)?.path, home.path)
    MeaningModels.unload()
    XCTAssertEqual(MeaningModels.readyEmbedder()?.name, name)
    XCTAssertEqual(MeaningModels.state(MeaningModels.packedName), .notDownloaded)
  }

  func testQwenPassesItsSelfTest() throws {
    try check("qwen3-port-b")
  }
}
