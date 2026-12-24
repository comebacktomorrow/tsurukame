// Copyright David Sansome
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
import WaniKaniAPI

private let kMaxSummaryWidth: CGFloat = 700.0

class ReviewSummaryViewController: UITableViewController, SubjectDelegate {
  private var services: TKMServices!
  private var model: TableModel!
  // FORK-ONLY (attempt capture, stage 6): the post-review pass (CAPTURE.md section 2.8).
  private var capture: CaptureSession?
  private var postReview: CapturePostReview?
  private var savedTableMargins: (margins: NSDirectionalEdgeInsets, followReadableWidth: Bool)?

  func setup(services: TKMServices, items: [ReviewItem], capture: CaptureSession? = nil) {
    self.services = services
    self.capture = capture

    let currentLevel = services.localCachingClient.getUserInfo()!.level
    var incorrectItemsByLevel = [Int32: [ReviewItem]]()
    var correct = 0
    for item in items {
      if !item.answer.meaningWrong, !item.answer.readingWrong {
        correct += 1
        continue
      }
      incorrectItemsByLevel[item.assignment.level, default: []].append(item)
    }

    let model = MutableTableModel(tableView: tableView)
    // FORK-ONLY (2026-12-21): room under every heading for the Recovery chips, the same for each.
    model.headerExtraBottom = 6

    // Summary section.
    model.addSection()
    // FORK-ONLY (D68): a run of Recovery alone has no WaniKani score.
    if !items.isEmpty {
      model.add(SessionCompleteItem(correct: correct, total: items.count))
    }

    // FORK-ONLY (attempt capture, stage 6): the session's wrong answers take the place of
    // upstream's plain rows in the Missed lists, and the 1-5 goes last.
    var ours = [ReviewedAttemptModelItem]()
    if let capture = capture {
      let postReview = CapturePostReview(capture: capture, services: services, host: self)
      ours = postReview.attemptRows()
      self.postReview = postReview
    }
    let attemptRows = Dictionary(grouping: ours) { $0.subject.id }
    // An answer of ours whose item didn't end up missed (marked correct afterwards) still goes
    // under its level.
    var subjectsByLevel = [Int32: [TKMSubject]]()
    var listed = Set<Int64>()
    for (level, levelItems) in incorrectItemsByLevel {
      for item in levelItems {
        guard let subject = item.subject
          ?? services.localCachingClient.getSubject(id: item.assignment.subjectID) else {
          continue
        }
        subjectsByLevel[level, default: []].append(subject)
        listed.insert(subject.id)
      }
    }
    for row in ours where !listed.contains(row.subject.id) {
      subjectsByLevel[row.subject.level, default: []].append(row.subject)
      listed.insert(row.subject.id)
    }
    let wrongBySubject = Dictionary(items.map { ($0.assignment.subjectID, $0.answer) },
                                    uniquingKeysWith: { first, _ in first })
    var shownRows = [ReviewedAttemptModelItem]()

    // REVIEW-FLOW PROTOTYPE (2026-11-21): with capture rows, one Missed list in the order the
    // answers were given, the level in each row, and a "Label them" pill to start the pass.
    // Missed items capture has no row for follow as upstream's plain rows.
    if !ours.isEmpty, let postReview = postReview {
      // FORK-ONLY (2026-12-21): no empty section after the heading; it left Missed with a wider
      // gap than every other block.
      model.add(section: "Missed · \(listed.count)")
      for row in ours {
        model.add(row)
        shownRows.append(row)
      }
      for level in subjectsByLevel.keys.sorted(by: >) {
        for subject in subjectsByLevel[level]! where attemptRows[subject.id] == nil {
          let answer = wrongBySubject[subject.id]
          model.add(SubjectModelItem(subject: subject, delegate: self, assignment: nil,
                                     readingWrong: answer?.readingWrong ?? false,
                                     meaningWrong: answer?.meaningWrong ?? false))
        }
      }
      subjectsByLevel = [:]
    }

    // Add a section for each level.
    for level in subjectsByLevel.keys.sorted(by: >) {
      let levelSubjects = subjectsByLevel[level]!
      let hasOurs = shownRows.isEmpty
        && levelSubjects.contains { attemptRows[$0.id]?.isEmpty == false }
      let footer = hasOurs ? CapturePostReview.rowsFooter : nil
      if level == currentLevel {
        model.add(section: "Missed · current level (\(level))", footer: footer)
      } else {
        model.add(section: "Missed · level \(level)", footer: footer)
      }

      for subject in levelSubjects {
        if let rows = attemptRows[subject.id], !rows.isEmpty {
          rows.forEach { model.add($0) }
          shownRows += rows
          continue
        }
        let answer = wrongBySubject[subject.id]
        model.add(SubjectModelItem(subject: subject, delegate: self, assignment: nil,
                                   readingWrong: answer?.readingWrong ?? false,
                                   meaningWrong: answer?.meaningWrong ?? false))
      }
    }
    // FORK-ONLY (Dave, 2026-12-21): the Recovery items worked in this sitting, below Missed, in
    // a block of their own; the score above is WaniKani's reviews only, and Missed and
    // its labelling pass stay WaniKani's too.
    let worked = CustodyPlans.sitting
    CustodyPlans.sitting = []
    if !worked.isEmpty {
      let block = StackScreens.recoveryBlock(worked)
      let section = model.add(section: block.header).section
      // On the heading line: "n ✗" and "n ✓" toggle chips; none on is all (Dave, 2026-12-21).
      var rowPaths = [(IndexPath, StackScreens.RecoveryWorked)]()
      let chips = RecoveryFilterChips(counts: StackScreens.recoveryFilters(worked))
      if !chips.isEmpty {
        chips.onChange = { [weak self] filter in
          guard let model = self?.model as? MutableTableModel else { return }
          for (path, w) in rowPaths { model.setIndexPath(path, hidden: !filter.includes(w)) }
        }
        model.sections[section].headerAccessory = chips
      }
      for (entry, w) in zip(block.rows, worked) {
        guard let subject = services.localCachingClient.getSubject(id: entry.subjectId) else {
          continue
        }
        let row = SubjectListItem(subject: subject,
                                  assignment: services.localCachingClient
                                    .getAssignment(subjectId: entry.subjectId),
                                  delegate: self)
        row.stackNote = entry
        row.showAnswers = true
        row.leadingLevel = true
        rowPaths.append((model.add(row), w))
      }
    }

    postReview?.shown(inOrder: shownRows)
    postReview?.addSharpness(to: model)
    self.model = model
  }

  /// Prototype round 6 (David, 2026-11-21): "Review n mistakes" pinned to the bottom of the
  /// screen, out of the list's way and easy to reach.
  private var reviewButton: UIButton?

  private var isWideLayout: Bool {
    #if targetEnvironment(macCatalyst)
      return true
    #else
      return ProcessInfo.processInfo.isiOSAppOnMac ||
        (traitCollection.userInterfaceIdiom != .phone &&
          traitCollection.horizontalSizeClass == .regular)
    #endif
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    tableView.reloadData()
    tableView.layoutIfNeeded()
    tableView.beginUpdates()
    tableView.endUpdates()
    showReviewButton()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    reviewButton?.removeFromSuperview()
    reviewButton = nil
  }

  private func showReviewButton() {
    reviewButton?.removeFromSuperview()
    reviewButton = nil
    guard let postReview = postReview, let host = navigationController?.view else { return }
    let left = postReview.leftToLabel
    let total = postReview.rowCount
    guard postReview.hasRows else { return }
    var config = UIButton.Configuration.filled()
    // Post-review flags: the button walks only the rows the setting picks. Once none are left it
    // is Complete, back to the main screen (David, 2026-11-23).
    let complete = total == 0 || left == 0
    config.title = complete ? "Complete"
      : left == 1 ? "Review 1 mistake" : "Review \(left) mistakes"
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
    button.addAction(UIAction { [weak self, weak postReview] _ in
      if complete { self?.doneClicked() } else { postReview?.startPass() }
    }, for: .touchUpInside)
    host.addSubview(button)
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
      button.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
      button.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor,
                                     constant: -8),
      button.heightAnchor.constraint(equalToConstant: 54),
    ])
    reviewButton = button
    tableView.contentInset.bottom = 74
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    becomeFirstResponder()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    let width = tableView.bounds.width
    guard width > 0 else { return }
    if isWideLayout, width > kMaxSummaryWidth + 40 {
      if savedTableMargins == nil {
        savedTableMargins = (tableView.directionalLayoutMargins,
                             tableView.cellLayoutMarginsFollowReadableWidth)
      }
      let margin = (width - kMaxSummaryWidth) / 2
      if tableView.directionalLayoutMargins.leading != margin ||
        tableView.preservesSuperviewLayoutMargins {
        tableView.cellLayoutMarginsFollowReadableWidth = false
        tableView.preservesSuperviewLayoutMargins = false
        tableView.directionalLayoutMargins = NSDirectionalEdgeInsets(top: 0,
                                                                     leading: margin,
                                                                     bottom: 0,
                                                                     trailing: margin)
      }
    } else if let saved = savedTableMargins {
      tableView.directionalLayoutMargins = saved.margins
      tableView.cellLayoutMarginsFollowReadableWidth = saved.followReadableWidth
      tableView.preservesSuperviewLayoutMargins = true
      savedTableMargins = nil
    }
  }

  @IBAction private func doneClicked() {
    capture?.summaryClosed() // FORK-ONLY: what was said here reaches the export now
    // FORK-ONLY (D68): a Recovery run's summary is the root of the run's own sheet.
    if navigationController?.viewControllers.first === self {
      navigationController?.dismiss(animated: true)
      return
    }
    navigationController?.popToRootViewController(animated: true)
  }

  override var canBecomeFirstResponder: Bool {
    true
  }

  override var keyCommands: [UIKeyCommand]? {
    [
      UIKeyCommand(input: "\r",
                   modifierFlags: [],
                   action: #selector(doneClicked),
                   discoverabilityTitle: "Done"),
      UIKeyCommand(input: "\u{3}",
                   modifierFlags: [],
                   action: #selector(doneClicked)),
      UIKeyCommand(input: UIKeyCommand.inputEscape,
                   modifierFlags: [],
                   action: #selector(doneClicked)),
    ]
  }

  // MARK: - SubjectDelegate

  func didTapSubject(_ subject: TKMSubject) {
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: subject, showHints: false, hideBackButton: false,
             index: 0)
    navigationController?.pushViewController(vc, animated: true)
  }
}
