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
import WaniKaniAPI

// FORK-ONLY. What `SubjectDetailsView` put on screen at a reveal (CAPTURE.md section 2.5).
//
// `SubjectDetailsView` fills one of these in as it renders, at the points where it decides what
// to show. That is the only honest source: what appears depends on filters inside it (a
// related subject missing from the cache, a level limit on look-alike kanji), and a copy of
// those rules kept elsewhere would drift from them.
struct RevealRender: Equatable {
  /// One other subject shown alongside the revealed one.
  struct Related: Encodable, Equatable {
    let id: Int64
    /// Where it appeared: `component` (the radicals or kanji chips), `used_in` (subjects that
    /// contain this one) or `similar` (visually similar kanji). None is ever hidden by "Show all
    /// information", so all are on screen at the reveal.
    let via: String
    /// Which of its axes the widget displays. A chip shows only the primary meaning; a row shows
    /// the reading and the meaning. Exposure is axis-bound: seeing a reading is strong evidence
    /// for a later reading question and close to none for a meaning question.
    let axes: [String]
  }

  /// Whether the revealed subject's own meaning and reading sections were visible at once.
  var meaningShown = true
  var readingShown = true
  /// Whether "Show all information" was offered, because something was hidden.
  var hidesUntilExpanded = false
  var related = [Related]()

  /// The axes a `SubjectModelItem` row shows for a subject, as it decides in `update()`.
  static func axes(ofRow subject: TKMSubject) -> [String] {
    switch subject.subjectType {
    case .radical:
      return ["meaning"]
    case .vocabulary:
      return (subject.readings.isEmpty ? [] : ["reading"]) +
        (subject.meanings.isEmpty ? [] : ["meaning"])
    default:
      return ["reading", "meaning"]
    }
  }

  mutating func addChips(ids: [Int64]) {
    related.append(contentsOf: ids.map { Related(id: $0, via: "component", axes: ["meaning"]) })
  }

  mutating func addRows(_ subjects: [TKMSubject], via: String) {
    related.append(contentsOf: subjects.map {
      Related(id: $0.id, via: via, axes: RevealRender.axes(ofRow: $0))
    })
  }
}
