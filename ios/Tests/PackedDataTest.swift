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
import XCTest

/// FORK-ONLY. Meaning data and a small model that come with the app (PackedData/README.md): which
/// copy is used, that the packed ones are only read, and what the settings say of them.
class PackedDataTest: XCTestCase {
  private var directory: URL!
  private var saved: (bundle: URL?, models: URL?, push: Bool, choice: String?)!

  override func setUpWithError() throws {
    saved = (MeaningBundle.packedURL, MeaningModels.packedRoot, CaptureSettings.pushEnabled,
             MeaningModels.choice)
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("packed-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
  }

  override func tearDownWithError() throws {
    MeaningBundle.packedURL = saved.bundle
    MeaningModels.packedRoot = saved.models
    CaptureSettings.pushEnabled = saved.push
    MeaningModels.choice = saved.choice
    try? FileManager.default.removeItem(at: directory)
  }

  private func bundle(_ name: String, format: String = "meaning_bundle_v1",
                      labels: String = MeaningLabels.version, split: String? = "split_data_v1",
                      links: Bool = true) throws -> URL {
    let url = directory.appendingPathComponent(name)
    try? FileManager.default.removeItem(at: url)
    let db = FMDatabase(url: url)
    XCTAssertTrue(db.open())
    defer { db.close() }
    var meta = ["format": format, "label_version": labels, "terrain": "made-up"]
    meta["split_data"] = split
    if links {
      meta["link_types"] = #"["visually_similar"]"#
      XCTAssertTrue(db
        .executeStatements("CREATE TABLE link_types (a INTEGER, b INTEGER, mask INTEGER, PRIMARY KEY (a, b))"))
    }
    XCTAssertTrue(db.executeStatements("CREATE TABLE meta (key TEXT PRIMARY KEY, value TEXT)"))
    for (k, v) in meta {
      XCTAssertTrue(db.executeUpdate("INSERT INTO meta VALUES (?, ?)", withArgumentsIn: [k, v]))
    }
    return url
  }

  // MARK: - Which meaning data

  func testWithNothingPackedItIsAlwaysTheDownload() throws {
    let missing = directory.appendingPathComponent("none.sqlite")
    XCTAssertEqual(MeaningBundle.choose(downloaded: missing, packed: nil), .downloaded)
    XCTAssertEqual(try MeaningBundle.choose(downloaded: bundle("old", labels: "meaning_labels_v1"),
                                            packed: nil), .downloaded)
    MeaningBundle.packedURL = nil
    XCTAssertEqual(MeaningBundle.fileURL, MeaningBundle.downloadedURL)
  }

  func testADownloadWinsUnlessItLacksSomethingThePackedOneHas() throws {
    let packed = try bundle("packed")
    func choice(_ downloaded: URL?) -> MeaningBundle.Source {
      MeaningBundle.choose(downloaded: downloaded, packed: packed)
    }
    XCTAssertEqual(choice(nil), .packed)
    XCTAssertEqual(choice(directory.appendingPathComponent("none.sqlite")), .packed)
    XCTAssertEqual(try choice(bundle("same")), .downloaded)
    XCTAssertEqual(try choice(bundle("a", labels: "meaning_labels_v1")), .packed, "older rules")
    XCTAssertEqual(try choice(bundle("b", format: "meaning_bundle_v0")), .packed)
    XCTAssertEqual(try choice(bundle("c", split: nil)), .packed, "no reading split")
    XCTAssertEqual(try choice(bundle("d", links: false)), .packed, "no links table")
    let damaged = directory.appendingPathComponent("e")
    try Data("not a database".utf8).write(to: damaged)
    XCTAssertEqual(choice(damaged), .packed)
    // What neither has is no reason to turn a download down.
    let plain = try bundle("plain", split: nil, links: false)
    XCTAssertEqual(try MeaningBundle.choose(downloaded: bundle("f", split: nil, links: false),
                                            packed: plain), .downloaded)
  }

  func testAReplacedDownloadIsLookedAtAgain() throws {
    let packed = try bundle("packed")
    XCTAssertEqual(try MeaningBundle.choose(downloaded: bundle("d", split: nil), packed: packed),
                   .packed)
    XCTAssertEqual(try MeaningBundle.choose(downloaded: bundle("d"), packed: packed), .downloaded)
  }

  /// The app's own folder can't be written to, so nothing may be made beside the file.
  func testThePackedFileIsOnlyRead() throws {
    let folder = directory.appendingPathComponent("app")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let packed = folder.appendingPathComponent("meaning-bundle.sqlite")
    try FileManager.default.copyItem(at: bundle("source"), to: packed)
    let before = try Data(contentsOf: packed)
    try FileManager.default.setAttributes([.posixPermissions: 0o444], ofItemAtPath: packed.path)
    try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: folder.path)
    defer {
      try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.path)
    }
    XCTAssertEqual(MeaningBundle.parts(of: packed), [.labels, .readingSplit, .links])
    XCTAssertNotNil(ReadingSplitData.saved(url: packed))
    XCTAssertTrue(MeaningBundle.hasLinkTypes(url: packed))
    XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: folder.path),
                   ["meaning-bundle.sqlite"])
    XCTAssertEqual(try Data(contentsOf: packed), before)
  }

  /// Every reader goes through the one choice: only MeaningBundle.swift knows of the two places.
  func testOnlyMeaningBundleKnowsWhereTheFilesAre() throws {
    let capture = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
      .deletingLastPathComponent().appendingPathComponent("Capture")
    let files = try FileManager.default.contentsOfDirectory(atPath: capture.path)
      .filter { $0.hasSuffix(".swift") }
    for word in ["meaning-bundle.sqlite", "MeaningBundle.packedURL",
                 "MeaningBundle.downloadedURL"] {
      let knowing = try files.filter {
        try String(contentsOf: capture.appendingPathComponent($0), encoding: .utf8).contains(word)
      }
      XCTAssertTrue(Set(knowing).isSubset(of: ["MeaningBundle.swift"]), "\(word): \(knowing)")
    }
  }

  // MARK: - The model

  private func model(_ name: String, text: String = "weights") throws -> URL {
    let folder = directory.appendingPathComponent("models/\(name)")
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    let file = folder.appendingPathComponent("weights.bin")
    try Data("weights".utf8).write(to: file)
    let sha = try XCTUnwrap(MeaningModels.sha256(of: file))
    try JSONSerialization.data(withJSONObject: [
      "format": "meaning_model_v1", "name": name, "bytes": 7,
      "files": [["path": "weights.bin", "size": 7, "sha256": sha]],
    ]).write(to: folder.appendingPathComponent("manifest.json"))
    try Data(text.utf8).write(to: file)
    return folder
  }

  func testWithNoPackedModelTheSmallOneIsFetched() {
    MeaningModels.packedRoot = directory
    MeaningModels.choice = nil
    CaptureSettings.pushEnabled = false
    XCTAssertEqual(MeaningModels.options.first?.name, MeaningModels.packedName)
    XCTAssertNotNil(MeaningModels.publicSource(MeaningModels.packedName))
  }

  /// One row for the small model, wherever its files are; a downloaded copy is the one read.
  func testAPackedAndADownloadedCopyAreOneModel() throws {
    let name = MeaningModels.packedName
    let app = try model(name)
    MeaningModels.packedRoot = app.deletingLastPathComponent()
    let own = try XCTUnwrap(MeaningModels.directory(name))
    try XCTSkipIf(FileManager.default.fileExists(atPath: own.path), "this simulator has the model")
    addTeardownBlock { try? FileManager.default.removeItem(at: own) }
    try FileManager.default.createDirectory(at: own.deletingLastPathComponent(),
                                            withIntermediateDirectories: true)
    try FileManager.default.copyItem(at: app, to: own)
    for push in [true, false] {
      CaptureSettings.pushEnabled = push
      XCTAssertEqual(MeaningModels.options.filter { $0.name == name }.map { $0.title },
                     ["Small model, in the app"])
    }
    XCTAssertEqual(MeaningModels.folder(name)?.path, own.path)
    XCTAssertEqual(MeaningModels.compiledURL(name, in: own)?.path,
                   own.appendingPathComponent("compiled.mlmodelc").path)
    MeaningModels.remove(name)
    XCTAssertEqual(MeaningModels.folder(name)?.path, app.path, "the app's own copy stays")
  }

  func testAPackedModelIsOfferedFirstAndReadWhereItIs() throws {
    let folder = try model(MeaningModels.packedName)
    MeaningModels.packedRoot = folder.deletingLastPathComponent()
    let name = MeaningModels.packedName
    XCTAssertEqual(MeaningModels.options.first?.name, name)
    XCTAssertEqual(MeaningModels.folder(name)?.path, folder.path)
    let compiled = try XCTUnwrap(MeaningModels.compiledURL(name, in: folder))
    XCTAssertFalse(compiled.path.hasPrefix(folder.path), "never written into the app")
    // A downloaded one is compiled beside its files, as before.
    let other = directory.appendingPathComponent("elsewhere")
    XCTAssertEqual(MeaningModels.compiledURL("bge-small-v2", in: other)?.path,
                   other.appendingPathComponent("compiled.mlmodelc").path)
  }

  func testAPackedModelsFilesAreCheckedByTheirHash() throws {
    XCTAssertTrue(try MeaningModels.filesMatch(in: model("good")))
    XCTAssertFalse(try MeaningModels.filesMatch(in: model("changed", text: "weightz")))
    XCTAssertFalse(MeaningModels.filesMatch(in: directory), "no manifest")
  }

  // MARK: - What the settings say

  func testTheSettingsSayWhereTheDataCameFrom() {
    let fetched = MeaningBundle.footer(packed: false, sending: true)
    let neither = MeaningBundle.footer(packed: false, sending: false)
    XCTAssertTrue(neither.contains("while Sync is on"))
    XCTAssertFalse(neither.contains("your server"), "there may not be one")
    XCTAssertTrue(fetched.contains("Fetched from your server"))
    let alone = MeaningBundle.footer(packed: true, sending: false)
    XCTAssertTrue(alone.contains("came with the app"))
    XCTAssertFalse(alone.contains("fetched"), "there is nothing to fetch it from")
    XCTAssertTrue(MeaningBundle.footer(packed: true, sending: true).contains("came with the app"))
  }
}
