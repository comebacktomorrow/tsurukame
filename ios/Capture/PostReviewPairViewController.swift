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

// FORK-ONLY. Stage 6 (CAPTURE.md section 2.8): one wrong attempt, after the review, with the
// answer in view.
//
// REVIEW-FLOW PROTOTYPE (2026-11-21, David: "lets move to real code"; design in the "Review flow
// walk-through" artifact). Not shipped. The v2 screen asked a chain of questions about its own
// opinion ("Still right?", "Is that what happened?", "Which part went wrong?") and then repeated
// the in-review screen's grid. This one is a single card that is already filled in, and you edit
// what is wrong:
//
// - The top is upstream's own review bar: back, a progress bar counting through the wrong
//   answers, and settings. Then the item on its colour, and what was typed against what was
//   right.
// - **Looks like** (round 3; "What changed" before): the part (the word's kanji, tap one;
// pre-filled from the sink's reading
//   split or from the in-review weak part), and one chip per change the kana diff found, each
//   with its own optional Right / Wrong (David, 2026-11-21, from the mistake model review).
// - **Why**: Typo, Near Miss, Forgot, mildest first (David's order), the in-review pick already
//   selected. "Another item" opens the tiles and Search only when tapped. A note is an addition,
//   not a why.
// - **Next** (Finish on the last) records what is on the card and moves on. Back records nothing.
final class PostReviewPairViewController: UIViewController, SearchResultViewControllerDelegate,
  UITextFieldDelegate, TKMViewController {
  /// What was recorded, as the summary row should now say it.
  enum Recorded {
    /// An account, and the verdict on the label that went with it, if there was one, with each
    /// change the label named and its own verdict (prototype), for the summary row.
    case reflection(String?, verdict: String?, changes: [(text: String, verdict: String?)] = [])
  }

  private enum Why: String, CaseIterable {
    case typo
    case nearMiss = "near_miss"
    case forgot = "drew_a_blank"

    var title: String {
      switch self {
      case .typo: return "Typo"
      case .nearMiss: return "Near Miss"
      case .forgot: return "Forgot"
      }
    }
  }

  /// Naming the slip (David, 2026-11-23): one fixed list, the same every time and nothing
  /// pre-picked during the review, so it gives nothing away. Readings only.
  enum Named: String, CaseIterable {
    // 2026-11-23, from David's own history (near-miss edits: vowel 131, voicing 115, consonant
    // 76, a beat dropped/added or lengthened 151, ん 24, っ 10): っ and ん are beats, so they
    // sit with Length; vowel and consonant get their own.
    // David, 2026-11-23: smallest change first.
    case consonant
    case vowel
    case voicing
    case length
    case otherReading = "other_reading"
    case notSure = "not_sure"

    var title: String {
      switch self {
      case .length: return "Length"
      case .voicing: return "Voicing"
      case .vowel: return "Vowel"
      case .consonant: return "Consonant"
      case .otherReading: return "Other reading"
      case .notSure: return "Not sure"
      }
    }

    /// A made-up example under the chip before the answer shows (David, 2026-11-23); the same
    /// every time, so it says nothing about this mistake.
    var example: String? {
      switch self {
      case .length: return "ゆう ↔ ゆ /っ/ん"
      case .voicing: return "か ↔ が"
      case .vowel: return "こ ↔ く"
      case .consonant: return "か ↔ さ"
      default: return nil
      }
    }

    /// What the label says the slip was, in the list's terms, each with its detail ("−う",
    /// "さ → ざ"); empty when it names none of them. Voicing and Other reading can both be true:
    /// a voiced reading that is also another listed reading of the kanji (rendaku) is both.
    /// The chip a kana-diff edit belongs to, or nil for one no chip covers (small kana, a
    /// contraction, the same sound spelled otherwise, swapped order).
    static func of(_ edit: KanaDiff.Edit) -> Named? {
      edit.namingChip.flatMap(Named.init(rawValue:))
    }

    /// The label's edits no chip covers, as Looks like words them: shown as lines under the
    /// chips so nothing the label knows is lost.
    static func leftover(in label: ShownLabel?) -> [String] {
      guard let label = label, let kana = label.kana, kana.near, label.names == nil else {
        return []
      }
      return kana.edits.filter { of($0) == nil }.map { edit in
        SystemLabel.shortName(edit) + (SystemLabel.change(edit).map { " (\($0))" } ?? "")
      }
    }

    static func found(in label: ShownLabel?) -> [Named: String] {
      guard let label = label else { return [:] }
      var out = [Named: [String]]()
      if let kana = label.kana, kana.near, label.names == nil {
        for edit in kana.edits {
          guard let chip = of(edit) else { continue }
          out[chip, default: []].append(SystemLabel.change(edit) ?? "")
        }
      }
      let text = label.text.lowercased()
      if label.names != nil || text.contains("other reading") || text.contains("rendaku") {
        out[.otherReading, default: []].append(label.text)
      }
      return out.mapValues { $0.filter { !$0.isEmpty }.joined(separator: ", ") }
    }
  }

  /// One thing the label says changed, judged on its own.
  private struct Change {
    /// The edit's place in the kana diff, or nil for a label that is not a kana diff.
    let index: Int?
    let text: String
  }

  private let attempt: CaptureSession.ReviewedAttempt
  private let subject: TKMSubject
  /// Non-nil only when this attempt is labelled and there is a label to show.
  private let shown: ShownLabel?
  /// Why there is no label, when there is none for a reason: marked on the card (not for
  /// `no_candidate`) and recorded with the account (2026-11-30).
  private let absence: LabelAbsence?
  /// The kanji the sink's reading split blames for the whole error, when it named one.
  private let prefilledPart: String?
  private let capture: CaptureSession
  private let services: TKMServices
  private let candidateProvider: CandidateProvider?

  var onRecorded: ((Recorded) -> Void)?
  /// Moves on to the next wrong answer not yet done, or back to the summary; set by the summary.
  var onAdvance: (() -> Void)?
  /// How many others are still to do; none makes the button Finish.
  var othersLeft = 0
  /// Where this one sits in the summary's list, and how many are labelled, for the bar.
  var position = 1
  var total = 1
  var labelled = 0

  private let inReview: CaptureSession.InReviewAccount?
  /// The word's kanji in order; empty when there is no part to pick (one kanji, kana only).
  private let parts: [TKMSubject]
  private let changes: [Change]

  // What the card says now.
  private var part: String?
  private var partTouched = false
  private var why: Why?
  private var chosenItem: TKMSubject?
  private var chosenSearched = false
  private var verdicts = [Int: String]()
  private var noteOpen = false
  /// The slip as named, when the chips are on screen: any number of them (David, 2026-11-23).
  private var named = Set<Named>()
  private var tiles = [PairTile]()
  private var tilesShown = false
  private var resolved = false

  private var scroll: UIScrollView!
  private var body: UIStackView!
  private var noteField: UITextField?

  // Round 5 (David, 2026-11-21): this card also replaces the classification screen during the
  // review. There the answer is hidden until the eye is tapped; what is said is recorded as the
  // in-review annotation, and the review gets control back through `onReviewDone`.
  private let duringReview: Bool
  /// Whether the answer is on screen. Always, after the review; after the eye, during it.
  private var answerSeen: Bool
  /// During the review: (move on to the next item, the category chosen). Fired once.
  var onReviewDone: ((_ showAnswer: Bool, _ category: String?) -> Void)?
  /// Round 6 (David, 2026-11-21): during the review the card sits inside the review screen,
  /// under its own header and answer box, so it draws no header of its own and the review shows
  /// and removes it. The eye is the review's to draw; it calls `revealAnswer()`.
  var embedded = false
  private var pairLabel: UILabel?
  private var pairIcon: UIButton?
  private var nextButton: UIButton?

  init(attempt: CaptureSession.ReviewedAttempt, subject: TKMSubject, shown: ShownLabel?,
       prefilledPart: String? = nil, capture: CaptureSession, services: TKMServices,
       candidateProvider: CandidateProvider? = nil, duringReview: Bool = false,
       absence: LabelAbsence? = nil) {
    self.duringReview = duringReview
    answerSeen = !duringReview
    self.attempt = attempt
    self.subject = subject
    // A Forgot's typed text is a guess, so an item it happens to match is not put in front of it
    // (v2.2). Labels that name no item still show.
    let forgot = attempt.annotation?.route == ["drew_a_blank"]
    self.shown = forgot && shown?.names != nil ? nil : shown
    self.absence = shown == nil ? absence : nil
    self.capture = capture
    self.services = services
    self.candidateProvider = candidateProvider
    inReview = attempt.annotation
    let kanji = AttemptAnnotationViewController.kanjiInOrder(of: subject, services: services)
    parts = kanji.count >= 2 ? kanji : []
    let labelled = shown != nil
    self.prefilledPart = labelled && attempt.axis == .reading
      && parts.contains { $0.japanese == prefilledPart } ? prefilledPart : nil

    // One chip per change when the label is a near kana diff; otherwise the label as one chip.
    if let label = self.shown {
      if let kana = label.kana, kana.near, label.names == nil, !kana.edits.isEmpty {
        changes = kana.edits.enumerated().map { index, edit in
          let detail = SystemLabel.change(edit).map { " (\($0))" } ?? ""
          let name = SystemLabel.shortName(edit)
          return Change(index: index,
                        text: (name == "Vowel" ? "Different vowel" : name) + detail)
        }
      } else {
        changes = [Change(index: nil, text: label.text)]
      }
    } else {
      changes = []
    }
    super.init(nibName: nil, bundle: nil)

    // The card starts as the in-review account said it.
    if let account = inReview {
      if account.chosen.isEmpty {
        why = account.route.first.flatMap(Why.init(rawValue:))
      } else if let id = account.chosen.first {
        chosenItem = services.localCachingClient.getSubject(id: id)
      }
      if let weak = account.weakPart?.first,
         let kanji = parts.first(where: { $0.id == weak }) {
        part = kanji.japanese
      } else if account.weakPart?.isEmpty == true, !parts.isEmpty {
        part = "whole"
      }
      for verdict in account.changeVerdicts ?? [] { verdicts[verdict.index] = verdict.verdict }
      named = Set((account.named ?? []).compactMap(Named.init(rawValue:)))
    }
    if part == nil, let prefilled = self.prefilledPart { part = prefilled }
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// What was accepted, as the pair shows it: the primary readings or primary meanings.
  static func acceptedText(_ subject: TKMSubject, _ axis: TaskType) -> String {
    switch axis {
    case .reading:
      return subject.primaryReadings.map { $0.reading }.joined(separator: "、")
    case .meaning:
      return subject.meanings.filter { $0.type == .primary }.map { $0.meaning }
        .joined(separator: ", ")
    }
  }

  /// The characters of a word's kanji, in order: what a pre-filled part may name.
  static func kanjiCharacters(of subject: TKMSubject, services: TKMServices) -> [String] {
    AttemptAnnotationViewController.kanjiInOrder(of: subject, services: services)
      .map { $0.japanese }
  }

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()
    view.backgroundColor = TKMStyle.Color.background

    let scroll = UIScrollView()
    scroll.translatesAutoresizingMaskIntoConstraints = false
    scroll.keyboardDismissMode = .interactive
    scroll.alwaysBounceVertical = true
    scroll.contentInsetAdjustmentBehavior = .never
    view.addSubview(scroll)
    self.scroll = scroll

    // The header stays in place; only the body scrolls (round 6, David 2026-11-21).
    let header: UIView = embedded ? UIView() : makeHeader()
    header.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(header)

    let body = UIStackView()
    body.axis = .vertical
    body.spacing = 10
    body.translatesAutoresizingMaskIntoConstraints = false
    scroll.addSubview(body)
    self.body = body

    let next = makeNextButton()
    view.addSubview(next)

    let margin: CGFloat = 16
    NSLayoutConstraint.activate([
      header.topAnchor.constraint(equalTo: view.topAnchor),
      header.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      header.trailingAnchor.constraint(equalTo: view.trailingAnchor),

      scroll.topAnchor.constraint(equalTo: header.bottomAnchor),
      scroll.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      scroll.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      scroll.bottomAnchor.constraint(equalTo: next.topAnchor, constant: -8),

      body.topAnchor.constraint(equalTo: scroll.contentLayoutGuide.topAnchor,
                                constant: embedded ? 6 : 14),
      body.bottomAnchor.constraint(equalTo: scroll.contentLayoutGuide.bottomAnchor,
                                   constant: -12),
      body.leadingAnchor.constraint(equalTo: scroll.frameLayoutGuide.leadingAnchor,
                                    constant: margin),
      body.trailingAnchor.constraint(equalTo: scroll.frameLayoutGuide.trailingAnchor,
                                     constant: -margin),

      next.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: margin),
      next.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -margin),
      next.bottomAnchor.constraint(equalTo: view.keyboardLayoutGuide.topAnchor, constant: -8),
      next.heightAnchor.constraint(equalToConstant: 54),
    ])
    if embedded { header.heightAnchor.constraint(equalToConstant: 0).isActive = true }
    render()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    if !embedded { navigationController?.setNavigationBarHidden(true, animated: animated) }
  }

  /// During the review: Forgot shows the answer, as the eye does (David, 2026-11-21, after the
  /// audit). The review draws the eye, so it does the showing.
  var onRevealRequest: (() -> Void)?
  /// Whether the account on the card was chosen with the answer already on screen: what
  /// `answer_seen` means. Forgot reveals the answer after it is chosen, so it stays false then.
  private var chosenAfterSeen = false

  /// The review's › : leave without recording anything.
  func skipWithoutRecording() { finishReview(record: false) }

  /// The review's eye was tapped: the answer is on screen now.
  func revealAnswer() {
    guard !answerSeen else { return }
    answerSeen = true
    render()
  }

  override var preferredStatusBarStyle: UIStatusBarStyle { .lightContent }

  // MARK: - The header: the review's own bar, the item, the pair

  /// Round 8 (David, 2026-11-21): the review screen's own header, built from upstream's parts so
  /// nothing of upstream's is changed: the item on a block of its colour with rounded bottom
  /// corners and `WavesView`'s pattern, then the prompt strip (ink for a reading, paper for a
  /// meaning) with the prompt and an `AnswerTextField` marked wrong, holding typed → answer, and
  /// the (i) where the review's own sits.
  private func makeHeader() -> UIView {
    let reading = attempt.axis == .reading
    let isDark = traitCollection.userInterfaceStyle == .dark
    let header = UIView()
    header.translatesAutoresizingMaskIntoConstraints = false
    header.backgroundColor = reading ? TKMStyle.readingColor1 : TKMStyle.meaningColor1

    let block = CaptureUI.gradient(for: subject)
    block.translatesAutoresizingMaskIntoConstraints = false
    block.layer.cornerRadius = 28
    block.layer.cornerCurve = .continuous
    block.layer.maskedCorners = [.layerMinXMaxYCorner, .layerMaxXMaxYCorner]
    block.clipsToBounds = true
    header.addSubview(block)

    let waves = WavesView()
    waves.waveColor = UIColor.white.withAlphaComponent(0.08)
    waves.fillColor = UIColor.black.withAlphaComponent(0.08)
    waves.radius = 36
    waves.translatesAutoresizingMaskIntoConstraints = false
    waves.isHidden = !Settings.showWavesBackground
    block.addSubview(waves)

    let back = circleButton(systemImage: "chevron.left", label: "Back") { [weak self] in
      self?.leave()
    }
    // Round 9 (David, 2026-11-21): › moves on without recording, where settings would be.
    let settings = circleButton(systemImage: "chevron.right", label: "Skip") { [weak self] in
      self?.skipToNext()
    }

    // Upstream's progress bar, counting through the wrong answers instead of the reviews.
    let count = UILabel()
    count.text = "\(position) of \(total)"
    count.font = .systemFont(ofSize: 15, weight: .semibold)
    count.textColor = .white
    let done = UILabel()
    done.text = "\(labelled) labelled"
    done.font = .systemFont(ofSize: 15, weight: .semibold)
    done.textColor = .white
    done.textAlignment = .right
    let labels = UIStackView(arrangedSubviews: [count, done])
    labels.distribution = .equalSpacing
    let track = UIView()
    track.backgroundColor = UIColor.white.withAlphaComponent(0.3)
    track.layer.cornerRadius = 3
    track.heightAnchor.constraint(equalToConstant: 6).isActive = true
    let fill = UIView()
    fill.backgroundColor = .white
    fill.layer.cornerRadius = 3
    fill.translatesAutoresizingMaskIntoConstraints = false
    track.addSubview(fill)
    let fraction = total > 0 ? CGFloat(labelled) / CGFloat(total) : 0
    NSLayoutConstraint.activate([
      fill.leadingAnchor.constraint(equalTo: track.leadingAnchor),
      fill.topAnchor.constraint(equalTo: track.topAnchor),
      fill.bottomAnchor.constraint(equalTo: track.bottomAnchor),
      fill.widthAnchor.constraint(equalTo: track.widthAnchor, multiplier: max(fraction, 0.001)),
    ])
    let progress = UIStackView(arrangedSubviews: [labels, track])
    progress.axis = .vertical
    progress.spacing = 8
    progress.isAccessibilityElement = true
    progress.accessibilityLabel = "\(position) of \(total), \(labelled) labelled"
    let bar = UIStackView(arrangedSubviews: [back, progress, settings])
    bar.alignment = .center
    bar.spacing = 14
    bar.translatesAutoresizingMaskIntoConstraints = false
    block.addSubview(bar)

    let character = UILabel()
    character.textAlignment = .center
    character.textColor = .white
    character.adjustsFontSizeToFitWidth = true
    character.minimumScaleFactor = 0.5
    character.font = UIFont(name: TKMStyle.japaneseFontName, size: 56 * CGFloat(Settings.fontSize))
    character.text = subject.japanese
    character.translatesAutoresizingMaskIntoConstraints = false
    TKMStyle.addShadowToView(character, offset: 1, opacity: 0.2, radius: 4)
    block.addSubview(character)

    // The prompt, as the review words it.
    let kind: String
    switch subject.subjectType {
    case .kanji: kind = "Kanji"
    case .radical: kind = "Radical"
    default: kind = "Vocabulary"
    }
    let axisWord = reading ? "Reading" : "Meaning"
    let promptLabel = UILabel()
    let promptFont = UIFont.preferredFont(forTextStyle: .subheadline)
    let prompt = NSMutableAttributedString(string: kind + " ", attributes: [.font: promptFont])
    prompt.append(NSAttributedString(string: axisWord, attributes: [
      .font: UIFont.boldSystemFont(ofSize: promptFont.pointSize),
    ]))
    promptLabel.attributedText = prompt
    promptLabel.textColor = reading ? TKMStyle.readingTextColor : TKMStyle.Color.label
    promptLabel.textAlignment = .center
    promptLabel.translatesAutoresizingMaskIntoConstraints = false
    header.addSubview(promptLabel)

    // Upstream's answer box, marked wrong (accent text), not editable.
    let field = AnswerTextField()
    field.isOnInk = reading && !isDark
    field.overrideUserInterfaceStyle = reading && isDark ? .light : .unspecified
    field.textColor = TKMStyle.Color.accent
    field.isEnabled = false
    field.textAlignment = .center
    field.translatesAutoresizingMaskIntoConstraints = false
    field.attributedPlaceholder = typedArrowAnswer(font: UIFont(name: TKMStyle.japaneseFontName,
                                                                size: 24)!)
    header.addSubview(field)

    var config = UIButton.Configuration.plain()
    config.image = UIImage(systemName: "info.circle",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 20))
    config.baseForegroundColor = TKMStyle.Color.accent
    let info = UIButton(configuration: config)
    info.accessibilityLabel = "About \(subject.japanese)"
    info.translatesAutoresizingMaskIntoConstraints = false
    info.addAction(UIAction { [weak self] _ in self?.showItem() }, for: .touchUpInside)
    header.addSubview(info)

    NSLayoutConstraint.activate([
      block.topAnchor.constraint(equalTo: header.topAnchor),
      block.leadingAnchor.constraint(equalTo: header.leadingAnchor),
      block.trailingAnchor.constraint(equalTo: header.trailingAnchor),

      waves.leadingAnchor.constraint(equalTo: block.leadingAnchor),
      waves.trailingAnchor.constraint(equalTo: block.trailingAnchor),
      waves.bottomAnchor.constraint(equalTo: block.bottomAnchor),
      waves.heightAnchor.constraint(equalTo: block.heightAnchor, multiplier: 0.45),

      bar.topAnchor.constraint(equalTo: header.safeAreaLayoutGuide.topAnchor, constant: 6),
      bar.leadingAnchor.constraint(equalTo: block.leadingAnchor, constant: 16),
      bar.trailingAnchor.constraint(equalTo: block.trailingAnchor, constant: -16),
      character.topAnchor.constraint(equalTo: bar.bottomAnchor, constant: 6),
      character.leadingAnchor.constraint(equalTo: block.leadingAnchor, constant: 16),
      character.trailingAnchor.constraint(equalTo: block.trailingAnchor, constant: -16),
      character.bottomAnchor.constraint(equalTo: block.bottomAnchor, constant: -16),

      promptLabel.topAnchor.constraint(equalTo: block.bottomAnchor, constant: 10),
      promptLabel.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 16),
      promptLabel.trailingAnchor.constraint(equalTo: header.trailingAnchor, constant: -16),

      field.topAnchor.constraint(equalTo: promptLabel.bottomAnchor, constant: 6),
      field.leadingAnchor.constraint(equalTo: header.leadingAnchor),
      field.trailingAnchor.constraint(equalTo: header.trailingAnchor),
      field.heightAnchor.constraint(equalToConstant: 64),
      field.bottomAnchor.constraint(equalTo: header.bottomAnchor, constant: -10),

      // Where the review's own left button sits.
      info.centerYAnchor.constraint(equalTo: field.centerYAnchor),
      info.leadingAnchor.constraint(equalTo: header.leadingAnchor, constant: 24),
      info.widthAnchor.constraint(equalToConstant: 62),
      info.heightAnchor.constraint(equalToConstant: 62),
    ])
    return header
  }

  /// "ゆやけ → ゆうやけ": what was typed, struck through, then the answer.
  private func typedArrowAnswer(font: UIFont) -> NSAttributedString {
    let reading = attempt.axis == .reading
    let typedFont = reading ? font : UIFont.systemFont(ofSize: 20, weight: .medium)
    let text = NSMutableAttributedString(string: attempt.shownText, attributes: [
      .font: typedFont, .foregroundColor: TKMStyle.Color.accent,
      .strikethroughStyle: NSUnderlineStyle.single.rawValue,
      .strikethroughColor: TKMStyle.Color.accent,
    ])
    text.append(NSAttributedString(string: "  →  ", attributes: [
      .font: UIFont.systemFont(ofSize: 17), .foregroundColor: TKMStyle.Color.grey66,
    ]))
    text.append(NSAttributedString(string: Self.acceptedText(subject, attempt.axis),
                                   attributes: [.font: typedFont,
                                                .foregroundColor: TKMStyle.Color.label]))
    return text
  }

  /// Typed → right on one line in a cream bubble, with (i) for the item's own page (round 2,
  /// David 2026-11-21: side by side rather than on two lines). During the review it starts as
  /// what was typed alone, with an eye in the (i)'s place; the eye shows the answer (round 5).
  private func pairBubble() -> UIView {
    let label = UILabel()
    label.numberOfLines = 0
    label.textAlignment = .center
    pairLabel = label

    var config = UIButton.Configuration.plain()
    config.contentInsets = .zero
    let icon = UIButton(configuration: config)
    icon.setContentHuggingPriority(.required, for: .horizontal)
    icon.addAction(UIAction { [weak self] _ in self?.pairIconTapped() }, for: .touchUpInside)
    pairIcon = icon
    renderPair()

    // The icon on the left, where the review's own is; a matching empty space on the right
    // keeps the pair centred (round 3, David 2026-11-21).
    let balance = UIView()
    let stack = UIStackView(arrangedSubviews: [icon, label, balance])
    balance.widthAnchor.constraint(equalTo: icon.widthAnchor).isActive = true
    stack.alignment = .center
    stack.spacing = 10
    stack.isLayoutMarginsRelativeArrangement = true
    stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 12, leading: 18, bottom: 12,
                                                             trailing: 14)
    stack.backgroundColor = TKMStyle.Color.cellBackground
    stack.layer.cornerRadius = 26
    stack.layer.cornerCurve = .continuous
    return stack
  }

  private func renderPair() {
    let reading = attempt.axis == .reading
    let font = reading ? UIFont(name: TKMStyle.japaneseFontName, size: 22)!
      : UIFont.systemFont(ofSize: 18, weight: .medium)
    let text = NSMutableAttributedString()
    if !answerSeen {
      text.append(NSAttributedString(string: (reading ? "Reading" : "Meaning") + "   ",
                                     attributes: [
                                       .font: UIFont.preferredFont(forTextStyle: .footnote),
                                       .foregroundColor: TKMStyle.Color.grey33,
                                     ]))
      text.append(NSAttributedString(string: attempt.shownText, attributes: [
        .font: font, .foregroundColor: TKMStyle.Color.accent,
      ]))
    } else {
      text.append(NSAttributedString(string: attempt.shownText, attributes: [
        .font: font, .foregroundColor: TKMStyle.Color.accent,
        .strikethroughStyle: NSUnderlineStyle.single.rawValue,
        .strikethroughColor: TKMStyle.Color.accent,
      ]))
      text.append(NSAttributedString(string: "  →  ", attributes: [
        .font: UIFont.systemFont(ofSize: 17), .foregroundColor: TKMStyle.Color.grey66,
      ]))
      text.append(NSAttributedString(string: Self.acceptedText(subject, attempt.axis),
                                     attributes: [.font: font,
                                                  .foregroundColor: TKMStyle.Color.label]))
    }
    pairLabel?.attributedText = text
    pairLabel?.accessibilityLabel = answerSeen
      ? "Typed \(attempt.shownText), " + (reading ? "reading " : "meaning ")
      + Self.acceptedText(subject, attempt.axis)
      : "Typed \(attempt.shownText)"

    var config = pairIcon?.configuration ?? .plain()
    config.image = UIImage(systemName: answerSeen ? "info.circle" : "eye",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 22))
    config.baseForegroundColor = TKMStyle.Color.accent
    pairIcon?.configuration = config
    pairIcon?.accessibilityLabel = answerSeen ? "About \(subject.japanese)" : "Show the answer"
  }

  private func pairIconTapped() {
    guard answerSeen else {
      answerSeen = true
      if let label = pairLabel {
        UIView.transition(with: label, duration: 0.2, options: .transitionCrossDissolve) {
          self.renderPair()
        }
      } else {
        renderPair()
      }
      render()
      return
    }
    showItem()
  }

  private func skipButton() -> UIButton {
    var config = UIButton.Configuration.plain()
    config.title = "Skip"
    config.image = UIImage(systemName: "chevron.right")
    config.imagePlacement = .trailing
    config.imagePadding = 4
    config.baseForegroundColor = .white
    let button = UIButton(configuration: config)
    button.setContentHuggingPriority(.required, for: .horizontal)
    button.heightAnchor.constraint(equalToConstant: 48).isActive = true
    button.addAction(UIAction { [weak self] _ in self?.finishReview(record: false) },
                     for: .touchUpInside)
    return button
  }

  private func showItem() {
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: subject, showHints: false, hideBackButton: false,
             index: 0)
    navigationController?.pushViewController(vc, animated: true)
  }

  private func bubbleRow(title: String, value: String, font: UIFont,
                         color: UIColor) -> UIView {
    let titleLabel = UILabel()
    titleLabel.text = title
    titleLabel.font = .preferredFont(forTextStyle: .footnote)
    titleLabel.textColor = TKMStyle.Color.grey33
    titleLabel.setContentHuggingPriority(.required, for: .horizontal)
    titleLabel.widthAnchor.constraint(equalToConstant: 72).isActive = true
    let valueLabel = UILabel()
    valueLabel.text = value
    valueLabel.font = font
    valueLabel.textColor = color
    valueLabel.numberOfLines = 0
    let row = UIStackView(arrangedSubviews: [titleLabel, valueLabel])
    row.spacing = 8
    row.alignment = .firstBaseline
    row.isAccessibilityElement = true
    row.accessibilityLabel = "\(title): \(value)"
    return row
  }

  private func circleButton(systemImage: String, label: String,
                            action: @escaping () -> Void) -> UIButton {
    var config = UIButton.Configuration.filled()
    config.image = UIImage(systemName: systemImage,
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 17,
                                                                          weight: .semibold))
    config.cornerStyle = .capsule
    config.baseBackgroundColor = UIColor.white.withAlphaComponent(0.2)
    config.baseForegroundColor = .white
    let button = UIButton(configuration: config)
    button.accessibilityLabel = label
    button.widthAnchor.constraint(equalToConstant: 48).isActive = true
    button.heightAnchor.constraint(equalToConstant: 48).isActive = true
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  private func makeNextButton() -> UIButton {
    var config = UIButton.Configuration.filled()
    config.title = othersLeft > 0 ? "Next" : "Finish"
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
    button.addAction(UIAction { [weak self] _ in self?.nextPressed() }, for: .touchUpInside)
    nextButton = button
    return button
  }

  // MARK: - The body

  /// Round 10 (David, 2026-11-22): the Why and Another item are one choice, not a hierarchy, so
  /// only one branch shows at a time. With no Why (during the review, Ask again, the default) the
  /// tiles show, since seeing them is often what jogs the mix-up; a Why that has more to say puts
  /// Which part / Looks like in their place; a tile clears the Why. Tapping the chosen Why again
  /// goes back.
  private func render() {
    body.arrangedSubviews.forEach {
      body.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    body.addArrangedSubview(sectionTitle("Why", aside: duringReview ? nil : inReview.map {
      "In review: " + inReviewWording($0)
    }))
    body.addArrangedSubview(card(whyRows()))
    body.setCustomSpacing(18, after: body.arrangedSubviews.last!)

    // The marker for a withheld or unavailable label sits beside the first title under Why, once,
    // and only on a branch where a label would be shown (David, 2026-11-30).
    var marked = false
    let mark = { () -> LabelAbsence? in
      guard !marked, let absence = self.absence, absence.marker != nil else { return nil }
      marked = true
      return absence
    }
    if whyBranch {
      let labelBranch = why != .forgot && (!duringReview || why == .nearMiss)
      if namingOnScreen {
        // One row of chips: your guess first, then (once the answer shows) what it looks like.
        body.addArrangedSubview(sectionTitle(answerSeen ? "Looks like" : "Name it",
                                             absence: labelBranch ? mark() : nil))
        body.addArrangedSubview(card(namingRows()))
        body.setCustomSpacing(18, after: body.arrangedSubviews.last!)
      }
      let rows = namingOnScreen ? []
        : whatChanged(partToo: partOnScreen, changesToo: changesOnScreen)
      partSeen = partSeen || partOnScreen
      labelSeen = labelSeen || changesOnScreen
      if !rows.isEmpty {
        body.addArrangedSubview(sectionTitle(changesOnScreen ? "Looks like" : "Which part",
                                             absence: labelBranch ? mark() : nil))
        body.addArrangedSubview(card(rows))
        body.setCustomSpacing(18, after: body.arrangedSubviews.last!)
      } else if !namingOnScreen, labelBranch, answerSeen, let absence = mark() {
        // Where Looks like would be: the title alone, with the marker.
        body.addArrangedSubview(sectionTitle("Looks like", absence: absence))
        body.setCustomSpacing(18, after: body.arrangedSubviews.last!)
      }
    } else {
      body.addArrangedSubview(sectionTitle("Another item", aside: chosenItem?.japanese,
                                           absence: mark()))
      body.addArrangedSubview(card(tileViews()))
      body.setCustomSpacing(18, after: body.arrangedSubviews.last!)
    }
    body.addArrangedSubview(noteRow())
    if duringReview {
      styleNextButton()
      onPicksChanged?(hasPick)
    }
  }

  /// An answer that says nothing about another item (`CandidateProvider.isBlank`): no tiles, and
  /// after a Forgot the part is asked for. Without the index, any one character.
  private var isBlank: Bool {
    candidateProvider?.isBlank(attempt.rawText, axis: attempt.axis, asked: subject)
      ?? CandidateProvider.isGiveUp(attempt.rawText)
  }

  /// Whether a Why is chosen that takes the tiles' place. During the review Ask again doesn't: it
  /// is the default, not a fault.
  private var whyBranch: Bool {
    guard chosenItem == nil, let why = why else { return false }
    return !duringReview || why != .typo
  }

  /// The kanji to blame, on a word of two kanji or more: after a Forgot left blank (David,
  /// 2026-11-23; anything typed lets the kana diff and the sink's split find the part), and after
  /// a Near Miss with "After a near miss" on Which part (2026-11-24), reading or meaning. Like
  /// naming, after the review only when a part was picked during it.
  private var partOnScreen: Bool {
    guard whyBranch, !parts.isEmpty else { return false }
    switch why {
    case .forgot: return isBlank
    case .nearMiss:
      return CaptureSettings.nearMissAsks(onWord: true) == .whichPart
        && (duringReview || inReview?.weakPart != nil)
    default: return false
    }
  }

  /// The naming chips: a Near Miss on a reading, with "Ask more after a mistake" on.
  /// After the review, only when it was named during the review: naming with the answer already
  /// on screen is mostly agreeing, so then Looks like is plain lines (David, 2026-11-23).
  private var namingOnScreen: Bool {
    whyBranch && why == .nearMiss && attempt.axis == .reading
      && CaptureSettings.nearMissAsks(onWord: !parts.isEmpty) == .nameIt
      && (duringReview || !(inReview?.named ?? []).isEmpty)
  }

  /// The chips. Before the answer shows: pick any, nothing pre-picked, an example under Length
  /// and Voicing. After: the label's own findings get a green border and their detail in place
  /// of the example; a pick it doesn't share gets a red border (David, 2026-11-23). A label that
  /// names none of the chips is said in a line underneath.
  private func namingRows() -> [UIView] {
    let found = answerSeen ? Named.found(in: shown) : [:]
    let chips = Named.allCases.map { option -> UIButton in
      let picked = named.contains(option)
      let isFound = found[option] != nil
      var config = UIButton.Configuration.filled()
      var title = AttributedString(option.title)
      title.font = .systemFont(ofSize: 15, weight: picked ? .semibold : .regular)
      config.attributedTitle = title
      let sub = answerSeen ? found[option].flatMap { $0.isEmpty ? nil : $0 } : option.example
      if let sub = sub {
        var subtitle = AttributedString(sub)
        subtitle.font = UIFont(name: TKMStyle.japaneseFontName, size: 12) ?? .systemFont(ofSize: 12)
        config.attributedSubtitle = subtitle
      }
      config.titleAlignment = .center
      config.contentInsets = NSDirectionalEdgeInsets(top: 8, leading: 4, bottom: 8, trailing: 4)
      config.cornerStyle = .fixed
      config.background.cornerRadius = 14
      config.baseBackgroundColor = picked ? TKMStyle.Color.label : TKMStyle.Color.background
      config.baseForegroundColor = picked ? TKMStyle.Color.background : TKMStyle.Color.label
      if answerSeen, isFound {
        config.background.strokeColor = CaptureUI.green
        config.background.strokeWidth = 3
      } else if answerSeen, picked, option != .notSure {
        config.background.strokeColor = TKMStyle.Color.accent
        config.background.strokeWidth = 3
      }
      let button = UIButton(configuration: config)
      button.heightAnchor.constraint(greaterThanOrEqualToConstant: 52).isActive = true
      button.accessibilityLabel = [option.title, sub].compactMap { $0 }.joined(separator: ", ")
        + (answerSeen ? (isFound ? ", found" : picked ? ", not found" : "") : "")
      button.accessibilityTraits = picked ? [.button, .selected] : .button
      button.addAction(UIAction { [weak self] _ in
        guard let self = self else { return }
        if picked {
          self.named.remove(option)
        } else if option == .notSure {
          self.named = [.notSure]
        } else {
          self.named.remove(.notSure)
          self.named.insert(option)
        }
        self.render()
      }, for: .touchUpInside)
      return button
    }
    var rows = CaptureUI.rows(of: chips, columns: 3)
    rows.forEach { ($0 as? UIStackView)?.spacing = 6 }
    if answerSeen, let label = shown {
      let extra = Named.leftover(in: label)
      if found.isEmpty, extra.isEmpty {
        rows.append(caption(label.text))
      } else {
        extra.forEach { rows.append(caption($0)) }
      }
    }
    return rows
  }

  /// The ✓/✗ on each change: with "Ask more" on, except where naming takes their place.
  private var ticksOnScreen: Bool {
    CaptureSettings.nearMissAsks(onWord: !parts.isEmpty) == .nameIt && !namingOnScreen
  }

  /// What the Near Miss asked on this card (2026-12-01, recorded as `near_miss_ask`): `name_it`,
  /// `which_part` or `none`. Nil when the account is not a Near Miss.
  private var nearMissAskNow: String? {
    guard whyBranch, why == .nearMiss else { return nil }
    return namingOnScreen ? "name_it" : partOnScreen ? "which_part" : "none"
  }

  /// The named slip, as recorded: only when the chips were the account's.
  private var namedNow: [String]? {
    namingOnScreen && !named.isEmpty ? Named.allCases.filter { named.contains($0) }
      .map { $0.rawValue }
      : nil
  }

  /// The label's changes: once the answer is shown, not after Forgot (what was typed was a guess,
  /// so its changes say nothing); during the review only after Near Miss.
  private var changesOnScreen: Bool {
    guard whyBranch, answerSeen, !changes.isEmpty, why != .forgot else { return false }
    return !duringReview || why == .nearMiss
  }

  /// Whether the label, or a pre-filled part, has been on screen on this card.
  private var labelSeen = false
  private var partSeen = false

  /// Something picked that › would throw away: the review hides › then (David, 2026-11-21).
  private var hasPick: Bool { chosenItem != nil || why == .nearMiss || why == .forgot }
  /// During the review: whether anything is picked, after each change.
  var onPicksChanged: ((Bool) -> Void)?

  /// During the review: back to the question to retype (Ask again) only while Ask again is the
  /// choice and the answer is unseen; anything picked, or the answer seen, moves on to the next
  /// item. Forgot shows the answer (through the review's eye). The answer card opens only from (i).
  private var movesOn: Bool { answerSeen || hasPick }

  private func styleNextButton() {
    guard var config = nextButton?.configuration else { return }
    config.title = movesOn ? "Continue" : "Ask again"
    nextButton?.configuration = config
  }

  private func sectionTitle(_ text: String, aside: String? = nil,
                            absence: LabelAbsence? = nil) -> UIView {
    let label = UILabel()
    label.attributedText = NSAttributedString(string: text.uppercased(), attributes: [
      .font: UIFont.systemFont(ofSize: 13, weight: .semibold),
      .foregroundColor: TKMStyle.Color.grey33,
      .kern: 1.6,
    ])
    label.accessibilityTraits = .header
    label.setContentHuggingPriority(.required, for: .horizontal)
    let marker = absence.flatMap(absenceMarker)
    guard aside != nil || marker != nil else { return label }
    var views: [UIView] = [label]
    if let aside = aside {
      let note = UILabel()
      note.text = aside
      note.font = .preferredFont(forTextStyle: .footnote)
      note.textColor = TKMStyle.Color.grey33
      note.textAlignment = .right
      note.numberOfLines = 0
      views.append(note)
      marker?.setContentHuggingPriority(.required, for: .horizontal)
    }
    if let marker = marker { views.append(marker) }
    let row = UIStackView(arrangedSubviews: views)
    row.alignment = .firstBaseline
    row.spacing = 12
    return row
  }

  /// "Label withheld" or "Label unavailable" with its symbol, in the aside's style, right-aligned
  /// beside a section title. Nil for an absence the card doesn't show.
  private func absenceMarker(_ absence: LabelAbsence) -> UILabel? {
    guard let marker = absence.marker else { return nil }
    let font = UIFont.preferredFont(forTextStyle: .footnote)
    let text = NSMutableAttributedString()
    if let symbol = UIImage(systemName: marker.symbol,
                            withConfiguration: UIImage.SymbolConfiguration(font: font))?
      .withTintColor(TKMStyle.Color.grey33, renderingMode: .alwaysOriginal) {
      text.append(NSAttributedString(attachment: NSTextAttachment(image: symbol)))
      text.append(NSAttributedString(string: " ", attributes: [.font: font]))
    }
    text.append(NSAttributedString(string: marker.text, attributes: [
      .font: font, .foregroundColor: TKMStyle.Color.grey33,
    ]))
    let label = UILabel()
    label.attributedText = text
    label.textAlignment = .right
    label.accessibilityLabel = marker.spoken
    label.accessibilityIdentifier = "labelAbsenceMarker"
    return label
  }

  private func card(_ rows: [UIView]) -> UIView {
    let stack = UIStackView(arrangedSubviews: rows)
    stack.axis = .vertical
    stack.spacing = 12
    stack.isLayoutMarginsRelativeArrangement = true
    stack.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 14, leading: 14, bottom: 14,
                                                             trailing: 14)
    stack.backgroundColor = TKMStyle.Color.cellBackground
    stack.layer.cornerRadius = 22
    stack.layer.cornerCurve = .continuous
    return stack
  }

  private func caption(_ text: String) -> UILabel {
    let label = UILabel()
    label.text = text
    label.font = .preferredFont(forTextStyle: .footnote)
    label.textColor = TKMStyle.Color.grey33
    label.numberOfLines = 0
    return label
  }

  private var subjectColor: UIColor {
    UIColor(cgColor: TKMStyle.gradient(forSubject: subject).first as! CGColor)
  }

  // MARK: What changed

  private func whatChanged(partToo: Bool = true, changesToo: Bool) -> [UIView] {
    var rows = [UIView]()
    if partToo, !parts.isEmpty {
      // Each kanji's reading under it, or its meaning on a meaning card (David, 2026-11-23),
      // only once the answer is shown: it would give it away.
      let meaningCard = attempt.axis == .meaning
      let options: [(String, String, String)] = parts.map { kanji in
        let sub = meaningCard
          ? kanji.meanings.first { $0.type == .primary }?.meaning ?? kanji.meanings.first?.meaning
          : kanji.primaryReadings.first?.reading
        return (kanji.japanese, kanji.japanese, answerSeen ? sub ?? "" : "")
      } + [("whole", "Whole", "word")]
      let buttons = options.map { value, title, sub -> UIButton in
        let picked = part == value
        var config = UIButton.Configuration.filled()
        let big = value == "whole" ? UIFont.systemFont(ofSize: 17, weight: .semibold)
          : UIFont(name: TKMStyle.japaneseFontName, size: 26)!
        var attributed = AttributedString(title)
        attributed.font = big
        config.attributedTitle = attributed
        if !sub.isEmpty {
          var subtitle = AttributedString(sub)
          subtitle.font = meaningCard || value == "whole" ? .systemFont(ofSize: 12)
            : UIFont(name: TKMStyle.japaneseFontName, size: 12) ?? .systemFont(ofSize: 12)
          config.attributedSubtitle = subtitle
        }
        config.titleAlignment = .center
        config.cornerStyle = .fixed
        config.background.cornerRadius = 16
        config.baseBackgroundColor = picked ? subjectColor : TKMStyle.Color.background
        config.baseForegroundColor = picked ? .white : TKMStyle.Color.label
        let button = UIButton(configuration: config)
        button.heightAnchor.constraint(greaterThanOrEqualToConstant: 64).isActive = true
        button.accessibilityLabel = value == "whole" ? "The whole word" : "\(title), \(sub)"
        button.accessibilityTraits = picked ? [.button, .selected] : .button
        button.addAction(UIAction { [weak self] _ in
          guard let self = self else { return }
          self.part = self.part == value ? nil : value
          self.partTouched = true
          self.render()
        }, for: .touchUpInside)
        return button
      }
      // Four kanji or more wrap, three to a row.
      if buttons.count > 4 {
        for line in CaptureUI.rows(of: buttons, columns: 3) {
          (line as? UIStackView)?.spacing = 8
          rows.append(line)
        }
      } else {
        let row = UIStackView(arrangedSubviews: buttons)
        row.spacing = 8
        row.distribution = .fillEqually
        rows.append(row)
      }
      // No caption under the kanji: the section's heading says what they are for (David,
      // 2026-11-21), and the room goes to the tiles.
    }
    guard changesToo else { return rows }
    for (number, change) in changes.enumerated() {
      rows.append(changeRow(change, key: change.index ?? number))
    }
    return rows
  }

  private func changeRow(_ change: Change, key: Int) -> UIView {
    let text = UILabel()
    text.text = change.text
    text.numberOfLines = 0
    text.font = .systemFont(ofSize: 16, weight: .medium)
    text.textColor = TKMStyle.Color.label
    let current = verdicts[key]
    // Ask less: the ✓/✗ only with "Ask more after a mistake" on; the change still shows.
    // Naming replaces them where the chips show (David, 2026-11-23).
    let marks = !ticksOnScreen ? [] : ["disagree", "agree"].map { value -> UIButton in
      let chosen = current == value
      var config = UIButton.Configuration.filled()
      config.image = UIImage(systemName: value == "agree" ? "checkmark" : "xmark",
                             withConfiguration: UIImage.SymbolConfiguration(pointSize: 15,
                                                                            weight: .bold))
      config.cornerStyle = .capsule
      config.contentInsets = .zero
      let tint = value == "agree" ? CaptureUI.green : TKMStyle.Color.accent
      config.baseBackgroundColor = chosen ? tint : TKMStyle.Color.background
      config.baseForegroundColor = chosen ? .white : TKMStyle.Color.grey33
      let button = UIButton(configuration: config)
      button.widthAnchor.constraint(equalToConstant: 40).isActive = true
      button.heightAnchor.constraint(equalToConstant: 40).isActive = true
      button.accessibilityLabel = "\(change.text): " + (value == "agree" ? "right" : "wrong")
      button.accessibilityTraits = chosen ? [.button, .selected] : .button
      button.addAction(UIAction { [weak self] _ in
        guard let self = self else { return }
        self.verdicts[key] = self.verdicts[key] == value ? nil : value
        self.render()
      }, for: .touchUpInside)
      return button
    }
    let row = UIStackView(arrangedSubviews: [text] + marks)
    row.alignment = .center
    row.spacing = 8
    row.setCustomSpacing(12, after: text)
    return row
  }

  // MARK: Why

  private func whyRows() -> [UIView] {
    var rows = [UIView]()
    // During the review Ask again is the first Why and the default: shown chosen while nothing
    // else is (David, 2026-11-21).
    let segments = Why.allCases.map { option -> UIButton in
      let picked = chosenItem == nil
        && (why == option || (duringReview && option == .typo && why == nil))
      var config = UIButton.Configuration.filled()
      // During the review Typo is "Ask again", as it always was there; both record typo.
      config.title = duringReview && option == .typo ? "Ask again" : option.title
      config.cornerStyle = .fixed
      config.background.cornerRadius = 14
      config.baseBackgroundColor = picked ? TKMStyle.Color.label : TKMStyle.Color.background
      config.baseForegroundColor = picked ? TKMStyle.Color.background : TKMStyle.Color.label
      config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
        var outgoing = $0
        outgoing.font = .systemFont(ofSize: 15, weight: picked ? .semibold : .regular)
        return outgoing
      }
      let button = UIButton(configuration: config)
      button.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
      button.accessibilityTraits = picked ? [.button, .selected] : .button
      button.addAction(UIAction { [weak self] _ in
        guard let self = self else { return }
        self.pickGeneration += 1 // a Why in the beat after a tile keeps the card open
        // Tapping the chosen Why again goes back: to Ask again during the review, to none after.
        if picked {
          self.why = self.duringReview && option == .typo ? .typo : nil
        } else {
          self.why = option
          self.chosenItem = nil
        }
        self.chosenAfterSeen = self.answerSeen
        if self.duringReview, !picked, option == .forgot, !self.answerSeen {
          self.onRevealRequest?()
        }
        self.render()
      }, for: .touchUpInside)
      return button
    }
    let row = UIStackView(arrangedSubviews: segments)
    row.spacing = 6
    row.distribution = .fillEqually
    rows.append(row)

    return rows
  }

  /// Round 8 (David, 2026-11-21): the note is a small link of its own at the very bottom, out of
  /// the Why card; used rarely, so it takes little room.
  private func noteRow() -> UIView {
    if noteOpen {
      if noteField == nil {
        let field = UITextField()
        field.placeholder = "Add a note"
        field.font = .preferredFont(forTextStyle: .body)
        field.borderStyle = .none
        field.backgroundColor = TKMStyle.Color.cellBackground
        field.layer.cornerRadius = 12
        field.leftView = UIView(frame: CGRect(x: 0, y: 0, width: 12, height: 1))
        field.leftViewMode = .always
        field.returnKeyType = .done
        field.delegate = self
        field.heightAnchor.constraint(equalToConstant: 44).isActive = true
        noteField = field
      }
      DispatchQueue.main.async { [weak self] in self?.noteField?.becomeFirstResponder() }
      return noteField!
    }
    let note = noteField?.text?.trimmingCharacters(in: .whitespaces) ?? ""
    var config = UIButton.Configuration.plain()
    config.title = note.isEmpty ? "Add a note" : "Note: " + note
    config.image = UIImage(systemName: note.isEmpty ? "plus" : "pencil",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 12,
                                                                          weight: .semibold))
    config.imagePadding = 6
    config.baseForegroundColor = TKMStyle.Color.grey33
    config.titleLineBreakMode = .byTruncatingTail
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var outgoing = $0
      outgoing.font = .preferredFont(forTextStyle: .subheadline)
      return outgoing
    }
    let button = UIButton(configuration: config)
    button.addAction(UIAction { [weak self] _ in
      self?.noteOpen = true
      self?.render()
    }, for: .touchUpInside)
    return button
  }

  private func divider() -> UIView {
    let line = UIView()
    line.backgroundColor = TKMStyle.Color.grey80
    line.heightAnchor.constraint(equalToConstant: 1 / UIScreen.main.scale).isActive = true
    return line
  }

  /// Batch 3, B: the asked word's kanji the named kanji stands in for, when the phone can tell.
  private var chosenPart: PartPick? {
    guard let item = chosenItem else { return nil }
    return candidateProvider?.partPick(item.id, typed: attempt.rawText, axis: attempt.axis,
                                       asked: subject)
  }

  /// The finder for this attempt: v9 or v10, half each (batch 3's live split), recorded as the
  /// screen's `candidate_source`.
  private var finder: PairFinder { PairFinder.of(attempt.attemptId) }

  private func tileViews() -> [UIView] {
    // Items to pick from: 0, 4 or 8 (Capture settings); with 0 only Search is left.
    if CaptureSettings.tileLimit > 0, let provider = candidateProvider, !isBlank {
      let ranked = provider.pairTiles(forTypedText: attempt.rawText, axis: attempt.axis,
                                      asked: subject, part: part == "whole" ? nil : part,
                                      limit: CaptureSettings.tileLimit, finder: finder)
      tiles = TileOrder.of(attempt.attemptId).apply(ranked, attemptId: attempt.attemptId)
    } else {
      tiles = []
    }
    tilesShown = tilesShown || !tiles.isEmpty
    // The lesson picker's tiles (round 2): four across, 84 high, the item's colour, characters
    // at 26, the meaning at 11; one short reason under it.
    let views: [UIView] = tiles.compactMap { tile in
      guard let other = services.localCachingClient.getSubject(id: tile.subjectId) else {
        return nil
      }
      let viaWord = tile.candidate.viaWord
        .flatMap { services.localCachingClient.getSubject(id: $0) }
      let standsFor = candidateProvider?
        .partPick(other.id, typed: attempt.rawText, axis: attempt.axis, asked: subject)
        .flatMap {
          $0.via == "own_kanji" ? nil : services.localCachingClient.getSubject(id: $0.meant)
        }
      let reason = tile.radicalFound ? "radical and kanji"
        : CandidateProvider.tags(for: tile.candidate, subject: other, asked: subject,
                                 viaWord: viaWord, standsFor: standsFor,
                                 swapWord: tile.candidate.swapWord
                                   .flatMap { services.localCachingClient.getSubject(id: $0) })
        .first
      return pickerTile(other, reason: reason,
                        twin: tile.twinId != nil, picked: chosenItem?.id == other.id) {
        [weak self] in self?.pick(other, searched: false)
      }
    }
    var out = CaptureUI.rows(of: views, columns: 4)
    out.forEach { ($0 as? UIStackView)?.spacing = 8 }
    var config = UIButton.Configuration.filled()
    config.title = "Search for another item"
    config.image = UIImage(systemName: "magnifyingglass")
    config.imagePadding = 8
    config.cornerStyle = .fixed
    config.background.cornerRadius = 14
    config.baseBackgroundColor = TKMStyle.Color.background
    config.baseForegroundColor = TKMStyle.Color.label
    let search = UIButton(configuration: config)
    search.heightAnchor.constraint(greaterThanOrEqualToConstant: 44).isActive = true
    search.addAction(UIAction { [weak self] _ in self?.presentSearch() }, for: .touchUpInside)
    out.append(search)
    return out
  }

  private func pickerTile(_ item: TKMSubject, reason: String?, twin: Bool, picked: Bool,
                          action: @escaping () -> Void) -> UIButton {
    let meaning = item.meanings.first { $0.type == .primary }?.meaning
      ?? item.meanings.first?.meaning ?? ""
    let paragraph = NSMutableParagraphStyle()
    paragraph.alignment = .center
    paragraph.lineBreakMode = .byTruncatingTail
    // Four across inside the card: the screen less its margins, the card's padding and the gaps.
    let tileWidth = (view.bounds.width - 32 - 28 - 24) / 4
    let size = min(26, floor((tileWidth - 12) / CGFloat(max(item.japanese.count, 1))))
    let text = NSMutableAttributedString(string: item.japanese, attributes: [
      .font: UIFont(name: TKMStyle.japaneseFontName, size: size) as Any,
      .foregroundColor: UIColor.white, .paragraphStyle: paragraph,
    ])
    text.append(NSAttributedString(string: "\n" + meaning, attributes: [
      .font: UIFont.systemFont(ofSize: 11, weight: .medium),
      .foregroundColor: UIColor.white, .paragraphStyle: paragraph,
    ]))
    let why = [reason, twin ? "kanji and word" : nil].compactMap { $0 }.first
    if let why = why {
      text.append(NSAttributedString(string: "\n" + why, attributes: [
        .font: UIFont.systemFont(ofSize: 9.5),
        .foregroundColor: UIColor.white.withAlphaComponent(0.8), .paragraphStyle: paragraph,
      ]))
    }
    var config = UIButton.Configuration.filled()
    config.baseBackgroundColor = UIColor(cgColor: TKMStyle.gradient(forSubject: item).first
      as! CGColor)
    config.cornerStyle = .fixed
    config.background.cornerRadius = 16
    if picked {
      config.background.strokeColor = TKMStyle.Color.label
      config.background.strokeWidth = 3
    }
    config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 4, bottom: 6, trailing: 4)
    config.attributedTitle = AttributedString(text)
    config.titleLineBreakMode = .byWordWrapping
    let button = UIButton(configuration: config)
    // Square (David, 2026-11-21).
    button.heightAnchor.constraint(equalTo: button.widthAnchor).isActive = true
    button.accessibilityLabel = [item.japanese, meaning, why].compactMap { $0 }
      .joined(separator: ", ")
    button.addAction(UIAction { _ in action() }, for: .touchUpInside)
    return button
  }

  private func pick(_ item: TKMSubject, searched: Bool) {
    // Tapping the picked tile again clears it.
    if chosenItem?.id == item.id {
      pickGeneration += 1
      chosenItem = nil
      render()
      return
    }
    chosenItem = item
    chosenSearched = searched
    chosenAfterSeen = answerSeen
    why = nil
    render()
    advanceAfterPick()
  }

  /// Round 11 (David, 2026-11-22): during the review a tile is the whole answer, so the card moves
  /// on by itself after a beat that shows the pick. Any change in that beat (another tile, a Why,
  /// the same tile again) cancels it. A mis-tap is put right after the review, where the card
  /// opens with the pick; a note goes in before the tile.
  private var pickGeneration = 0

  private func advanceAfterPick() {
    pickGeneration += 1
    guard duringReview, let picked = chosenItem else { return }
    let generation = pickGeneration
    DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { [weak self] in
      guard let self = self, generation == self.pickGeneration, !self.resolved,
            self.chosenItem?.id == picked.id else { return }
      self.view.endEditing(true)
      self.finishReview(record: true)
    }
  }

  /// "Near Miss · 夕", "束", "Typo": the in-review account as the card shows it.
  private func inReviewWording(_ account: CaptureSession.InReviewAccount) -> String {
    var text = AccountWording.describe(route: account.route, chosen: account.chosen,
                                       services: services)
    if let weak = account.weakPart?.first,
       let kanji = services.localCachingClient.getSubject(id: weak) {
      text += " · \(kanji.japanese)"
    }
    return text
  }

  // MARK: - Recording

  /// The route, the chosen items and the weak part the card says now.
  private func account() -> (route: [String], chosen: [Int64], weakPart: [Int64]?) {
    if let item = chosenItem { return (["another_character"], chosenIds(item), nil) }
    if let why = why {
      return ([why.rawValue], [], partOnScreen ? weakPartNow : nil)
    }
    let note = noteField?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if !note.isEmpty { return (["something_else"], [], nil) }
    return ([], [], nil)
  }

  /// The ids a pick records: the item, then (v9) the radical drawn the same as a kanji, whether it
  /// came from a tile or from search, which shows them as one row.
  private func chosenIds(_ item: TKMSubject) -> [Int64] {
    [item.id] + (candidateProvider?.identicalRadical(ofKanji: item).map { [$0] } ?? [])
  }

  private var weakPartNow: [Int64]? {
    guard !parts.isEmpty, let part = part else { return nil }
    if part == "whole" { return [] }
    return parts.first { $0.japanese == part }.map { [$0.id] }
  }

  private func isSameAsInReview(_ account: CaptureSession.InReviewAccount) -> Bool {
    let now = self.account()
    guard now.route == account.route, now.chosen == account.chosen else { return false }
    let partRoute = account.route == ["near_miss"] || account.route == ["drew_a_blank"]
    guard namedNow == account.named else { return false }
    return !partRoute || (now.weakPart ?? []) == (account.weakPart ?? [])
  }

  /// One verdict for the label as a whole, for the summary row and `label_verdict`: wrong if any
  /// change was marked wrong, right if every change was marked right.
  private var overallVerdict: String? {
    if verdicts.values.contains("disagree") { return "disagree" }
    if !changes.isEmpty, verdicts.count == changes.count { return "agree" }
    return nil
  }

  private func skipToNext() {
    view.endEditing(true)
    if othersLeft > 0, let onAdvance = onAdvance {
      onAdvance()
    } else {
      navigationController?.popViewController(animated: true)
    }
  }

  private func nextPressed() {
    view.endEditing(true)
    if duringReview {
      finishReview(record: true)
      return
    }
    record()
    if othersLeft > 0, let onAdvance = onAdvance {
      onAdvance()
    } else {
      navigationController?.popViewController(animated: true)
    }
  }

  private func record() {
    guard !resolved else { return }
    let now = account()
    let note = noteField?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    let partSaid = part != nil && (partTouched || part != prefilledPart)
    // Nothing on the card at all: nothing to record.
    if now.route.isEmpty, verdicts.isEmpty, !partSaid, inReview == nil { return }
    resolved = true

    let screen = tilesShown && !tiles.isEmpty
      ? CaptureSession.TileScreen(candidateSource: finder.rawValue, tiles: tiles)
      : nil
    var chosenVia: [String]?
    if let account = inReview, now.chosen == account.chosen, !now.chosen.isEmpty,
       account.chosenVia.count == account.chosen.count {
      chosenVia = account.chosenVia
    }
    let reviewAnswer = inReview.map { isSameAsInReview($0) ? "kept" : "changed" }
    // The label's verdicts only when Looks like is on screen as the card is recorded; the label
    // itself when it was on screen at all (round 10: it shows only under a Why).
    let kanaVerdicts = changesOnScreen && ticksOnScreen ? changes
      .compactMap { change -> ChangeVerdict? in
        guard let index = change.index, let verdict = verdicts[index] else { return nil }
        return ChangeVerdict(index: index, verdict: verdict)
      } : []
    let verdict = changesOnScreen && ticksOnScreen ? overallVerdict : nil
    let label = labelSeen ? shown : nil
    // Untouched, the part is the in-review weak part or the sink's pre-fill; tapped, it is asked.
    let partSource: String? = part == nil ? nil
      : partTouched ? "asked"
      : inReview?.weakPart != nil ? "in_review"
      : part == prefilledPart ? "prefilled" : "asked"
    capture.recordReflection(attempt, route: now.route, chosen: now.chosen,
                             note: note.isEmpty ? nil : note,
                             systemLabel: label?.kana, verdict: verdict,
                             labelText: label?.text, labelSource: label?.source,
                             labelSourceVersion: label?.version, tiles: screen,
                             searched: chosenSearched, weakPart: now.weakPart,
                             chosenVia: chosenVia,
                             labelsShown: labelSeen || (partSeen && prefilledPart != nil),
                             reviewAnswer: reviewAnswer, part: part, partSource: partSource,
                             partPrefilled: prefilledPart,
                             changeVerdicts: kanaVerdicts.isEmpty ? nil : kanaVerdicts,
                             tilesShown: tilesShown ? tiles.count : 0,
                             ticksAsked: ticksOnScreen, named: namedNow, labelAbsent: absence,
                             chosenPart: chosenPart, nearMissAsk: nearMissAskNow)
    let perChange = changes.enumerated().map { number, change in
      (text: change.text, verdict: verdicts[change.index ?? number])
    }
    onRecorded?(.reflection(wording(now), verdict: verdict,
                            changes: changesOnScreen ? perChange : []))
  }

  private func wording(_ now: (route: [String], chosen: [Int64], weakPart: [Int64]?)) -> String? {
    if let item = chosenItem { return item.japanese }
    guard let route = now.route.first else { return nil }
    var text = AccountWording.category(route)
    if let weak = now.weakPart?.first,
       let kanji = parts.first(where: { $0.id == weak }) {
      text += " · \(kanji.japanese)"
    }
    return text
  }

  private func leave() {
    view.endEditing(true)
    if duringReview {
      finishReview(record: false)
      return
    }
    navigationController?.popViewController(animated: true)
  }

  // MARK: - During the review (round 5)

  /// Records what the card says as the in-review annotation (when anything was said), then hands
  /// the review back: to the question to retype, or to its answer card.
  private func finishReview(record shouldRecord: Bool) {
    guard !resolved else { return }
    resolved = true
    view.endEditing(true)
    var category: String?
    // Ask again with nothing picked is a typo, as Ask Again always recorded.
    if shouldRecord, duringReview, !movesOn, account().route.isEmpty { why = .typo }
    if shouldRecord { category = recordAnnotation() }
    let moveOn = movesOn
    let callback = onReviewDone
    onReviewDone = nil
    callback?(moveOn, category)
    guard !embedded else { return }
    navigationController?.view.layer.add(Self.fade(), forKey: kCATransition)
    navigationController?.popViewController(animated: false)
  }

  /// The annotation, as the classification screen wrote it, with what this card adds
  /// (`answer_seen`, a verdict per change once the answer was shown). Nil when nothing was said.
  private func recordAnnotation() -> String? {
    let now = account()
    let note = noteField?.text?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    guard !now.route.isEmpty else { return nil }
    let chosen = chosenItem.map { item in
      chosenIds(item).map { (subjectId: $0, via: chosenSearched ? "searched" : "offered") }
    } ?? []
    // A radical folded into a kanji's tile counts as that tile.
    let tileOf = { (id: Int64) in self.tiles.first { $0.subjectId == id || $0.radicalId == id } }
    let offered = tiles.filter { tile in !chosen.contains { $0.subjectId == tile.subjectId } }
      .map { (subjectId: $0.subjectId, sources: Array($0.candidate.sources)) }
    let chosenSources = chosen.map { pick in
      Array(tileOf(pick.subjectId)?.candidate.sources ?? [])
    }
    let category = chosen.isEmpty ? now.route.first : nil
    // The label and its verdicts only when Looks like is on screen as the card is recorded: after
    // the answer is shown, and not after Forgot or another item, which hide it (audit, 2026-11-21).
    let labelOnScreen = changesOnScreen
    let kanaVerdicts = labelOnScreen && ticksOnScreen ? changes
      .compactMap { change -> ChangeVerdict? in
        guard let index = change.index, let verdict = verdicts[index] else { return nil }
        return ChangeVerdict(index: index, verdict: verdict)
      } : []
    capture.recordAnnotation(attemptId: attempt.attemptId, subject: subject, chosen: chosen,
                             chosenSources: chosenSources, offered: offered,
                             candidateSource: tilesShown ? finder.rawValue : "none",
                             collapsed: tilesShown, category: category,
                             note: note.isEmpty ? nil : note,
                             tileOrder: tilesShown ? TileOrder.of(attempt.attemptId) : nil,
                             chosenPositions: chosen.map { pick in
                               tiles.firstIndex { $0.subjectId == pick.subjectId
                                 || $0.radicalId == pick.subjectId
                               }
                             },
                             weakPart: now.weakPart, answerSeen: chosenAfterSeen,
                             labelText: labelOnScreen ? shown?.text : nil,
                             changeVerdicts: kanaVerdicts.isEmpty ? nil : kanaVerdicts,
                             tilesShown: tilesShown ? tiles.count : 0,
                             ticksAsked: ticksOnScreen, named: namedNow, labelAbsent: absence,
                             chosenPart: chosenPart, nearMissAsk: nearMissAskNow)
    return category
  }

  static func fade() -> CATransition {
    let transition = CATransition()
    transition.duration = 0.2
    transition.type = .fade
    transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    return transition
  }

  /// Pushes this card over the review with a cross-fade, as the classification screen was.
  func push(onto navigationController: UINavigationController?) {
    guard let navigationController = navigationController else { return }
    navigationController.view.layer.add(Self.fade(), forKey: kCATransition)
    navigationController.pushViewController(self, animated: false)
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    // A swipe back during the review is a skip; the review must get control back once.
    if duringReview, isMovingFromParent, !resolved {
      resolved = true
      let callback = onReviewDone
      onReviewDone = nil
      callback?(movesOn, nil)
    }
  }

  // MARK: - UITextFieldDelegate

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    noteOpen = false
    render()
    return true
  }

  // MARK: - Search, and SearchResultViewControllerDelegate

  private func presentSearch() {
    view.endEditing(true)
    let vc = StoryboardScene.SearchResult.initialScene.instantiate()
    vc.setup(services: services, delegate: self)
    let askedId = subject.id
    vc.include = { $0.id != askedId }
    present(UINavigationController(rootViewController: vc), animated: true)
  }

  func searchResultSelected(subject chosen: TKMSubject) {
    presentedViewController?.dismiss(animated: true)
    pick(chosen, searched: true)
  }
}
