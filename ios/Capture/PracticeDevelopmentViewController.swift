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

// FORK-ONLY. Capture settings › Development › Practice questions (F2): any question type on any
// item, so each can be tried on the device before anything counts. The session has no plan
// (`plan_id` null) and is a practice session like any other: its answers are trials with context
// practice, never sent to WaniKani. Round 7 reads what is answered in normal context only, but
// practising items daily before 11 January would still change it: try each type a few times.
final class PracticeDevelopmentViewController: UITableViewController, UISearchResultsUpdating {
  private let services: TKMServices
  private var index: PracticeIndex?
  private var all = [TKMSubject]()
  private var results = [TKMSubject]()
  private let search = UISearchController(searchResultsController: nil)

  init(services: TKMServices) {
    self.services = services
    super.init(style: .insetGrouped)
    navigationItem.title = "Practice questions"
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    search.searchResultsUpdater = self
    search.obscuresBackgroundDuringPresentation = false
    search.searchBar.placeholder = "Kanji, word, meaning or reading"
    search.searchBar.autocapitalizationType = .none
    navigationItem.searchController = search
    navigationItem.hidesSearchBarWhenScrolling = false
    tableView.register(UITableViewCell.self, forCellReuseIdentifier: "cell")
    load()
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
  }

  /// Every subject decoded and indexed off the main thread: about a second.
  private func load() {
    let cache = services.localCachingClient!
    DispatchQueue.global(qos: .userInitiated).async {
      let index = PracticeIndex.learner(cache, store: CaptureStore.shared)
      let learnt = index.learnt
      let items = index.subjects
        .filter { $0.subjectType == .kanji || $0.subjectType == .vocabulary }
        .sorted { (learnt.contains($0.id) ? 0 : 1, $0.level, $0.id)
          < (learnt.contains($1.id) ? 0 : 1, $1.level, $1.id)
        }
      DispatchQueue.main.async {
        self.index = index
        self.all = items
        self.updateSearchResults(for: self.search)
      }
    }
  }

  func updateSearchResults(for searchController: UISearchController) {
    let query = (searchController.searchBar.text ?? "").trimmingCharacters(in: .whitespaces)
    if query.isEmpty {
      results = []
    } else {
      let kana = AnswerChecker.convertKatakanaToHiragana(query)
      let meaning = PracticeIndex.meaning(query)
      results = Array(all.lazy.filter { s in
        s.japanese.contains(query)
          || s.readings.contains { AnswerChecker.convertKatakanaToHiragana($0.reading) == kana }
          || s.meanings.contains { $0.type != .blacklist
            && PracticeIndex.meaning($0.meaning).hasPrefix(meaning)
          }
      }.prefix(60))
    }
    tableView.reloadData()
  }

  // MARK: - Table

  override func numberOfSections(in _: UITableView) -> Int { 1 }

  override func tableView(_: UITableView, titleForFooterInSection _: Int) -> String? {
    guard index != nil else { return "Loading every item…" }
    return "Pick an item, then a question type. The session ends with typed recall of the " +
      "side the type works, as every session does. Answers are recorded as practice, with no " +
      "plan, and nothing reaches WaniKani. Until 11 January, try each type only a few times."
  }

  override func tableView(_: UITableView, numberOfRowsInSection _: Int) -> Int { results.count }

  override func tableView(_ tableView: UITableView,
                          cellForRowAt indexPath: IndexPath) -> UITableViewCell {
    let cell = tableView.dequeueReusableCell(withIdentifier: "cell", for: indexPath)
    let subject = results[indexPath.row]
    var config = UIListContentConfiguration.subtitleCell()
    config.text = subject.japanese
    config.textProperties.font = .systemFont(ofSize: 22)
    let learnt = index?.learnt.contains(subject.id) ?? false
    // The kind too: 顔 the kanji and 顔 the word look the same.
    let kind = subject.subjectType == .kanji ? "kanji" : "word"
    config.secondaryText = "\(kind) · \(subject.primaryMeaning) · " +
      "\(subject.commaSeparatedPrimaryReadings) · level \(subject.level)" +
      (learnt ? "" : " · not learnt")
    cell.contentConfiguration = config
    cell.accessoryType = .disclosureIndicator
    return cell
  }

  override func tableView(_ tableView: UITableView, didSelectRowAt indexPath: IndexPath) {
    tableView.deselectRow(at: indexPath, animated: true)
    guard let index = index else { return }
    // The keyboard would leave the sheet too little room to show every type.
    view.window?.endEditing(true)
    let subject = results[indexPath.row]
    let available = Set(index.availableTypes(for: subject.id))
    let sheet = UIAlertController(title: subject.japanese, message: "Which question?",
                                  preferredStyle: .actionSheet)
    for side in [TaskType.meaning, .reading]
      where side == .meaning || !subject.readings.isEmpty {
      sheet.addAction(UIAlertAction(title: "Typed recall: \(PracticeRecorder.sideName(side))",
                                    style: .default) { [unowned self] _ in
          start(subject, side: side, type: nil)
        })
    }
    for type in PracticeQuestionType.allCases where type != .typedRecall {
      let ok = available.contains(type)
      let action = UIAlertAction(title: ok ? type.title : "\(type.title) (not for this item)",
                                 style: .default) { [unowned self] _ in
        start(subject, side: type.side ?? .meaning, type: type)
      }
      action.isEnabled = ok
      sheet.addAction(action)
    }
    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = tableView.cellForRow(at: indexPath)
    }
    present(sheet, animated: true)
  }

  private func start(_ subject: TKMSubject, side: TaskType, type: PracticeQuestionType?) {
    guard let index = index else { return }
    let plan = PracticePlan(planId: nil, subjectId: subject.id, failedSides: [side],
                            steps: type.map { [$0] } ?? [])
    let session = PracticeSessionViewController(services: services, index: index, plan: plan,
                                                seed: UInt64.random(in: .min ... .max))
    let nav = UINavigationController(rootViewController: session)
    nav.modalPresentationStyle = .fullScreen
    present(nav, animated: true)
  }
}
