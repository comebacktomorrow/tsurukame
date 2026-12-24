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

// The terrain slice: the part of kanji-terrain the reading split reads (ReadingSplit.swift), which
// brings its types and mix-ups to History. It comes inside the meaning bundle (Dave, 23 Dec), so
// fetching the meaning data fetches it. Until it is on the phone, History marks the sections that
// lack it with `network.slash` (Dave, 22 Dec). Capture settings › Terrain and labels shows its
// status and fetches it.

enum TerrainSlice {
  /// Whether the saved meaning bundle has the reading split's data, in this build's version.
  static var isOnPhone: Bool { ReadingSplitData.saved() != nil }

  /// Whether the meaning data can be fetched now: sending is on, and it isn't already coming.
  static var canDownload: Bool { CaptureSettings.pushEnabled && MeaningBundle.progress == nil }

  /// The settings row's status.
  static var status: String { isOnPhone ? "On this phone" : "Not on this phone yet" }

  /// The symbol on the right of a History section header: `network` when the section has all its
  /// data (`complete`), `network.slash` when it lacks some for want of the terrain. Tapping it
  /// calls `open` (Capture settings › Terrain and labels).
  static func headerButton(complete: Bool, open: @escaping () -> Void) -> UIView {
    let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
    let button = UIButton(type: .system)
    button.setImage(UIImage(systemName: complete ? "network" : "network.slash",
                            withConfiguration: config), for: .normal)
    button.tintColor = TKMStyle.Color.grey33
    button.contentHorizontalAlignment = .right
    button.accessibilityLabel = complete ? "Terrain: all here" : "Terrain: some missing"
    button.accessibilityHint = "Opens the terrain settings"
    button.addAction(UIAction { _ in open() }, for: .touchUpInside)
    NSLayoutConstraint.activate([
      button.widthAnchor.constraint(equalToConstant: 44),
      button.heightAnchor.constraint(equalToConstant: 22),
    ])
    return button
  }
}

/// `eye.slash` on the right of a section header that leaves something out for a running test
/// (HealthHold.swift), beside the terrain symbol where there is one (Dave, 23 Dec: "things that are
/// hiding data should probably say so"). Tapping it says what is left out. It never names the other
/// item, and never says whether an item is in a test.
enum HiddenMark {
  static let stats = "This item's health and history are hidden while a test that may include " +
    "it is running. They come back when it ends."
  static let others = "Some mistakes here are left out, because they name an item whose own " +
    "history is hidden for a running test. They come back when it ends."

  static func headerButton(_ message: String) -> UIView {
    let config = UIImage.SymbolConfiguration(pointSize: 12, weight: .semibold)
    let button = UIButton(type: .system)
    button.setImage(UIImage(systemName: "eye.slash", withConfiguration: config), for: .normal)
    button.tintColor = TKMStyle.Color.grey33
    button.contentHorizontalAlignment = .right
    button.accessibilityLabel = "Some data hidden for a test"
    button.accessibilityHint = "Says what is hidden"
    button.addAction(UIAction { [weak button] _ in
      var next: UIResponder? = button
      while let r = next, !(r is UIViewController) { next = r.next }
      let alert = UIAlertController(title: "Hidden for a test", message: message,
                                    preferredStyle: .alert)
      alert.addAction(UIAlertAction(title: "OK", style: .default))
      (next as? UIViewController)?.present(alert, animated: true)
    }, for: .touchUpInside)
    NSLayoutConstraint.activate([
      button.widthAnchor.constraint(equalToConstant: 44),
      button.heightAnchor.constraint(equalToConstant: 22),
    ])
    return button
  }

  /// The two symbols side by side, the terrain's at the edge; or the terrain's alone.
  static func beside(_ terrain: UIView, hides: Bool) -> UIView {
    guard hides else { return terrain }
    let hidden = headerButton(others)
    let stack = UIStackView(arrangedSubviews: [hidden, terrain])
    // Each button is 44 wide with its symbol at the right. Where they overlap a tap is the eye's:
    // the terrain's symbol is clear of it.
    stack.spacing = -16
    stack.bringSubviewToFront(hidden)
    return stack
  }
}
