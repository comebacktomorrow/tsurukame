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

// FORK-ONLY. A practice session on screen (F2): a `PracticeRunner` and its steps, one at a time.
// Laid out as the review screen is (Dave, 2026-12-06): the item on a block of its colour with the
// close button and progress at the top and its level chip at the bottom, the "Vocabulary
// Meaning" strip under it, and the review's answer field. A chosen step puts its tiles where the
// answer field goes. A wrong answer turns the field red and puts the black button at the bottom,
// as a review does. Every answer is written by `PracticeRecorder` as a practice trial. Nothing
// here reaches WaniKani or its review queue. When the runner is done, the end of the session is
// `PracticeDoneViewController`, built like the end-of-review summary.
final class PracticeSessionViewController: UIViewController, UITextFieldDelegate {
  private let services: TKMServices
  private let index: PracticeIndex
  private let runner: PracticeRunner
  private let recorder = PracticeRecorder(store: CaptureStore.shared)
  private let item: TKMSubject
  private let studyMaterials: TKMStudyMaterials?
  private let assignment: AssignmentSnapshot?

  // The block, as on the review screen.
  private let block = GradientView(frame: .zero, colors: [])
  private let waves = WavesView()
  private let closeButton = UIButton(type: .system)
  private let forwardButton = UIButton(type: .system)
  private let progressLabel = UILabel()
  private let stepLabel = UILabel()
  private let track = UIView()
  private let fill = UIView()
  private var fillWidth: NSLayoutConstraint!
  private let questionLabel = UILabel()
  private let detailLabel = UILabel()
  private let levelChip = PillLabel()
  private let kindChip = PillLabel()
  // Under the block.
  private let promptLabel = UILabel()
  private let scroll = UIScrollView()
  private let content = UIStackView()
  private let feedbackLabel = UILabel()
  private var actionButton: UIButton!
  private var scrollToKeyboard: NSLayoutConstraint!
  private var scrollToButton: NSLayoutConstraint!
  private lazy var kanaInput = TKMKanaInput(delegate: self)

  private var presentedAt = Date()
  private var firstInputAt: Date?
  private var trail = [EditTrailEntry]()
  private var tiles = [Int64: UIButton]()
  private var picks = [Int64]()
  private var answered = false
  private weak var field: AnswerTextField?
  private var ended = false

  /// Called once when the session is closed, done or not, before the log is exported: the
  /// outcome so far, the session's id, and whether anything was answered. F3's reinforcement
  /// writes its plan-outcome here.
  var onEnd: ((PracticeOutcome, String, Bool) -> Void)?
  /// Called once the log written at the end has been pushed (or the push was off or failed), off
  /// the main thread. F4 fetches custody's plans again here.
  var afterPush: (() -> Void)?
  /// FORK-ONLY (F4) recovery: the header where reviews show their progress ("Recovery · session
  /// 2 of 3"), a note under a typed step and under a chosen one, the end of the session, and the
  /// next recovery item to offer from it. All nil for reinforcement and the Development entry,
  /// which show the title and a plain end.
  var headerPrefix: String?
  var typedNote: String?
  var chosenNote: String?
  var doneSummary: ((PracticeOutcome) -> StackScreens.Done)?
  var nextOffer: (subjectId: Int64, title: String, open: () -> Void)?
  private var afterDismiss: (() -> Void)?
  /// FORK-ONLY (D68) Recovery served like reviews: the steps of the whole run before this item's
  /// and in all, so the bar shows the run's progress. Set, the header has no text, the typed step
  /// no chip (only practice is tagged) and no note, and a session done goes straight to `onDone`
  /// with no summary screen.
  var runProgress: (before: Int, total: Int)?
  /// In a run, a typed step that counts for nothing on WaniKani or in Recovery (D26's owed
  /// practice) keeps the Practice chip.
  var typedIsPractice = false
  /// Called on the main thread when the session is done (every typed recall right) and
  /// `runProgress` is set, after `onEnd`. It moves on: the next item, the reviews, or home.
  var onDone: ((PracticeSessionViewController) -> Void)?

  init(services: TKMServices, index: PracticeIndex, plan: PracticePlan, seed: UInt64) {
    self.services = services
    self.index = index
    item = index.subject(plan.subjectId)!
    studyMaterials = services.localCachingClient.getStudyMaterial(subjectId: plan.subjectId)
    assignment = services.localCachingClient.getAssignment(subjectId: plan.subjectId)
      .flatMap { CaptureSession.assignmentSnapshot($0) }
    var rng = PracticeRandom(seed: seed)
    runner = PracticeRunner(plan: plan) { index.question($0, for: plan.subjectId, using: &rng) }
    super.init(nibName: nil, bundle: nil)
    navigationItem.title = "Practice"
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: - Layout

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.setNavigationBarHidden(true, animated: animated)
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = TKMStyle.meaningColor1

    // The subject's block: its colour, rounded bottom corners and the faint waves.
    block.colors = TKMStyle.gradient(forSubject: item)
    block.layer.cornerRadius = 28
    block.layer.cornerCurve = .continuous
    block.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    block.clipsToBounds = true
    block.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(block)
    waves.waveColor = UIColor.white.withAlphaComponent(0.08)
    waves.fillColor = UIColor.black.withAlphaComponent(0.08)
    waves.radius = 36
    waves.isHidden = !Settings.showWavesBackground
    waves.translatesAutoresizingMaskIntoConstraints = false
    block.addSubview(waves)

    // The header: close, the progress line and its bar, and the forward arrow once answered.
    Self.headerButton(closeButton, symbol: "xmark", label: "End session")
    closeButton.addAction(UIAction { [unowned self] _ in finish() }, for: .touchUpInside)
    Self.headerButton(forwardButton, symbol: "chevron.right", label: "Next")
    forwardButton.addAction(UIAction { [unowned self] _ in next() }, for: .touchUpInside)
    forwardButton.alpha = 0
    for label in [progressLabel, stepLabel] {
      label.font = .systemFont(ofSize: 13, weight: .bold)
      label.textColor = .white
    }
    stepLabel.textAlignment = .right
    progressLabel.text = runProgress == nil ? (headerPrefix ?? navigationItem.title) : nil
    track.backgroundColor = UIColor.white.withAlphaComponent(0.22)
    track.layer.cornerRadius = 3
    track.clipsToBounds = true
    fill.backgroundColor = .white
    fill.layer.cornerRadius = 3
    fill.translatesAutoresizingMaskIntoConstraints = false
    track.addSubview(fill)
    let labels = UIStackView(arrangedSubviews: [progressLabel, stepLabel])
    let middle = UIStackView(arrangedSubviews: [labels, track])
    middle.axis = .vertical
    middle.spacing = 6
    let header = UIStackView(arrangedSubviews: [closeButton, middle, forwardButton])
    header.alignment = .center
    header.spacing = 12
    header.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(header)

    // The question, centred above the chips.
    questionLabel.textColor = .white
    questionLabel.textAlignment = .center
    questionLabel.numberOfLines = 2
    questionLabel.adjustsFontSizeToFitWidth = true
    questionLabel.minimumScaleFactor = 0.4
    TKMStyle.addShadowToView(questionLabel, offset: 1, opacity: 0.2, radius: 4)
    detailLabel.textColor = UIColor.white.withAlphaComponent(0.85)
    detailLabel.textAlignment = .center
    detailLabel.numberOfLines = 0
    detailLabel.font = .preferredFont(forTextStyle: .body)
    let question = UIStackView(arrangedSubviews: [questionLabel, detailLabel])
    question.axis = .vertical
    question.spacing = 6
    question.translatesAutoresizingMaskIntoConstraints = false
    block.addSubview(question)
    levelChip.text = "Level \(item.level)"
    let chips = UIStackView(arrangedSubviews: [levelChip, kindChip])
    chips.spacing = 8
    chips.translatesAutoresizingMaskIntoConstraints = false
    block.addSubview(chips)
    let questionArea = UILayoutGuide()
    block.addLayoutGuide(questionArea)

    // Under the block: the strip, then the answer field or the tiles, then the button.
    promptLabel.textAlignment = .center
    promptLabel.numberOfLines = 2
    promptLabel.adjustsFontSizeToFitWidth = true
    promptLabel.minimumScaleFactor = 0.7
    promptLabel.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(promptLabel)

    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.keyboardDismissMode = .interactive
    scroll.alwaysBounceVertical = false
    view.addSubview(scroll)
    content.axis = .vertical
    content.spacing = CaptureUI.gridSpacing
    content.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(content)
    feedbackLabel.numberOfLines = 0
    feedbackLabel.font = .preferredFont(forTextStyle: .subheadline)
    feedbackLabel.textAlignment = .center

    actionButton = Self.bottomButton { [unowned self] in next() }
    actionButton.isHidden = true
    view.addSubview(actionButton)

    fillWidth = fill.widthAnchor.constraint(equalToConstant: 0)
    scrollToKeyboard = scroll.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor,
                                                      constant: -8)
    scrollToButton = scroll.bottomAnchor.constraint(equalTo: actionButton.topAnchor, constant: -8)
    // The tiles or field take what they need; the block has the rest.
    let fit = scroll.heightAnchor.constraint(equalTo: content.heightAnchor, constant: 8)
    fit.priority = .defaultHigh
    NSLayoutConstraint.activate([
      block.topAnchor.constraint(equalTo: view.topAnchor),
      block.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      block.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      block.bottomAnchor.constraint(equalTo: promptLabel.topAnchor),
      waves.leadingAnchor.constraint(equalTo: block.leadingAnchor),
      waves.trailingAnchor.constraint(equalTo: block.trailingAnchor),
      waves.bottomAnchor.constraint(equalTo: block.bottomAnchor),
      waves.heightAnchor.constraint(equalTo: block.heightAnchor, multiplier: 0.3),

      header.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
      header.heightAnchor.constraint(equalToConstant: 48),
      header.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      header.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      closeButton.widthAnchor.constraint(equalToConstant: 44),
      closeButton.heightAnchor.constraint(equalToConstant: 44),
      forwardButton.widthAnchor.constraint(equalToConstant: 44),
      forwardButton.heightAnchor.constraint(equalToConstant: 44),
      track.heightAnchor.constraint(equalToConstant: 6),
      fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
      fill.topAnchor.constraint(equalTo: track.topAnchor),
      fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
      fillWidth,

      questionArea.topAnchor.constraint(equalTo: header.bottomAnchor, constant: 4),
      questionArea.bottomAnchor.constraint(equalTo: chips.topAnchor, constant: -8),
      question.centerYAnchor.constraint(equalTo: questionArea.centerYAnchor),
      question.topAnchor.constraint(greaterThanOrEqualTo: questionArea.topAnchor),
      question.leadingAnchor.constraint(equalTo: block.leadingAnchor, constant: 16),
      question.trailingAnchor.constraint(equalTo: block.trailingAnchor, constant: -16),
      chips.centerXAnchor.constraint(equalTo: block.centerXAnchor),
      chips.bottomAnchor.constraint(equalTo: block.bottomAnchor, constant: -24),
      block.heightAnchor.constraint(greaterThanOrEqualToConstant: 220),

      promptLabel.heightAnchor.constraint(equalToConstant:
        UIFontMetrics(forTextStyle: .subheadline).scaledValue(for: 48)),
      promptLabel.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      promptLabel.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      promptLabel.bottomAnchor.constraint(equalTo: scroll.topAnchor),

      scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      scrollToKeyboard,
      fit,
      content.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor),
      content.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor),
      content.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor,
                                       constant: 16),
      content.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor,
                                        constant: -16),

      actionButton.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: 16),
      actionButton.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -16),
      actionButton.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor,
                                           constant: -8),
      actionButton.heightAnchor.constraint(equalToConstant: 54),
    ])

    showCurrent()
  }

  private static func headerButton(_ button: UIButton, symbol: String, label: String) {
    var config = UIButton.Configuration.filled()
    config.image = UIImage(systemName: symbol,
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 15,
                                                                          weight: .bold))
    config.baseForegroundColor = .white
    config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.16)
    config.cornerStyle = .capsule
    button.configuration = config
    button.accessibilityLabel = label
  }

  /// The black button the review screen puts at the bottom after a wrong answer.
  static func bottomButton(_ action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.cornerStyle = .capsule
    config.baseBackgroundColor = TKMStyle.Color.label
    config.baseForegroundColor = TKMStyle.Color.background
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var outgoing = $0
      outgoing.font = .systemFont(ofSize: 18, weight: .semibold)
      return outgoing
    }
    let button = UIButton(configuration: config)
    button.translatesAutoresizingMaskIntoConstraints = false
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  private func setAction(_ title: String?) {
    actionButton.configuration?.title = title
    actionButton.isHidden = title == nil
    scrollToKeyboard.isActive = title == nil
    scrollToButton.isActive = title != nil
    UIView.animate(withDuration: 0.2) { self.forwardButton.alpha = title == nil ? 0 : 1 }
  }

  /// "Vocabulary Meaning" as the review screen's strip says it, the side in bold.
  private func setPrompt(_ lead: String, _ bold: String, reading: Bool) {
    let size = UIFont.preferredFont(forTextStyle: .body).pointSize
    let text = NSMutableAttributedString(string: lead.isEmpty ? "" : lead + " ",
                                         attributes: [.font: UIFont.systemFont(ofSize: size)])
    text.append(NSAttributedString(string: bold,
                                   attributes: [.font: UIFont.boldSystemFont(ofSize: size)]))
    promptLabel.attributedText = text
    promptLabel.textColor = reading ? TKMStyle.readingTextColor : TKMStyle.Color.label
    UIView.animate(withDuration: 0.2) {
      self.view.backgroundColor = reading ? TKMStyle.readingColor1 : TKMStyle.meaningColor1
    }
  }

  private var subjectTypeName: String {
    switch item.subjectType {
    case .radical: return "Radical"
    case .kanji: return "Kanji"
    default: return "Vocabulary"
    }
  }

  private func setQuestion(japanese: Bool, text: String? = nil) {
    if japanese {
      let size = TKMStyle.reviewSubjectFontSize()
      questionLabel.font = UIFont(name: TKMStyle.japaneseFontName, size: size)
        ?? .systemFont(ofSize: size)
      questionLabel.attributedText = japaneseText(item, imageSize: size)
    } else {
      questionLabel.font = .systemFont(ofSize: 34, weight: .semibold)
      questionLabel.text = text
    }
  }

  // MARK: - Steps

  private func showCurrent() {
    content.arrangedSubviews.forEach { $0.removeFromSuperview() }
    tiles = [:]
    picks = []
    answered = false
    firstInputAt = nil
    trail = []
    feedbackLabel.text = nil
    setAction(nil)
    presentedAt = Date()

    guard let (number, step) = runner.current else {
      if runProgress != nil, let onDone = onDone, runner.outcome.done {
        endQuietly()
        onDone(self)
      } else {
        showDone()
      }
      return
    }
    let total = runner.steps.count
    view.layoutIfNeeded()
    if let run = runProgress {
      stepLabel.text = nil
      fillWidth.constant = track.bounds.width * CGFloat(run.before + number - 1)
        / CGFloat(max(run.total, 1))
    } else {
      stepLabel.text = "Step \(number) of \(total)"
      fillWidth.constant = track.bounds.width * CGFloat(number - 1) / CGFloat(max(total, 1))
    }
    UIView.animate(withDuration: 0.25) { self.track.layoutIfNeeded() }
    switch step {
    case let .chosen(question): showChosen(question)
    case let .typed(side): showTyped(side)
    }
  }

  private func showChosen(_ question: PracticeQuestion) {
    view.endEditing(true)
    kindChip.text = "Practice"
    kindChip.isHidden = false
    // English where the prompt is a meaning, Japanese where it is a form.
    let english = question.type == .whichKanjiMeans ||
      (question.type == .composition && question.mode == .assembled)
    if question.type == .whatDoesItMean || question.type == .whichReading {
      setQuestion(japanese: true) // a radical may be a picture
    } else if english {
      setQuestion(japanese: false, text: question.prompt)
    } else {
      questionLabel.font = UIFont(name: TKMStyle.japaneseFontName, size: 56)
        ?? .systemFont(ofSize: 56)
      questionLabel.text = question.prompt
    }
    detailLabel.text = question.detail
    detailLabel.isHidden = detailLabel.text == nil
    setPrompt("", question.mode == .assembled ? "\(question.ask) Pick \(question.picksNeeded)."
      : question.ask, reading: false)

    var cells = [UIView]()
    for option in question.options {
      let tile: UIButton
      if let text = option.text {
        // No subject: a reading near miss, or a wrong answer you typed before.
        let tap = { [unowned self] in tapped(option.subjectId, question) }
        tile = question.showsMeanings ? Self.meaningTile(text, color: Self.color(for: item),
                                                         action: tap)
          : Self.readingTile(text, action: tap)
      } else {
        guard let subject = index.subject(option.subjectId) else { continue }
        tile = Self.tile(subject, meaning: question.showsMeanings,
                         reading: question.showsReadings) { [unowned self] in
          tapped(option.subjectId, question)
        }
      }
      tiles[option.subjectId] = tile
      cells.append(tile)
    }
    CaptureUI.rows(of: cells, columns: 2).forEach { content.addArrangedSubview($0) }
    if question.mode == .assembled {
      let check = CaptureUI.categoryButton(title: "Check") { [unowned self] in
        submitChosen(question)
      }
      check.isEnabled = false
      check.tag = 1
      content.addArrangedSubview(check)
    }
    feedbackLabel.textColor = TKMStyle.Color.grey66
    feedbackLabel.text = runProgress == nil ? chosenNote : nil
    content.addArrangedSubview(feedbackLabel)
  }

  private func tapped(_ id: Int64, _ question: PracticeQuestion) {
    guard !answered else { return }
    if firstInputAt == nil { firstInputAt = Date() }
    if question.mode == .chosen {
      picks = [id]
      submitChosen(question)
      return
    }
    if let i = picks.firstIndex(of: id) { picks.remove(at: i) } else { picks.append(id) }
    for (tileId, tile) in tiles {
      tile.layer.borderWidth = picks.contains(tileId) ? 4 : 0
      // Ink, not the accent: red would read as "wrong" before anything is checked.
      tile.layer.borderColor = UIColor.label.cgColor
    }
    (content.arrangedSubviews.first { $0.tag == 1 } as? UIButton)?.isEnabled =
      picks.count == question.picksNeeded
  }

  private func submitChosen(_ question: PracticeQuestion) {
    guard !answered, let number = runner.current?.number else { return }
    answered = true
    let attemptIndex = runner.currentAttemptIndex
    let right = runner.answerChosen(picks)
    recorder.record(recorder.chosenTrial(question, step: number, attemptIndex: attemptIndex,
                                         picked: picks, planId: runner.plan.planId, item: item,
                                         assignment: assignment, presentedAt: presentedAt,
                                         pickedAt: firstInputAt ?? Date(),
                                         subject: index.subject))
    for (id, tile) in tiles {
      // Not disabled, which would grey the answer out too: `answered` ignores further taps.
      if question.answers.contains(id) {
        tile.layer.borderWidth = 4
        tile.layer.borderColor = CaptureUI.green.cgColor
      } else if picks.contains(id) {
        tile.layer.borderWidth = 4
        tile.layer.borderColor = TKMStyle.Color.accent.cgColor
        tile.alpha = 0.6
      } else {
        tile.layer.borderWidth = 0
        tile.alpha = 0.6
      }
    }
    content.arrangedSubviews.first { $0.tag == 1 }?.isHidden = true
    feedbackLabel.textColor = right ? CaptureUI.green : TKMStyle.Color.accent
    feedbackLabel.text = right ? "Right." : "Not quite: the answer is outlined in green."
    setAction("Next")
  }

  private func showTyped(_ side: TaskType) {
    let reading = side == .reading
    kindChip.text = typedIsPractice ? "Practice" : "Typed recall"
    kindChip.isHidden = runProgress != nil && !typedIsPractice
    setQuestion(japanese: true)
    detailLabel.isHidden = true
    let sideName = reading ? "Reading" : (item.subjectType == .radical ? "Name" : "Meaning")
    setPrompt(subjectTypeName, sideName, reading: reading)

    let field = AnswerTextField()
    field.font = .preferredFont(forTextStyle: .title2)
    field.textAlignment = .center
    field.textColor = TKMStyle.Color.label
    field.attributedPlaceholder = NSAttributedString(string: reading ? "答え" : "Your Response")
    field.autocorrectionType = .no
    field.autocapitalizationType = .none
    field.returnKeyType = .done
    let isDark = traitCollection.userInterfaceStyle == .dark
    field.isOnInk = reading && !isDark
    field.overrideUserInterfaceStyle = reading && isDark ? .light : .unspecified
    field.keyboardAppearance = isDark ? .dark : .default
    field.useJapaneseKeyboard = Settings.autoSwitchKeyboard && reading
    field.heightAnchor.constraint(equalToConstant:
      UIFontMetrics(forTextStyle: .title2).scaledValue(for: 64)).isActive = true
    kanaInput.enabled = reading
    kanaInput.alphabet = .hiragana
    field.delegate = kanaInput
    field.addAction(UIAction { [unowned self, unowned field] _ in edited(field) },
                    for: .editingChanged)
    content.addArrangedSubview(field)
    feedbackLabel.textColor = reading ? TKMStyle.readingTextColor.withAlphaComponent(0.7)
      : TKMStyle.Color.grey66
    feedbackLabel.text = runProgress == nil ? typedNote : nil
    content.addArrangedSubview(feedbackLabel)
    self.field = field
    field.becomeFirstResponder()
  }

  private func edited(_ field: UITextField) {
    let now = Date()
    if firstInputAt == nil { firstInputAt = now }
    guard trail.count < 200 else { return }
    let ms = Int(now.timeIntervalSince(firstInputAt ?? now) * 1000)
    trail.append(EditTrailEntry(ms: ms, text: field.text ?? ""))
  }

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    if answered { next() } else { submitTyped(textField) }
    return false
  }

  private func submitTyped(_ field: UITextField) {
    guard let (number, step) = runner.current, case let .typed(side) = step else { return }
    let raw = field.text ?? ""
    guard !raw.trimmingCharacters(in: .whitespaces).isEmpty else { return }
    let normalized = AnswerChecker.normalizedString(raw, taskType: side,
                                                    alphabet: kanaInput.alphabet)
    let result = AnswerChecker.checkAnswer(normalized, subject: item,
                                           studyMaterials: studyMaterials, taskType: side,
                                           localCachingClient: services.localCachingClient)
    let verdict = CaptureSession.verdict(for: result)
    let attemptIndex = runner.currentAttemptIndex
    runner.answerTyped(correct: verdict.isCorrect, marked: verdict.marked)
    recorder.record(recorder.typedTrial(side: side, step: number, attemptIndex: attemptIndex,
                                        item: item, studyMaterials: studyMaterials,
                                        rawText: raw, normalizedText: normalized,
                                        verdict: verdict, planId: runner.plan.planId,
                                        assignment: assignment, presentedAt: presentedAt,
                                        firstInputAt: firstInputAt, editTrail: trail))
    guard verdict.marked else {
      // A shake: try again, as in a review.
      Self.shake(field)
      feedbackLabel.textColor = side == .reading ? TKMStyle.readingTextColor
        : TKMStyle.Color.label
      feedbackLabel.text = Self.shakeText(result)
      presentedAt = Date()
      firstInputAt = nil
      trail = []
      return
    }
    answered = true
    if verdict.isCorrect {
      // Straight on, as a review goes on after a right answer.
      field.isEnabled = false
      DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { [weak self] in self?.next() }
      return
    }
    // Wrong, as a review shows it: the field red, the answer under it, and the button.
    field.textColor = TKMStyle.Color.accent
    field.isEnabled = false
    view.endEditing(true)
    let answer = side == .reading ? item.commaSeparatedPrimaryReadings
      : item.commaSeparatedMeanings(showOldMnemonic: false)
    feedbackLabel.textColor = side == .reading ? TKMStyle.readingTextColor
      : TKMStyle.Color.label
    feedbackLabel.text = "The answer is \(answer). It comes back until it's right."
    setAction("Next")
  }

  private static func shake(_ view: UIView) {
    let animation = CAKeyframeAnimation(keyPath: "transform.translation.x")
    animation.values = [-12, 12, -8, 8, -4, 4, 0]
    animation.duration = 0.4
    view.layer.add(animation, forKey: "shake")
  }

  private static func shakeText(_ result: AnswerChecker.AnswerCheckerResult) -> String {
    switch result {
    case .OtherKanjiReading: return "That's another of its readings: the one wanted is different."
    case .MismatchingOkurigana: return "Look at the okurigana."
    case .IsReadingButWantMeaning: return "That's its reading: type its meaning."
    case .ContainsInvalidCharacters: return "That has characters that can't be checked."
    default: return "Try again."
    }
  }

  private func next() {
    guard answered else { return }
    view.endEditing(true)
    showCurrent()
  }

  // MARK: - The end

  /// The end of the session, built like the end-of-review summary (`PracticeDoneViewController`).
  /// Recovery gives its own (`doneSummary`); reinforcement and the Development entry get a plain
  /// one with the attempts on each side.
  private func showDone() {
    let outcome = runner.outcome
    fillWidth.constant = track.bounds.width
    let summary = doneSummary?(outcome) ?? plainSummary(outcome)
    var notes = [String]()
    if !runner.refused.isEmpty {
      notes.append("Not asked, another side: " + runner.refused.map { $0.title }
        .joined(separator: ", "))
    }
    if !runner.unavailable.isEmpty {
      notes.append("Not possible for this item: " + runner.unavailable.map { $0.title }
        .joined(separator: ", "))
    }
    let offer = outcome.done ? nextOffer : nil
    let done = PracticeDoneViewController(services: services, summary: summary, notes: notes,
                                          next: offer.map { ($0.subjectId, $0.title) })
    done.onClose = { [unowned self] in finish() }
    done.onNext = { [unowned self] in
      afterDismiss = offer?.open
      finish()
    }
    view.endEditing(true)
    navigationController?.pushViewController(done, animated: true)
  }

  private func plainSummary(_ outcome: PracticeOutcome) -> StackScreens.Done {
    let cards = runner.plan.failedSides.map { side -> StackScreens.Done.Card in
      let n = outcome.attempts[side] ?? 0
      return .init(value: "\(n)", caption: "\(PracticeRecorder.sideName(side).capitalized) " +
        "attempt\(n == 1 ? "" : "s")")
    }
    return StackScreens.Done(title: outcome.done ? "Practice done" : "Not finished",
                             cards: Array(cards.prefix(2)),
                             item: StackScreens.Entry(subjectId: item.id,
                                                      note: outcome.done ? "Practice done"
                                                        : "Practice still open",
                                                      now: !outcome.done),
                             footer: outcome.done ? nil
                               : "It counts once every typed recall is right.")
  }

  /// The end of a session done inside a run: the outcome written and the log pushed, as
  /// `finish` does, but nothing dismissed; `onDone` moves on.
  private func endQuietly() {
    view.endEditing(true)
    if !ended {
      ended = true
      onEnd?(runner.outcome, recorder.sessionId, !runner.goes.isEmpty)
    }
    if let store = CaptureStore.shared {
      CaptureSession.pushNew(store) { [afterPush] in afterPush?() }
    }
  }

  private func finish() {
    if !ended {
      ended = true
      onEnd?(runner.outcome, recorder.sessionId, !runner.goes.isEmpty)
    }
    if let store = CaptureStore.shared {
      CaptureSession.pushNew(store) { [afterPush] in afterPush?() }
    }
    dismiss(animated: true) { [afterDismiss] in afterDismiss?() }
  }

  // MARK: - Tiles

  static func color(for subject: TKMSubject) -> UIColor {
    switch subject.subjectType {
    case .radical: return TKMStyle.radicalColor1
    case .kanji: return TKMStyle.kanjiColor1
    default: return TKMStyle.vocabularyColor1
    }
  }

  /// A meaning as text, in the item's colour: a wrong meaning you typed (what_does_it_mean_v2).
  private static func meaningTile(_ text: String, color: UIColor,
                                  action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = color
    config.baseForegroundColor = .white
    config.cornerStyle = .fixed
    config.background.cornerRadius = CaptureUI.cornerRadius
    var title = AttributedString(text)
    title.font = .systemFont(ofSize: 20, weight: .semibold)
    title.foregroundColor = .white
    config.attributedTitle = title
    config.titleAlignment = .center
    let button = UIButton(configuration: config)
    button.layer.cornerRadius = CaptureUI.cornerRadius
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  /// A reading on black, as the review shows a reading question (which_reading).
  private static func readingTile(_ kana: String, action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = UIColor(red: 0.12, green: 0.11, blue: 0.10, alpha: 1)
    config.baseForegroundColor = .white
    config.cornerStyle = .fixed
    config.background.cornerRadius = CaptureUI.cornerRadius
    let size: CGFloat = kana.count > 4 ? 24 : 30
    var title = AttributedString(kana)
    title.font = UIFont(name: TKMStyle.japaneseFontName, size: size) ?? .systemFont(ofSize: size)
    title.foregroundColor = .white
    config.attributedTitle = title
    let button = UIButton(configuration: config)
    button.layer.cornerRadius = CaptureUI.cornerRadius
    button.accessibilityLabel = kana
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  /// A tile showing the subject, or its meaning (in the subject's colour) for what_does_it_mean.
  private static func tile(_ subject: TKMSubject, meaning: Bool = false, reading: Bool = false,
                           action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = color(for: subject)
    config.baseForegroundColor = .white
    config.cornerStyle = .fixed
    config.background.cornerRadius = CaptureUI.cornerRadius
    if meaning {
      var title = AttributedString(subject.primaryMeaning)
      title.font = .systemFont(ofSize: 20, weight: .semibold)
      title.foregroundColor = .white
      config.attributedTitle = title
      config.titleAlignment = .center
    } else if reading, let kana = PracticeIndex.reading(subject) {
      return readingTile(kana, action: action)
    } else {
      let size: CGFloat = subject.japanese.count > 3 ? 26 : 36
      var title = AttributedString(japaneseText(subject, imageSize: size))
      title.font = .systemFont(ofSize: size)
      title.foregroundColor = .white
      config.attributedTitle = title
    }
    let button = UIButton(configuration: config)
    button.layer.cornerRadius = CaptureUI.cornerRadius
    button.heightAnchor.constraint(greaterThanOrEqualToConstant: 84).isActive = true
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }
}
