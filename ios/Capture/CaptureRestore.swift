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

// FORK-ONLY. Restore from the sink (Dave, 2026-12-23; from iCloud, CaptureCloud.swift, which shares
// the progress and the all-or-nothing import here): a new phone, or one whose app was deleted,
// starts with an empty log, so History and Health have nothing to read. This downloads what the
// phones have sent (practice-sink READ-API.md, `capture-history`) into this phone's own log.
//
// - **The log stays the phone's.** Everything goes on reading it, offline, as before; the sink only
//   fills it, once, when asked.
// - **All or nothing.** The pages wait in a table of their own until the last has come. A cut-off
//   download changes nothing, and starting again is safe.
// - **Nothing here is replaced.** An event the log already has is left as it is, and what was
//   restored is never sent back (`CaptureStore`, schema 5).
// - **The sink decides who may ask.** Its token page has to allow this phone, for a day at a time.
enum CaptureRestore {
  static let didChange = Notification.Name("captureRestoreChanged")
  static let api = "capture-history"
  static let version = 1
  static let timeout: TimeInterval = 60

  enum Outcome: Equatable {
    case busy
    /// How many events were new here, of how many the sink holds.
    case restored(added: Int, total: Int)
    case failed(String)
  }

  struct Page: Equatable {
    let total: Int
    let next: String?
    let lines: [String]
  }

  static func parse(_ data: Data) -> Page? {
    guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
          json["api"] as? String == api, json["version"] as? Int == version,
          let total = json["total"] as? Int, let lines = json["lines"] as? [String]
    else { return nil }
    return Page(total: total, next: json["next"] as? String, lines: lines)
  }

  private static let queue = DispatchQueue(label: "capture.restore")
  private static let lock = NSLock()
  private static var running: Double?
  private static var got: Int?

  /// How far a restore has got, 0 to 1; nil when none is running.
  static var progress: Double? {
    lock.lock()
    defer { lock.unlock() }
    return running
  }

  /// How many events have come so far, for a copy that can't say how many there are (iCloud).
  static var count: Int? {
    lock.lock()
    defer { lock.unlock() }
    return got
  }

  /// Starts the one restore that may run; false when one is running.
  static func begin() -> Bool {
    lock.lock()
    let busy = running != nil
    if !busy { running = 0 }
    lock.unlock()
    if !busy { set(0) }
    return !busy
  }

  /// `nil` ends the restore.
  static func set(_ value: Double?, count: Int? = nil) {
    lock.lock()
    running = value
    got = count
    lock.unlock()
    DispatchQueue.main.async { NotificationCenter.default.post(name: didChange, object: nil) }
  }

  /// Restores from the sink this phone is paired with. `completion` runs off the main thread.
  static func run(store: CaptureStore, completion: @escaping (Outcome) -> Void) {
    guard let token = PushToken.read(),
          let url = CapturePush.eventsURL(CaptureSettings.pushAddress) else {
      completion(.failed("Connect to a server first."))
      return
    }
    let pinned = CertificatePin.session()
    run(store: store, url: url, token: token, session: pinned.session) { outcome in
      pinned.session.finishTasksAndInvalidate()
      if case .failed = outcome, pinned.delegate.refused != nil {
        completion(.failed("The server's certificate is not the one accepted."))
      } else {
        completion(outcome)
      }
    }
  }

  /// The core, with everything passed in.
  static func run(store: CaptureStore, url: URL, token: String, session: URLSession,
                  completion: @escaping (Outcome) -> Void) {
    guard begin() else {
      completion(.busy)
      return
    }
    queue.async {
      store.beginRestore()
      fetch(store: store, url: url, token: token, session: session, after: nil, got: 0) {
        set(nil)
        completion($0)
      }
    }
  }

  private static func fetch(store: CaptureStore, url: URL, token: String, session: URLSession,
                            after: String?, got: Int, finish: @escaping (Outcome) -> Void) {
    func fail(_ message: String) {
      store.beginRestore()
      finish(.failed(message))
    }
    var address = url
    if let after = after {
      let escaped = after.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? ""
      address = URL(string: url.absoluteString + "?after=" + escaped) ?? url
    }
    var request = URLRequest(url: address, cachePolicy: .reloadIgnoringLocalCacheData,
                             timeoutInterval: timeout)
    request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
    session.dataTask(with: request) { data, response, error in
      queue.async {
        if let error = error { return fail(error.localizedDescription + " Nothing was changed.") }
        switch (response as? HTTPURLResponse)?.statusCode ?? 0 {
        case 200: break
        case 401: return fail("The server refused the token.")
        case 403: return fail("The server has not allowed this phone to import. On its page, " +
            "choose Allow restore beside this phone, then try again.")
        case 404: return fail("This server cannot send history back yet. Update it first.")
        case let status: return fail("The server answered \(status). Nothing was changed.")
        }
        guard let page = data.flatMap(parse), page.next == nil || page.next != after else {
          return fail("The server's answer could not be read. Nothing was changed.")
        }
        guard store.stageRestored(page.lines) else {
          return fail("One of the server's events could not be read. Nothing was changed.")
        }
        let got = got + page.lines.count
        if let next = page.next {
          set(min(1, Double(got) / Double(max(page.total, 1))))
          fetch(store: store, url: url, token: token, session: session, after: next, got: got,
                finish: finish)
          return
        }
        guard let added = store.finishRestore() else {
          return fail("The history could not be written. Nothing was changed.")
        }
        DispatchQueue.main.async {
          NotificationCenter.default.post(name: .custodyCountsChanged, object: nil)
        }
        finish(.restored(added: added, total: got))
      }
    }.resume()
  }
}
