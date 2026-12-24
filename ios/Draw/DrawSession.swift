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

import CoreGraphics
import Foundation

// FORK-ONLY. One time through the drawing screen, kept apart from the screen so the tests can hold
// it: copy the kanji, then draw it and its look-alike from memory in a random order, then compare.
// It judges and records each drawing. Not for the main thread, except `Step` and `words`.
struct DrawSession {
  enum Step: Equatable {
    case copy
    /// From memory: which of `order`.
    case memory(Int)
    case results

    var name: String { self == .copy ? "copy" : "memory" }
  }

  /// What the square hands over.
  struct Drawing {
    var strokes = [DrawStore.Stroke]()
    var side: CGFloat = 0
    var pointsPerMm: CGFloat = 0
    var undos = 0
    var clears = 0
    var gaveUp = false
  }

  let pair: DrawPair
  private(set) var step = Step.copy
  private(set) var order: [DrawPair.Kanji]
  /// The drawings from memory, by character.
  private(set) var results = [String: DrawStore.Record]()
  private var pairId = UUID().uuidString.lowercased()

  init(pair: DrawPair, shuffle: ([DrawPair.Kanji]) -> [DrawPair.Kanji] = { $0.shuffled() }) {
    self.pair = pair
    order = shuffle(pair.both)
  }

  /// What is being drawn now; nil once both are done.
  var current: DrawPair.Kanji? {
    switch step {
    case .copy: return pair.kanji
    case let .memory(index): return order[index]
    case .results: return nil
    }
  }

  /// "Draw: end". The meaning only: the kanji is not shown until its drawing is finished.
  var prompt: String {
    current.map { "\(step == .copy ? "Copy" : "Draw"): \($0.meaning.lowercased(with: nil))" } ?? ""
  }

  mutating func next() {
    switch step {
    case .copy: step = .memory(0)
    case let .memory(index): step = index + 1 < order.count ? .memory(index + 1) : .results
    case .results: break
    }
  }

  /// Both from memory once more, in a new order. The copy is not asked for again.
  mutating func again(shuffle: ([DrawPair.Kanji]) -> [DrawPair.Kanji] = { $0.shuffled() }) {
    order = shuffle(pair.both)
    results = [:]
    pairId = UUID().uuidString.lowercased()
    step = .memory(0)
  }

  mutating func keep(_ record: DrawStore.Record) {
    if record.step == Step.memory(0).name { results[record.char] = record }
  }

  /// Judges a drawing of what is asked now. Nothing is saved here.
  func judged(_ drawing: Drawing, by judge: DrawJudge?, source: String?,
              now: Date = Date()) -> DrawStore.Record? {
    guard let kanji = current else { return nil }
    let partner = pair.other(than: kanji)
    let ink = drawing.strokes.map { $0.points.map { CGPoint(x: $0[0], y: $0[1]) } }
    let result = drawing.gaveUp ? nil
      : judge?.judge(ink, as: kanji.character, against: partner.character, side: drawing.side,
                     pointsPerMm: drawing.pointsPerMm)
    return DrawStore.Record(id: UUID().uuidString.lowercased(),
                            at: CaptureJSON.timestamp(now), day: CaptureStore.day(for: now),
                            subjectId: kanji.subjectId, char: kanji.character, pairId: pairId,
                            partnerId: partner.subjectId, partner: partner.character,
                            step: step.name, prompt: prompt, strokes: drawing.strokes,
                            cellPoints: Double(drawing.side),
                            cellMm: Double(drawing.side / max(drawing.pointsPerMm, 0.1)),
                            judgeVersion: result?.version, judgeSource: source,
                            tuning: DrawJudge.tuning,
                            verdict: DrawVerdict(result, partner: partner.character,
                                                 gaveUp: drawing.gaveUp),
                            result: result, gaveUp: drawing.gaveUp, undos: drawing.undos,
                            clears: drawing.clears, judgeWrong: false)
  }
}
