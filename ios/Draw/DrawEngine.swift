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

// FORK-ONLY. The drawing screen's data and judge, loaded once and used only on this queue: reading
// the strokes, the log and the judge's work would each hold up the main thread.
final class DrawEngine {
  static let shared = DrawEngine()

  private let queue = DispatchQueue(label: "draw.engine", qos: .userInitiated)
  private lazy var judge = DrawData.shared.flatMap { DrawJudge(data: $0) }
  private lazy var source: String? = {
    struct Pins: Decodable { var commit: String }
    return Bundle.main.url(forResource: "draw-pins", withExtension: "json")
      .flatMap { try? Data(contentsOf: $0) }
      .flatMap { try? JSONDecoder().decode(Pins.self, from: $0) }?.commit
  }()

  /// The pair for a kanji's page, on the main thread; nil when it gets no Draw button.
  func findPair(for subject: TKMSubject, services: TKMServices,
                then: @escaping (DrawPair?) -> Void) {
    let client = services.localCachingClient!
    queue.async {
      let pair = DrawData.shared.flatMap {
        DrawPair.find(for: subject, client: client, store: CaptureStore.shared, data: $0)
      }
      DispatchQueue.main.async { then(pair) }
    }
  }

  /// The models of these kanji, in units of the square's side.
  func models(_ characters: [String], then: @escaping ([String: [[CGPoint]]]) -> Void) {
    queue.async { [self] in
      let models = Dictionary(uniqueKeysWithValues: Set(characters).map {
        ($0, judge?.model($0) ?? [])
      })
      DispatchQueue.main.async { then(models) }
    }
  }

  /// Judges a drawing and saves it.
  func judge(_ drawing: DrawSession.Drawing, in session: DrawSession,
             then: @escaping (DrawStore.Record?) -> Void) {
    queue.async { [self] in
      let record = session.judged(drawing, by: judge, source: source)
      if let record = record { DrawStore.shared?.save(record) }
      DispatchQueue.main.async { then(record) }
    }
  }

  func save(_ record: DrawStore.Record) {
    queue.async { DrawStore.shared?.save(record) }
  }
}
