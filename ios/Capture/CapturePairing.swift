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
import UIKit

// FORK-ONLY. Stage 7: pairing with the sink from its token page (practice-sink src/admin.js). The
// page shows a QR code; the iPhone camera opens it as
//
//   tsurukame-capture://pair?address=https://…&token=…&certificate=AA:BB:…
//
// and this fills in the address, the token (Keychain) and the certificate pin in one go, so
// nothing is typed and no fingerprint is compared by eye: the certificate comes from the sink
// itself. Its own scheme, not upstream's `tsurukame`, which the App Store build also claims.
//
// Any app or web page can open a link, so nothing is kept without asking, the question names the
// host, and turning sending on is a separate choice in the same question.
enum CapturePairing {
  static let scheme = "tsurukame-capture"

  struct Request: Equatable {
    let address: String
    let token: String
    /// The sink's certificate fingerprint to pin; nil when the sink is plain HTTP.
    let certificate: String?
    /// For the question: `sink.example.com:8787`.
    let displayHost: String
    /// The sink's page was asked to let this phone import its history. Only for the question's
    /// wording: the sink's ping says whether it may.
    var importsHistory = false
  }

  /// The pairing request a link carries, or nil when it is not a well-formed one.
  static func parse(_ url: URL) -> Request? {
    guard url.scheme?.lowercased() == scheme, url.host?.lowercased() == "pair",
          let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems else {
      return nil
    }
    func value(_ name: String) -> String? {
      items.first { $0.name == name }?.value?.trimmingCharacters(in: .whitespacesAndNewlines)
    }
    guard let address = value("address"), let base = CapturePush.baseURL(address),
          let host = base.host,
          let token = value("token"), token.count >= 32,
          token.allSatisfy({ $0.isHexDigit }) else { return nil }
    let certificate = value("certificate").flatMap { $0.isEmpty ? nil : $0.uppercased() }
    if let certificate = certificate {
      let pairs = certificate.split(separator: ":")
      guard pairs.count == 32, pairs.allSatisfy({ $0.count == 2 && $0.allSatisfy(\.isHexDigit) })
      else { return nil }
    } else if base.scheme?.lowercased() == "https" {
      return nil // an https sink always has a certificate to pin
    }
    let port = base.port.map { ":\($0)" } ?? ""
    return Request(address: base.absoluteString, token: token, certificate: certificate,
                   displayHost: host + port, importsHistory: value("history") == "1")
  }

  /// Keeps the pairing. Sending is on only when `send`.
  static func apply(_ request: Request, send: Bool, store: CaptureStore? = CaptureStore.shared) {
    if request.address != CaptureSettings.pushAddress { store?.resetPushWatermark() }
    CaptureSettings.pushAddress = request.address
    PushToken.write(request.token)
    CaptureSettings.pushCertificate = request.certificate ?? ""
    if send {
      CaptureSettings.syncPlace = .server
    } else {
      CaptureSettings.pushEnabled = false // iCloud stays on, if it was
    }
  }

  /// Handles the link if it is a pairing one, asking first. Returns whether it was one.
  /// `importPage` makes the Sync page that imports as it opens; passed in because the Tests target
  /// compiles this file without the settings screens.
  static func handle(_ url: URL, window: UIWindow?,
                     importPage: @escaping () -> UIViewController) -> Bool {
    guard url.scheme?.lowercased() == scheme else { return false }
    // On a cold launch the window is not on screen yet; ask once it is.
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
      guard let presenter = topViewController(window?.rootViewController) else { return }
      guard let request = parse(url) else {
        alert(presenter, "Not a server's code",
              "It is not the server's code. Nothing changed.")
        return
      }
      let c = UIAlertController(title: "Connect to this server?",
                                message: "\(request.displayHost)\n\nWhile Sync is set to My server, everything " +
                                  "recorded, including what you typed and your notes, is sent " +
                                  "there after each review." +
                                  (CaptureSettings.syncPlace == .cloud
                                    ? " It stops going to iCloud, which keeps its copy." : "") +
                                  (request.importsHistory && hasNoAnswers
                                    ? "\n\nThis phone has no history yet, so yours is imported now."
                                    : ""),
                                preferredStyle: .alert)
      c.addAction(UIAlertAction(title: "Connect and sync", style: .default) { _ in
        apply(request, send: true)
        confirm(presenter, request, importPage)
      })
      c.addAction(UIAlertAction(title: "Connect, don't sync yet", style: .default) { _ in
        apply(request, send: false)
        confirm(presenter, request, importPage)
      })
      c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
      presenter.present(c, animated: true, completion: nil)
    }
    return true
  }

  /// Nothing answered on this phone yet, so there is nothing for an import to mix with.
  private static var hasNoAnswers: Bool {
    CaptureStore.shared.map { $0.answerSpan() == nil } ?? false
  }

  /// Checks the new pairing straight away, sends if sending is on, and says how it went. A new
  /// phone that the sink lets import its history starts on it, on the Sync page, which shows
  /// how far it has got.
  private static func confirm(_ presenter: UIViewController, _ request: Request,
                              _ importPage: @escaping () -> UIViewController) {
    CapturePush.testConnection(address: request.address, token: request.token) { result in
      DispatchQueue.main.async {
        switch result {
        case let .success(server):
          let sending = CaptureSettings.pushEnabled
          if sending, let store = CaptureStore.shared { CaptureSession.pushNew(store) }
          if server.mayRestore, hasNoAnswers {
            show(importPage(), over: presenter)
            return
          }
          alert(presenter, "Connected",
                "The server holds \(server.events) events." + (sending
                  ? " Sending what it does not have yet."
                  : " Choose My server in Capture settings, under Sync, when you want it.")
                  + (server.events > 0 && hasNoAnswers
                    ?
                    "\n\nNo answers are recorded on this phone yet. To bring your history here, " +
                    "use Import history, in Capture settings under Sync." : ""))
        case let .failure(error):
          alert(presenter, "Saved, but not connected",
                error.message + ". Try Test connection in Capture settings, under Sync.")
        }
      }
    }
  }

  private static func show(_ page: UIViewController, over presenter: UIViewController) {
    let nav = UINavigationController(rootViewController: page)
    nav.navigationBar.prefersLargeTitles = true
    page.navigationItem.rightBarButtonItem =
      UIBarButtonItem(systemItem: .done, primaryAction: UIAction { [weak nav] _ in
        nav?.dismiss(animated: true)
      })
    (topViewController(presenter) ?? presenter).present(nav, animated: true)
  }

  private static func alert(_ presenter: UIViewController, _ title: String, _ message: String) {
    let c = UIAlertController(title: title, message: message, preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "OK", style: .default, handler: nil))
    (topViewController(presenter) ?? presenter).present(c, animated: true, completion: nil)
  }

  private static func topViewController(_ root: UIViewController?) -> UIViewController? {
    var top = root
    while let presented = top?.presentedViewController { top = presented }
    return top
  }
}
