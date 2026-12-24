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

// FORK-ONLY. The visual language the capture screens share: the in-review annotation screen
// (stage 5) and the post-review pair screen (stage 6) are both a subject's gradient with white
// cards for answers and translucent buttons for ways through.
enum CaptureUI {
  /// Buttons and tiles. Upstream's refresh (2026-11-18) rounds everything more: its buttons are
  /// 12 to 18, its cards 16 to 22.
  static let cornerRadius: CGFloat = 16
  /// Cards and outlined boxes.
  static let cardCornerRadius: CGFloat = 20
  static let gridSpacing: CGFloat = 12
  static let sideMargin: CGFloat = 20
  /// Review-flow prototype (David, 2026-11-21): ticks are green.
  static let green = UIColor { traits in
    traits.userInterfaceStyle == .dark ? UIColor(red: 0.36, green: 0.69, blue: 0.47, alpha: 1)
      : UIColor(red: 0.20, green: 0.52, blue: 0.32, alpha: 1)
  }

  /// A category: a white card like a candidate, since it is an answer too.
  static func categoryButton(title: String, action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = TKMStyle.Color.cellBackground
    config.baseForegroundColor = TKMStyle.defaultTintColor
    config.cornerStyle = .fixed
    config.background.cornerRadius = cornerRadius
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var outgoing = incoming
      outgoing.font = .systemFont(ofSize: 17, weight: .medium)
      return outgoing
    }
    config.title = title
    let button = UIButton(configuration: config)
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  /// Not an answer but a way through: Other, Search, Skip. Translucent, so it never reads as a
  /// candidate.
  static func actionButton(title: String, systemImage: String?,
                           action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.2)
    config.baseForegroundColor = .white
    config.cornerStyle = .fixed
    config.background.cornerRadius = cornerRadius
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer { incoming in
      var outgoing = incoming
      outgoing.font = .systemFont(ofSize: 17, weight: .semibold)
      return outgoing
    }
    config.title = title
    if let systemImage = systemImage {
      config.image = UIImage(systemName: systemImage)
      config.imagePadding = 8
    }
    let button = UIButton(configuration: config)
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 56).isActive = true
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  /// The optional note: white text on a translucent field.
  static func noteField(delegate: UITextFieldDelegate) -> UITextField {
    let field = UITextField()
    field.font = .preferredFont(forTextStyle: .body)
    field.textColor = .white
    field.tintColor = .white
    field.attributedPlaceholder = NSAttributedString(string: "Add a note",
                                                     attributes: [
                                                       .foregroundColor: UIColor.white
                                                         .withAlphaComponent(0.7),
                                                     ])
    field.backgroundColor = UIColor.white.withAlphaComponent(0.2)
    field.layer.cornerRadius = cornerRadius
    field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 14, height: 1))
    field.leftViewMode = .always
    field.clearButtonMode = .whileEditing
    field.returnKeyType = .done
    field.autocapitalizationType = .sentences
    field.delegate = delegate
    field.heightAnchor.constraint(equalToConstant: 48).isActive = true
    return field
  }

  /// Rows of `columns` equal-width cells, an incomplete last row padded with invisible spacers
  /// so every real cell keeps the same width.
  static func rows(of cells: [UIView], columns: Int) -> [UIView] {
    stride(from: 0, to: cells.count, by: columns).map { start in
      let row = UIStackView()
      row.axis = .horizontal
      row.spacing = gridSpacing
      row.distribution = .fillEqually
      for index in start ..< start + columns {
        if index < cells.count {
          row.addArrangedSubview(cells[index])
        } else {
          // Transparent, not hidden: a hidden view leaves the stack's layout, and the cells
          // beside it stretch to fill the row.
          let spacer = UIView()
          spacer.isUserInteractionEnabled = false
          row.addArrangedSubview(spacer)
        }
      }
      return row
    }
  }

  /// A subject's gradient, filling its view. GradientView's own init sets `colors` before
  /// super.init(), so its didSet (which pushes into the CAGradientLayer) never fires there:
  /// assign again, as a real mutation.
  static func gradient(for subject: TKMSubject) -> GradientView {
    let background = GradientView(frame: .zero, colors: [])
    background.translatesAutoresizingMaskIntoConstraints = false
    background.colors = TKMStyle.gradient(forSubject: subject)
    return background
  }

  // MARK: - Candidate tiles (both screens)

  /// A candidate: filled with its item type's colour, characters on one line sized to fit,
  /// its meaning, and why it is here. `extra` lines follow the tags (the pair screen's "kanji and
  /// word" for a twin tile, "(in review)" for the in-review pick).
  static func candidateTile(_ candidate: Candidate, _ candidateSubject: TKMSubject,
                            asked subject: TKMSubject, width: CGFloat, extra: [String] = [],
                            action: @escaping () -> Void) -> UIButton {
    let meaning = candidateSubject.meanings.first { $0.type == .primary }?.meaning
      ?? candidateSubject.meanings.first?.meaning ?? ""
    let tags = CandidateProvider.tags(for: candidate, subject: candidateSubject, asked: subject)

    // Roughly one em per character is a safe estimate for kanji and kana alike.
    let cellWidth = (max(width, 320) - 2 * sideMargin - 2 * gridSpacing) / 3
    let characters = max(candidateSubject.japanese.count, 1)
    let characterSize = min(30, floor((cellWidth - 12) / CGFloat(characters)))

    let text = NSMutableAttributedString(string: candidateSubject.japanese, attributes: [
      .font: UIFont(name: TKMStyle.japaneseFontName, size: characterSize) as Any,
      .foregroundColor: UIColor.white,
    ])
    text.append(NSAttributedString(string: "\n" + meaning, attributes: [
      .font: UIFont.systemFont(ofSize: 12, weight: .medium),
      .foregroundColor: UIColor.white.withAlphaComponent(0.9),
    ]))
    if !tags.isEmpty {
      text.append(NSAttributedString(string: "\n" + tags.joined(separator: "\n"), attributes: [
        .font: UIFont.systemFont(ofSize: 11),
        .foregroundColor: UIColor.white.withAlphaComponent(0.75),
      ]))
    }
    if !extra.isEmpty {
      text.append(NSAttributedString(string: "\n" + extra.joined(separator: "\n"), attributes: [
        .font: UIFont.systemFont(ofSize: 11, weight: .semibold),
        .foregroundColor: UIColor.white,
      ]))
    }
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineBreakMode = .byWordWrapping
    text.addAttribute(.paragraphStyle, value: paragraph,
                      range: NSRange(location: 0, length: text.length))

    var config = UIButton.Configuration.filled()
    // Its type's colour, as everywhere else in the app: the radical 交 and the kanji 交 are both
    // "Mix", and only the colour tells them apart. The border keeps a kanji tile visible on a
    // kanji's own background.
    config.baseBackgroundColor = TKMStyle.color2(forSubjectType: candidateSubject.subjectType)
    config.background.strokeColor = UIColor.white.withAlphaComponent(0.55)
    config.background.strokeWidth = 1
    config.cornerStyle = .fixed
    config.background.cornerRadius = cornerRadius
    config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 6, bottom: 8, trailing: 6)
    config.attributedTitle = AttributedString(text)
    let button = UIButton(configuration: config)
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
    button.accessibilityLabel = ([candidateSubject.japanese, meaning, kindName(candidateSubject)]
      + tags + extra).joined(separator: ", ")
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  private static func kindName(_ subject: TKMSubject) -> String {
    switch subject.subjectType {
    case .radical: return "radical"
    case .kanji: return "kanji"
    default: return "vocabulary"
    }
  }
}
