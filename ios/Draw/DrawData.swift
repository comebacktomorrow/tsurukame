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

// FORK-ONLY. The files the drawing screen needs, all in the app (Draw/Data, made by
// Draw/Tools/build.mjs): KanjiVG's strokes, and the table of what tells look-alikes apart. Neither
// holds anything about the person using the app, nor anything of WaniKani's.
struct DrawData {
  /// One thing that differs between two kanji, read on two strokes (numbered from 0).
  struct Tell: Codable, Equatable {
    /// `poke` or `cross`: stroke `i` runs past stroke `j`, or not. `touch`: its end sits on `j`, or
    /// not. `longer`: which of the two is.
    var kind: String
    var i: Int
    var j: Int
    var atStart: Bool?
    /// This kanji's own value, then the look-alike's.
    var a: Double
    var b: Double
    var size: Double
  }

  struct LookAlike: Codable, Equatable {
    var c: String
    /// The size at which a drawing of one passes as the other: `check`, or the smaller `grid15`.
    var at: String
    var tells: [Tell]
  }

  /// Each kanji's strokes as SVG paths, in order.
  let strokes: [String: [String]]
  let lookAlikes: [String: [LookAlike]]

  func tells(_ character: String, against other: String) -> [Tell] {
    lookAlikes[character]?.first { $0.c == other }?.tells ?? []
  }

  /// The app's copy, read once, the first time it is asked for; nil if a file can't be read.
  static let shared = DrawData(bundle: .main)

  init?(bundle: Bundle) {
    struct Strokes: Decodable { var strokes: [String: [String]] }
    struct Tells: Decodable { var pairs: [String: [LookAlike]] }
    func read<T: Decodable>(_ name: String, as _: T.Type) -> T? {
      bundle.url(forResource: name, withExtension: "json")
        .flatMap { try? Data(contentsOf: $0) }
        .flatMap { try? JSONDecoder().decode(T.self, from: $0) }
    }
    guard let strokes = read("draw-strokes", as: Strokes.self),
          let tells = read("draw-tells", as: Tells.self) else {
      NSLog("Draw: the stroke data can't be read")
      return nil
    }
    self.strokes = strokes.strokes
    lookAlikes = tells.pairs
  }
}
