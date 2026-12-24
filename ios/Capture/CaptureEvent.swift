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

// FORK-ONLY. Attempt capture: see CAPTURE.md at the repository root.
//
// Every captured event is one line of JSON in the producer-agnostic envelope the sink ingests
// (practice-data.md section 2): a client-made UUID, a timestamp, the device, a producer and a
// kind, with the payload's fields flattened alongside. Files written in this shape are read for
// years, so the envelope carries a version, and nothing here may depend on UIKit or on any other
// part of the app: the store, the exporter and their tests compile in isolation.

extension UUID {
  /// The one spelling of a UUID used anywhere in capture output: lowercase.
  var captureString: String { uuidString.lowercased() }
}

protocol CapturePayload: Encodable {
  /// The envelope's `kind`.
  static var kind: String { get }
}

struct CaptureEnvelope {
  static let producer = "tsurukame"
  /// Bump only for a change that cannot be read by code written against the old shape.
  static let version = 1

  let id: UUID
  let ts: Date
  let device: String
}

enum CaptureJSON {
  private static let timestampFormatter: ISO8601DateFormatter = {
    let f = ISO8601DateFormatter()
    f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
    f.timeZone = TimeZone(identifier: "UTC")
    return f
  }()

  /// UTC, millisecond precision: `2026-09-20T12:34:56.789Z`.
  static func timestamp(_ date: Date) -> String {
    timestampFormatter.string(from: date)
  }

  /// The instant as `timestamp` writes it, in seconds since 1970: what a reader of the line sees.
  static func wholeMilliseconds(_ date: Date) -> TimeInterval {
    let written = timestampFormatter.date(from: timestamp(date)) ?? date
    return (written.timeIntervalSince1970 * 1000).rounded() / 1000
  }

  /// One line, no trailing newline. Keys sorted, so a given event always encodes identically.
  static func line<P: CapturePayload>(_ payload: P, envelope: CaptureEnvelope) throws -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
    encoder.keyEncodingStrategy = .convertToSnakeCase
    encoder.dateEncodingStrategy = .custom { date, encoder in
      var container = encoder.singleValueContainer()
      try container.encode(timestamp(date))
    }
    let data = try encoder.encode(CaptureRecord(envelope: envelope, payload: payload))
    return String(decoding: data, as: UTF8.self)
  }
}

/// The envelope's fields and the payload's, in one flat object. Both encode into the same
/// keyed container, which is what flattens them.
private struct CaptureRecord<P: CapturePayload>: Encodable {
  let envelope: CaptureEnvelope
  let payload: P

  private enum Keys: String, CodingKey {
    case v, id, ts, device, producer, kind
  }

  func encode(to encoder: Encoder) throws {
    var c = encoder.container(keyedBy: Keys.self)
    try c.encode(CaptureEnvelope.version, forKey: .v)
    try c.encode(envelope.id.captureString, forKey: .id)
    try c.encode(envelope.ts, forKey: .ts)
    try c.encode(envelope.device, forKey: .device)
    try c.encode(CaptureEnvelope.producer, forKey: .producer)
    try c.encode(P.kind, forKey: .kind)
    try payload.encode(to: encoder)
  }
}
