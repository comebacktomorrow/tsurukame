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

// FORK-ONLY. Stage 5 of CAPTURE.md, redesigned 2026-09-23: after a wrong attempt, account for
// it right then, in a screen of its own -- not bundled into the mnemonic reveal, and not
// deferred until reveal finally happens. `Settings.showAnswerImmediately` off (this fork's own
// recommendation) means several wrong attempts can pile up before any reveal; waiting for that
// moment to classify all of them at once, cold, would defeat the whole point of doing this while
// intent is still fresh. `submit()` pushes one of these per wrong attempt and gets control back
// once it resolves.
//
// The gradient fills the whole screen and the options are a grid of plain buttons (David,
// 2026-09-23) -- no question is asked in words, because nothing here is a question: `route` is
// derived from what was tapped, never put to the user (section 2.3). What IS shown is data: the
// answer that was typed, on which axis, since that is what the choice is about.
//
// One screen, 2026-09-24 (David, after stepping through it on his own items): the screen asks one
// question, "which item did you think this was?", so it offers what fits that question and gets
// out of the way otherwise. Every other kind of mistake is accounted for after the review, with
// the answer on screen (CAPTURE.md section 2.8).
// - Search sits above the tiles; Near Miss, Note and Forgot below them, and Ask Again under those,
//   the width of the screen. Skip is at the top right, a way out rather than an answer in the grid.
// - Tiles are filled with their item type's colour, and each says in a tag or two why it is there
//   (`CandidateProvider.tags`): what the match was based on, and how the two are built.
// - "Misremembered it" is gone: apart from a typo every mistake is a misremembering, so it told
//   the sink nothing. "Typo" came back on 2026-09-27, between Forgot and Other: David had written
//   "Typo" into Other's note four times in two days, for answers that were wrong and that he did
//   not want to call correct ("My answer was correct" on the answer card is for when it was).
//   It records `typo` and goes straight back to the question, answer unseen, as a tile does.
// - A one-character answer ("a", あ) is a give-up: no tiles (they could only be noise), Forgot
//   first. Forgot goes straight on to the answer card, as giving up did before capture.
// - Search from here leaves out the asked item and anything not yet learnt, and shows characters
//   only: it listed 領 with its reading and meaning while 領 was being asked.
// - Other asks for an optional note, then records "something else".
// - 2026-09-29 (David, practice-sink docs/proposals/LABELS-V3-AND-NEAR-MISS.md): Other became
//   Note, and Typo became Ask Again, still recorded `typo`. Near Miss is new: "I had the right
//   item; my answer came out off" (practice-sink TAXONOMY.md section 10.3). It records
//   `near_miss` with nothing chosen and goes back to the question as a tile does. It is a button,
//   not a tile: never ranked or shuffled, so the tile positions stay 1-8.
// - The typed answer is shown under the character, since the screen replaces the review card.
// - It fades in and out, and leaving it any way at all hands control back exactly once.
private let kCornerRadius = CaptureUI.cornerRadius
private let kGridSpacing = CaptureUI.gridSpacing
private let kSideMargin = CaptureUI.sideMargin

class AttemptAnnotationViewController: UIViewController, SearchResultViewControllerDelegate,
  UITextFieldDelegate {
  private let subject: TKMSubject
  private let attempt: CaptureSession.PendingAttempt
  private let capture: CaptureSession
  private let services: TKMServices
  private let candidateProvider: CandidateProvider?

  /// Fired once, when this screen goes away, whichever way it resolved. `showAnswer` is true
  /// after Forgot: the review opens the answer card rather than asking again.
  /// The category chosen, if one was ("typo", "drew_a_blank", ...); nil for an item or a skip.
  private var chosenCategory: String?
  var onDismiss: ((_ showAnswer: Bool, _ category: String?) -> Void)?

  /// Computed once, so the list recorded as offered is the list that was shown.
  private var shown = [Candidate]()
  /// How `shown` is ordered; nil when no tiles were shown.
  private var tileOrder: TileOrder?
  private var collapsed: Bool { !shown.isEmpty }
  private var candidateSource: String {
    candidateProvider != nil ? CandidateProvider.sourceTag : "none"
  }

  private var isGiveUp: Bool {
    candidateProvider?.isBlank(attempt.rawText, axis: attempt.axis, asked: subject)
      ?? CandidateProvider.isGiveUp(attempt.rawText)
  }

  /// Guards against a double-tap recording twice or popping twice.
  private var resolved = false
  private var showAnswerOnDismiss = false

  private var bottomStack: UIStackView!
  private var noteField: UITextField!

  init(subject: TKMSubject, attempt: CaptureSession.PendingAttempt, capture: CaptureSession,
       services: TKMServices, candidateProvider: CandidateProvider?) {
    self.subject = subject
    self.attempt = attempt
    self.capture = capture
    self.services = services
    self.candidateProvider = candidateProvider
    super.init(nibName: nil, bundle: nil)
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: - Presenting

  /// Pushes this screen with a cross-fade instead of the navigation controller's slide.
  func push(onto navigationController: UINavigationController?) {
    guard let navigationController = navigationController else { return }
    navigationController.view.layer.add(Self.fade(), forKey: kCATransition)
    navigationController.pushViewController(self, animated: false)
  }

  private static func fade() -> CATransition {
    let transition = CATransition()
    transition.duration = 0.2
    transition.type = .fade
    transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
    return transition
  }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()

    if let provider = candidateProvider, !isGiveUp {
      let top = Array(provider.ranked(provider.candidates(forTypedText: attempt.rawText,
                                                          axis: attempt.axis,
                                                          askedSubjectId: subject.id),
                                      askedSubjectId: subject.id).prefix(8))
      // The same eight either way; one attempt in five sees them shuffled (TileOrder).
      tileOrder = TileOrder.of(attempt.attemptId)
      shown = tileOrder!.apply(top, attemptId: attempt.attemptId)
    }

    let background = CaptureUI.gradient(for: subject)
    view.addSubview(background)
    background.addGestureRecognizer(UITapGestureRecognizer(target: self,
                                                           action: #selector(dismissKeyboard)))

    var skipConfig = UIButton.Configuration.plain()
    skipConfig.title = "Skip"
    skipConfig.image = UIImage(systemName: "chevron.right")
    skipConfig.imagePlacement = .trailing
    skipConfig.imagePadding = 4
    skipConfig.baseForegroundColor = .white
    let skip = UIButton(configuration: skipConfig)
    skip.translatesAutoresizingMaskIntoConstraints = false
    skip.addAction(UIAction { [weak self] _ in self?.skip() }, for: .touchUpInside)
    view.addSubview(skip)

    let character = UILabel()
    character.translatesAutoresizingMaskIntoConstraints = false
    character.textAlignment = .center
    character.textColor = .white
    character.numberOfLines = 2
    character.adjustsFontSizeToFitWidth = true
    character.minimumScaleFactor = 0.5
    character.font = UIFont(name: TKMStyle.japaneseFontName, size: characterFontSize())
    character.attributedText = japaneseText(subject)
    TKMStyle.addShadowToView(character, offset: 1, opacity: 0.2, radius: 4)
    view.addSubview(character)

    let typed = typedAnswerView()
    view.addSubview(typed)

    let search = CaptureUI.actionButton(title: "Search",
                                        systemImage: "magnifyingglass") { [weak self] in
      self?.presentSearch()
    }

    let tiles: [UIView] = shown.compactMap { candidate in
      guard let candidateSubject = services.localCachingClient
        .getSubject(id: candidate.subjectId) else { return nil }
      return CaptureUI.candidateTile(candidate, candidateSubject, asked: subject,
                                     width: view.bounds.width) { [weak self] in
        self?.finish(chosen: [(subjectId: candidate.subjectId, via: "offered")], category: nil)
      }
    }

    let bottom = UIStackView()
    bottom.axis = .vertical
    bottom.spacing = kGridSpacing
    bottomStack = bottom

    let content = UIStackView(arrangedSubviews: [search] + CaptureUI.rows(of: tiles, columns: 3)
      + [bottom])
    content.axis = .vertical
    content.spacing = kGridSpacing
    content.setCustomSpacing(kGridSpacing + 8, after: search)
    content.translatesAutoresizingMaskIntoConstraints = false
    view.addSubview(content)
    showCategories()

    NSLayoutConstraint.activate([
      background.topAnchor.constraint(equalTo: view.topAnchor),
      background.leadingAnchor.constraint(equalTo: view.leadingAnchor),
      background.trailingAnchor.constraint(equalTo: view.trailingAnchor),
      background.bottomAnchor.constraint(equalTo: view.bottomAnchor),

      skip.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 4),
      skip.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -8),

      character.topAnchor.constraint(equalTo: view.safeAreaLayoutGuide.topAnchor, constant: 44),
      character.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor,
                                         constant: kSideMargin),
      character.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor,
                                          constant: -kSideMargin),
      character.centerXAnchor.constraint(equalTo: view.centerXAnchor),

      typed.topAnchor.constraint(equalTo: character.bottomAnchor, constant: 16),
      typed.centerXAnchor.constraint(equalTo: view.centerXAnchor),
      typed.leadingAnchor.constraint(greaterThanOrEqualTo: view.leadingAnchor,
                                     constant: kSideMargin),
      typed.trailingAnchor.constraint(lessThanOrEqualTo: view.trailingAnchor,
                                      constant: -kSideMargin),

      content.topAnchor.constraint(equalTo: typed.bottomAnchor, constant: 28),
      content.leadingAnchor.constraint(equalTo: view.leadingAnchor, constant: kSideMargin),
      content.trailingAnchor.constraint(equalTo: view.trailingAnchor, constant: -kSideMargin),
      content.bottomAnchor.constraint(lessThanOrEqualTo: view.keyboardLayoutGuide.topAnchor,
                                      constant: -kSideMargin),
    ])
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // Matches ReviewViewController's own bar-hidden state; its viewWillAppear puts it back when
    // we pop, whichever way this resolved.
    navigationController?.setNavigationBarHidden(true, animated: animated)
  }

  override func viewDidDisappear(_ animated: Bool) {
    super.viewDidDisappear(animated)
    // However this screen went away -- including any pop that did not come through `finish` or
    // `skip` -- the review must get control back, and exactly once. Unresolved means skipped.
    if isMovingFromParent {
      resolved = true
      fireDismiss()
    }
  }

  private func characterFontSize() -> CGFloat {
    let base: CGFloat = 60
    let idiomMultiplier: CGFloat = UIDevice.current.userInterfaceIdiom == .pad ? 2.5 : 1.0
    return base * idiomMultiplier * CGFloat(Settings.fontSize)
  }

  // MARK: - The typed answer

  /// What was typed, labelled with its axis: the thing this screen is about.
  /// What was typed, in a cream bubble. Review-flow prototype (David, 2026-11-21): an eye on its
  /// left shows the answer in the bubble ("ゆやけ → ゆうやけ") for when you can't tell what
  /// happened; the eye then becomes (i), the item's own page. A choice made after it is recorded
  /// as `answer_seen`, and the review opens the answer card when this screen goes.
  private func typedAnswerView() -> UIView {
    let axisLabel = UILabel()
    axisLabel.text = attempt.axis == .reading ? "Reading" : "Meaning"
    axisLabel.font = .preferredFont(forTextStyle: .footnote)
    axisLabel.textColor = TKMStyle.Color.grey33
    axisLabel.setContentHuggingPriority(.required, for: .horizontal)

    let answerLabel = UILabel()
    answerLabel.lineBreakMode = .byTruncatingTail
    self.answerLabel = answerLabel
    self.axisLabel = axisLabel
    renderTyped()

    var config = UIButton.Configuration.plain()
    config.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 0, bottom: 0, trailing: 2)
    let eye = UIButton(configuration: config)
    eye.setContentHuggingPriority(.required, for: .horizontal)
    eye.addAction(UIAction { [weak self] _ in self?.eyeTapped() }, for: .touchUpInside)
    eyeButton = eye
    styleEye()

    let row = UIStackView(arrangedSubviews: [eye, axisLabel, answerLabel])
    row.axis = .horizontal
    row.spacing = 10
    row.alignment = .center
    row.isLayoutMarginsRelativeArrangement = true
    row.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 8, leading: 10, bottom: 8,
                                                           trailing: 14)
    row.backgroundColor = TKMStyle.Color.cellBackground
    row.layer.cornerRadius = kCornerRadius
    row.layer.cornerCurve = .continuous
    row.translatesAutoresizingMaskIntoConstraints = false
    return row
  }

  private var answerLabel: UILabel?
  private var axisLabel: UILabel?
  private var eyeButton: UIButton?
  private var answerSeen = false

  private func renderTyped() {
    let reading = attempt.axis == .reading
    let font = reading ? UIFont(name: TKMStyle.japaneseFontName, size: 20)!
      : UIFont.systemFont(ofSize: 18, weight: .medium)
    let text = NSMutableAttributedString(string: attempt.rawText, attributes: [
      .font: font, .foregroundColor: TKMStyle.Color.accent,
    ])
    if answerSeen {
      text.addAttributes([.strikethroughStyle: NSUnderlineStyle.single.rawValue,
                          .strikethroughColor: TKMStyle.Color.accent],
                         range: NSRange(location: 0, length: text.length))
      text.append(NSAttributedString(string: "  →  ", attributes: [
        .font: UIFont.systemFont(ofSize: 15), .foregroundColor: TKMStyle.Color.grey66,
      ]))
      text.append(NSAttributedString(string: PostReviewPairViewController
          .acceptedText(subject, attempt.axis),
        attributes: [
          .font: font,
          .foregroundColor: TKMStyle.Color.label,
        ]))
    }
    answerLabel?.attributedText = text
    // Once the answer is beside it, "Reading" says less than the pair does.
    axisLabel?.isHidden = answerSeen
  }

  private func styleEye() {
    var config = eyeButton?.configuration ?? .plain()
    config.image = UIImage(systemName: answerSeen ? "info.circle" : "eye",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 18,
                                                                          weight: .medium))
    config.baseForegroundColor = TKMStyle.Color.accent
    eyeButton?.configuration = config
    eyeButton?.accessibilityLabel = answerSeen ? "About \(subject.japanese)" : "Show the answer"
  }

  private func eyeTapped() {
    if answerSeen {
      let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
      vc.setup(services: services, subject: subject, showHints: false, hideBackButton: false,
               index: 0)
      navigationController?.pushViewController(vc, animated: true)
      return
    }
    answerSeen = true
    // The review opens its answer card when this screen goes, which records the reveal itself.
    showAnswerOnDismiss = true
    UIView.transition(with: answerLabel ?? view, duration: 0.2,
                      options: .transitionCrossDissolve) { self.renderTyped() }
    styleEye()
  }

  // MARK: - Near Miss, Note, Forgot and Ask Again

  private func showCategories() {
    let nearMiss = CaptureUI.actionButton(title: "Near Miss", systemImage: nil) { [weak self] in
      self?.nearMiss()
    }
    let note = CaptureUI.actionButton(title: "Note", systemImage: nil) { [weak self] in
      self?.showNote()
    }
    let forgot = isGiveUp
      ? CaptureUI.categoryButton(title: "Forgot") { [weak self] in self?.forgot() }
      : CaptureUI.actionButton(title: "Forgot", systemImage: nil) { [weak self] in self?.forgot() }
    // Still recorded as `typo`: the button was renamed, what it does was not.
    let askAgain = CaptureUI.actionButton(title: "Ask Again", systemImage: nil) { [weak self] in
      self?.finish(chosen: [], category: "typo")
    }
    fillBottom(CaptureUI.rows(of: [nearMiss, note, forgot], columns: 3)
      + CaptureUI.rows(of: [askAgain], columns: 1))
  }

  /// Note: an optional note, then "something else".
  private func showNote() {
    if noteField == nil { noteField = CaptureUI.noteField(delegate: self) }
    let done = CaptureUI.categoryButton(title: "Done") { [weak self] in
      self?.finish(chosen: [], category: "something_else")
    }
    let cancel = CaptureUI.actionButton(title: "Cancel", systemImage: nil) { [weak self] in
      self?.dismissKeyboard()
      self?.showCategories()
    }
    fillBottom([noteField] + CaptureUI.rows(of: [cancel, done], columns: 2))
    noteField.becomeFirstResponder()
  }

  /// Near Miss. On a word with two or more kanji, which one was weak first (LABELS-V4.md §4):
  /// a kanji, or "Whole word". Anything else is recorded straight away.
  private func nearMiss() {
    askPart(category: "near_miss", prompt: "Which part was weak?")
  }

  /// Which of a word's kanji the account is about, recorded as `weak_part` (a kanji's id, or empty
  /// for "Whole word"), never `chosen`: it is not a confusion. Near Miss and, since pair screen
  /// v2.2 (japanese-apps PAIR-SCREEN-SPEC §9.1), Forgot. A kanji, a one-kanji word or kana only
  /// records at once, with no `weak_part`.
  private func askPart(category: String, prompt question: String) {
    let parts = Self.kanjiInOrder(of: subject, services: services)
    guard parts.count >= 2 else {
      finish(chosen: [], category: category)
      return
    }
    let prompt = UILabel()
    prompt.text = question
    prompt.textColor = .white
    prompt.font = .preferredFont(forTextStyle: .headline)
    prompt.textAlignment = .center
    let kanji: [UIView] = parts.map { part in
      let button = CaptureUI.categoryButton(title: part.japanese) { [weak self] in
        self?.finish(chosen: [], category: category, weakPart: [part.id])
      }
      button.configuration?
        .titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
          var outgoing = $0
          outgoing.font = UIFont(name: TKMStyle.japaneseFontName, size: 30)
          return outgoing
        }
      return button
    }
    let whole = CaptureUI.categoryButton(title: "Whole word") { [weak self] in
      self?.finish(chosen: [], category: category, weakPart: [])
    }
    let cancel = CaptureUI.actionButton(title: "Cancel", systemImage: nil) { [weak self] in
      self?.showAnswerOnDismiss = self?.answerSeen ?? false
      self?.showCategories()
    }
    fillBottom([prompt] + CaptureUI.rows(of: kanji, columns: min(parts.count, 4))
      + CaptureUI.rows(of: [cancel, whole], columns: 2))
  }

  /// A word's kanji in the order they are written in it (WaniKani's component list is not
  /// ordered); none for a kanji or radical.
  static func kanjiInOrder(of subject: TKMSubject, services: TKMServices) -> [TKMSubject] {
    guard subject.subjectType == .vocabulary else { return [] }
    let word = Array(subject.japanese)
    let parts = subject.componentSubjectIds
      .compactMap { services.localCachingClient.getSubject(id: $0) }
      .filter { $0.subjectType == .kanji }
    let place = { (kanji: TKMSubject) in
      kanji.japanese.first.flatMap { word.firstIndex(of: $0) } ?? word.count
    }
    return parts.sorted { place($0) < place($1) }
  }

  private func fillBottom(_ rows: [UIView]) {
    bottomStack.arrangedSubviews.forEach {
      bottomStack.removeArrangedSubview($0)
      $0.removeFromSuperview()
    }
    rows.forEach { bottomStack.addArrangedSubview($0) }
  }

  // MARK: - Resolving

  /// Forgot: on a word, which part first (v2.2), then the answer is shown.
  private func forgot() {
    showAnswerOnDismiss = true
    askPart(category: "drew_a_blank", prompt: "Which part did you forget?")
  }

  private func finish(chosen: [(subjectId: Int64, via: String)], category: String?,
                      weakPart: [Int64]? = nil) {
    guard !resolved else { return }
    resolved = true
    let note = category == nil ? nil : noteField?.text?
      .trimmingCharacters(in: .whitespacesAndNewlines)
    let offered = shown.filter { candidate in
      !chosen.contains { $0.subjectId == candidate.subjectId }
    }.map { (subjectId: $0.subjectId, sources: Array($0.sources)) }
    // The sources behind each pick, not only behind the rejections: precision per source needs
    // both. A search that lands on something the list did not show has none.
    let chosenSources = chosen.map { pick in
      Array(shown.first { $0.subjectId == pick.subjectId }?.sources ?? [])
    }
    chosenCategory = category
    capture.recordAnnotation(attemptId: attempt.attemptId, subject: subject, chosen: chosen,
                             chosenSources: chosenSources,
                             offered: offered, candidateSource: candidateSource,
                             collapsed: collapsed, category: category,
                             note: (note?.isEmpty ?? true) ? nil : note,
                             tileOrder: tileOrder,
                             chosenPositions: chosen.map { pick in
                               shown.firstIndex { $0.subjectId == pick.subjectId }
                             },
                             weakPart: weakPart, answerSeen: answerSeen)
    leave()
  }

  private func skip() {
    guard !resolved else { return }
    resolved = true
    leave()
  }

  private func leave() {
    dismissKeyboard()
    fireDismiss()
    navigationController?.view.layer.add(Self.fade(), forKey: kCATransition)
    navigationController?.popViewController(animated: false)
  }

  private func fireDismiss() {
    let callback = onDismiss
    onDismiss = nil
    callback?(showAnswerOnDismiss, chosenCategory)
  }

  @objc private func dismissKeyboard() {
    view.endEditing(true)
  }

  // MARK: - UITextFieldDelegate

  func textFieldShouldReturn(_ textField: UITextField) -> Bool {
    textField.resignFirstResponder()
    return true
  }

  // MARK: - Search, and SearchResultViewControllerDelegate

  private var pendingSearchResolution: ((TKMSubject) -> Void)?

  private func presentSearch() {
    dismissKeyboard()
    pendingSearchResolution = { [weak self] chosenSubject in
      self?.finish(chosen: [(subjectId: chosenSubject.id, via: "searched")], category: nil)
    }
    let vc = StoryboardScene.SearchResult.initialScene.instantiate()
    vc.setup(services: services, delegate: self)
    // Never the answer: not the asked item, nothing not yet learnt, and characters only.
    let askedId = subject.id
    let provider = candidateProvider
    vc.include = { $0.id != askedId && (provider?.isOffered($0.id) ?? true) }
    vc.hideAnswers = true
    let nav = UINavigationController(rootViewController: vc)
    present(nav, animated: true)
  }

  func searchResultSelected(subject: TKMSubject) {
    presentedViewController?.dismiss(animated: true)
    let resolution = pendingSearchResolution
    pendingSearchResolution = nil
    resolution?(subject)
  }
}
