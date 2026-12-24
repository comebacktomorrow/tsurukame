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

// FORK-ONLY. The Stats card and the Health card as table rows (docs/ITEM-HISTORY.md, step 1). The
// Stats card is the design Dave settled on 2026-12-22 (private mock-up
// https://claude.ai/artifact/9pPJKFeujVBFmmJ7h5RSDA, "The app's type and UI, with dotted steps"):
// the app's own cream card and type, with the item type's colour in the label and the bar. What
// they say is ItemHistory.swift.
enum ItemStatsCard {
  /// The Stats card as a section of `model`: the countdown and the steps, Health, then "View
  /// history" when `onHistory` is given. The item page's Health row is the status alone; the split
  /// bar under it is the History page's (`withSplitBar`; Dave, 2026-12-22).
  static func add(_ history: ItemHistory, to model: MutableTableModel, withSplitBar: Bool = false,
                  onHistory: (() -> Void)? = nil) {
    // On History the counts go under the bar, where the Health card's bars were (Dave, 2026-12-22).
    let sides = withSplitBar ? history.attempts : []
    model.add(section: "Stats")
    if history.isHeldForTest {
      model.sections[model.sections.count - 1].headerAccessory =
        HiddenMark.headerButton(HiddenMark.stats)
    }
    model.add(ItemCardRow(id: "ItemTop") { ItemTopView(history) })
    // The countdown carries the level; an item without one still needs it.
    if history.hero == nil {
      model.add(BasicModelItem(style: .value1, title: "Level", subtitle: history.level))
    }
    if let grade = history.grade {
      model.add(ItemCardRow(id: "ItemHealth") { ItemHealthRow(grade, sides, counts: withSplitBar) })
    } else if history.isTooEarly {
      // Passed, with under ten answers on a side: no grade, but the bar, faded (item_health_v2).
      model.add(ItemCardRow(id: "ItemHealth") { ItemHealthRow(nil, sides, counts: withSplitBar) })
    } else if let note = history.healthNote {
      let row = BasicModelItem(style: .value1, title: "Health", subtitle: note)
      row.subtitleTextColor = TKMStyle.Color.grey33
      model.add(row)
    }
    if let onHistory = onHistory, history.isStarted {
      let link = BasicModelItem(style: .default, title: "View history",
                                accessoryType: .disclosureIndicator, tapHandler: onHistory)
      link.textColor = TKMStyle.Color.accent
      model.add(link)
    }
  }

  /// The SRS stages' colours on the sink: the steps' dots.
  static func color(stage: Int) -> UIColor {
    switch stage {
    case 1 ... 4: return hex(0xDD0093)
    case 5, 6: return hex(0x882D9E)
    case 7: return hex(0x294DDB)
    case 8: return hex(0x0093DD)
    // Burned's ink would vanish on the dark card.
    case 9: return adaptive(0x434343, 0x9A948A)
    default: return hex(0x888888)
    }
  }

  /// The item type's colour, lighter in dark mode so the label still reads on the dark card.
  static func color(_ kind: ItemHistory.Kind) -> UIColor {
    switch kind {
    case .radical: return adaptive(0x2B6CB0, 0x6FA3E0)
    case .kanji: return adaptive(0xB8346B, 0xE0709F)
    case .vocabulary: return adaptive(0x74409F, 0xB48AD8)
    }
  }

  /// The grade as text: the sink's colours, lighter in dark mode.
  static func textColor(_ grade: ItemHealth.Grade) -> UIColor {
    switch grade {
    case .healthy: return adaptive(0x2B8A3E, 0x5CC97A)
    case .trouble: return adaptive(0xC2410C, 0xF08A4B)
    case .recovering: return adaptive(0xA16207, 0xE0A83A)
    case .chronic: return adaptive(0xC92A2A, 0xFF6B6B)
    }
  }

  /// The split bar's sides.
  static let splitOver = hex(0xE03B2F)
  static let splitUnder = hex(0x2F9E44)

  /// The bars' track: the card's beige.
  static let track = UIColor { $0.userInterfaceStyle == .dark ? TKMStyle.Color.grey80
    : TKMStyle.Color.cardBorder
  }

  static func hex(_ rgb: Int) -> UIColor {
    UIColor(red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255,
            blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
  }

  static func adaptive(_ light: Int, _ dark: Int) -> UIColor {
    UIColor { $0.userInterfaceStyle == .dark ? hex(dark) : hex(light) }
  }

  /// Type that grows with the reader's text size, up to half as big again: past that the three
  /// steps can't hold it.
  static func font(_ size: CGFloat, _ weight: UIFont.Weight = .regular) -> UIFont {
    UIFontMetrics(forTextStyle: .footnote)
      .scaledFont(for: .monospacedDigitSystemFont(ofSize: size, weight: weight),
                  maximumPointSize: size * 1.5)
  }

  static func label(_ text: String, _ font: UIFont, _ color: UIColor) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = font
    label.textColor = color
    label.adjustsFontForContentSizeCategory = true
    return label
  }

  /// Small tracked capitals, as the app's section headers (TableModel.swift).
  static func caps(_ text: String, _ color: UIColor) -> UILabel {
    let label = UILabel()
    label.attributedText = NSAttributedString(string: text.uppercased(), attributes: [
      .font: font(12, .bold), .foregroundColor: color, .kern: 1.6,
    ])
    label.adjustsFontForContentSizeCategory = true
    label.numberOfLines = 0
    return label
  }
}

/// A row holding one view, made afresh for each cell.
final class ItemCardRow: TableModelItem {
  private let id: String
  fileprivate let make: () -> UIView

  init(id: String, make: @escaping () -> UIView) {
    self.id = id
    self.make = make
  }

  var cellReuseIdentifier: String { id }
  var cellFactory: TableModelCellFactory { .fromDefaultConstructor(cellClass: ItemCardCell.self) }
}

final class ItemCardCell: TableModelCell {
  @TypedModelItem var item: ItemCardRow
  private var content: UIView?

  override func update() {
    selectionStyle = .none
    content?.removeFromSuperview()
    let view = item.make()
    content = view
    view.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(view)
    let guide = contentView.layoutMarginsGuide
    let height = contentView.heightAnchor.constraint(greaterThanOrEqualToConstant: 44)
    height.priority = .defaultHigh
    NSLayoutConstraint.activate([
      view.leadingAnchor.constraint(equalTo: guide.leadingAnchor),
      view.trailingAnchor.constraint(equalTo: guide.trailingAnchor),
      view.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 12),
      view.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -12),
      height,
    ])
  }
}

/// The top of the Stats card: the label in the type's colour and the level, the big countdown, the
/// bar, and the dotted steps. An item with no countdown shows only the steps.
final class ItemTopView: UIStackView {
  init(_ history: ItemHistory) {
    super.init(frame: .zero)
    axis = .vertical
    alignment = .fill
    let grey = TKMStyle.Color.grey33
    var spoken = [String]()
    if let hero = history.hero {
      let tint = hero.isGrey ? grey : ItemStatsCard.color(history.kind)
      let level = PillLabel()
      level.text = "\(hero.level)"
      level.font = ItemStatsCard.font(13, .bold)
      level.adjustsFontForContentSizeCategory = true
      level.textColor = grey
      level.backgroundColor = TKMStyle.Color.separator
      level.insets = UIEdgeInsets(top: 2, left: 9, bottom: 2, right: 9)
      level.setContentHuggingPriority(.required, for: .horizontal)
      level.setContentCompressionResistancePriority(.required, for: .horizontal)
      let header = UIStackView(arrangedSubviews: [ItemStatsCard.caps(hero.label, tint)])
      if hero.showsLevel { header.addArrangedSubview(level) }
      header.alignment = .center
      header.spacing = 10
      addArrangedSubview(header)

      let count = UIStackView(arrangedSubviews: [
        ItemStatsCard.label(hero.count, ItemStatsCard.font(hero.isWord ? 30 : 40, .bold),
                            TKMStyle.Color.label),
      ])
      count.spacing = 6
      count.alignment = .firstBaseline
      if !hero.unit.isEmpty {
        count.addArrangedSubview(ItemStatsCard.label(hero.unit, ItemStatsCard.font(17, .semibold),
                                                     grey))
      }
      // The unit sits beside the number, not at the far side.
      let spacer = UIView()
      spacer.setContentHuggingPriority(.defaultLow, for: .horizontal)
      count.addArrangedSubview(spacer)
      addArrangedSubview(count)
      setCustomSpacing(2, after: header)
      if !hero.when.isEmpty {
        let when = ItemStatsCard.label(hero.when, ItemStatsCard.font(14), grey)
        when.numberOfLines = 0
        setCustomSpacing(2, after: count)
        addArrangedSubview(when)
      }
      if hero.bar != .none {
        let bar = ItemTrackBar(hero.bar, fill: tint)
        bar.heightAnchor.constraint(equalToConstant: 8).isActive = true
        if let last = arrangedSubviews.last { setCustomSpacing(12, after: last) }
        addArrangedSubview(bar)
      }
      if !hero.note.isEmpty {
        let note = ItemStatsCard.label(hero.note, ItemStatsCard.font(12.5), grey)
        note.numberOfLines = 0
        if let last = arrangedSubviews.last { setCustomSpacing(5, after: last) }
        addArrangedSubview(note)
      }
      spoken = [hero.label, [hero.count, hero.unit].filter { !$0.isEmpty }.joined(separator: " "),
                hero.when, hero.note, hero.showsLevel ? "level \(hero.level)" : ""]
    }
    let steps = ItemDottedSteps(history.steps)
    if let last = arrangedSubviews.last { setCustomSpacing(14, after: last) }
    addArrangedSubview(steps)
    isAccessibilityElement = true
    accessibilityLabel = (spoken.filter { !$0.isEmpty }.joined(separator: ", ") + ". " +
      history.steps.map { [$0.title, $0.date].filter { !$0.isEmpty }.joined(separator: " ") }
      .joined(separator: ", ")).trimmingCharacters(in: CharacterSet(charactersIn: ". "))
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

/// Started, Passed and Now in three columns (left, centre, right), each a dot in its stage's
/// colour, the name, and the date beneath.
private final class ItemDottedSteps: UIStackView {
  init(_ steps: [ItemHistory.Step]) {
    super.init(frame: .zero)
    distribution = .fillEqually
    alignment = .top
    spacing = 6
    for (i, step) in steps.enumerated() {
      let place: UIStackView.Alignment = steps.count == 1 || i == 0 ? .leading
        : i == steps.count - 1 ? .trailing : .center
      addArrangedSubview(column(step, place))
    }
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  private func column(_ step: ItemHistory.Step, _ place: UIStackView.Alignment) -> UIView {
    // A step that hasn't happened: a hollow grey ring and greyed text.
    let done = step.stage != nil
    let name = ItemStatsCard.label(step.title, ItemStatsCard.font(14, .semibold),
                                   done ? TKMStyle.Color.label : TKMStyle.Color.grey66)
    // Names don't wrap: they shrink.
    name.numberOfLines = 1
    name.adjustsFontSizeToFitWidth = true
    name.minimumScaleFactor = 0.6
    let dot = UIView()
    if let stage = step.stage {
      dot.backgroundColor = ItemStatsCard.color(stage: stage)
    } else {
      dot.layer.borderWidth = 1.5
      dot.layer.borderColor = TKMStyle.Color.grey66.cgColor
    }
    dot.layer.cornerRadius = 4.5
    dot.widthAnchor.constraint(equalToConstant: 9).isActive = true
    dot.heightAnchor.constraint(equalToConstant: 9).isActive = true
    let row = UIStackView(arrangedSubviews: [dot, name])
    row.spacing = 6
    row.alignment = .center
    let date = ItemStatsCard.label(step.date, ItemStatsCard.font(13),
                                   done ? TKMStyle.Color.grey33 : TKMStyle.Color.grey66)
    date.adjustsFontSizeToFitWidth = true
    date.minimumScaleFactor = 0.6
    let stack = UIStackView(arrangedSubviews: step.date.isEmpty ? [row] : [row, date])
    stack.axis = .vertical
    stack.alignment = place
    stack.spacing = 1
    return stack
  }
}

/// The countdown's bar: how far through the stage in the type's colour on the beige track, or
/// Recovery's three sessions (done full, the current one half-tone, the rest track).
private final class ItemTrackBar: UIView {
  private let bar: ItemHistory.Hero.Bar
  private let fill: UIColor
  private var pieces = [UIView]()

  init(_ bar: ItemHistory.Hero.Bar, fill: UIColor) {
    self.bar = bar
    self.fill = fill
    super.init(frame: .zero)
    let count: Int
    switch bar {
    case .through: count = 2
    case let .sessions(_, total): count = total
    case .none: count = 0
    }
    for _ in 0 ..< count {
      let piece = UIView()
      piece.layer.cornerRadius = 4
      addSubview(piece)
      pieces.append(piece)
    }
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let w = bounds.width, h = bounds.height
    switch bar {
    case let .through(share):
      pieces[0].backgroundColor = ItemStatsCard.track
      pieces[0].frame = bounds
      pieces[1].backgroundColor = fill
      pieces[1].frame = CGRect(x: 0, y: 0, width: share > 0 ? max(h, w * CGFloat(share)) : 0,
                               height: h)
    case let .sessions(done, total):
      let gap: CGFloat = 4
      let each = (w - gap * CGFloat(total - 1)) / CGFloat(total)
      for (i, piece) in pieces.enumerated() {
        piece.frame = CGRect(x: CGFloat(i) * (each + gap), y: 0, width: each, height: h)
        piece.backgroundColor = i < done ? fill
          : i == done ? fill.withAlphaComponent(0.45) : ItemStatsCard.track
      }
    case .none:
      break
    }
  }
}

/// "Health" and the grade as bold text in its colour, then the split bar: meaning grows left from
/// the centre, reading right, each as wrong answers over the average, up to three times it. With no
/// grade (too early) the words are "Too early" in grey and the whole bar is faded.
private final class ItemHealthRow: UIStackView {
  init(_ grade: ItemHealth.Grade?, _ attempts: [ItemHistory.Attempts], counts: Bool = false) {
    super.init(frame: .zero)
    axis = .vertical
    spacing = 10
    let title = UILabel()
    title.text = "Health"
    title.font = .preferredFont(forTextStyle: .body)
    title.adjustsFontForContentSizeCategory = true
    title.textColor = TKMStyle.Color.label
    let value = UILabel()
    let name = grade?.name ?? ItemHealth.Verdict.tooEarlyName
    value.text = name
    value.font = UIFontMetrics(forTextStyle: .body)
      .scaledFont(for: .systemFont(ofSize: 17, weight: grade == nil ? .regular : .bold))
    value.adjustsFontForContentSizeCategory = true
    value.textColor = grade.map(ItemStatsCard.textColor) ?? TKMStyle.Color.grey33
    value.textAlignment = .right
    value.setContentCompressionResistancePriority(.required, for: .horizontal)
    let row = UIStackView(arrangedSubviews: [title, value])
    row.alignment = .firstBaseline
    row.spacing = 12
    // At the accessibility text sizes the grade goes under "Health", so neither is cut short.
    if UIApplication.shared.preferredContentSizeCategory.isAccessibilityCategory {
      row.axis = .vertical
      row.alignment = .leading
      row.spacing = 2
      value.textAlignment = .natural
    }
    addArrangedSubview(row)

    let meaning = attempts.first { $0.axis == "meaning" }
    let reading = attempts.first { $0.axis == "reading" }
    var spoken = ["Health", name]
    if meaning != nil || reading != nil {
      let bar = ItemSplitBar(meaning: meaning, reading: reading, faded: grade == nil)
      bar.heightAnchor.constraint(equalToConstant: 8).isActive = true
      addArrangedSubview(bar)
      let grey = TKMStyle.Color.grey33
      func side(_ letter: String, _ a: ItemHistory.Attempts?, letterFirst: Bool) -> UILabel {
        let text = a?.splitText ?? "–"
        let label = UILabel()
        let bold = ItemStatsCard.font(13, .bold), plain = ItemStatsCard.font(12.5)
        let l = NSAttributedString(string: letter, attributes: [
          .font: bold, .foregroundColor: TKMStyle.Color.label,
        ])
        let t = NSAttributedString(string: text, attributes: [.font: plain, .foregroundColor: grey])
        let out = NSMutableAttributedString()
        if letterFirst {
          out.append(l)
          out.append(NSAttributedString(string: " "))
          out.append(t)
        } else {
          out.append(t)
          out.append(NSAttributedString(string: " "))
          out.append(l)
        }
        // On History the counts go on a line of their own beneath.
        if counts, let a = a {
          out.append(NSAttributedString(string: "\n" + a.countText, attributes: [
            .font: ItemStatsCard.font(12), .foregroundColor: grey,
          ]))
        }
        label.attributedText = out
        label.adjustsFontForContentSizeCategory = true
        label.numberOfLines = 0
        return label
      }
      // Radicals and kana-only words have no reading side: nothing on the right.
      let left = side("M", meaning, letterFirst: true)
      let right = reading.map { side("R", $0, letterFirst: false) } ?? UILabel()
      right.textAlignment = .right
      let labels = UIStackView(arrangedSubviews: [left, right])
      labels.distribution = .fillEqually
      labels.alignment = .top
      addArrangedSubview(labels)
      setCustomSpacing(4, after: bar)
      for (name, side) in [("meaning", meaning), ("reading", reading)] {
        guard let side = side else { continue }
        spoken.append(name + " " + side.splitText
          .replacingOccurrences(of: "×", with: " times the average") +
          (counts ? ", " + side.spokenCount : ""))
      }
    }
    isAccessibilityElement = true
    accessibilityLabel = spoken.joined(separator: ", ")
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }
}

/// One bar from the centre: meaning to the left, reading to the right, with a tick at the average
/// on each side. A small gap splits the two halves at the centre, track and fill alike, so the
/// centre needs no line (Dave, 22 Dec). Green under the average, red over; faded under ten answers.
private final class ItemSplitBar: UIView {
  private let meaning: ItemHistory.Attempts?
  private let reading: ItemHistory.Attempts?
  private let tracks = [UIView(), UIView()]
  private let left = UIView(), right = UIView()
  private let ticks = [UIView(), UIView()]
  /// The gap at the centre, in points.
  private static let gap: CGFloat = 3

  init(meaning: ItemHistory.Attempts?, reading: ItemHistory.Attempts?, faded: Bool = false) {
    self.meaning = meaning
    self.reading = reading
    super.init(frame: .zero)
    for (i, track) in tracks.enumerated() {
      track.backgroundColor = ItemStatsCard.track
      track.layer.cornerRadius = 4
      // Rounded at the outer end only; the inner ends at the gap are square.
      track.layer.maskedCorners = i == 0 ? [.layerMinXMinYCorner, .layerMinXMaxYCorner]
        : [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
      addSubview(track)
    }
    for (view, side) in [(left, meaning), (right, reading)] {
      let over = (side?.ratio ?? 0) > 1
      view.backgroundColor = (over ? ItemStatsCard.splitOver : ItemStatsCard.splitUnder)
        .withAlphaComponent(faded || side?.isThin == true ? 0.4 : 1)
      view.layer.cornerRadius = 4
      addSubview(view)
    }
    left.layer.maskedCorners = [.layerMinXMinYCorner, .layerMinXMaxYCorner]
    right.layer.maskedCorners = [.layerMaxXMinYCorner, .layerMaxXMaxYCorner]
    for tick in ticks {
      tick.backgroundColor = TKMStyle.Color.grey66
      addSubview(tick)
    }
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    let w = bounds.width, h = bounds.height, mid = w / 2, g = Self.gap / 2
    let half = mid - g
    tracks[0].frame = CGRect(x: 0, y: 0, width: half, height: h)
    tracks[1].frame = CGRect(x: mid + g, y: 0, width: half, height: h)
    let l = half * CGFloat(meaning?.split ?? 0), r = half * CGFloat(reading?.split ?? 0)
    left.frame = CGRect(x: mid - g - l, y: 0, width: l, height: h)
    right.frame = CGRect(x: mid + g, y: 0, width: r, height: h)
    // The average is a third of the way out on each side.
    ticks[0].frame = CGRect(x: mid - g - half / 3 - 0.75, y: -2, width: 1.5, height: h + 4)
    ticks[1].frame = CGRect(x: mid + g + half / 3 - 0.75, y: -2, width: 1.5, height: h + 4)
  }
}
