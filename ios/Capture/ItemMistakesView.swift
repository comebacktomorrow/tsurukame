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
import WaniKaniAPI

// FORK-ONLY. History's "Mistakes by type" and "Mixed up with" (docs/ITEM-HISTORY.md, step 3),
// below the timeline, drawn from ItemMistakesPage.swift.
extension ItemStatsCard {
  static func color(_ type: TKMSubject.TypeEnum) -> UIColor {
    switch type {
    case .radical: return TKMStyle.radicalColor1
    case .kanji: return TKMStyle.kanjiColor1
    default: return TKMStyle.vocabularyColor1
    }
  }

  /// History's two sections, below the timeline. `open` shows another item's page.
  /// Both sections lack the reading split until its data is on the phone (TerrainSlice.swift): a
  /// `network.slash` on the right of each header says so, and opens Capture settings › Terrain and
  /// labels (Dave, 22 Dec).
  static func addMistakes(_ page: ItemMistakesPage, left: ItemTimeline.LeftOut,
                          open: @escaping (Int64) -> Void,
                          terrain: @escaping () -> Void, to model: MutableTableModel) {
    for (title, row) in [
      ("Mistakes by type", "ItemMistakeTypes"),
      ("Mixed up with", "ItemMixedUp"),
    ] {
      model.add(section: title)
      let last = model.sections.count - 1
      model.sections[last].headerAccessory = HiddenMark
        .beside(TerrainSlice.headerButton(complete: page.hasSplit, open: terrain),
                hides: row == "ItemMixedUp" ? left.mixups : left.types)
      model.add(ItemCardRow(id: row) {
        row == "ItemMixedUp" ? MixedUpView(page: page, open: open)
          : MistakeTypesView(page: page, open: open)
      })
    }
  }

  /// The review summary's item tile (PostReviewSummary.swift): 24pt Hiragino, 6 above and below, 8
  /// each side, never narrower than it is tall, corners of 10.
  static let tileFontSize: CGFloat = 24

  static func tileFont() -> UIFont {
    UIFontMetrics(forTextStyle: .body)
      .scaledFont(for: UIFont(name: TKMStyle.japaneseFontName, size: tileFontSize) ??
        .systemFont(ofSize: tileFontSize), maximumPointSize: tileFontSize * 1.4)
  }
}

// MARK: - Mistakes by type

/// The two sides' types as wrapping chips: [領 ×5] [Voicing ×19]. An item's chip opens it.
final class MistakeTypesView: UIStackView {
  init(page: ItemMistakesPage, open: @escaping (Int64) -> Void) {
    super.init(frame: .zero)
    axis = .vertical
    spacing = 6
    for (side, counts) in [("Meaning", page.meaning), ("Reading", page.reading)]
      where !counts.isEmpty {
      addArrangedSubview(Self.heading(side))
      let chips = counts.map { c -> ChipsLabel.Chip in
        switch c.kind {
        case let .item(id):
          let o = page.others[id]
          return .init(id: id, tile: o?.glyph ?? "?",
                       tileColor: ItemStatsCard.color(o?.type ?? .kanji), text: "×\(c.n)")
        case let .name(n):
          return .init(id: nil, tile: nil, tileColor: nil, text: "\(n) ×\(c.n)")
        }
      }
      let label = ChipsLabel(chips: chips)
      label.onTap = open
      addArrangedSubview(label)
      setCustomSpacing(10, after: label)
    }
    if page.meaning.isEmpty, page.reading.isEmpty {
      addArrangedSubview(ItemStatsCard.label("No wrong answers yet", ItemStatsCard.font(13),
                                             TKMStyle.Color.grey33))
    }
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// "● Meaning" or "■ Reading", in the side's ink.
  static func heading(_ side: String) -> UILabel {
    let meaning = side == "Meaning"
    let out = NSMutableAttributedString(string: meaning ? "● " : "■ ", attributes: [
      .font: ItemStatsCard.font(10, .bold),
      .foregroundColor: meaning ? ItemTimeline.meaningInk : ItemTimeline.readingInk,
    ])
    out.append(NSAttributedString(string: side, attributes: [
      .font: ItemStatsCard.font(11, .semibold), .foregroundColor: TKMStyle.Color.grey33,
    ]))
    let l = UILabel()
    l.attributedText = out
    l.adjustsFontForContentSizeCategory = true
    return l
  }
}

/// Chips that wrap like words: each drawn as an image in a line of text, and drawn again when the
/// appearance or the text size changes. An item's chip, tapped, calls `onTap` with its id;
/// VoiceOver
/// reads the chips in turn and offers an action to open each item.
final class ChipsLabel: UILabel {
  struct Chip {
    var id: Int64?
    var tile: String?
    var tileColor: UIColor?
    var text: String
  }

  private let chips: [Chip]
  /// Each chip's place in the text.
  private var locations = [Int]()
  var onTap: ((Int64) -> Void)?

  init(chips: [Chip]) {
    self.chips = chips
    super.init(frame: .zero)
    numberOfLines = 0
    lineBreakMode = .byWordWrapping
    // For VoiceOver, one element that reads every chip, with an action to open each item's.
    isAccessibilityElement = true
    accessibilityLabel = chips.map {
      [$0.tile, $0.text.replacingOccurrences(of: "×", with: "")].compactMap { $0 }
        .joined(separator: " ")
    }.joined(separator: ", ")
    accessibilityCustomActions = chips.compactMap { chip in
      guard let id = chip.id, let tile = chip.tile else { return nil }
      return UIAccessibilityCustomAction(name: "Open \(tile)") { [weak self] _ in
        self?.onTap?(id)
        return true
      }
    }
    isUserInteractionEnabled = true
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped(_:))))
    build()
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    build()
  }

  private func build() {
    let textFont = ItemStatsCard.font(15)
    let glyphFont = ItemStatsCard.tileFont()
    let out = NSMutableAttributedString()
    let paragraph = NSMutableParagraphStyle()
    paragraph.lineSpacing = 6
    paragraph.lineBreakMode = .byWordWrapping
    locations = []
    for (i, chip) in chips.enumerated() {
      let image = Self.draw(chip, textFont: textFont, glyphFont: glyphFont, traits: traitCollection)
      let a = NSTextAttachment()
      a.image = image
      a.bounds = CGRect(x: 0, y: (textFont.capHeight - image.size.height) / 2,
                        width: image.size.width, height: image.size.height)
      locations.append(out.length)
      out.append(NSAttributedString(attachment: a))
      if i < chips.count - 1 {
        out.append(NSAttributedString(string: " \u{200B}", attributes: [.font: textFont, .kern: 2]))
      }
    }
    out.addAttribute(.paragraphStyle, value: paragraph, range: NSRange(location: 0,
                                                                       length: out.length))
    attributedText = out
  }

  /// The text laid out as the label lays it out, to find a chip by its place. The storage is kept
  /// here: a layout manager doesn't hold on to its text.
  private var storage: NSTextStorage?

  private func layout() -> (NSLayoutManager, NSTextContainer)? {
    guard let text = attributedText else { return nil }
    let storage = NSTextStorage(attributedString: text)
    self.storage = storage
    let manager = NSLayoutManager()
    let container = NSTextContainer(size: CGSize(width: bounds.width,
                                                 height: .greatestFiniteMagnitude))
    container.lineFragmentPadding = 0
    container.lineBreakMode = .byWordWrapping
    manager.addTextContainer(container)
    storage.addLayoutManager(manager)
    manager.ensureLayout(for: container)
    return (manager, container)
  }

  private func frame(ofChip i: Int, _ manager: NSLayoutManager,
                     _ container: NSTextContainer) -> CGRect {
    let glyphs = manager.glyphRange(forCharacterRange: NSRange(location: locations[i], length: 1),
                                    actualCharacterRange: nil)
    let used = manager.usedRect(for: container)
    // The label centres its text vertically in its bounds.
    let dy = max(0, (bounds.height - used.height) / 2)
    return manager.boundingRect(forGlyphRange: glyphs, in: container).offsetBy(dx: 0, dy: dy)
  }

  @objc private func tapped(_ g: UITapGestureRecognizer) {
    guard let (manager, container) = layout() else { return }
    let p = g.location(in: self)

    for (i, chip) in chips.enumerated() {
      if let id = chip.id,
         frame(ofChip: i, manager, container).insetBy(dx: -3, dy: -3).contains(p) {
        onTap?(id)
        return
      }
    }
  }

  private static func draw(_ chip: Chip, textFont: UIFont, glyphFont: UIFont,
                           traits: UITraitCollection) -> UIImage {
    let ink = TKMStyle.Color.label.resolvedColor(with: traits)
    let text = NSAttributedString(string: chip.text, attributes: [
      .font: textFont, .foregroundColor: ink,
    ])
    let tile = chip.tile.map { NSAttributedString(string: $0, attributes: [
      .font: glyphFont, .foregroundColor: UIColor.white,
    ]) }
    let textSize = chip.text.isEmpty ? .zero : text.size()
    // The summary's tile: 8 each side and 6 above and below, never narrower than it is tall.
    let tileSize = tile.map { t -> CGSize in
      let h = ceil(t.size().height) + 12
      return CGSize(width: max(h, ceil(t.size().width) + 16), height: h)
    }
    // A name's chip is as tall as an item's, so the rows line up.
    let tileHeight = ceil(glyphFont.lineHeight) + 12
    let height = max(ceil(textSize.height) + 12, tileHeight + 6)
    // A tile alone, with nothing to count: just the tile, as the summary draws it.
    if chip.text.isEmpty, let tile = tile, let size = tileSize {
      return UIGraphicsImageRenderer(size: size, format: UIGraphicsImageRendererFormat(for: traits))
        .image { _ in
          (chip.tileColor ?? .gray).resolvedColor(with: traits).setFill()
          UIBezierPath(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 10).fill()
          let t = tile.size()
          tile.draw(at: CGPoint(x: size.width / 2 - t.width / 2, y: size.height / 2 - t.height / 2))
        }
    }
    let left: CGFloat = tileSize.map { $0.width + 3 + 7 } ?? 12
    let width = left + ceil(textSize.width) + 12
    let format = UIGraphicsImageRendererFormat(for: traits)
    return UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format)
      .image { _ in
        let box = UIBezierPath(roundedRect: CGRect(x: 0.5, y: 0.5, width: width - 1,
                                                   height: height - 1), cornerRadius: 13)
        TKMStyle.Color.background.resolvedColor(with: traits).setFill()
        box.fill()
        TKMStyle.Color.separator.resolvedColor(with: traits).setStroke()
        box.lineWidth = 1
        box.stroke()
        if let tile = tile, let size = tileSize {
          let r = CGRect(x: 3, y: (height - size.height) / 2, width: size.width,
                         height: size.height)
          (chip.tileColor ?? .gray).resolvedColor(with: traits).setFill()
          UIBezierPath(roundedRect: r, cornerRadius: 10).fill()
          let t = tile.size()
          tile.draw(at: CGPoint(x: r.midX - t.width / 2, y: r.midY - t.height / 2))
        }
        text.draw(at: CGPoint(x: left, y: (height - textSize.height) / 2))
      }
  }
}

// MARK: - Mixed up with

/// One row per item, two lines: "域 → 領 ×9 · 領 → 域 ×11", then how they are linked. A row opens
/// its item.
final class MixedUpView: UIStackView {
  static let shown = 10
  private let open: (Int64) -> Void

  init(page: ItemMistakesPage, open: @escaping (Int64) -> Void) {
    self.open = open
    super.init(frame: .zero)
    axis = .vertical
    spacing = 0
    if page.pairs.isEmpty {
      addArrangedSubview(ItemStatsCard.label("No mix-ups yet",
                                             ItemStatsCard.font(13), TKMStyle.Color.grey33))
    }
    for (i, p) in page.pairs.prefix(Self.shown).enumerated() {
      if i > 0 {
        let rule = UIView()
        rule.backgroundColor = TKMStyle.Color.separator
        rule.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
        addArrangedSubview(rule)
      }
      addArrangedSubview(row(p, page))
    }
    if page.pairs.count > Self.shown {
      let more = ItemStatsCard.label("and \(page.pairs.count - Self.shown) more",
                                     ItemStatsCard.font(12), TKMStyle.Color.grey33)
      addArrangedSubview(more)
    }
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  static func times(_ n: Int) -> String { n == 1 ? "once" : "\(n) times" }

  /// The review summary's tile, in the item's type colour.
  static func tile(_ glyph: String, _ color: UIColor) -> UIView {
    let chip = UIView()
    chip.backgroundColor = color
    chip.layer.cornerRadius = 10
    chip.layer.cornerCurve = .continuous
    let character = UILabel()
    character.text = glyph
    character.textColor = .white
    character.font = ItemStatsCard.tileFont()
    character.adjustsFontForContentSizeCategory = true
    character.textAlignment = .center
    character.translatesAutoresizingMaskIntoConstraints = false
    character.setContentHuggingPriority(.required, for: .horizontal)
    character.setContentCompressionResistancePriority(.required, for: .horizontal)
    chip.addSubview(character)
    chip.setContentHuggingPriority(.required, for: .horizontal)
    chip.setContentCompressionResistancePriority(.required, for: .horizontal)
    NSLayoutConstraint.activate([
      character.topAnchor.constraint(equalTo: chip.topAnchor, constant: 6),
      character.bottomAnchor.constraint(equalTo: chip.bottomAnchor, constant: -6),
      character.leadingAnchor.constraint(greaterThanOrEqualTo: chip.leadingAnchor, constant: 8),
      character.trailingAnchor.constraint(lessThanOrEqualTo: chip.trailingAnchor, constant: -8),
      character.centerXAnchor.constraint(equalTo: chip.centerXAnchor),
      chip.widthAnchor.constraint(greaterThanOrEqualTo: chip.heightAnchor),
    ])
    // As wide as the glyph needs, and no wider: the row's text takes the rest.
    let font = character.font!
    let glyphWidth = ceil((glyph as NSString).size(withAttributes: [.font: font]).width)
    chip.widthAnchor.constraint(equalToConstant: max(glyphWidth + 16, ceil(font.lineHeight) + 12))
      .isActive = true
    return chip
  }

  private func row(_ p: ItemMistakes.Pair, _ page: ItemMistakesPage) -> UIView {
    let o = page.others[p.other]
    let other = o?.glyph ?? "?"
    let tile = Self.tile(other, ItemStatsCard.color(o?.type ?? .kanji))
    var ways = [String]()
    if p.asked > 0 { ways.append("\(page.glyph) → \(other) ×\(p.asked)") }
    if p.taken > 0 { ways.append("\(other) → \(page.glyph) ×\(p.taken)") }
    let first = ItemStatsCard.label(ways.joined(separator: "  ·  "), ItemStatsCard.font(14),
                                    TKMStyle.Color.label)
    first.numberOfLines = 0
    let second = ItemStatsCard.label(o?.link ?? ItemMistakesPage.unknownLink,
                                     ItemStatsCard.font(12),
                                     TKMStyle.Color.grey33)
    second.numberOfLines = 0
    let lines = UIStackView(arrangedSubviews: [first, second])
    lines.axis = .vertical
    lines.spacing = 2
    lines.setContentHuggingPriority(.defaultLow, for: .horizontal)
    let chevron = UIImageView(image: UIImage(systemName: "chevron.right"))
    chevron.tintColor = TKMStyle.Color.grey33
    chevron.preferredSymbolConfiguration = .init(pointSize: 13, weight: .semibold)
    chevron.setContentHuggingPriority(.required, for: .horizontal)
    let row = TapRow(arrangedSubviews: [tile, lines, chevron])
    row.spacing = 10
    row.alignment = .center
    row.isLayoutMarginsRelativeArrangement = true
    row.layoutMargins = UIEdgeInsets(top: 8, left: 0, bottom: 8, right: 0)
    row.isAccessibilityElement = true
    row.accessibilityTraits = .button
    row.accessibilityLabel = ([other] + [
      p.asked > 0 ? "\(page.glyph) taken for \(other) \(Self.times(p.asked))" : nil,
      p.taken > 0 ? "\(other) taken for \(page.glyph) \(Self.times(p.taken))" : nil,
      o?.link,
    ].compactMap { $0 }).joined(separator: ". ")
    let id = p.other
    row.action = { [weak self] in self?.open(id) }
    return row
  }
}

/// A row that does something when tapped, or when VoiceOver activates it.
final class TapRow: UIStackView {
  var action: (() -> Void)?

  override init(frame: CGRect) {
    super.init(frame: frame)
    addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(tapped)))
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  @objc private func tapped() { action?() }

  override func accessibilityActivate() -> Bool {
    action?()
    return action != nil
  }
}
