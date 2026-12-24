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
import XCTest

// FORK-ONLY (2026-11-30). The offline replay of the pair screen's tile finder, v8 against v9:
// every recorded account that named another item, put through both, with the learnt set as it
// was when the account was given. Each finder's whole ranked list is kept, not only the 8 shown.
// Skipped unless TILE_REPLAY_INPUT names the file
// utils/tile_replay/prepare.py wrote (passed to the test runner as
// TEST_RUNNER_TILE_REPLAY_INPUT). Writes one JSON line per account beside it (results.jsonl);
// utils/tile_replay/report.py turns them into the table. Neither file is in git: they hold what
// was typed.
class TileReplayTest: XCTestCase {
  private struct Input: Decodable {
    struct Account: Decodable {
      let event_id: String
      let kind: String
      let attempt_id: String
      let ts: String
      let chosen: [Int64]
      let chosen_via: [String]
      let candidate_source: String?
      let chosen_positions: [Int?]?
      let subject_id: Int64
      let subject_type: String?
      let axis: String
      let typed: String
    }

    let accounts: [Account]
    let learnt: [String: String]
    let subjects: [String]
  }

  func testReplayV8AgainstV9() throws {
    guard let path = ProcessInfo.processInfo.environment["TILE_REPLAY_INPUT"] else {
      throw XCTSkip("TILE_REPLAY_INPUT not set: see utils/tile_replay/prepare.py")
    }
    let input = try JSONDecoder().decode(Input.self,
                                         from: Data(contentsOf: URL(fileURLWithPath: path)))
    let subjects = input.subjects.compactMap { Data(base64Encoded: $0) }
      .compactMap { try? TKMSubject(serializedData: $0) }
    let provider = CandidateProvider(subjects: subjects)
    let started = input.learnt.compactMap { key, value in Int64(key).map { ($0, value) } }
    // Batch 3 C: the sink's kanji swaps over the same snapshot (practice-sink swaps.js), when
    // TILE_REPLAY_SWAPS names them: each account sees the ones from earlier days only.
    struct SwapRow: Decodable {
      let meant: Int64, given: Int64, word: Int64, source: String, day: String, attempt: String
    }
    let swapRows = try ProcessInfo.processInfo.environment["TILE_REPLAY_SWAPS"].map {
      try JSONDecoder().decode([SwapRow].self, from: Data(contentsOf: URL(fileURLWithPath: $0)))
    } ?? []

    var lines = [String]()
    for account in input.accounts {
      guard let asked = provider.subject(account.subject_id) else { continue }
      provider.learnt = Set(started.filter { $0.1 <= account.ts }.map { $0.0 })
      let axis: TaskType = account.axis == "reading" ? .reading : .meaning
      let blank = provider.isBlank(account.typed, axis: axis, asked: asked)
      // Every tile the finder makes, not only the 8 shown: where a missing item ranks matters.
      func all(_ finder: PairFinder) -> [PairTile] {
        blank ? [] : provider.pairTiles(forTypedText: account.typed, axis: axis, asked: asked,
                                        part: nil, limit: .max, finder: finder)
      }
      // v10 (batch 3): what was named before for this item and axis, from the earlier accounts of
      // other attempts (this attempt's in-review pick is left out: it is the answer here).
      provider.namedBefore = [:]
      provider.swaps = [:]
      let v10Plain = all(.v10)
      let day = String(account.ts.prefix(10))
      provider.swaps = Dictionary(grouping: swapRows
        .filter { $0.day < day && $0.attempt != account.attempt_id }
        .map { KanjiSwaps.Swap(meant: $0.meant, given: $0.given, word: $0.word,
                               named: $0.source == "named") }) { $0.meant }
      let key = NamedBeforeKey(account.subject_id, axis)
      provider.namedBefore = [key: Set(input.accounts
          .filter { $0.ts < account.ts && $0.subject_id == account.subject_id
            && $0.axis == account.axis && $0.attempt_id != account.attempt_id
          }
          .flatMap { $0.chosen })]
      let v8 = all(.v8), v9 = all(.v9), v10 = all(.v10)
      func of(_ finder: PairFinder) -> [PairTile] {
        finder == .v8 ? v8 : finder == .v9 ? v9 : v10
      }
      func tiles(_ finder: PairFinder) -> [[Int64]] { of(finder).map { $0.ids } }
      func sources(_ finder: PairFinder) -> [[String]] {
        of(finder).map { $0.candidate.sources.map { $0.rawValue }.sorted() }
      }
      let row: [String: Any] = [
        "event_id": account.event_id, "kind": account.kind, "attempt_id": account.attempt_id,
        "ts": account.ts, "subject_id": account.subject_id,
        "subject_type": account.subject_type ?? "", "axis": account.axis,
        "chosen": account.chosen, "chosen_via": account.chosen_via,
        "candidate_source": account.candidate_source ?? "",
        "recorded_positions": account.chosen_positions ?? [],
        "blank": blank,
        "v8": tiles(.v8), "v9": tiles(.v9), "v8_sources": sources(.v8),
        "v9_sources": sources(.v9),
        // Per v9 tile: the radical folded into it, when the radical was what the finder found.
        "v9_radical_found": v9.map { $0.radicalFound ? $0.radicalId ?? 0 : 0 },
        "v10": tiles(.v10), "v10_sources": sources(.v10),
        // Batch 3, B: the part the first pick stands in for, as the phone would record it.
        "part": account.chosen.first.flatMap {
          provider.partPick($0, typed: account.typed, axis: axis, asked: asked)
        }.map { ["meant": $0.meant, "given": $0.given, "position": $0.position, "via": $0.via] }
          ?? [:],
        // v10 without the history: the bands alone.
        "v10plain": v10Plain.map { $0.ids },
        "v10plain_sources": v10Plain.map { $0.candidate.sources.map { $0.rawValue }.sorted() },
        "v10_radical_found": v10.map { $0.radicalFound ? $0.radicalId ?? 0 : 0 },
      ]
      let data = try JSONSerialization.data(withJSONObject: row, options: [.sortedKeys])
      lines.append(String(data: data, encoding: .utf8)!)
    }
    let out = URL(fileURLWithPath: path).deletingLastPathComponent()
      .appendingPathComponent("results.jsonl")
    try (lines.joined(separator: "\n") + "\n").write(to: out, atomically: true, encoding: .utf8)
    XCTAssertFalse(lines.isEmpty)
  }
}
