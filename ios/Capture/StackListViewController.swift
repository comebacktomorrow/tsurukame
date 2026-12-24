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

/// FORK-ONLY (F4). Every item in a stack, in the style of the app's other subject lists: opened
/// from the "Leeches" section under All levels on the main screen. Fallen lists what's ready now
/// (practice, recovery with its sessions as dots, reviews), then everything later, soonest
/// first; Leeches lists its members, due first. A tap opens the item's page as usual. What the rows
/// say is
/// `StackScreens`.
class StackListViewController: UITableViewController, SubjectDelegate, TKMViewController {
  private var services: TKMServices!
  private var stack = LeechRules.Stack.fallen
  /// The Leeches list at the bottom of the main screen: every unburned leech, not only the stack's
  /// members (D68).
  private var everyLeech = false
  private var model: TableModel?
  private var answerButton: ShowAnswersButton!
  private var showAnswers = Settings.subjectCatalogueViewShowAnswers
  private lazy var cards = TableCards(tableView: tableView)

  func setup(services: TKMServices, stack: LeechRules.Stack, everyLeech: Bool = false) {
    self.services = services
    self.stack = stack
    self.everyLeech = everyLeech
  }

  /// Every unburned leech (D68), worst first.
  static func everyLeechList(_ client: LocalCachingClient,
                             now: Date = Date()) -> [StackScreens.Entry] {
    let scores = client.getAllReviewStatistics().compactMapValues(ReviewStacks.enhancedScore)
    return StackScreens.everyLeechList(scores: scores, items: items(client), now: now,
                                       held: Set(CustodyPlans.ring.keys))
  }

  /// The items the lists read: every started assignment.
  static func items(_ client: LocalCachingClient) -> [StackScreens.Item] {
    client.getAllAssignments().filter { $0.hasSrsStageNumber }.map {
      StackScreens.Item(subjectId: $0.subjectID, stage: Int($0.srsStageNumber),
                        passed: $0.hasPassedAt,
                        availableAt: $0.hasAvailableAt ? $0.availableAtDate : nil)
    }
  }

  static func fallenList(_ client: LocalCachingClient, store: CaptureStore?,
                         now: Date = Date()) -> StackScreens.FallenList {
    let custody = store.map { CustodyPlans.states(store: $0, now: now) } ?? []
    return StackScreens.fallenList(custody: custody, owed: store?.owedPlans() ?? [],
                                   items: items(client), now: now)
  }

  static func leechesList(_ client: LocalCachingClient, store: CaptureStore?,
                          now: Date = Date()) -> [StackScreens.Entry] {
    StackScreens.leechesList(members: store?.leechMembership() ?? [:], items: items(client),
                             now: now)
  }

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.title = stack == .fallen ? "Fallen" : everyLeech ? "All leeches" : "Leeches"
    navigationItem.largeTitleDisplayMode = .always

    answerButton = ShowAnswersButton(isOn: showAnswers)
    answerButton.onChange = { [unowned self] in
      self.showAnswers = $0
      setSubjectListAnswersShown($0, model: self.model, tableView: self.tableView, animated: true)
    }
    let answerItem = UIBarButtonItem(customView: answerButton)
    if #available(iOS 26.0, *) {
      answerItem.hidesSharedBackground = true
    }
    navigationItem.rightBarButtonItem = answerItem
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    reload()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    cards.layout()
  }

  private func reload() {
    let client = services.localCachingClient!
    let model = MutableTableModel(tableView: tableView)
    func add(_ title: String, _ entries: [StackScreens.Entry], footer: String? = nil) {
      let rows = entries.compactMap { entry -> SubjectListItem? in
        guard let subject = client.getSubject(id: entry.subjectId) else { return nil }
        let item = SubjectListItem(subject: subject,
                                   assignment: client.getAssignment(subjectId: entry.subjectId),
                                   delegate: self)
        item.stackNote = entry
        item.showAnswers = showAnswers
        return item
      }
      guard !rows.isEmpty else { return }
      model.add(section: title, footer: footer)
      model.sections[model.sections.count - 1].headerDetail = "\(rows.count)"
      rows.forEach { model.add($0) }
    }
    switch stack {
    case .fallen:
      let list = Self.fallenList(client, store: CaptureStore.shared)
      add("Ready now", list.ready)
      add("Later", list.later)
    case .leeches where everyLeech:
      add("All leeches", Self.everyLeechList(client),
          footer: "Every item not yet burned whose leech score is 1 or more, worst first.")
    case .leeches:
      add("Leeches", Self.leechesList(client, store: CaptureStore.shared))
    case .reviews:
      break
    }
    if model.sectionCount == 0 {
      model.add(section: nil, footer: stack == .fallen
        ? "Nothing has fallen back to Apprentice." : "No leeches at Guru or above.")
    }
    cards.prepare(model)
    self.model = model
    tableView.reloadData()
  }

  // MARK: - SubjectDelegate

  func didTapSubject(_ subject: TKMSubject) {
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: subject, showHints: false, hideBackButton: false,
             index: 0)
    navigationController?.pushViewController(vc, animated: true)
  }
}

/// FORK-ONLY (D68). Recovery's progress as a segmented ring around an item's stage badge: one
/// segment per session (three), in place of the dots (Dave, 2026-12-20). A session done is green
/// if everything was right first go, amber if a practice pick was wrong, red if the typed recall
/// was (2026-12-21), and plain if how it went isn't known here; one to come is faint.
final class RecoveryRingView: UIView {
  var results = [String]() { didSet { setNeedsLayout() } }
  static let amber = UIColor(red: 0.89, green: 0.62, blue: 0.13, alpha: 1)

  static func color(_ result: String) -> UIColor {
    switch result {
    case CustodyPlans.SessionResult.clean.rawValue: return CaptureUI.green
    case CustodyPlans.SessionResult.practice.rawValue: return amber
    case CustodyPlans.SessionResult.recall.rawValue: return TKMStyle.Color.accent
    default: return TKMStyle.Color.grey33
    }
  }

  var total = LeechRules.Custody.sessions { didSet { setNeedsLayout() } }
  var lineWidth: CGFloat = 2.5 { didSet { setNeedsLayout() } }
  private var segments = [CAShapeLayer]()

  override init(frame: CGRect) {
    super.init(frame: frame)
    isUserInteractionEnabled = false
    backgroundColor = .clear
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func layoutSubviews() {
    super.layoutSubviews()
    segments.forEach { $0.removeFromSuperlayer() }
    segments = []
    let n = max(total, 1)
    let radius = (min(bounds.width, bounds.height) - lineWidth) / 2
    let centre = CGPoint(x: bounds.midX, y: bounds.midY)
    let gap = CGFloat.pi / 10
    let span = 2 * CGFloat.pi / CGFloat(n)
    for i in 0 ..< n {
      // From the top, clockwise.
      let start = -CGFloat.pi / 2 + CGFloat(i) * span + gap / 2
      let path = UIBezierPath(arcCenter: centre, radius: radius, startAngle: start,
                              endAngle: start + span - gap, clockwise: true)
      let layer = CAShapeLayer()
      layer.path = path.cgPath
      layer.fillColor = UIColor.clear.cgColor
      layer.lineWidth = lineWidth
      layer.lineCap = .round
      layer.strokeColor = (i < results.count ? Self.color(results[i])
        : TKMStyle.Color.grey66.withAlphaComponent(0.35)).cgColor
      self.layer.addSublayer(layer)
      segments.append(layer)
    }
  }

  override func traitCollectionDidChange(_ previous: UITraitCollection?) {
    super.traitCollectionDidChange(previous)
    setNeedsLayout()
  }
}

/// FORK-ONLY (2026-12-21). The review summary's Recovery filter, on the block's heading line
/// (Dave): a toggle chip for each of "n ✗" (a mistake this sitting) and "n ✓" (just finished),
/// shown only when it has something. One on at a time; none on is everything.
final class RecoveryFilterChips: UIStackView {
  private var chips = [(StackScreens.RecoveryFilter, UIButton)]()
  private(set) var selected: StackScreens.RecoveryFilter = .all
  var onChange: ((StackScreens.RecoveryFilter) -> Void)?

  init(counts: [(StackScreens.RecoveryFilter, Int)]) {
    super.init(frame: .zero)
    // One control (Dave, 2026-12-21): both chips inside a single outlined capsule.
    spacing = 2
    alignment = .center
    isLayoutMarginsRelativeArrangement = true
    directionalLayoutMargins = NSDirectionalEdgeInsets(top: 2, leading: 2, bottom: 2, trailing: 2)
    backgroundColor = TKMStyle.Color.cellBackground
    layer.borderWidth = 1
    layer.borderColor = TKMStyle.Color.separator.cgColor
    for (filter, count) in counts where filter != .all && count > 0 {
      let button = UIButton(configuration: .filled())
      button.addAction(UIAction { [weak self] _ in self?.tapped(filter) }, for: .touchUpInside)
      button.accessibilityLabel = "\(count) \(filter.title)"
      chips.append((filter, button))
      addArrangedSubview(button)
      style(button, filter: filter, count: count)
    }
  }

  @available(*, unavailable) required init(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  var isEmpty: Bool { chips.isEmpty }

  override func layoutSubviews() {
    super.layoutSubviews()
    layer.cornerRadius = bounds.height / 2
  }

  private func tapped(_ filter: StackScreens.RecoveryFilter) {
    selected = selected == filter ? .all : filter
    for (f, button) in chips {
      let count = Int(button.accessibilityLabel?.split(separator: " ").first ?? "0") ?? 0
      style(button, filter: f, count: count)
    }
    onChange?(selected)
  }

  private func style(_ button: UIButton, filter: StackScreens.RecoveryFilter, count: Int) {
    let on = filter == selected
    var config = UIButton.Configuration.filled()
    config.cornerStyle = .capsule
    config.baseBackgroundColor = on ? TKMStyle.Color.label : .clear
    config.baseForegroundColor = on ? TKMStyle.Color.background : TKMStyle.Color.grey33
    config.contentInsets = NSDirectionalEdgeInsets(top: 6, leading: 11, bottom: 6, trailing: 11)
    config.image = UIImage(systemName: filter == .mistakes ? "xmark" : "checkmark",
                           withConfiguration: UIImage.SymbolConfiguration(pointSize: 10,
                                                                          weight: .bold))
    config.imagePlacement = .trailing
    config.imagePadding = 4
    var title = AttributedString("\(count)")
    title.font = .systemFont(ofSize: 12, weight: .bold)
    config.attributedTitle = title
    button.configuration = config
  }
}
