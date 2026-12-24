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
import WaniKaniAPI

// FORK-ONLY. Drawing a kanji beside its look-alike, a prototype, opened from the
// Draw button on a kanji's page. Copy it once with its stroke order showing, draw it and the
// look-alike from memory, each asked for by meaning alone, then see both beside their models with
// the stroke that tells them apart marked. Shown over the whole screen rather than pushed, so no
// swipe back can take a stroke. Nothing here reaches WaniKani, a review, the capture log or the
// sink: drawings are kept in `DrawStore`, on this phone.
final class DrawViewController: UIViewController {
  private var session: DrawSession
  private let engine = DrawEngine.shared
  private var models = [String: [[CGPoint]]]()

  // The block at the top.
  private let block = GradientView(frame: .zero, colors: [])
  private let waves = WavesView()
  private let titleLabel = UILabel()
  private let captionLabel = UILabel()
  private let promptLabel = UILabel()
  private let model = DrawStrokesView()
  private let replayButton = UIButton(type: .system)
  private var modelRow: UIStackView!
  // The square and its buttons.
  private let canvas = DrawCanvasView()
  private var undoButton: UIButton!
  private var clearButton: UIButton!
  private var giveUpButton: UIButton!
  private var doneButton: UIButton!
  private var tools: UIStackView!
  private var nextButton: UIButton!
  // The comparison, over the square when both are done.
  private let resultsView = UIView()
  private var blockToSquare: NSLayoutConstraint!
  private var blockToResults: NSLayoutConstraint!

  init(pair: DrawPair) {
    session = DrawSession(pair: pair)
    super.init(nibName: nil, bundle: nil)
    modalPresentationStyle = .fullScreen
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }
  // A stroke that runs off the square is still a stroke.
  override var preferredScreenEdgesDeferringSystemGestures: UIRectEdge { .all }
  override var supportedInterfaceOrientations: UIInterfaceOrientationMask {
    UIDevice.current.userInterfaceIdiom == .pad ? .all : .portrait
  }

  // MARK: - Layout

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = TKMStyle.Color.background
    buildBlock()
    buildSquare()
    resultsView.isHidden = true
    engine.models(session.pair.both.map(\.character)) { [weak self] in
      self?.models = $0
      self?.showStep()
    }
    showStep()
  }

  private func buildBlock() {
    block.colors = TKMStyle.kanjiGradient
    block.layer.cornerRadius = 28
    block.layer.cornerCurve = .continuous
    block.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    block.clipsToBounds = true
    waves.waveColor = UIColor.white.withAlphaComponent(0.08)
    waves.fillColor = UIColor.black.withAlphaComponent(0.08)
    waves.radius = 36
    waves.isHidden = !Settings.showWavesBackground

    let close = Self.roundButton("xmark", label: "Close") { [unowned self] in
      dismiss(animated: true)
    }
    titleLabel.font = .systemFont(ofSize: 15, weight: .bold)
    captionLabel.font = .systemFont(ofSize: 17, weight: .semibold)
    promptLabel.font = .systemFont(ofSize: 34, weight: .semibold)
    promptLabel.adjustsFontSizeToFitWidth = true
    promptLabel.minimumScaleFactor = 0.5
    for label in [titleLabel, captionLabel, promptLabel] {
      label.textColor = .white
      label.textAlignment = .center
      label.numberOfLines = label === titleLabel ? 1 : 2
    }
    promptLabel.accessibilityTraits = .header

    model.isAccessibilityElement = true
    model.accessibilityTraits = [.image, .button]
    model.accessibilityHint = "Shows the stroke order again"
    model.addGestureRecognizer(UITapGestureRecognizer(target: self, action: #selector(replay)))
    Self.style(replayButton, symbol: "arrow.counterclockwise", label: "Replay stroke order")
    replayButton.addAction(UIAction { [unowned self] _ in replay() }, for: .touchUpInside)
    // A spacer as wide as the button keeps the model in the middle.
    let spacer = UIView()
    modelRow = UIStackView(arrangedSubviews: [spacer, model, replayButton])
    modelRow.alignment = .center
    modelRow.spacing = 16

    let content = UIStackView(arrangedSubviews: [promptLabel, modelRow, captionLabel])
    content.axis = .vertical
    content.alignment = .center
    content.spacing = 10
    let area = UILayoutGuide()
    for v in [block, close, titleLabel, content] {
      v.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(v)
    }
    waves.translatesAutoresizingMaskIntoConstraints = false
    block.addSubview(waves)
    view.addLayoutGuide(area)
    let big = model.widthAnchor.constraint(equalToConstant: 190)
    big.priority = .defaultLow
    model.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
    NSLayoutConstraint.activate([
      block.topAnchor.constraint(equalTo: view.topAnchor),
      block.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      block.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      waves.leadingAnchor.constraint(equalTo: block.leadingAnchor),
      waves.trailingAnchor.constraint(equalTo: block.trailingAnchor),
      waves.bottomAnchor.constraint(equalTo: block.bottomAnchor),
      waves.heightAnchor.constraint(equalTo: block.heightAnchor, multiplier: 0.3),
      close.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
      close.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      titleLabel.centerYAnchor.constraint(equalTo: close.centerYAnchor),
      titleLabel.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      area.topAnchor.constraint(equalTo: close.bottomAnchor, constant: 4),
      area.bottomAnchor.constraint(equalTo: block.bottomAnchor, constant: -14),
      content.centerYAnchor.constraint(equalTo: area.centerYAnchor),
      content.topAnchor.constraint(greaterThanOrEqualTo: area.topAnchor),
      content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      model.heightAnchor.constraint(equalTo: model.widthAnchor),
      model.widthAnchor.constraint(lessThanOrEqualToConstant: 190),
      big,
      spacer.widthAnchor.constraint(equalTo: replayButton.widthAnchor),
    ])
  }

  private func buildSquare() {
    undoButton = Self.tool("Undo") { [unowned self] in canvas.undo() }
    undoButton.accessibilityLabel = "Undo last stroke"
    clearButton = Self.tool("Clear") { [unowned self] in canvas.clear() }
    giveUpButton = Self.tool("I don’t know") { [unowned self] in finish(gaveUp: true) }
    doneButton = Self.tool("Done", filled: true) { [unowned self] in finish(gaveUp: false) }
    tools = UIStackView(arrangedSubviews: [undoButton, clearButton, giveUpButton, doneButton])
    tools.spacing = 8
    tools.distribution = .fillProportionally
    nextButton = PracticeSessionViewController.bottomButton { [unowned self] in goOn() }
    canvas.onChange = { [unowned self] in enableTools() }

    for v in [canvas, tools!, nextButton!, resultsView] {
      v.translatesAutoresizingMaskIntoConstraints = false
      view.addSubview(v)
    }
    // As wide as the screen allows; on a short screen the block keeps what it needs.
    let wide = canvas.widthAnchor.constraint(equalTo: view.widthAnchor, constant: -16)
    wide.priority = .defaultHigh
    let safe = view.safeAreaLayoutGuide
    blockToSquare = block.bottomAnchor.constraint(equalTo: canvas.topAnchor, constant: -12)
    blockToResults = block.bottomAnchor.constraint(equalTo: safe.topAnchor, constant: 70)
    NSLayoutConstraint.activate([
      blockToSquare,
      wide,
      canvas.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
      canvas.widthAnchor.constraint(lessThanOrEqualTo: view.widthAnchor, constant: -16),
      canvas.heightAnchor.constraint(equalTo: canvas.widthAnchor),
      canvas.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      canvas.topAnchor.constraint(greaterThanOrEqualTo: safe.topAnchor, constant: 200),
      canvas.bottomAnchor.constraint(equalTo: tools.topAnchor, constant: -12),
      tools.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 12),
      tools.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -12),
      tools.bottomAnchor.constraint(equalTo: safe.bottomAnchor, constant: -8),
      tools.heightAnchor.constraint(equalToConstant: 54),
      nextButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      nextButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      nextButton.topAnchor.constraint(equalTo: tools.topAnchor),
      nextButton.bottomAnchor.constraint(equalTo: tools.bottomAnchor),
      resultsView.topAnchor.constraint(equalTo: block.bottomAnchor),
      resultsView.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      resultsView.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      resultsView.bottomAnchor.constraint(equalTo: view.bottomAnchor),
    ])
  }

  private static func style(_ button: UIButton, symbol: String, label: String) {
    var config = UIButton.Configuration.filled()
    config.image = UIImage(systemName: symbol,
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 15,
                                                                          weight: .bold))
    config.baseForegroundColor = .white
    config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.16)
    config.cornerStyle = .capsule
    button.configuration = config
    button.accessibilityLabel = label
    NSLayoutConstraint.activate([
      button.widthAnchor.constraint(equalToConstant: 44),
      button.heightAnchor.constraint(equalToConstant: 44),
    ])
  }

  private static func roundButton(_ symbol: String, label: String,
                                  action: @escaping () -> Void) -> UIButton {
    let button = UIButton(type: .system)
    style(button, symbol: symbol, label: label)
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  private static func tool(_ title: String, filled: Bool = false,
                           action: @escaping () -> Void) -> UIButton {
    let button = PracticeSessionViewController.bottomButton(action)
    button.configuration?.title = title
    button.configuration?.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0,
                                                                  trailing: 12)
    button.configuration?.titleLineBreakMode = .byTruncatingTail
    button.configuration?.titleTextAttributesTransformer =
      UIConfigurationTextAttributesTransformer {
        var outgoing = $0
        outgoing.font = .systemFont(ofSize: 16, weight: .semibold)
        return outgoing
      }
    if !filled {
      // The background's own colour, so it is the same when disabled: the system's grey for that is
      // brighter than this in dark mode.
      button.configuration?.background.backgroundColor = TKMStyle.Color.cellBackground
      button.configuration?.baseForegroundColor = TKMStyle.Color.label
    }
    return button
  }

  // MARK: - Steps

  private func showStep() {
    guard let kanji = session.current else { return showResults() }
    resultsView.isHidden = true
    canvas.isHidden = false
    blockToResults.isActive = false
    blockToSquare.isActive = true
    canvas.reset()
    canvas.isUserInteractionEnabled = true
    promptLabel.text = session.prompt
    promptLabel.isHidden = false
    captionLabel.isHidden = false
    switch session.step {
    case .copy:
      titleLabel.text = "Copy it once"
      captionLabel.text = " " // keeps the verdict's place, so that the model doesn't shrink for it
      showModel(kanji)
    case let .memory(index):
      titleLabel.text = "\(index + 1) of \(session.order.count)"
      captionLabel.text = "From memory"
      modelRow.isHidden = true
      model.show([])
    case .results: break
    }
    giveUpButton.isHidden = session.step == .copy
    setNext(nil)
    enableTools()
    UIAccessibility.post(notification: .screenChanged, argument: promptLabel)
  }

  private func showModel(_ kanji: DrawPair.Kanji) {
    modelRow.isHidden = false
    model.show(models[kanji.character] ?? [])
    model.accessibilityLabel = "\(kanji.character), \(kanji.meaning)"
    view.layoutIfNeeded()
    model.animate()
  }

  @objc private func replay() { model.animate() }

  private func enableTools() {
    guard doneButton != nil else { return }
    let drawn = !canvas.isEmpty && canvas.isUserInteractionEnabled
    for button in [undoButton, clearButton, doneButton] { button?.isEnabled = drawn }
    giveUpButton.isEnabled = canvas.isUserInteractionEnabled
  }

  /// The black button in place of the tools, or the tools.
  private func setNext(_ title: String?) {
    nextButton.configuration?.title = title
    nextButton.isHidden = title == nil
    tools.isHidden = title != nil
  }

  private func finish(gaveUp: Bool) {
    guard let kanji = session.current, canvas.isUserInteractionEnabled else { return }
    canvas.isUserInteractionEnabled = false
    enableTools()
    let screen = view.window?.windowScene?.screen ?? .main
    // Points on the glass are smaller if the window is shown scaled down.
    let drawing = DrawSession
      .Drawing(strokes: canvas.strokes, side: canvas.bounds.width,
               pointsPerMm: DrawInk.pointsPerMm(screen: screen,
                                                isPad: traitCollection.userInterfaceIdiom == .pad),
               undos: canvas.undos, clears: canvas.clears, gaveUp: gaveUp)
    engine.judge(drawing, in: session) { [weak self] record in
      guard let self = self, let record = record else { return }
      self.session.keep(record)
      if self.session.step == .copy {
        self.captionLabel.text = DrawWords.copied(record.verdict, record.result,
                                                  drawn: record.strokes.count)
        self.setNext("Now from memory")
        UIAccessibility.post(notification: .screenChanged, argument: self.captionLabel)
      } else if gaveUp {
        self.captionLabel.text = nil
        self.showModel(kanji)
        self.setNext("Next")
      } else {
        self.goOn()
      }
    }
  }

  private func goOn() {
    session.next()
    showStep()
  }

  // MARK: - The comparison

  private func showResults() {
    titleLabel.text = "Side by side"
    promptLabel.isHidden = true
    captionLabel.isHidden = true
    modelRow.isHidden = true
    canvas.isHidden = true
    nextButton.isHidden = true
    tools.isHidden = true
    blockToSquare.isActive = false
    blockToResults.isActive = true
    resultsView.isHidden = false
    resultsView.subviews.forEach { $0.removeFromSuperview() }

    let columns = session.pair.both.compactMap { kanji in
      session.results[kanji.character].map { column($0, kanji) }
    }
    // Rows rather than two columns, so that what is to be compared lines up.
    let rows = (0 ..< (columns.map(\.count).min() ?? 0)).map { i -> UIStackView in
      let row = UIStackView(arrangedSubviews: columns.map { $0[i] })
      row.distribution = .fillEqually
      row.alignment = .top
      row.spacing = CaptureUI.gridSpacing
      return row
    }
    // Told their width, or a label that needs a second line beside one that doesn't is cut off.
    let width = (min(view.bounds.width - 32, 640) - CaptureUI.gridSpacing) / 2
    for case let label as UILabel in columns.joined() { label.preferredMaxLayoutWidth = width }
    let content = UIStackView(arrangedSubviews: rows)
    content.axis = .vertical
    content.spacing = 10
    // Each kanji is read through before the other.
    let inOrder: [UIView] = columns.flatMap { $0 }
    content.accessibilityElements = inOrder
    let again = Self.tool("Again") { [unowned self] in
      session.again()
      showStep()
    }
    let close = Self.tool("Close", filled: true) { [unowned self] in dismiss(animated: true) }
    let buttons = UIStackView(arrangedSubviews: [again, close])
    buttons.distribution = .fillEqually
    buttons.spacing = CaptureUI.gridSpacing
    let scroll = UIScrollView()
    for v in [scroll, buttons] {
      v.translatesAutoresizingMaskIntoConstraints = false
      resultsView.addSubview(v)
    }
    content.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(content)
    let wide = content.widthAnchor.constraint(equalTo: scroll.frameLayoutGuide.widthAnchor,
                                              constant: -32)
    wide.priority = .defaultHigh
    NSLayoutConstraint.activate([
      scroll.topAnchor.constraint(equalTo: resultsView.topAnchor),
      scroll.leadingAnchor.constraint(equalTo: resultsView.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: resultsView.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: buttons.topAnchor, constant: -8),
      content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor, constant: 16),
      content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor,
                                      constant: -12),
      content.centerXAnchor.constraint(equalTo: scroll.frameLayoutGuide.centerXAnchor),
      content.leadingAnchor.constraint(greaterThanOrEqualTo: scroll.contentLayoutGuide
        .leadingAnchor),
      content.widthAnchor.constraint(lessThanOrEqualToConstant: 640),
      wide,
      buttons.leadingAnchor.constraint(equalTo: resultsView.leadingAnchor, constant: 16),
      buttons.trailingAnchor.constraint(equalTo: resultsView.trailingAnchor, constant: -16),
      buttons.bottomAnchor.constraint(equalTo: view.safeAreaLayoutGuide.bottomAnchor,
                                      constant: -8),
      buttons.heightAnchor.constraint(equalToConstant: 54),
    ])
    UIAccessibility.post(notification: .screenChanged, argument: columns.first?.first)
  }

  /// One kanji's cells, top to bottom.
  private func column(_ record: DrawStore.Record, _ kanji: DrawPair.Kanji) -> [UIView] {
    let telling = DrawWords.telling(DrawData.shared?
      .tells(kanji.character, against: record.partner) ?? [])
    let meaning = Self.label(kanji.meaning, .systemFont(ofSize: 22, weight: .bold))
    meaning.accessibilityTraits = .header
    let words = DrawWords.verdict(record.verdict, record.result, drawn: record.strokes.count,
                                  partner: record.partner)
    let verdict = Self.label(words, .systemFont(ofSize: 16, weight: .semibold))
    verdict.textColor = record.verdict == .right ? CaptureUI.green : TKMStyle.Color.label

    let drawing = DrawStrokesView()
    let side = CGFloat(max(record.cellPoints, 1))
    drawing.show(record.strokes.map { $0.points.map { CGPoint(x: $0[0] / side, y: $0[1] / side) } },
                 marked: telling.flatMap { mark in
                   record.result?.strokes.first { $0.ref == mark.stroke }?.user
                 })
    let right = DrawStrokesView()
    right.show(models[kanji.character] ?? [], marked: telling?.stroke,
               numbered: telling?.named ?? [])
    for (square, label) in [(drawing, "Your drawing for \(kanji.meaning)"),
                            (right, "\(kanji.character), as it should be")] {
      square.heightAnchor.constraint(equalTo: square.widthAnchor).isActive = true
      square.isAccessibilityElement = true
      square.accessibilityTraits = .image
      square.accessibilityLabel = label
    }
    let caption = { Self.label($0, .systemFont(ofSize: 13, weight: .medium),
                               TKMStyle.Color.grey33) }
    let what = Self.label(telling?.words ?? "", .systemFont(ofSize: 15, weight: .semibold),
                          TKMStyle.Color.accent)
    var cells: [UIView] = [meaning, verdict, caption("You"), drawing, caption("Model"), right, what]
    cells.append(judgeWrongButton(record))
    return cells
  }

  private static func label(_ text: String, _ font: UIFont,
                            _ color: UIColor = TKMStyle.Color.label) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = font
    label.textColor = color
    label.numberOfLines = 0
    return label
  }

  /// Logged with the drawing, for tuning the judge. Changes nothing else.
  private func judgeWrongButton(_ record: DrawStore.Record) -> UIView {
    var config = UIButton.Configuration.plain()
    config.title = "Judge got this wrong"
    config.baseForegroundColor = TKMStyle.Color.grey33
    config.imagePadding = 6
    config.contentInsets = NSDirectionalEdgeInsets(top: 10, leading: 0, bottom: 10, trailing: 0)
    config.background.backgroundColor = .clear
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var outgoing = $0
      outgoing.font = .systemFont(ofSize: 13, weight: .medium)
      return outgoing
    }
    let button = UIButton(configuration: config)
    button.changesSelectionAsPrimaryAction = true
    button.contentHorizontalAlignment = .leading
    button.configurationUpdateHandler = {
      $0.configuration?.image = UIImage(systemName: $0.isSelected ? "checkmark.square.fill"
        : "square", withConfiguration: UIImage.SymbolConfiguration(pointSize: 15))
    }
    button.isSelected = record.judgeWrong
    // Nothing was judged after "I don’t know".
    button.isHidden = record.gaveUp
    let character = record.char
    button.addAction(UIAction { [unowned self, unowned button] _ in
      guard var record = session.results[character] else { return }
      record.judgeWrong = button.isSelected
      session.keep(record)
      engine.save(record)
    }, for: .primaryActionTriggered)
    // Hidden inside a stack it would leave the row, and the other column would widen.
    let cell = UIStackView(arrangedSubviews: [button])
    return cell
  }
}

// MARK: - The button on a kanji's page

extension DrawViewController {
  /// "Draw", in the page's top right corner, across from the round back button.
  static func pageButton(_ action: @escaping (UIButton) -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.title = "Draw"
    config.image = UIImage(systemName: "pencil",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 15,
                                                                          weight: .bold))
    config.imagePadding = 6
    config.baseForegroundColor = .white
    config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.16)
    config.cornerStyle = .capsule
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var outgoing = $0
      outgoing.font = .systemFont(ofSize: 16, weight: .semibold)
      return outgoing
    }
    let button = UIButton(configuration: config)
    button.isPointerInteractionEnabled = true
    button.accessibilityHint = "Draw this kanji and one that looks like it"
    button.translatesAutoresizingMaskIntoConstraints = false
    button.heightAnchor.constraint(equalToConstant: 44).isActive = true
    button.addAction(UIAction { [unowned button] _ in action(button) }, for: .touchUpInside)
    return button
  }
}
