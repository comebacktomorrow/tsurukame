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
import JavaScriptCore

// FORK-ONLY. Sumi's judge, run as it is (Draw/Data/draw-judge.js, pinned in draw-pins.json): no
// rule of judging is written in Swift. This passes a drawing in and reads the answer.
final class DrawJudge {
  /// What to change of the judge's own tuning, both for the copy and from memory, in the judge's
  /// names, e.g. `["recall": ["offset": 0.2]]`. Empty: exactly as Sumi judges a writing from
  /// memory. The only place it is set, and it is logged with every drawing.
  static let tuning: [String: [String: Double]] = [:]

  /// One stroke of the model, and what was found of it.
  struct StrokeResult: Codable, Equatable {
    var ref: Int
    /// The drawing's stroke, or nil: there is none.
    var user: Int?
    /// `ok`, `wrong`, `missing` or `joined`.
    var status: String
    var backwards: Bool?
    var score: Double
    var reasons: [String]
  }

  struct Extra: Codable, Equatable {
    var user: Int
    /// The model's stroke it is a piece of, if it is one.
    var split: Int?
  }

  struct TellReading: Codable, Equatable {
    struct By: Codable, Equatable {
      var tell: DrawData.Tell
      var v: Double?
      var side: String
    }

    var char: String
    /// `own`, `unclear`, `other` or `none`.
    var verdict: String
    var by: [By]
  }

  struct Other: Codable, Equatable {
    var char: String
    var score: Double
  }

  struct Result: Codable, Equatable {
    var version: Int
    var shape: Bool
    var orderOk: Bool
    var score: Double
    var strokes: [StrokeResult]
    var extra: [Extra]
    /// The drawing's strokes taken for slips of the finger.
    var dropped: [Int]
    var tells: [TellReading]
    /// The look-alike, when a drawing that failed is plainly it.
    var other: Other?
  }

  private struct Input: Encodable {
    struct Reference: Encodable {
      var char: String
      var paths: [String]
    }

    var char: String
    var paths: [String]
    var strokes: [[[Double]]]
    var side: Double
    var pxPerMm: Double
    var tuning: [String: [String: Double]]
    var tells: [DrawData.LookAlike]
    var others: [Reference]
  }

  private let data: DrawData
  private let context: JSContext
  private var models = [String: [[CGPoint]]]()

  /// nil if the script is missing or does not run.
  init?(data: DrawData, bundle: Bundle = .main) {
    guard let url = bundle.url(forResource: "draw-judge", withExtension: "js"),
          let script = try? String(contentsOf: url, encoding: .utf8), let context = JSContext()
    else { return nil }
    context.exceptionHandler = { _, error in
      NSLog("Draw: the judge failed: \(error?.toString() ?? "")")
    }
    context.evaluateScript(script)
    guard context.objectForKeyedSubscript("drawJudge")?.isObject == true else { return nil }
    self.data = data
    self.context = context
  }

  private func call(_ function: String, _ input: Data?) -> Data? {
    guard let json = input.flatMap({ String(data: $0, encoding: .utf8) }),
          let out = context.objectForKeyedSubscript(function)?.call(withArguments: [json]),
          out.isString else { return nil }
    return out.toString().data(using: .utf8)
  }

  /// The model's strokes, in units of the square's side.
  func model(_ character: String) -> [[CGPoint]] {
    if let model = models[character] { return model }
    guard let paths = data.strokes[character],
          let out = call("drawModel", try? JSONEncoder().encode(paths)),
          let strokes = try? JSONDecoder().decode([[[Double]]].self, from: out) else { return [] }
    let model = strokes.map { $0.map { CGPoint(x: $0[0], y: $0[1]) } }
    models[character] = model
    return model
  }

  /// Judge a drawing. `strokes`: points in the square, in points; `side`: the square's.
  func judge(_ strokes: [[CGPoint]], as character: String, against partner: String, side: CGFloat,
             pointsPerMm: CGFloat) -> Result? {
    guard let paths = data.strokes[character] else { return nil }
    let others = data.strokes[partner].map { [Input.Reference(char: partner, paths: $0)] } ?? []
    let input = Input(char: character, paths: paths,
                      strokes: strokes.map { $0.map { [Double($0.x), Double($0.y)] } },
                      side: Double(side), pxPerMm: Double(pointsPerMm), tuning: Self.tuning,
                      tells: data.lookAlikes[character] ?? [], others: others)
    return call("drawJudge", try? JSONEncoder().encode(input))
      .flatMap { try? JSONDecoder().decode(Result.self, from: $0) }
  }
}

/// What a drawing came to, in the log and in words.
enum DrawVerdict: String, Codable {
  case right
  /// Right in shape, the strokes in another order or direction.
  case order
  /// Passes, but what tells the pair apart is the other kanji's.
  case looksLike = "looks_like"
  /// Fails, and is plainly the other kanji.
  case isOther = "is_other"
  case wrong
  case gaveUp = "gave_up"
  /// The judge didn't run.
  case unjudged

  init(_ result: DrawJudge.Result?, partner: String, gaveUp: Bool = false) {
    if gaveUp {
      self = .gaveUp
    } else if let result = result {
      if result.shape {
        let other = result.tells.contains { $0.char == partner && $0.verdict == "other" }
        self = other ? .looksLike : result.orderOk ? .right : .order
      } else {
        self = result.other?.char == partner ? .isOther : .wrong
      }
    } else {
      self = .unjudged
    }
  }
}

/// The drawing screen's words about a drawing.
enum DrawWords {
  static func verdict(_ verdict: DrawVerdict, _ result: DrawJudge.Result?, drawn: Int,
                      partner: String) -> String {
    switch verdict {
    case .right: return "Right"
    case .order: return "Right shape, but not the usual stroke order"
    case .looksLike: return "Looks like \(partner)"
    case .isOther: return "That’s \(partner)"
    case .gaveUp: return "You didn’t know this one"
    case .unjudged: return "Couldn’t judge this one"
    case .wrong: return result.map { whatIsWrong($0, drawn: drawn) } ?? "Not right yet"
    }
  }

  /// The same for the copy. The look-alike is drawn from memory after it, so it isn't shown
  /// or named here.
  static func copied(_ verdict: DrawVerdict, _ result: DrawJudge.Result?, drawn: Int) -> String {
    switch verdict {
    case .looksLike, .isOther: return "Not quite. Look again at the model"
    default: return self.verdict(verdict, result, drawn: drawn, partner: "")
    }
  }

  private static func whatIsWrong(_ result: DrawJudge.Result, drawn: Int) -> String {
    let count = drawn - result.dropped.count, needs = result.strokes.count
    if count != needs {
      return "\(count) stroke\(count == 1 ? "" : "s"), but it has \(needs)"
    }
    let off = result.strokes.filter { $0.status != "ok" }.map { $0.ref + 1 }
    switch off.count {
    case 1: return "Stroke \(off[0]) isn’t right"
    case 2 ... 3:
      return "Strokes \(off.dropLast().map(String.init).joined(separator: ", ")) and " +
        "\(off.last!) aren’t right"
    default: return "Not right yet"
    }
  }

  /// What tells this kanji from the look-alike, from the table's surest difference: the stroke to
  /// mark, the two strokes it is read on (all numbered from 0), and what is so of them here.
  static func telling(_ tells: [DrawData.Tell]) -> (stroke: Int, named: Set<Int>, words: String)? {
    guard let tell = tells.first else { return nil }
    let i = tell.i + 1, j = tell.j + 1
    let named: Set = [tell.i, tell.j]
    let words: String
    switch tell.kind {
    case "longer":
      return tell.a > 0 ? (tell.i, named, "Stroke \(i) is longer than stroke \(j)")
        : (tell.j, named, "Stroke \(j) is longer than stroke \(i)")
    case "poke" where tell.a > tell.b, "cross" where tell.a > tell.b:
      words = "goes through"
    case "poke": words = tell.atStart == true ? "starts at" : "stops at"
    case "cross": words = "doesn’t go through"
    case "touch": words = tell.a > tell.b ? "touches" : "stays clear of"
    default: return nil
    }
    return (tell.i, named, "Stroke \(i) \(words) stroke \(j)")
  }
}
