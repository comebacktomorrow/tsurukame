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

// FORK-ONLY. Stage 6 of CAPTURE.md (section 2.8): the post-review pass on the review summary
// screen, all of it skippable. Since the upstream visual refresh (2026-11-18, David) it sits in
// upstream's own layout: the wrong answers are the rows of its "Missed" lists, and the 1-5 is
// the last section.
//
// - Every plain wrong attempt of the session, typed beside accepted, with the in-review account
//   if there was one, as a full-colour row under its level in place of upstream's plain row.
// - The session's 1-5 (`kind: observation`), at the bottom. **No label by default**: the learner's
// unanchored account is the ground
//   truth the sink's labels are checked against, and there is no other source of it. Tapping one
//   opens `PostReviewPairViewController`, which records a reflection (since v2, 2026-11-17, never
//   an amendment: a later reflection supersedes the in-review account).
//
// Labels (2026-09-24, David: "being able to confirm an assessment is half the point"): each pair
// shows a few words for what the device thinks happened ("Vowel extension", "Kanji's meaning
// (資)"), to agree with or correct, except one attempt in five, left unlabelled so the labels can
// be measured against unsteered accounts (`ShownLabel.isInUnlabelledSample`). Anything recorded
// says whether a label was on screen. `CaptureSettings.showSystemLabels` (development) labels
// every one. An answer marked correct afterwards says so and opens nothing.
final class CapturePostReview {
  private let capture: CaptureSession
  private let services: TKMServices
  private weak var host: UIViewController?
  /// The rows that open the pair screen, in order, for stepping from one to the next.
  private var rows = [ReviewedAttemptModelItem]()
  /// The review's own index, handed over by the session rather than rebuilt here (rebuilding
  /// it in the segue was the pause before the summary): learnt subjects only.
  private lazy var candidateProvider: CandidateProvider? = {
    guard let cache = services.localCachingClient else { return nil }
    return capture.candidateProvider(cache)
  }()

  init(capture: CaptureSession, services: TKMServices, host: UIViewController) {
    self.capture = capture
    self.services = services
    self.host = host
  }

  /// Under the first Missed section that has a row of ours.
  static let rowsFooter = "Tap one to say what it was, now that you can see the answer. Optional."

  /// The session's wrong answers as rows, in the order they were given; empty when capture is
  /// off or recorded nothing to look back on. The summary places them under their levels and
  /// then hands back the order it showed them in (`shown(inOrder:)`).
  func attemptRows() -> [ReviewedAttemptModelItem] {
    guard CaptureSettings.enabled else { return [] }
    let attempts = capture.reviewedAttempts.filter { !$0.forgiven }
    guard !attempts.isEmpty else { return [] }
    let labelEvery = CaptureSettings.showSystemLabels
    var askSink = [(CapturePush.LabelRequest, ReviewedAttemptModelItem)]()
    // Meanings the device can label itself from the sink's meaning bundle (labels v5); the rest,
    // and every meaning when there is no bundle, go to the sink as before.
    var onDevice = [(CapturePush.LabelRequest, ReviewedAttemptModelItem)]()
    let bundle = MeaningBundle.isAvailable
    var items = [ReviewedAttemptModelItem]()
    for attempt in attempts {
      guard let subject = services.localCachingClient.getSubject(id: attempt.subjectId) else {
        continue
      }
      let inReview = attempt.annotation.map { account -> String in
        var text = AccountWording.describe(route: account.route, chosen: account.chosen,
                                           services: services)
        // Prototype: the part too, as the card shows it ("Near miss · 夕").
        if let weak = account.weakPart?.first,
           let kanji = services.localCachingClient.getSubject(id: weak) {
          text += " · \(kanji.japanese)"
        }
        return text
      }
      let labelled = labelEvery || !ShownLabel.isInUnlabelledSample(attempt.attemptId)
      let shown = labelled && !attempt.overridden
        ? ShownLabel.make(for: attempt, asked: subject, provider: candidateProvider) : nil
      let item = ReviewedAttemptModelItem(attempt: attempt, subject: subject, inReview: inReview,
                                          shown: shown)
      item.absence = attempt.overridden ? nil
        : LabelAbsence.of(attempt, asked: subject, provider: candidateProvider,
                          labelEvery: labelEvery)
      // Every reading and every meaning: the sink may know where a sound came from, which the
      // device's kana diff cannot say (practice-sink READING-SPLIT.md), and that an exact English
      // match is a verb's other direction (meaning labels v3). `SinkLabel.replaces` decides.
      let blank = candidateProvider?.isBlank(attempt.rawText, axis: attempt.axis, asked: subject)
        ?? CandidateProvider.isGiveUp(attempt.rawText)
      if labelled, !attempt.overridden, !blank {
        let request = CapturePush.LabelRequest(attemptId: attempt.attemptId,
                                               subjectId: attempt.subjectId,
                                               typed: attempt.rawText, axis: attempt.axis)
        if attempt.axis == .meaning {
          item.checking = item.shown == nil
        }
        if attempt.axis == .meaning, bundle {
          onDevice.append((request, item))
        } else {
          askSink.append((request, item))
        }
      }
      if !attempt.overridden {
        item.tapHandler = { [weak self, weak item] in
          guard let self = self, let item = item else { return }
          self.open(item)
        }
      }
      items.append(item)
    }
    askSinkForLabels(askSink)
    labelMeaningsOnDevice(onDevice)
    flag(items)
    return items
  }

  /// Meaning labels the device makes itself (MeaningLabels.swift, the sink's labels v5 rules) from
  /// the meaning bundle, off the main thread: exact English, the other voice, and a likely typo
  /// snapped to learnt English need no language model. What does goes to the sink, as before.
  /// The device's own exact-English wording ("Kanji's meaning (資)") stays unless the rules say
  /// it is the other direction, as with the sink's labels. Then the bundle is refreshed (a 304
  /// when the sink's has not changed).
  private func labelMeaningsOnDevice(_ asks: [(CapturePush.LabelRequest,
                                               ReviewedAttemptModelItem)]) {
    guard !asks.isEmpty, let cache = services.localCachingClient else {
      MeaningBundle.refresh()
      return
    }
    let learnt = candidateProvider?.learnt ?? capture.learntSubjectIds(cache)
    let jobs = asks.map { (subject: $0.0.subjectId, typed: $0.0.typed) }
    DispatchQueue.global(qos: .userInitiated).async {
      let loaded = MeaningBundle.load()
      let outcomes = jobs.map { job -> MeaningLabels.Outcome? in
        loaded.map { MeaningLabels.label($0.terrain, subject: job.subject, typed: job.typed,
                                         learnt: learnt, embed: { _ in nil }) }
      }
      DispatchQueue.main.async {
        var toSink = [(CapturePush.LabelRequest, ReviewedAttemptModelItem)]()
        for (ask, outcome) in zip(asks, outcomes) {
          let item = ask.1
          switch outcome {
          case let .label(label)?:
            if item.shown == nil || label.labelClass == "other_direction" {
              // A radical is named as the kanji its folded tile stands for (v9).
              let named = self.candidateProvider?.asTileShowsIt(label.subject,
                                                                asked: item.subject.id)
              item.shown = ShownLabel(text: label.text, kana: nil, source: "device",
                                      version: MeaningLabels.version, names: named ?? label.subject)
            }
            item.checking = false
            item.refresh()
          case .nothing?:
            item.checking = false
            item.refresh()
          case .needsModel?, nil:
            // Needs a language model, or the bundle could not be read: the sink decides.
            toSink.append(ask)
          }
        }
        self.askSinkForLabels(toSink, terrain: loaded?.terrain)
        MeaningBundle.refresh()
      }
    }
  }

  // MARK: Flags (post-review flags, 2026-11-22)

  /// Each row's mark from the flag rule.
  private func flag(_ items: [ReviewedAttemptModelItem]) {
    let repeats = capture.repeatRoutes(for: items.map { $0.attempt })
    for item in items {
      let attempt = item.attempt
      let accepted = attempt.axis == .reading
        ? (attempt.accepted.primary ?? []) + (attempt.accepted.alternate ?? [])
        : (attempt.accepted.meanings ?? []) + (attempt.accepted.synonyms ?? [])
      let input = PostReviewFlag.Input(axis: attempt.axis, typed: attempt.submittedText,
                                       accepted: accepted, firstInputMs: attempt.firstInputMs,
                                       trail: attempt.trail,
                                       route: attempt.annotation?.route ?? [],
                                       repeatRoute: repeats[attempt.attemptId],
                                       overridden: attempt.overridden)
      item.flag = PostReviewFlag.flag(input)
    }
  }

  /// Why "Review n" walks a row under this setting, or nil when it doesn't.
  static func walkReason(_ item: ReviewedAttemptModelItem,
                         setting: CaptureSettings.PostReview) -> String? {
    guard item.tapHandler != nil, let mark = item.flag?.mark else { return nil }
    let audit = PostReviewFlag.isInAuditShare(item.attempt.attemptId)
    switch setting {
    case .all: return "all"
    case .flagged:
      if mark == .warn { return "warn" }
      if mark == .look { return "look" }
      return audit ? "audit" : nil
    case .warnOnly:
      if mark == .warn { return "warn" }
      return audit ? "audit" : nil
    }
  }

  /// The rows "Review n" walks through, in the summary's order.
  private var walk = [ReviewedAttemptModelItem]()

  /// The rows as the summary placed them, so the pair screen's Next steps through them in the
  /// order they appear.
  func shown(inOrder items: [ReviewedAttemptModelItem]) {
    rows = items.filter { $0.tapHandler != nil }
    let setting = CaptureSettings.postReview
    for item in items { item.walkReason = Self.walkReason(item, setting: setting) }
    walk = rows.filter { $0.walkReason != nil }
    capture.recordSummaryShown(setting: setting, rows: items.map { item in
      SummaryShownPayload.Row(attemptId: item.attempt.attemptId.captureString,
                              mark: item.flag?.mark.rawValue ?? "none",
                              gap: item.flag?.gap?.rawValue, walkReason: item.walkReason)
    })
  }

  /// The 1-5, as the summary's last section.
  func addSharpness(to model: MutableTableModel) {
    guard CaptureSettings.enabled else { return }
    model.add(section: "How sharp did you feel?", footer: "1 foggy, 5 sharp. Optional.")
    model.add(SharpnessModelItem { [weak self] scale in
      self?.capture.recordObservation(scale: scale)
    })
  }

  /// Labels only the sink can make: a meaning's nearness in English, a reading's source. They
  /// fill in when it answers; until then, and if it never does, the row keeps the device's own
  /// label, or none.
  /// When the sink can't be reached and an offline model is ready (MeaningModel.swift), the
  /// meanings among `asks` go to that model instead, read by the same rules against `terrain`.
  private func askSinkForLabels(_ asks: [(CapturePush.LabelRequest, ReviewedAttemptModelItem)],
                                terrain: MeaningLabels.Terrain? = nil) {
    guard !asks.isEmpty, let cache = services.localCachingClient else { return }
    let learnt = Array(candidateProvider?.learnt ?? capture.learntSubjectIds(cache))
    CapturePush.requestLabels(asks.map { $0.0 }, learnt: learnt) { labels, reached, unavailable in
      DispatchQueue.main.async {
        let modelReady = terrain != nil
          && MeaningModels.choice.map { MeaningModels.state($0) == .ready } == true
        // The meanings the sink gave no answer for go to the offline model, when one is ready:
        // all of them when it could not be reached, and (2026-11-30) the ones it lists as
        // unavailable when its labels service is down.
        let toModel = CapturePush.offlineMeanings(asks.map { ($0.0.attemptId, $0.0.axis) },
                                                  reached: reached, unavailable: unavailable,
                                                  modelReady: modelReady)
        let offline = asks.filter { toModel.contains($0.0.attemptId) }
        if !offline.isEmpty, let terrain = terrain {
          self.labelMeaningsOffline(offline, terrain: terrain, learnt: Set(learnt))
        }
        // No answer for it, and no label of the device's own: the card says the label is
        // unavailable rather than leaving it to look like nothing to say (2026-11-30).
        for (request, item) in asks where item.shown == nil && item.absence == nil {
          if toModel.contains(request.attemptId) { continue } // the model decides
          if !reached || unavailable.contains(request.attemptId) { item.absence = .unavailable }
        }
        for (request, item) in asks where item.checking {
          if toModel.contains(request.attemptId) { continue } // the model clears it
          item.checking = false
          item.refresh()
        }
        for (request, item) in asks {
          guard let label = labels[request.attemptId] else { continue }
          // The part the sink's reading split blames, whether or not its words replace the
          // device's: the pair screen pre-fills "which part" from it (v2). Only one of the
          // word's own kanji counts.
          if request.axis == .reading, let part = label.part,
             PostReviewPairViewController.kanjiCharacters(of: item.subject,
                                                          services: self.services)
             .contains(part) {
            item.prefilledPart = part
          }
          guard label.replaces(item.shown, axis: request.axis) else { continue }
          // The item the device's label named stays named while the sink's words still name it.
          let named = item.shown?.names.flatMap { id -> Int64? in
            guard let subject = self.services.localCachingClient.getSubject(id: id) else {
              return nil
            }
            return label.text.contains(subject.japanese) ? id : nil
          }
          item.shown = label.shown(kana: item.shown?.kana ?? item.attempt.systemLabel,
                                   names: named)
          item.refresh()
        }
      }
    }
  }

  /// Offline meaning labels: the chosen on-device model gives the typed answer's vector, and the
  /// same rules read it. A label this close to a cut-off (margin under 0.01) shows as a close call
  /// rather than a label, and is not offered for a verdict; the sink decides it later.
  private func labelMeaningsOffline(_ asks: [(CapturePush.LabelRequest, ReviewedAttemptModelItem)],
                                    terrain: MeaningLabels.Terrain, learnt: Set<Int64>) {
    let jobs = asks.map { (subject: $0.0.subjectId, typed: $0.0.typed) }
    DispatchQueue.global(qos: .userInitiated).async {
      let model = MeaningModels.readyEmbedder()
      let outcomes = jobs.map { job -> MeaningLabels.Outcome? in
        model.map { m in
          MeaningLabels.label(terrain, subject: job.subject, typed: job.typed, learnt: learnt,
                              embed: { m.embedder.embed($0) })
        }
      }
      MeaningModels.unload()
      DispatchQueue.main.async {
        for ((_, item), outcome) in zip(asks, outcomes) {
          item.checking = false
          // No model after all: as with no answer from the sink.
          if outcome == nil, item.shown == nil, item.absence == nil { item.absence = .unavailable }
          if case let .label(label)? = outcome {
            if let margin = label.margin, margin < MeaningModels.closeCall {
              item.closeCall = true
            } else if item.shown == nil || label.labelClass == "other_direction" {
              let named = self.candidateProvider?.asTileShowsIt(label.subject,
                                                                asked: item.subject.id)
              item.shown = ShownLabel(text: label.text, kana: nil, source: "device_model",
                                      version: "\(MeaningLabels.version) \(model?.name ?? "")",
                                      names: named ?? label.subject)
            }
          }
          item.refresh()
        }
      }
    }
  }

  /// Opens a row's pair screen: pushed from the summary, or in place of the screen before it
  /// when stepping on (a cross-fade, so Back still returns to the summary).
  private func open(_ item: ReviewedAttemptModelItem, replacingTop: Bool = false) {
    let vc = PostReviewPairViewController(attempt: item.attempt, subject: item.subject,
                                          shown: item.shown, prefilledPart: item.prefilledPart,
                                          capture: capture, services: services,
                                          candidateProvider: candidateProvider,
                                          absence: item.shown == nil ? item.absence : nil)
    vc.onRecorded = { [weak item] account in
      item?.record(account)
    }
    // Stepping goes through the walk when this row is in it; a row opened on its own is alone.
    let sequence = walk.contains { $0 === item } ? walk : [item]
    vc.othersLeft = sequence.filter { $0 !== item && !$0.isDone }.count
    vc.position = (sequence.firstIndex { $0 === item } ?? 0) + 1
    vc.total = sequence.count
    vc.labelled = sequence.filter { $0.isDone }.count
    vc.onAdvance = { [weak self, weak item] in
      guard let self = self, let item = item else { return }
      guard let next = self.next(after: item) else {
        self.host?.navigationController?.popViewController(animated: true)
        return
      }
      self.open(next, replacingTop: true)
    }
    guard let nav = host?.navigationController else { return }
    if replacingTop {
      let transition = CATransition()
      transition.duration = 0.2
      transition.type = .fade
      nav.view.layer.add(transition, forKey: kCATransition)
      nav.setViewControllers(Array(nav.viewControllers.dropLast()) + [vc], animated: false)
    } else {
      nav.pushViewController(vc, animated: true)
    }
  }

  /// Prototype: "Label them" on the Missed list opens the first one not yet done.
  func startPass() {
    if let first = walk.first(where: { !$0.isDone }) ?? walk.first { open(first) }
  }

  /// How many rows of the walk are left, for the button.
  var leftToLabel: Int { walk.filter { !$0.isDone }.count }
  var rowCount: Int { walk.count }
  /// Whether there are rows at all, walked or not.
  var hasRows: Bool { !rows.isEmpty }

  /// The next row of the walk not yet done after this one, wrapping round; never this one.
  private func next(after item: ReviewedAttemptModelItem) -> ReviewedAttemptModelItem? {
    guard let at = walk.firstIndex(where: { $0 === item }) else { return nil }
    let order = walk[(at + 1)...] + walk[..<at]
    return order.first { !$0.isDone }
  }
}

/// How an account reads in a row: "Misremembered it", or the item's characters.
enum AccountWording {
  static func describe(route: [String], chosen: [Int64], services: TKMServices) -> String {
    if !chosen.isEmpty {
      return chosen.map { services.localCachingClient.getSubject(id: $0)?.japanese ?? "?" }
        .joined(separator: ", ")
    }
    return route.map(category).joined(separator: ", ")
  }

  static func category(_ value: String) -> String {
    switch value {
    case "misremembered": return "Misremembered it"
    case "typo": return "Typo"
    case "near_miss": return "Near miss"
    // The buttons' own names (2026-10-05): the in-review screen says Forgot and Note.
    case "drew_a_blank": return "Forgot"
    case "something_else": return "Note"
    case "another_character": return "Another item"
    default: return value
    }
  }
}

// MARK: - A label in a word or two (review-flow prototype round 3)

extension ShownLabel {
  /// What the app spotted, for a summary row: "vowel length", "voicing, vowel length", "same
  /// reading". The card shows the full label.
  var category: String {
    if names == nil, let kana = kana, kana.near, !kana.edits.isEmpty {
      var kinds = [String]()
      for edit in kana.edits {
        let name = SystemLabel.shortName(edit)
        let kind: String
        switch name {
        case "Vowel extension", "Vowel shortened", "Vowel length": kind = "vowel length"
        case "Vowel": kind = "vowel"
        case "ん added", "ん dropped": kind = "ん"
        default: kind = name.prefix(1).lowercased() + name.dropFirst()
        }
        if !kinds.contains(kind) { kinds.append(kind) }
      }
      return kinds.count > 2 ? "several sounds" : kinds.joined(separator: ", ")
    }
    // "Same reading as 束", "Kanji's meaning (資)": the words before the item.
    let words = text.components(separatedBy: " as ").first?
      .components(separatedBy: " (").first ?? text
    return words.prefix(1).lowercased() + words.dropFirst()
  }
}

// MARK: - A label's verdict

extension ShownLabel {
  /// The label as a summary row shows it, on the subject's colour: plain until judged; then with a
  /// tick when accepted, or a cross and struck through when rejected.
  static func styled(_ text: String, verdict: String?, font: UIFont,
                     color: UIColor = .white) -> NSAttributedString {
    var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color]
    guard let verdict = verdict else {
      return NSAttributedString(string: text, attributes: attributes)
    }
    let symbol = UIImage(systemName: verdict == "agree" ? "checkmark.circle.fill"
      : "xmark.circle.fill",
      withConfiguration: UIImage.SymbolConfiguration(font: font))?
      // Review-flow prototype: a green tick, a red cross (David, 2026-11-21).
      .withTintColor(verdict == "agree" ? CaptureUI.green : TKMStyle.Color.accent,
                     renderingMode: .alwaysOriginal)
    let out = NSMutableAttributedString()
    if let symbol = symbol {
      out.append(NSAttributedString(attachment: NSTextAttachment(image: symbol)))
      out.append(NSAttributedString(string: " ", attributes: [.font: font]))
    }
    if verdict != "agree" {
      attributes[.strikethroughStyle] = NSUnderlineStyle.single.rawValue
      attributes[.strikethroughColor] = color
    }
    out.append(NSAttributedString(string: text, attributes: attributes))
    return out
  }
}

// MARK: - The 1-5

final class SharpnessModelItem: TableModelItem {
  let onChoose: (Int) -> Void
  var chosen: Int?

  init(onChoose: @escaping (Int) -> Void) {
    self.onChoose = onChoose
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: SharpnessModelCell.self)
  }
}

final class SharpnessModelCell: TableModelCell {
  @TypedModelItem var item: SharpnessModelItem
  private var buttons = [UIButton]()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none
    let row = UIStackView()
    row.axis = .horizontal
    row.spacing = 10
    row.distribution = .fillEqually
    row.translatesAutoresizingMaskIntoConstraints = false
    for scale in 1 ... 5 {
      let button = UIButton(configuration: .gray())
      button.heightAnchor.constraint(equalToConstant: 44).isActive = true
      button.accessibilityLabel = "Sharpness \(scale) of 5"
      button.addAction(UIAction { [weak self] _ in self?.choose(scale) }, for: .touchUpInside)
      buttons.append(button)
      row.addArrangedSubview(button)
    }
    contentView.addSubview(row)
    NSLayoutConstraint.activate([
      row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
      row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
      row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
      row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
    ])
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func update() {
    for (index, button) in buttons.enumerated() {
      let scale = index + 1
      let chosen = item.chosen == scale
      var config = UIButton.Configuration.filled()
      config.title = String(scale)
      config.cornerStyle = .fixed
      config.background.cornerRadius = 14
      config.baseBackgroundColor = chosen ? TKMStyle.Color.accent : TKMStyle.Color.background
      config.baseForegroundColor = chosen ? .white : TKMStyle.Color.label
      button.configuration = config
      button.isSelected = item.chosen == scale
    }
  }

  private func choose(_ scale: Int) {
    guard item.chosen != scale else { return }
    item.chosen = scale
    item.onChoose(scale)
    update()
  }
}

// MARK: - A wrong attempt

final class ReviewedAttemptModelItem: TableModelItem {
  let attempt: CaptureSession.ReviewedAttempt
  let subject: TKMSubject
  /// The in-review account, as a row shows it; nil when none was given.
  let inReview: String?
  /// What the device thinks happened, when this one is labelled. Filled in later when the
  /// sink answers for a meaning the device could not label, or names a reading's source.
  var shown: ShownLabel?
  /// A meaning label is on its way (the device's own rules or the sink): the row says so.
  var checking = false
  /// The offline model's label sat within the close-call margin of a cut-off: the row says
  /// "close call" and offers nothing to judge until the sink labels it.
  var closeCall = false
  /// Why there is no label, when there is none for a reason (`LabelAbsence`): the card marks it
  /// and the account records it.
  var absence: LabelAbsence?
  var tapHandler: (() -> Void)?
  /// The kanji the sink's reading split blames for the whole error, when it names one of this
  /// word's kanji: the pair screen pre-fills "which part" from it (v2, 2026-11-17).
  var prefilledPart: String?
  /// What was said on the pair screen, latest first to show.
  private(set) var reflected: String?
  /// The learner's verdict on the label: "agree" or "disagree", nil when none was given.
  private(set) var verdict: String?
  /// Whether anything has been said about this one on the pair screen, so the summary shows which
  /// are done (David, 2026-10-05).
  var isDone: Bool { recordedOnce }
  /// Prototype: each change the card showed, with its own verdict, once recorded.
  private(set) var changes = [(text: String, verdict: String?)]()
  /// Prototype: set when Next recorded the card, whatever it said.
  private(set) var recordedOnce = false
  /// Post-review flags: the rule's mark.
  var flag: PostReviewFlag.Result?
  /// Why "Review n" walks this row (`all`, `warn`, `look`, `audit`), or nil.
  var walkReason: String?

  weak var cell: ReviewedAttemptModelCell?

  init(attempt: CaptureSession.ReviewedAttempt, subject: TKMSubject, inReview: String?,
       shown: ShownLabel?) {
    self.attempt = attempt
    self.subject = subject
    self.inReview = inReview
    self.shown = shown
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: ReviewedAttemptModelCell.self)
  }

  /// Redraws the row, after a label arrives.
  func refresh() {
    cell?.update()
    cell?.tableView?.beginUpdates()
    cell?.tableView?.endUpdates()
  }

  func record(_ account: PostReviewPairViewController.Recorded) {
    switch account {
    case let .reflection(text, verdict, changes):
      recordedOnce = true
      self.changes = changes
      reflected = text
      // Each reflection is the latest account: a verdict, or none (an in-review question).
      self.verdict = verdict
    }
    cell?.update()
    cell?.tableView?.beginUpdates()
    cell?.tableView?.endUpdates()
  }
}

/// A wrong answer as a row of the Missed list. Review-flow prototype round 2 (2026-11-21, David):
/// upstream's quieter tile mode (`SubjectModelItem.showsTile`): a cream row, the level, the item in
/// a small chip of its colour, then typed → right and the learner's own account, the device's guess
/// quieter under it; an arrow in a circle to open it, a green tick once labelled. The rows share
/// one card, so they flow one after another.
final class ReviewedAttemptModelCell: TableModelCell {
  @TypedModelItem var item: ReviewedAttemptModelItem
  private let levelLabel = UILabel()
  private let chip = UIView()
  private let character = UILabel()
  private let pairLabel = UILabel()
  private let pickLabel = UILabel()
  private let labelLabel = UILabel()
  private let mark = UIImageView()

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)

    levelLabel.font = .preferredFont(forTextStyle: .subheadline)
    levelLabel.textColor = TKMStyle.Color.grey33
    levelLabel.textAlignment = .left
    levelLabel.setContentHuggingPriority(.required, for: .horizontal)
    levelLabel.widthAnchor.constraint(greaterThanOrEqualToConstant: UIFontMetrics.default
      .scaledValue(for: 24)).isActive = true

    chip.layer.cornerRadius = 10
    chip.layer.cornerCurve = .continuous
    character.textColor = .white
    character.font = UIFont(name: TKMStyle.japaneseFontName, size: 24)
    character.setContentHuggingPriority(.required, for: .horizontal)
    character.setContentCompressionResistancePriority(.required, for: .horizontal)
    character.translatesAutoresizingMaskIntoConstraints = false
    chip.addSubview(character)
    chip.setContentHuggingPriority(.required, for: .horizontal)
    chip.setContentCompressionResistancePriority(.required, for: .horizontal)
    NSLayoutConstraint.activate([
      character.topAnchor.constraint(equalTo: chip.topAnchor, constant: 6),
      character.bottomAnchor.constraint(equalTo: chip.bottomAnchor, constant: -6),
      character.leadingAnchor.constraint(equalTo: chip.leadingAnchor, constant: 8),
      character.trailingAnchor.constraint(equalTo: chip.trailingAnchor, constant: -8),
      chip.widthAnchor.constraint(greaterThanOrEqualTo: chip.heightAnchor),
    ])

    pairLabel.numberOfLines = 0
    pickLabel.numberOfLines = 0
    pickLabel.font = .preferredFont(forTextStyle: .footnote)
    pickLabel.textColor = TKMStyle.Color.grey33
    pickLabel.textAlignment = .right
    labelLabel.textAlignment = .right
    pairLabel.textAlignment = .right
    labelLabel.numberOfLines = 0
    labelLabel.font = .preferredFont(forTextStyle: .footnote)
    labelLabel.textColor = TKMStyle.Color.grey33

    let text = UIStackView(arrangedSubviews: [pairLabel, pickLabel, labelLabel])
    text.axis = .vertical
    // Fill, with the labels themselves right-aligned, so a long line wraps rather than truncates.
    text.alignment = .fill
    for label in [pairLabel, pickLabel, labelLabel] {
      label.setContentCompressionResistancePriority(.required, for: .vertical)
    }
    text.spacing = 2
    text.setContentHuggingPriority(.defaultLow, for: .horizontal)
    text.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    mark.setContentHuggingPriority(.required, for: .horizontal)
    mark.preferredSymbolConfiguration = UIImage.SymbolConfiguration(pointSize: 22)

    let row = UIStackView(arrangedSubviews: [levelLabel, chip, text, mark])
    row.alignment = .center
    row.spacing = 12
    row.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(row)
    NSLayoutConstraint.activate([
      row.leadingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.leadingAnchor),
      row.trailingAnchor.constraint(equalTo: contentView.layoutMarginsGuide.trailingAnchor),
      row.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 10),
      row.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -10),
    ])
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    if super.baseItem != nil { update() }
  }

  override func update() {
    item.cell = self
    let subject = item.subject
    let attempt = item.attempt
    levelLabel.text = "\(subject.level)"
    chip.backgroundColor = UIColor(cgColor: TKMStyle.gradient(forSubject: subject).first
      as! CGColor)
    character.text = subject.japanese

    let reading = attempt.axis == .reading
    let font = reading ? UIFont(name: TKMStyle.japaneseFontName, size: 17)!
      : UIFont.systemFont(ofSize: 16)
    let pair = NSMutableAttributedString(string: attempt.shownText, attributes: [
      .font: font, .foregroundColor: TKMStyle.Color.accent,
      .strikethroughStyle: NSUnderlineStyle.single.rawValue,
      .strikethroughColor: TKMStyle.Color.accent,
    ])
    pair.append(NSAttributedString(string: "  →  ", attributes: [
      .font: UIFont.systemFont(ofSize: 14), .foregroundColor: TKMStyle.Color.grey66,
    ]))
    pair.append(NSAttributedString(string: PostReviewPairViewController.acceptedText(subject,
                                                                                     attempt.axis),
                                   attributes: [.font: font,
                                                .foregroundColor: TKMStyle.Color.label]))
    pairLabel.attributedText = pair
    pairLabel.textAlignment = .right

    // Round 3 (David, 2026-11-21): not too much meaning here. One short line: how it was
    // classed (the latest account, without its part) and what the app spotted, in a word or two.
    // The card holds the detail.
    let account = (item.isDone ? item.reflected : item.inReview)
      .map { $0.components(separatedBy: " · ").first ?? $0 }
    let classed = account ?? "Unlabelled"
    let spotted = attempt.overridden ? "marked correct"
      : item.shown?.category ?? (item.closeCall ? "close call" : item.checking ? "checking…" : nil)
    // Post-review flags, round 2 (David, 2026-11-22): the reason (what was spotted) second, the
    // account last, no gap line; the state is the icon on the right.
    pickLabel.attributedText = nil
    pickLabel.text = spotted
    pickLabel.isHidden = spotted == nil
    labelLabel.attributedText = nil
    labelLabel.text = classed
    labelLabel.textColor = TKMStyle.Color.grey33
    labelLabel.textAlignment = .right
    labelLabel.isHidden = false

    // The icon: grey while unanswered (an arrow, or ⚠ / a flag when the rule marked it); a green
    // tick once answered or marked correct, a red cross when the label was marked wrong.
    // David, 2026-11-23: before a row is answered its type replaces the arrow (⚠ for no account,
    // a flag for worth a look), in grey; once answered every row is a tick (green) or, when the
    // label was marked wrong, a cross (red).
    let answered = attempt.overridden || item.isDone
    let wrong = item.isDone && item.verdict == "disagree" && !attempt.overridden
    let symbol: String
    if answered {
      symbol = wrong ? "xmark.circle.fill" : "checkmark.circle.fill"
    } else {
      switch item.flag?.mark {
      case .warn: symbol = "exclamationmark.triangle"
      case .look: symbol = "flag.circle"
      default: symbol = "arrow.right.circle"
      }
    }
    let tint: UIColor = !answered ? TKMStyle.Color.grey66
      : wrong ? TKMStyle.Color.accent : CaptureUI.green
    mark.isHidden = item.tapHandler == nil && !attempt.overridden
    mark.image = UIImage(systemName: symbol)
    mark.tintColor = tint
    accessoryView = nil
    accessoryType = .none
    selectionStyle = item.tapHandler == nil ? .none : .default

    accessibilityLabel = "Level \(subject.level), \(subject.japanese). Typed \(attempt.shownText). "
      + "\(pickLabel.text ?? ""). \(labelLabel.isHidden ? "" : labelLabel.text ?? "")"
      + (item.isDone ? " Labelled." : "")
    accessibilityTraits = item.tapHandler == nil ? .staticText : .button
  }

  override func didSelect() {
    tableView?.indexPathForSelectedRow.map { tableView?.deselectRow(at: $0, animated: true) }
    item.tapHandler?()
  }
}

// MARK: - Prototype: "Label them"

/// A pill at the top of the one Missed list that starts the pass through the wrong answers
/// (review-flow prototype, 2026-11-21).
final class LabelPassModelItem: TableModelItem {
  let count: () -> Int
  let start: () -> Void

  init(count: @escaping () -> Int, start: @escaping () -> Void) {
    self.count = count
    self.start = start
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: LabelPassModelCell.self)
  }
}

final class LabelPassModelCell: TableModelCell {
  @TypedModelItem var item: LabelPassModelItem
  private let button = UIButton(configuration: .filled())

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none
    backgroundConfiguration = .clear()
    button.addAction(UIAction { [weak self] _ in self?.item.start() }, for: .touchUpInside)
    button.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(button)
    NSLayoutConstraint.activate([
      button.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 2),
      button.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -2),
      button.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      button.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      button.heightAnchor.constraint(equalToConstant: 50),
    ])
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func update() {
    let left = item.count()
    var config = UIButton.Configuration.filled()
    config.title = left > 0 ? "Review mistakes" : "All reviewed"
    config.cornerStyle = .capsule
    config.baseBackgroundColor = TKMStyle.Color.label
    config.baseForegroundColor = TKMStyle.Color.background
    config.titleTextAttributesTransformer = UIConfigurationTextAttributesTransformer {
      var outgoing = $0
      outgoing.font = .systemFont(ofSize: 17, weight: .semibold)
      return outgoing
    }
    button.configuration = config
    button.isEnabled = left > 0
  }
}
