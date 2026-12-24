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

import UIKit

// FORK-ONLY. The boxes in the Reviews card (ReviewBoxes.swift), one button per stack.

/// The row of boxes along the bottom of the phone's and the wide layout's Reviews cards.
final class ReviewBoxesRow: UIStackView {
  static let height: CGFloat = 52
  /// Its distance from the card's sides and bottom.
  static let bottom: CGFloat = 14
  private var open: ((LeechRules.Stack) -> Void)?

  init() {
    super.init(frame: .zero)
    spacing = 8
    distribution = .fillEqually
    isHidden = true
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func pin(to card: UIView) {
    translatesAutoresizingMaskIntoConstraints = false
    card.addSubview(self)
    NSLayoutConstraint.activate([
      leadingAnchor.constraint(equalTo: card.leadingAnchor, constant: Self.bottom),
      trailingAnchor.constraint(equalTo: card.trailingAnchor, constant: -Self.bottom),
      bottomAnchor.constraint(equalTo: card.bottomAnchor, constant: -Self.bottom),
      heightAnchor.constraint(equalToConstant: Self.height),
    ])
  }

  func show(_ boxes: [ReviewBoxes.Box], open: @escaping (LeechRules.Stack) -> Void) {
    self.open = open
    isHidden = boxes.isEmpty
    arrangedSubviews.forEach { $0.removeFromSuperview() }
    for box in boxes {
      let button = BoxButton(box)
      button.addAction(UIAction { [weak self] _ in self?.open?(box.stack) }, for: .touchUpInside)
      addArrangedSubview(button)
    }
  }

  private final class BoxButton: UIControl {
    init(_ box: ReviewBoxes.Box) {
      super.init(frame: .zero)
      backgroundColor = TKMStyle.Color.onNight.withAlphaComponent(0.14)
      layer.cornerRadius = 12
      layer.cornerCurve = .continuous

      let name = UILabel()
      name.text = box.name
      name.font = UIFont.systemFont(ofSize: 12, weight: .semibold)
      name.textColor = TKMStyle.Color.onNightSecondary
      let count = UILabel()
      count.text = box.count
      count.isHidden = box.count.isEmpty
      count.font = UIFont.monospacedDigitSystemFont(ofSize: 18, weight: .bold)
      count.textColor = TKMStyle.Color.onNight
      let text = UIStackView(arrangedSubviews: [name, count])
      text.axis = .vertical
      text.isUserInteractionEnabled = false
      text.translatesAutoresizingMaskIntoConstraints = false
      addSubview(text)
      for label in [name, count] {
        label.adjustsFontSizeToFitWidth = true
        label.minimumScaleFactor = 0.7
      }
      NSLayoutConstraint.activate([
        text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 12),
        text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -8),
        text.centerYAnchor.constraint(equalTo: centerYAnchor),
      ])
      isAccessibilityElement = true
      accessibilityTraits = .button
      accessibilityLabel = box.spoken
      accessibilityIdentifier = "reviewBox-\(box.stack.rawValue)"
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override var isHighlighted: Bool {
      didSet { alpha = isHighlighted ? 0.6 : 1 }
    }
  }
}
