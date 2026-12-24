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

// FORK-ONLY. The daily files (`capture-YYYY-MM-DD.jsonl` in the app's Capture folder) that the app
// wrote after every review until 2026-12-23. The log holds every line of them, the device's backup
// holds the log, and the sink gives it back to a new phone (CaptureRestore.swift), so they were a
// third copy. They are left where they are until the learner deletes them (Capture settings › Log).
enum OldExportFiles {
  enum Outcome: Equatable {
    case deleted(Int)
    /// Some lines are nowhere in the log, or a file could not be read: nothing was deleted.
    case kept(String)

    var message: String {
      switch self {
      case let .deleted(n): return n == 1 ? "Deleted 1 file." : "Deleted \(n) files."
      case let .kept(why): return why
      }
    }
  }

  /// The daily files, by day. Nothing else in the folder is one, whoever put it there.
  static func all(in directory: URL = CaptureStore.exportDirectory) -> [URL] {
    let found = (try? FileManager.default.contentsOfDirectory(at: directory,
                                                              includingPropertiesForKeys: nil)) ??
      []
    return found.filter {
      $0.lastPathComponent.range(of: #"^capture-\d{4}-\d{2}-\d{2}\.jsonl$"#,
                                 options: .regularExpression) != nil
    }.sorted { $0.lastPathComponent < $1.lastPathComponent }
  }

  static func bytes(_ files: [URL]) -> Int64 {
    files.reduce(0) { total, file in
      let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber
      return total + (size?.int64Value ?? 0)
    }
  }

  /// Deletes them once the log is seen to hold every event in them. Only ever run from a tap.
  static func delete(checking store: CaptureStore,
                     in directory: URL = CaptureStore.exportDirectory) -> Outcome {
    let files = all(in: directory)
    guard let missing = store.eventsOnly(in: files) else {
      return .kept("One of the files could not be read, so nothing was deleted.")
    }
    guard missing.isEmpty else {
      return .kept((missing.count == 1 ? "1 event in these files is"
          : "\(missing.count) events in these files are") +
        " not in the log, so nothing was deleted.")
    }
    var deleted = 0
    for file in files {
      do {
        try FileManager.default.removeItem(at: file)
        deleted += 1
      } catch {
        NSLog("Capture: cannot delete \(file.lastPathComponent): \(error)")
      }
    }
    return deleted == files.count ? .deleted(deleted)
      : .kept("Deleted \(deleted) of \(files.count) files. The rest could not be deleted.")
  }
}
