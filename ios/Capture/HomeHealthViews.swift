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

// FORK-ONLY. What the home screen's graph by health draws besides the graph (HomeHealth.swift).

/// One line split into coloured parts, with the count under each: what the graph's other view
/// adds up to over the next 24 hours. A tap on it flips the two, as `HomeFlipButton` does.
final class HomeSplitBar: UIControl {
  struct Part: Equatable {
    var name: String
    var count: Int
    var color: UIColor
  }

  static let height: CGFloat = 58

  private let titleLabel = UILabel()
  private let line = Line()

  override init(frame: CGRect) {
    super.init(frame: frame)
    titleLabel.font = .systemFont(ofSize: 13)
    titleLabel.textColor = TKMStyle.Color.grey33
    let rule = UIView()
    rule.backgroundColor = TKMStyle.Color.separator
    for view in [rule, titleLabel, line] {
      view.isUserInteractionEnabled = false
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      rule.topAnchor.constraint(equalTo: topAnchor),
      rule.leadingAnchor.constraint(equalTo: leadingAnchor),
      rule.trailingAnchor.constraint(equalTo: trailingAnchor),
      rule.heightAnchor.constraint(equalToConstant: 1),
      titleLabel.topAnchor.constraint(equalTo: rule.bottomAnchor, constant: 7),
      titleLabel.leadingAnchor.constraint(equalTo: leadingAnchor),
      line.topAnchor.constraint(equalTo: titleLabel.bottomAnchor, constant: 6),
      line.leadingAnchor.constraint(equalTo: leadingAnchor),
      line.trailingAnchor.constraint(equalTo: trailingAnchor),
      line.bottomAnchor.constraint(equalTo: bottomAnchor),
    ])
    isAccessibilityElement = true
    accessibilityTraits = .button
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// `parts` nil: still being worked out, an empty line that does nothing.
  func show(_ view: HomeHealth.View, parts: [Part]?) {
    let name = view == .health ? "Health" : "Level"
    titleLabel.text = "\(name), next 24 hours"
    line.parts = (parts ?? []).filter { $0.count > 0 }
    isEnabled = parts != nil
    accessibilityLabel = "\(name), next 24 hours: " + (parts == nil ? "loading"
      : line.parts.isEmpty ? "no reviews"
      : line.parts.map { "\($0.count) \($0.name)" }.joined(separator: ", "))
    accessibilityHint = "Shows the graph by \(name.lowercased())"
  }

  override var isHighlighted: Bool {
    didSet { alpha = isHighlighted ? 0.5 : 1 }
  }

  private final class Line: UIView {
    var parts = [Part]() { didSet { setNeedsDisplay() } }

    override init(frame: CGRect) {
      super.init(frame: frame)
      isOpaque = false
      backgroundColor = .clear
      contentMode = .redraw
    }

    @available(*, unavailable) required init?(coder _: NSCoder) {
      fatalError("init(coder:) has not been implemented")
    }

    override func draw(_: CGRect) {
      let bar = CGRect(x: 0, y: 0, width: bounds.width, height: 10)
      UIBezierPath(roundedRect: bar, cornerRadius: 5).addClip()
      TKMStyle.Color.grey80.resolvedColor(with: traitCollection).setFill()
      if parts.isEmpty { UIRectFill(bar) }
      let gap: CGFloat = 2
      let font = UIFont.systemFont(ofSize: 12, weight: .bold)
      let texts = parts.map { part in
        NSAttributedString(string: "\(part.count)", attributes: [
          .font: font, .foregroundColor: ink(part.color),
        ])
      }
      let widths = HomeHealth.widths(parts.map { $0.count },
                                     minimums: texts.map { ceil($0.size().width) + 4 },
                                     total: bounds.width - gap * CGFloat(max(parts.count - 1, 0)))
      var x: CGFloat = 0
      var origins = [CGFloat]()
      for (part, width) in zip(parts, widths) {
        part.color.resolvedColor(with: traitCollection).setFill()
        UIRectFill(CGRect(x: x, y: 0, width: width, height: bar.height))
        origins.append(x)
        x += width + gap
      }
      UIGraphicsGetCurrentContext()?.resetClip()
      for (text, x) in zip(texts, origins) { text.draw(at: CGPoint(x: x, y: bar.maxY + 4)) }
    }

    /// The part's colour as text: lighter in dark mode, where the fills are too dark to read.
    private func ink(_ color: UIColor) -> UIColor {
      let c = color.resolvedColor(with: traitCollection)
      guard traitCollection.userInterfaceStyle == .dark else { return c }
      var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
      c.getRed(&r, green: &g, blue: &b, alpha: &a)
      return UIColor(red: r + (1 - r) * 0.45, green: g + (1 - g) * 0.45, blue: b + (1 - b) * 0.45,
                     alpha: a)
    }

    override func traitCollectionDidChange(_ previous: UITraitCollection?) {
      super.traitCollectionDidChange(previous)
      setNeedsDisplay()
    }
  }
}

/// At the graph's top left: a tap shows the other view (Dave, 2026-12-22). An icon in the style of
/// the line opposite it, "+19 in the next 24 hours"; the bar's title and the key say which view it
/// is.
final class HomeFlipButton: UIButton {
  init(font: UIFont, color: UIColor) {
    super.init(frame: .zero)
    var config = UIButton.Configuration.plain()
    // The first is iOS 18's; the second is what it was called before.
    config.image = UIImage(systemName: "arrow.trianglehead.2.clockwise.rotate.90")
      ?? UIImage(systemName: "arrow.triangle.2.circlepath")
    config.preferredSymbolConfigurationForImage = .init(font: font)
    config.contentInsets = .zero
    config.baseForegroundColor = color
    configuration = config
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func show(_ view: HomeHealth.View) {
    let name = view == .health ? "Health" : "Level"
    accessibilityLabel = "Graph by \(name.lowercased())"
    accessibilityHint = "Shows it by \(view == .health ? "level" : "health")"
  }

  /// Small to look at, 44 points to touch.
  override func point(inside point: CGPoint, with _: UIEvent?) -> Bool {
    bounds.insetBy(dx: min(0, (bounds.width - 44) / 2) - 8,
                   dy: min(0, (bounds.height - 44) / 2)).contains(point)
  }
}

extension ItemHealth.Verdict {
  /// Grey for no grade.
  var graphColor: UIColor { grade?.color ?? .systemGray }
}

/// The health view's colour key: the four grades, and the items it is too early to grade when there
/// are any. One line where they fit (iPhones 375 points wide and up); narrower, "Too early" goes on
/// a second (`HomeHealth.Key`).
final class HomeHealthKey: UIStackView {
  private let first = HomeHealthKey.row()
  private let second = HomeHealthKey.row()
  private let tooEarly = HomeHealthKey.pair(.tooEarly)

  init() {
    super.init(frame: .zero)
    axis = .vertical
    alignment = .leading
    spacing = HomeHealth.Key.lineGap
    for grade in ItemHealth.Grade.allCases {
      first.addArrangedSubview(Self.pair(.graded(grade)))
    }
    addArrangedSubview(first)
    addArrangedSubview(second)
    isAccessibilityElement = false
    accessibilityElementsHidden = true
    isUserInteractionEnabled = false
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func show(_ hours: [HomeHealth.Counts], width: CGFloat) {
    let gap = HomeHealth.Key.gap(in: width)
    first.spacing = gap ?? HomeHealth.Key.gaps.upperBound
    (gap == nil ? second : first).addArrangedSubview(tooEarly)
    tooEarly.isHidden = !HomeHealth.Key.hasTooEarly(hours)
    second.isHidden = gap != nil || tooEarly.isHidden
  }

  private static func row() -> UIStackView {
    let row = UIStackView()
    row.heightAnchor.constraint(equalToConstant: HomeHealth.Key.line).isActive = true
    return row
  }

  private static func pair(_ verdict: ItemHealth.Verdict) -> UIStackView {
    let square = UIView()
    square.backgroundColor = verdict.graphColor
    square.layer.cornerRadius = 3
    let label = UILabel()
    label.text = verdict.name
    label.font = HomeHealth.Key.font
    label.textColor = TKMStyle.Color.grey33
    let pair = UIStackView(arrangedSubviews: [square, label])
    pair.spacing = HomeHealth.Key.dotGap
    pair.alignment = .center
    NSLayoutConstraint.activate([
      square.widthAnchor.constraint(equalToConstant: HomeHealth.Key.dot),
      square.heightAnchor.constraint(equalToConstant: HomeHealth.Key.dot),
    ])
    return pair
  }
}
