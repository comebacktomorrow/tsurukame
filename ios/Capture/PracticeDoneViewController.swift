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

/// FORK-ONLY (F4). The end of a practice session, built like the end-of-review summary (Dave,
/// 2026-12-06): its header and two stat cards (`SessionCompleteItem`), then one card per item with
/// what's next for it, and the summary's black button pinned to the bottom. After a recovery
/// session that's done, the next open recovery item has its own card, and the button starts it.
/// No reading or meaning matching here: a practice session's answers are its own.
final class PracticeDoneViewController: UITableViewController, SubjectDelegate {
  private let services: TKMServices
  private let summary: StackScreens.Done
  private let notes: [String]
  private let nextItem: (subjectId: Int64, title: String)?
  private var model: TableModel?
  private var button: UIButton?

  var onClose: (() -> Void)?
  var onNext: (() -> Void)?

  init(services: TKMServices, summary: StackScreens.Done, notes: [String],
       next: (subjectId: Int64, title: String)?) {
    self.services = services
    self.summary = summary
    self.notes = notes
    nextItem = next
    super.init(style: .insetGrouped)
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.hidesBackButton = true
    if nextItem != nil {
      navigationItem.rightBarButtonItem = UIBarButtonItem(systemItem: .close, primaryAction:
        UIAction { [unowned self] _ in onClose?() })
    }
    tableView.backgroundColor = TKMStyle.Color.background
    let client = services.localCachingClient!
    let model = MutableTableModel(tableView: tableView)
    model.addSection()
    model.add(SessionCompleteItem(title: summary.title,
                                  cards: summary.cards.map { ($0.value, $0.caption) }))

    func card(_ entry: StackScreens.Entry) -> SubjectListItem? {
      guard let subject = client.getSubject(id: entry.subjectId) else { return nil }
      let item = SubjectListItem(subject: subject,
                                 assignment: client.getAssignment(subjectId: entry.subjectId),
                                 delegate: self)
      item.stackNote = entry
      item.showAnswers = true
      return item
    }
    if let item = card(summary.item) {
      let footer = ([summary.footer] + notes.map { Optional($0) }).compactMap { $0 }
        .joined(separator: "\n\n")
      model.add(section: "This session", footer: footer.isEmpty ? nil : footer)
      model.add(item)
    }
    if let next = nextItem,
       let item = card(StackScreens.Entry(subjectId: next.subjectId, note: "Recovery now",
                                          now: true)) {
      model.add(section: "Next in recovery")
      model.add(item)
    }
    self.model = model
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.setNavigationBarHidden(false, animated: animated)
    showButton()
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    button?.removeFromSuperview()
    button = nil
  }

  /// The summary's button, pinned to the bottom: the next recovery item, else Complete.
  private func showButton() {
    guard button == nil, let host = navigationController?.view else { return }
    let button = PracticeSessionViewController.bottomButton { [unowned self] in
      if nextItem != nil { onNext?() } else { onClose?() }
    }
    button.configuration?.title = nextItem?.title ?? "Complete"
    host.addSubview(button)
    NSLayoutConstraint.activate([
      button.leadingAnchor.constraint(equalTo: host.leadingAnchor, constant: 16),
      button.trailingAnchor.constraint(equalTo: host.trailingAnchor, constant: -16),
      button.bottomAnchor.constraint(equalTo: host.safeAreaLayoutGuide.bottomAnchor,
                                     constant: -8),
      button.heightAnchor.constraint(equalToConstant: 54),
    ])
    self.button = button
    tableView.contentInset.bottom = 74
  }

  // MARK: - SubjectDelegate

  func didTapSubject(_ subject: TKMSubject) {
    if subject.id == nextItem?.subjectId { return onNext?() ?? () }
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: subject, showHints: false, hideBackButton: false,
             index: 0)
    navigationController?.pushViewController(vc, animated: true)
  }
}
