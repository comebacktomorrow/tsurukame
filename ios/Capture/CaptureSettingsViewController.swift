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

// FORK-ONLY. The settings for attempt capture (CAPTURE.md section 2.7): the switches, the state
// of the log, and the manual share sheet. Later stages add to it here, so that the fork's whole
// settings surface stays in its own files instead of in upstream's screens. It shares upstream's
// settings look (SettingsTableViewController): the large title, paper cards, row fonts.
//
// David, 2026-11-24: choices and detail go one level down, as Offline Audio does. The top level
// keeps the switches you flip and what you glance at; each › row shows where its screen stands.
// The screens one level down are this same controller on another page, so they share its
// actions (the address and token prompts, the certificate, export and share).
class CaptureSettingsViewController: SettingsTableViewController, TKMViewController {
  enum Page {
    case main, afterNearMiss, itemsToPick, mistakesToWalk, sync, server, log, stacks, tests
  }

  private var model: TableModel?
  private let store = CaptureStore.shared
  private let page: Page
  /// For Development › Practice questions, which needs the cached subjects. Set by upstream's
  /// settings screen and handed to the pages below.
  var services: TKMServices?
  /// Starts importing history once the page shows: a new phone that has just connected
  /// (CapturePairing.swift).
  var importsOnAppear = false
  /// History's `network` symbols open the top level at Terrain and labels.
  private var showsTerrain: Bool
  private var terrainSection: Int?

  init(page: Page = .main, atTerrain: Bool = false) {
    self.page = page
    showsTerrain = atTerrain
    super.init(style: .insetGrouped)
    switch page {
    case .main: navigationItem.title = "Capture"
    case .afterNearMiss: navigationItem.title = "After a near miss"
    case .itemsToPick: navigationItem.title = "Items to pick from"
    case .mistakesToWalk: navigationItem.title = "Mistakes to walk"
    case .sync: navigationItem.title = "Sync"
    case .server: navigationItem.title = "Connect to server"
    case .log: navigationItem.title = "Log"
    case .stacks: navigationItem.title = "Review stacks"
    case .tests: navigationItem.title = "Tests"
    }
  }

  /// The Sync page, importing history as soon as it shows.
  static func importPage() -> UIViewController {
    let settings = CaptureSettingsViewController(page: .sync)
    settings.importsOnAppear = true
    return settings
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    // The Offline meaning labels row shows a model's download as it goes.
    NotificationCenter.default.addObserver(self, selector: #selector(modelsChanged),
                                           name: MeaningModels.didChange, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(modelsChanged),
                                           name: MeaningBundle.didChange, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(restoreChanged),
                                           name: CaptureRestore.didChange, object: nil)
    NotificationCenter.default.addObserver(self, selector: #selector(restoreChanged),
                                           name: CaptureCloud.didChange, object: nil)
    rerender()
  }

  override func viewDidAppear(_ animated: Bool) {
    super.viewDidAppear(animated)
    if showsTerrain, let section = terrainSection {
      showsTerrain = false
      tableView.scrollToRow(at: IndexPath(row: 0, section: section), at: .middle,
                            animated: animated)
    }
    if importsOnAppear {
      importsOnAppear = false
      importHistory()
    }
  }

  override func viewWillDisappear(_ animated: Bool) {
    super.viewWillDisappear(animated)
    NotificationCenter.default.removeObserver(self, name: MeaningModels.didChange, object: nil)
    NotificationCenter.default.removeObserver(self, name: MeaningBundle.didChange, object: nil)
    NotificationCenter.default.removeObserver(self, name: CaptureRestore.didChange, object: nil)
    NotificationCenter.default.removeObserver(self, name: CaptureCloud.didChange, object: nil)
  }

  @objc private func restoreChanged() {
    if page == .sync { rerender() }
  }

  @objc private func modelsChanged() {
    if page == .main { rerender() }
  }

  private func rerender() {
    let model = MutableTableModel(tableView: tableView)
    switch page {
    case .main: addMainPage(model)
    case .afterNearMiss: addAfterNearMissPage(model)
    case .itemsToPick: addItemsToPickPage(model)
    case .mistakesToWalk: addMistakesToWalkPage(model)
    case .sync: addSyncPage(model)
    case .server: addServerPage(model)
    case .log: addLogPage(model)
    case .stacks: addStacksPage(model)
    case .tests: addTestsPage(model)
    }
    self.model = model
    styleRows(model)
    model.reloadTable()
  }

  /// A row that opens one of the pages below this one, with where that page stands on the right.
  private func disclosure(_ title: String, _ value: String, _ page: Page) -> BasicModelItem {
    BasicModelItem(style: .value1, title: title, subtitle: value,
                   accessoryType: .disclosureIndicator) { [unowned self] in
      let next = CaptureSettingsViewController(page: page)
      next.services = services
      navigationController?.pushViewController(next, animated: true)
    }
  }

  // MARK: - The top level

  private func addMainPage(_ model: MutableTableModel) {
    // David, 2026-12-23: recording and sync, then the app's own screens in the order they are met,
    // then the data, then development.
    addRecordingSection(model)
    addHomeScreenSection(model)

    model.add(section: "Reviews")
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Prompt on mistakes",
                              subtitle: "A card after a wrong answer: why, or which item. " +
                                "Recording continues either way.",
                              on: CaptureSettings.annotationUIEnabled) { [unowned self] in
        CaptureSettings.setAnnotationUIEnabled($0.isOn, store: store)
      })
    // Opt in, not opt out (David, 2026-11-22); a choice since 2026-11-24.
    model.add(disclosure("After a near miss", CaptureSettings.afterNearMiss.title, .afterNearMiss))
    let tiles = Self.tileChoices.first { $0.count == CaptureSettings.tileLimit }?.title
      ?? "\(CaptureSettings.tileLimit)"
    model.add(disclosure("Items to pick from", tiles, .itemsToPick))

    model.add(disclosure("Review stacks", Self.stacksSummary, .stacks))

    model.add(section: "Review summary")
    model.add(disclosure("Mistakes to walk", CaptureSettings.postReview.title, .mistakesToWalk))
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Session complete picture",
                              subtitle: "Off starts the summary at your scores",
                              on: CaptureSettings.showSessionCompletePicture) {
        CaptureSettings.showSessionCompletePicture = $0.isOn
      })

    model.add(section: "Item history")
    let heights = SwitchModelItem(style: .subtitle, title: "Timeline height by stage",
                                  subtitle: "Columns grow with the stage. Off: all full height.",
                                  on: CaptureSettings.timelineHeightByStage) {
      CaptureSettings.timelineHeightByStage = $0.isOn
    }
    heights.numberOfSubtitleLines = 0
    model.add(heights)

    addTerrainSection(model)
    addDevelopmentSection(model)
  }

  private func addRecordingSection(_ model: MutableTableModel) {
    model.add(section: "Recording",
              footer: "WaniKani never keeps what you typed. This does, on this phone, so a " +
                "mistake can be looked at later.")
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Record answers",
                              subtitle: "Anything answered while this is off is gone for good",
                              on: CaptureSettings.enabled) { [unowned self] in
        recordAnswersSwitchChanged($0)
      })
    guard let store = store else {
      model.add(BasicModelItem(style: .subtitle,
                               title: "Capture is unavailable",
                               subtitle: "The log could not be opened. Reviews are unaffected."))
      return
    }
    // Not greyed out while recording is off: what is waiting still goes, and history can still be
    // imported.
    let place = CaptureSettings.syncPlace
    let stats = store.stats(place == .cloud ? .cloud : .server)
    model.add(disclosure("Sync",
                         CapturePush.syncSummary(place: place, stats: stats,
                                                 importing: CaptureRestore.progress != nil,
                                                 stopped: CaptureCloud.stop(store) != nil &&
                                                   place == .cloud),
                         .sync))
    model.add(disclosure("Log", "\(stats.eventCount) recorded", .log))
  }

  private func addHomeScreenSection(_ model: MutableTableModel) {
    model.add(section: "Home screen")
    let health = SwitchModelItem(style: .subtitle, title: "Upcoming reviews by health",
                                 subtitle: "A bar under the graph flips it between level and " +
                                   "health." + Self.showsFrom(HomeHealth.firstDay),
                                 on: CaptureSettings.homeHealthOn) {
      CaptureSettings.homeHealthOn = $0.isOn
    }
    health.numberOfSubtitleLines = 0
    model.add(health)
  }

  // Stage 6 (CAPTURE.md section 2.8). Off by default: an account given while the label is on
  // screen is anchored by it, and the unanchored ones are what the labels are checked against.
  private func addDevelopmentSection(_ model: MutableTableModel) {
    model.add(section: "Development",
              footer: "Anything you say about a mistake while its label shows is recorded as " +
                "having seen the label, and kept apart.")
    if !TestPlan.hasNoTests { model.add(disclosure("Tests", Self.testsSummary, .tests)) }
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Label every mistake",
                              subtitle: TestPlan.hasNoTests
                                ? "Off leaves one in five unlabelled, to check the labels against"
                                : "Normally one in five is left unlabelled, to check the " +
                                "labels against",
                              on: CaptureSettings.showSystemLabels) { [unowned self] in
        CaptureSettings.setShowSystemLabels($0.isOn, store: store)
      })
    // F2: try any question type on any item.
    if let services = services {
      model.add(BasicModelItem(style: .subtitle, title: "Practice questions",
                               subtitle: "Try any question type on any item",
                               accessoryType: .disclosureIndicator) { [unowned self] in
          navigationController?.pushViewController(PracticeDevelopmentViewController(services:
            services), animated: true)
        })
    }
    // The drawing screen's own log (Draw/): never pushed, so this is the only way out of the phone.
    let drawings = DrawStore.shared?.count ?? 0
    model.add(BasicModelItem(style: .subtitle, title: "Export drawings",
                             subtitle: drawings == 0 ? "None yet"
                               : "\(drawings), kept on this phone only",
                             accessoryType: .none) { [unowned self] in
        if drawings > 0 { didTapExportDrawings() }
      })
  }

  // MARK: - Review stacks (F3)

  static var stacksSummary: String {
    let on = [CaptureSettings.fallenStackOn ? "Fallen" : nil,
              CaptureSettings.leechesOn ? "Leeches" : nil,
              CaptureSettings.recoveryOn ? "Recovery" : nil].compactMap { $0 }
    return on.isEmpty ? "Off" : on.joined(separator: ", ")
  }

  static func batchTitle(_ size: Int) -> String { size > 0 ? "\(size)" : "All" }

  private func addStacksPage(_ model: MutableTableModel) {
    // Why a row is greyed out goes in the footer: greyed out itself, it would be hard to read.
    let boxes = ReviewBoxes.isOn()
    let locks = Self.locked("Fallen", CaptureSettings.fallenLockReason) +
      (boxes ? "" : Self.locked("Leeches", CaptureSettings.leechesLockReason))
    model.add(section: nil,
              footer: locks +
                "A stack only changes where a review is shown; WaniKani's schedule is " +
                "the same. " + (boxes ? "Off, its reviews are in Standard." :
                  "Off, its reviews stay in Reviews: with both off, one queue as before."))
    let fallen = SwitchModelItem(style: .subtitle, title: "Fallen",
                                 subtitle: "Passed items back at Apprentice, and reinforcement " +
                                   "after a first fall",
                                 on: CaptureSettings.fallenStackOn) { [unowned self] in
      CaptureSettings.fallenStackOn = $0.isOn
      rerender()
    }
    fallen.numberOfSubtitleLines = 0
    fallen.isEnabled = CaptureSettings.fallenLockReason == nil
    model.add(fallen)
    if !boxes {
      let leeches = SwitchModelItem(style: .subtitle, title: "Leeches",
                                    subtitle: "Leeches at Guru or above, in their own batch. " +
                                      "Hides Review all leeches.",
                                    on: CaptureSettings.leechesStackOn) { [unowned self] in
        CaptureSettings.leechesStackOn = $0.isOn
        rerender()
      }
      leeches.numberOfSubtitleLines = 0
      leeches.isEnabled = CaptureSettings.leechesLockReason == nil
      model.add(leeches)
    }

    model.add(section: "Reviews card",
              footer: "A box for each stack in the Reviews card, and Start all to serve every due " +
                "review. " + (boxes ? "The Leeches stack is on with it." :
                  "Turns the Leeches stack on." + Self.showsFrom(ReviewBoxes.firstDay)))
    model.add(SwitchModelItem(style: .default, title: "Boxes and Start all", subtitle: nil,
                              on: CaptureSettings.reviewBoxesOn) { [unowned self] in
        CaptureSettings.reviewBoxesOn = $0.isOn
        rerender()
      })

    addRecoverySection(model)

    model.add(section: "Batch",
              footer: "How many of a stack's reviews one opening gives you. Open it again for " +
                "more. Reviews keeps Limit session size from Review Settings. Leech reviews left " +
                "14 review days go back to Reviews.")
    model.add(BasicModelItem(style: .value1, title: "Fallen",
                             subtitle: Self.batchTitle(CaptureSettings.fallenBatchSize),
                             accessoryType: .disclosureIndicator) { [unowned self] in
        chooseBatch("Fallen", [0, 5, 10, 20], CaptureSettings.fallenBatchSize) {
          CaptureSettings.fallenBatchSize = $0
        }
      })
    model.add(BasicModelItem(style: .value1, title: "Leeches",
                             subtitle: Self.batchTitle(CaptureSettings.leechesBatchSize),
                             accessoryType: .disclosureIndicator) { [unowned self] in
        chooseBatch("Leeches", [5, 10, 15, 20, 0], CaptureSettings.leechesBatchSize) {
          CaptureSettings.leechesBatchSize = $0
        }
      })
    model.add(SwitchModelItem(style: .default, title: "Show the Leeches count", subtitle: nil,
                              on: CaptureSettings.showLeechesCount) {
        CaptureSettings.showLeechesCount = $0.isOn
      })
  }

  /// D68: Recovery is a review stack too, served in the main flow or on its own. It is the custody
  /// test's, so an app with no tests doesn't have it.
  private func addRecoverySection(_ model: MutableTableModel) {
    guard !TestPlan.hasNoTests else { return }
    let reason = CaptureSettings.recoveryLockReason
    model.add(section: "Recovery",
              footer: Self.locked("Recovery", reason) + (CaptureSettings.recoveryLocked
                ? "Recovery sessions come first when you start your reviews."
                : "Recovery sessions for items in the custody test, served like reviews. " +
                "In Reviews, they come first when you start your reviews; Own stack gives them " +
                "their own row. Off, nothing is held. Once the test starts, this stays on In " +
                "Reviews until it ends."))
    for placement in CaptureSettings.RecoveryPlacement.allCases {
      let on = CaptureSettings.recoveryPlacement == placement
      if CaptureSettings.recoveryLocked, !on { continue }
      let row = BasicModelItem(style: .default, title: placement.title, subtitle: nil,
                               accessoryType: on ? .checkmark : .none) { [unowned self] in
        CaptureSettings.recoveryPlacement = placement
        rerender()
      }
      row.isEnabled = reason == nil
      model.add(row)
    }
  }

  /// "Fallen: locked until 11 January, for the Round 7 test." on a line of its own, or nothing.
  static func locked(_ name: String, _ reason: String?) -> String {
    reason.map { "\(name): \($0.prefix(1).lowercased())\($0.dropFirst()).\n" } ?? ""
  }

  /// " Shows from 11 January.", while that is still to come.
  static func showsFrom(_ day: String) -> String {
    guard CaptureStore.day(for: Date()) < day else { return "" }
    return day == TestPlan.never ? " Locked: the test plan can't be read."
      : " Shows from \(TestPlan.title(day))."
  }

  private func chooseBatch(_ stack: String, _ sizes: [Int], _ current: Int,
                           set: @escaping (Int) -> Void) {
    let sheet = UIAlertController(title: "\(stack) batch", message: nil,
                                  preferredStyle: .actionSheet)
    for size in sizes {
      sheet.addAction(UIAlertAction(title: Self.batchTitle(size) + (size == current ? " ✓" : ""),
                                    style: .default) { [unowned self] _ in
          set(size)
          rerender()
        })
    }
    sheet.addAction(UIAlertAction(title: "Cancel", style: .cancel))
    if let popover = sheet.popoverPresentationController {
      popover.sourceView = tableView
    }
    present(sheet, animated: true)
  }

  // MARK: - Tests

  static var testsSummary: String {
    guard let entries = testEntries else { return "Plan not readable" }
    let running = entries.filter { $0.status.hasPrefix("Running") }.count
    return running == 0 ? "None running" : "\(running) running"
  }

  private static var testEntries: [TestPlan.Entry]? {
    TestPlan.current?.entries(today: CaptureStore.day(for: Date()),
                              fallenOn: CaptureSettings.fallenStackOn,
                              custodyLocked: CaptureSettings.recoveryLocked)
  }

  /// What is running or due, until when, what it hides and what it locks. Read-only.
  private func addTestsPage(_ model: MutableTableModel) {
    guard let entries = Self.testEntries else {
      model.add(section: nil,
                footer: "The test plan can't be read. Everything a test hides stays " +
                  "hidden, and the stack switches are locked as they are.")
      return
    }
    model.add(section: nil, footer: "What each test needs while it runs. The app keeps to it by " +
      "itself.")
    for entry in entries {
      model.add(section: entry.name, footer: entry.leaveAlone)
      var rows = [(entry.status, entry.about)]
      if !entry.hides.isEmpty { rows.append(("Hides", Self.lines(entry.hides))) }
      if !entry.locks.isEmpty { rows.append(("Locks", Self.lines(entry.locks))) }
      for (title, subtitle) in rows {
        let row = BasicModelItem(style: .subtitle, title: title, subtitle: subtitle,
                                 accessoryType: .none)
        row.numberOfSubtitleLines = 0
        model.add(row)
      }
    }
  }

  static func lines(_ items: [String]) -> String { items.joined(separator: "\n") }

  // MARK: - After a near miss

  private func addAfterNearMissPage(_ model: MutableTableModel) {
    model.add(section: nil, footer: "Kanji always use Name it; Which part applies to words.")
    let subtitles: [CaptureSettings.AfterNearMiss: String] = [
      .nothing: "Near Miss on its own",
      .nameIt: "On a reading: consonant, vowel, voicing, length… before the answer shows, " +
        "and ✓/✗ on what it looks like",
      .whichPart: "On a word of two kanji or more: tap the kanji it was in, or Whole word",
    ]
    for value in CaptureSettings.AfterNearMiss.allCases {
      let row = CheckmarkModelItem(style: .subtitle, title: value.title,
                                   subtitle: subtitles[value],
                                   on: CaptureSettings.afterNearMiss == value) { [unowned self] _ in
        CaptureSettings.afterNearMiss = value
        rerender()
      }
      row.numberOfSubtitleLines = 0
      model.add(row)
    }
  }

  // MARK: - Items to pick from

  static let tileChoices: [(count: Int, title: String)] = [
    (0, "Off"), (4, "Four (one row)"), (8, "Eight"),
  ]

  private func addItemsToPickPage(_ model: MutableTableModel) {
    model.add(section: nil,
              footer: "The items shown on the card after a mistake. Search is always there.")
    for (count, title) in Self.tileChoices {
      model.add(CheckmarkModelItem(style: .default, title: title,
                                   on: CaptureSettings.tileLimit == count) { [unowned self] _ in
          CaptureSettings.tileLimit = count
          rerender()
        })
    }
  }

  // MARK: - Mistakes to walk

  // Post-review flags (2026-11-22, David): which mistakes "Review n" walks after a review.
  // Every mistake stays on the summary with its account either way.
  private func addMistakesToWalkPage(_ model: MutableTableModel) {
    model.add(section: nil,
              footer: "Under the last two, one mistake in five is walked anyway, to check the " +
                "flags.")
    let font = UIFont.preferredFont(forTextStyle: .subheadline)
    func symbols(_ names: [String], _ text: String) -> NSAttributedString {
      let out = NSMutableAttributedString()
      for name in names {
        if let image = UIImage(systemName: name,
                               withConfiguration: UIImage.SymbolConfiguration(font: font))?
          .withTintColor(TKMStyle.Color.grey33, renderingMode: .alwaysOriginal) {
          out.append(NSAttributedString(attachment: NSTextAttachment(image: image)))
          out.append(NSAttributedString(string: " "))
        }
      }
      out.append(NSAttributedString(string: text, attributes: [
        .font: font, .foregroundColor: TKMStyle.Color.grey33,
      ]))
      return out
    }
    let subtitles: [CaptureSettings.PostReview: NSAttributedString] = [
      .all: symbols([], "Walk every mistake"),
      .flagged: symbols(["flag.circle", "exclamationmark.triangle"],
                        "Worth a second look, or no reason given"),
      .warnOnly: symbols(["exclamationmark.triangle"], "Only mistakes with no reason given"),
    ]
    for value in CaptureSettings.PostReview.allCases {
      let row = CheckmarkModelItem(style: .subtitle, title: value.title,
                                   on: CaptureSettings.postReview == value) { [unowned self] _ in
        guard CaptureSettings.postReview != value else {
          rerender()
          return
        }
        CaptureSettings.setPostReview(value, store: store)
        rerender()
      }
      row.attributedSubtitle = subtitles[value]
      model.add(row)
    }
  }

  // MARK: - Log

  private func addLogPage(_ model: MutableTableModel) {
    guard let store = store else {
      model.add(section: nil)
      model.add(BasicModelItem(style: .subtitle,
                               title: "Capture is unavailable",
                               subtitle: "The log could not be opened. Reviews are unaffected."))
      return
    }
    model.add(section: nil,
              footer: "Everything recorded is kept in this app and is part of this device's " +
                "backup. Share everything writes it all to one file.")
    model.add(BasicModelItem(style: .value1, title: "Recorded",
                             subtitle: "\(store.stats().eventCount)"))
    let shareEverything = BasicModelItem(style: .default, title: "Share everything…") {
      [unowned self] in
      didTapShareEverything()
    }
    shareEverything.textColor = TKMStyle.Color.accent
    model.add(shareEverything)
    addOldFilesSection(model)
  }

  /// The daily files this app wrote until 2026-12-23, while there are any. Only ever deleted here,
  /// by hand.
  private func addOldFilesSection(_ model: MutableTableModel) {
    let files = OldExportFiles.all()
    guard !files.isEmpty else { return }
    let size = ByteCountFormatter.string(fromByteCount: OldExportFiles.bytes(files),
                                         countStyle: .file)
    model.add(section: "Old daily files",
              footer: "Copies the app used to write to its Capture folder, one a day. It no " +
                "longer does. They are checked against the log before anything is deleted.")
    model.add(BasicModelItem(style: .value1, title: "Files", subtitle: "\(files.count) · \(size)"))
    let delete = BasicModelItem(style: .default, title: "Delete the old files…") {
      [unowned self] in
      didTapDeleteOldFiles()
    }
    delete.textColor = .systemRed
    model.add(delete)
  }

  private func didTapDeleteOldFiles() {
    guard let store = store else { return }
    let unsent = store.stats().unpushedCount
    let c = UIAlertController(title: "Delete the old daily files?",
                              message: "The log itself stays on this phone." +
                                (CaptureSettings.pushEnabled && unsent > 0
                                  ? " \(unsent) of its events have not reached the server yet." :
                                  ""),
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Delete", style: .destructive) { _ in
      DispatchQueue.global(qos: .userInitiated).async {
        let outcome = OldExportFiles.delete(checking: store)
        DispatchQueue.main.async { [weak self] in
          self?.showMessage(outcome.message)
          self?.rerender()
        }
      }
    })
    present(c, animated: true, completion: nil)
  }

  // MARK: - Sync (sending to the sink, which the screens call the server, or to iCloud)

  /// Whether there is a server to sync with: its address and its token.
  private static var isConnected: Bool {
    CapturePush.baseURL(CaptureSettings.pushAddress) != nil && PushToken.read() != nil
  }

  private func addSyncPage(_ model: MutableTableModel) {
    // What is happening now goes first.
    if let progress = CaptureRestore.progress {
      model.add(section: nil, footer: "Nothing changes until it has all arrived.")
      // iCloud doesn't say how many there are.
      let soFar = CaptureRestore.count.map { "\($0) so far" }
        ?? "\(Int((progress * 100).rounded()))%"
      let row = RingModelItem(style: .subtitle, title: "Importing your history",
                              subtitle: "\(soFar) · keep the app open")
      row.ring = CaptureRestore.count == nil ? progress : nil
      model.add(row)
    }

    let place = CaptureSettings.syncPlace
    addPlaces(model, place)
    if place != .phone { addSending(model, place == .cloud ? .cloud : .server) }
    if Self.isConnected, place != .cloud {
      model.add(section: "Server")
      addServerRows(model)
      addImportSection(model)
    }
    addCloudSection(model, place)
  }

  /// The one choice: where a copy of the log goes.
  private func addPlaces(_ model: MutableTableModel, _ place: CaptureSettings.SyncPlace) {
    model.add(section: "Keep a copy in", footer: Self.placeFooter(place))
    func add(_ title: String, _ subtitle: String?, _ value: CaptureSettings.SyncPlace,
             _ choose: @escaping () -> Void) {
      let row = CheckmarkModelItem(style: .subtitle, title: title, subtitle: subtitle,
                                   on: place == value) { [unowned self] _ in
        rerender() // the tick moves only once the choice is made
        if place != value { choose() }
      }
      row.numberOfSubtitleLines = 0
      model.add(row)
    }
    add("This phone only", nil, .phone) { [unowned self] in choosePhoneOnly(from: place) }
    if Self.isConnected {
      add("My server", CapturePush.baseURL(CaptureSettings.pushAddress)?.host, .server) {
        [unowned self] in chooseServer()
      }
    } else {
      model.add(BasicModelItem(style: .subtitle, title: "My server", subtitle: "Not connected yet",
                               accessoryType: .disclosureIndicator) { [unowned self] in
          navigationController?.pushViewController(CaptureSettingsViewController(page: .server),
                                                   animated: true)
        })
    }
    if CaptureCloud.isInThisBuild {
      add("iCloud", nil, .cloud) { [unowned self] in chooseCloud() }
    }
  }

  static func placeFooter(_ place: CaptureSettings.SyncPlace) -> String {
    switch place {
    case .phone:
      return "Everything works without a copy. One adds a backup, and your history on a new " +
        "phone. A server also adds more labels."
    case .server:
      return "Everything recorded, including what you typed and your notes, goes to your own " +
        "server after each review and when you leave the app. It sends back some labels" +
        (TestPlan.hasNoTests ? " and newer data." : ", newer data and Recovery plans.") +
        " The log stays on this phone either way."
    case .cloud:
      return "Everything recorded, including what you typed and your notes, goes to your own " +
        "iCloud, encrypted, after each review and when you leave the app. It counts towards " +
        "your iCloud storage. The log stays on this phone either way."
    }
  }

  static let carriesOn = "It carries on by itself while the app is open."

  /// How sending to the chosen copy stands.
  private func addSending(_ model: MutableTableModel, _ copy: CaptureStore.Copy) {
    guard let store = store else { return }
    let stats = store.stats(copy)
    let stop = copy == .cloud ? CaptureCloud.stop(store) : nil
    let slowed = copy == .cloud && stop == nil && stats.unpushedCount > 0 &&
      CaptureCloud.slowedUntil != nil
    model.add(section: nil, footer: stop != nil
      ? "Nothing is sent until you choose. A new copy starts with everything on this phone."
      : slowed ? "iCloud has slowed this upload. \(Self.carriesOn)" : nil)
    model.add(BasicModelItem(style: .value1, title: "Not yet sent",
                             subtitle: "\(stats.unpushedCount)"))
    let last: String
    if let error = stats.lastPushError {
      last = (stop == nil ? "Failed: " : "Stopped: ") + error
    } else if let at = stats.lastPushAt {
      last = DateFormatter.localizedString(from: at, dateStyle: .medium, timeStyle: .short)
    } else {
      last = "Never"
    }
    let row = BasicModelItem(style: stats.lastPushError == nil ? .value1 : .subtitle,
                             title: "Last sent", subtitle: last)
    row.numberOfSubtitleLines = 0
    model.add(row)
    let action = stop == nil
      ? BasicModelItem(style: .default, title: "Send now") { [unowned self] in didTapSendNow() }
      : BasicModelItem(style: .default, title: "Start a new copy") { [unowned self] in
        startCloud()
      }
    action.textColor = TKMStyle.Color.accent
    model.add(action)
  }

  /// Offered while this phone has a copy in iCloud, used now or not.
  private func addCloudSection(_ model: MutableTableModel, _ place: CaptureSettings.SyncPlace) {
    guard CaptureCloud.isInThisBuild, let store = store, store.cloudAccount != nil,
          CaptureRestore.progress == nil else { return }
    model.add(section: "iCloud", footer: "Importing adds what your other devices have sent. " +
      "Nothing recorded here is replaced.")
    if place == .cloud, CaptureCloud.stop(store) == nil {
      let get = BasicModelItem(style: .default, title: "Import history…") { [unowned self] in
        didTapImportFromCloud()
      }
      get.textColor = TKMStyle.Color.accent
      model.add(get)
    }
    let delete = BasicModelItem(style: .default, title: "Delete the iCloud copy…") {
      [unowned self] in didTapDeleteCloud()
    }
    delete.textColor = .systemRed
    model.add(delete)
  }

  private func choosePhoneOnly(from place: CaptureSettings.SyncPlace) {
    // Recovery's plans come only from the server.
    let losesRecovery = place == .server && CaptureSettings.recoveryOn
    guard place == .cloud || losesRecovery else {
      CaptureSettings.syncPlace = .phone
      rerender()
      return
    }
    let c = UIAlertController(title: "Stop syncing?",
                              message: losesRecovery
                                ? "Recovery plans come from your server, so they stop too."
                                : "New answers stay on this phone. Your iCloud copy is kept " +
                                "until you choose Delete the iCloud copy.",
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Stop", style: .default) { [weak self] _ in
      CaptureSettings.syncPlace = .phone
      self?.rerender()
    })
    present(c, animated: true, completion: nil)
  }

  private func chooseServer() {
    let host = CapturePush.baseURL(CaptureSettings.pushAddress)?.host ?? "the server"
    let c = UIAlertController(title: "Sync with \(host)?",
                              message: "Everything recorded, including what you typed and your " +
                                "notes, will be sent there after each review." +
                                (CaptureSettings.syncPlace == .cloud
                                  ? " It stops going to iCloud, which keeps its copy." : ""),
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Sync", style: .default) { [weak self] _ in
      CaptureSettings.syncPlace = .server
      self?.sendNow()
    })
    present(c, animated: true, completion: nil)
  }

  private func chooseCloud() {
    let c = UIAlertController(title: "Sync with iCloud?",
                              message: "Everything recorded, including what you typed and your " +
                                "notes, will be sent to your own iCloud after each review." +
                                (CaptureSettings.syncPlace == .server
                                  ? " It stops going to your server, which keeps its copy but no " +
                                  "longer sends back labels" +
                                  (CaptureSettings.recoveryOn ? " or Recovery plans." : ".") : ""),
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Sync", style: .default) { [weak self] _ in
      self?.startCloud()
    })
    present(c, animated: true, completion: nil)
  }

  /// Gets the copy ready, and only then moves the choice to iCloud.
  private func startCloud() {
    guard let store = store, let copy = CaptureCloud.copy else { return }
    Task { @MainActor [weak self] in
      switch await CaptureCloud.start(store: store, with: copy) {
      case let .failed(message): self?.showMessage(message)
      case let .ready(holdsHistory):
        CaptureSettings.syncPlace = .cloud
        if holdsHistory {
          self?.offerImportFromCloud()
        } else {
          self?.sendNow()
        }
      }
      self?.rerender()
    }
  }

  private func offerImportFromCloud() {
    let c = UIAlertController(title: "iCloud already holds history",
                              message: "It came from another device, or from this one before the " +
                                "app was deleted. Import it here first? Nothing recorded on this " +
                                "phone is replaced.",
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Don't import", style: .cancel) { [weak self] _ in
      self?.sendNow()
    })
    c.addAction(UIAlertAction(title: "Import, then sync", style: .default) { [weak self] _ in
      self?.importFromCloud()
    })
    present(c, animated: true, completion: nil)
  }

  private func didTapImportFromCloud() {
    let c = UIAlertController(title: "Import history?",
                              message: "Downloads the history your devices have sent to iCloud. " +
                                "What is already on this phone stays.",
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Import", style: .default) { [weak self] _ in
      self?.importFromCloud()
    })
    present(c, animated: true, completion: nil)
  }

  private func importFromCloud() {
    guard let store = store, let copy = CaptureCloud.copy else { return }
    Task { @MainActor [weak self] in
      let outcome = await CaptureCloud.restore(store: store, from: copy)
      self?.showImported(outcome, from: "iCloud")
      self?.rerender()
      CaptureSession.pushNew(store) {
        DispatchQueue.main.async { self?.rerender() }
      }
    }
  }

  private func didTapDeleteCloud() {
    guard let store = store, let copy = CaptureCloud.copy else { return }
    let c = UIAlertController(title: "Delete the iCloud copy?",
                              message: "This can't be undone, and it removes what your other " +
                                "devices sent there too. The \(store.stats().eventCount) events " +
                                "on this phone stay." +
                                (CaptureSettings.syncPlace == .cloud ? " Syncing stops." : ""),
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Delete", style: .destructive) { _ in
      Task { @MainActor [weak self] in
        let problem = await CaptureCloud.delete(store: store, from: copy)
        if problem == nil, CaptureSettings.syncPlace == .cloud {
          CaptureSettings.syncPlace = .phone
        }
        self?.showMessage(problem ?? "The iCloud copy is deleted.")
        self?.rerender()
      }
    })
    present(c, animated: true, completion: nil)
  }

  private func addServerPage(_ model: MutableTableModel) {
    model.add(section: nil)
    let scan = BasicModelItem(style: .subtitle, title: "Scan its code",
                              subtitle: "On the server's page, choose Add device. Then point the " +
                                "iPhone's camera at the code.", accessoryType: .none)
    scan.numberOfSubtitleLines = 0
    model.add(scan)
    model.add(section: "Or enter it by hand",
              footer: "Once it has an address and a token, go back and choose My server.")
    addServerRows(model)
  }

  private func addServerRows(_ model: MutableTableModel) {
    let address = CaptureSettings.pushAddress
    model.add(BasicModelItem(style: .value1, title: "Address",
                             subtitle: address.isEmpty ? "Not set" : address,
                             accessoryType: .disclosureIndicator) { [unowned self] in
        editAddress()
      })
    model.add(BasicModelItem(style: .value1, title: "Token",
                             subtitle: PushToken.read() == nil ? "Not set" : "Set",
                             accessoryType: .disclosureIndicator) { [unowned self] in
        editToken()
      })
    let pin = CaptureSettings.pushCertificate
    model.add(BasicModelItem(style: .value1, title: "Certificate",
                             subtitle: pin.isEmpty ? "None accepted"
                               : "Accepted " + pin.prefix(11) + "…",
                             accessoryType: pin.isEmpty ? .none : .disclosureIndicator) {
        [unowned self] in
        forgetCertificate()
      })
    let test = BasicModelItem(style: .default, title: "Test connection") { [unowned self] in
      didTapTestConnection()
    }
    test.textColor = TKMStyle.Color.accent
    model.add(test)
  }

  /// CaptureRestore.swift.
  private func addImportSection(_ model: MutableTableModel) {
    guard store != nil, CaptureRestore.progress == nil else { return }
    model.add(section: "History",
              footer: "Adds what your other phones have sent. Nothing recorded here is replaced. " +
                "First choose Allow restore beside this phone on the server's page.")
    let row = BasicModelItem(style: .default, title: "Import history…") { [unowned self] in
      didTapImport()
    }
    row.textColor = TKMStyle.Color.accent
    model.add(row)
  }

  private func didTapImport() {
    let c = UIAlertController(title: "Import history?",
                              message: "Downloads the history your phones have sent. What is " +
                                "already on this phone stays.",
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Import", style: .default) { [weak self] _ in
      self?.importHistory()
    })
    present(c, animated: true, completion: nil)
  }

  private func importHistory() {
    guard let store = store else { return }
    CaptureRestore.run(store: store) { outcome in
      DispatchQueue.main.async { [weak self] in
        self?.showImported(outcome, from: "The server")
        self?.rerender()
      }
    }
  }

  private func showImported(_ outcome: CaptureRestore.Outcome, from copy: String) {
    switch outcome {
    case .busy: showMessage("Already importing.")
    case let .restored(added, total):
      showMessage(total == 0 ? "\(copy) holds no history yet."
        : added == total ? "Imported \(total) events."
        : "Imported \(added) of \(total) events. The rest were already here.")
    case let .failed(message): showMessage(message)
    }
  }

  private func editAddress() {
    let c = UIAlertController(title: "The server's address",
                              message: "For example https://\(CaptureSettings.sinkHost):8787",
                              preferredStyle: .alert)
    c.addTextField { field in
      field.text = CaptureSettings.pushAddress
      field.keyboardType = .URL
      field.autocapitalizationType = .none
      field.autocorrectionType = .no
      field.placeholder = "https://"
    }
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak c] _ in
      let typed = (c?.textFields?.first?.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
      // A different sink has none of this device's events: send it everything.
      if typed != CaptureSettings.pushAddress { self?.store?.resetPushWatermark() }
      CaptureSettings.pushAddress = typed
      // A new address is a new decision: sending stops until it is turned on again, and the
      // certificate accepted for the old one is forgotten.
      CaptureSettings.pushEnabled = false
      CaptureSettings.pushCertificate = ""
      self?.rerender()
    })
    present(c, animated: true, completion: nil)
  }

  private func editToken() {
    let c = UIAlertController(title: "The server's token",
                              message: "From the server's page, under Add a sender. Leave it " +
                                "empty to remove it.",
                              preferredStyle: .alert)
    c.addTextField { field in
      field.isSecureTextEntry = true
      field.autocapitalizationType = .none
      field.autocorrectionType = .no
    }
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Save", style: .default) { [weak self, weak c] _ in
      PushToken.write(c?.textFields?.first?.text ?? "")
      CaptureSettings.pushEnabled = false
      self?.rerender()
    })
    present(c, animated: true, completion: nil)
  }

  private func didTapTestConnection() {
    guard let token = PushToken.read() else {
      showMessage("Set the token first.")
      return
    }
    CapturePush.testConnection(address: CaptureSettings.pushAddress, token: token) { result in
      DispatchQueue.main.async { [weak self] in
        switch result {
        case let .success(server):
          self?.showMessage("Connected. The server holds \(server.events) events.")
        case let .failure(error):
          if let certificate = error.certificate {
            self?.offerCertificate(certificate)
          } else {
            self?.showMessage(error.message)
          }
        }
      }
    }
  }

  // MARK: - Terrain and labels (MeaningBundle.swift, TerrainSlice.swift)

  /// One file: the terrain that the meaning labels and Item history read. And the offline model.
  private func addTerrainSection(_ model: MutableTableModel) {
    terrainSection = model.sectionCount
    model.add(section: "Terrain and labels",
              footer: MeaningBundle.footer(packed: MeaningBundle.source == .packed,
                                           sending: CaptureSettings.pushEnabled))
    // Live while it downloads (David, 2026-11-29), as the models are.
    let progress = MeaningBundle.progress
    let status: String
    if let p = progress {
      status = (["Downloading \(Int((p.fraction * 100).rounded()))%"]
        + [MeaningModelsViewController.remaining(p.eta)].compactMap { $0 })
        .joined(separator: " · ")
    } else {
      status = MeaningBundle.statusLine() +
        (MeaningBundle.isAvailable && !TerrainSlice.isOnPhone ? " · no mix-ups data yet" : "")
    }
    let onPhone = RingModelItem(style: .subtitle, title: "On this phone", subtitle: status)
    onPhone.numberOfSubtitleLines = 0
    onPhone.ring = progress?.fraction
    model.add(onPhone)
    if TerrainSlice.canDownload {
      let get = BasicModelItem(style: .default,
                               title: MeaningBundle.isAvailable ? "Check for newer data"
                                 : "Download it now") { [unowned self] in
        didTapGetMeaningData()
      }
      get.textColor = TKMStyle.Color.accent
      model.add(get)
    }
    model.add(BasicModelItem(style: .value1, title: "Offline meaning labels",
                             subtitle: MeaningModelsViewController.summary(),
                             accessoryType: .disclosureIndicator) { [unowned self] in
        navigationController?.pushViewController(MeaningModelsViewController(), animated: true)
      })
  }

  private func didTapGetMeaningData(again: Bool = false) {
    MeaningBundle.refresh(force: again) { outcome in
      DispatchQueue.main.async { [weak self] in
        switch outcome {
        case .updated: self?.showMessage("Terrain and labels downloaded.")
        case .unchanged: self?.offerDownloadAgain()
        case let .failed(why): self?.showMessage(why)
        }
        self?.rerender()
      }
    }
  }

  /// Up to date: the sink has nothing newer. It can still be fetched whole again (David,
  /// 2026-11-29: there was no way to download it again).
  private func offerDownloadAgain() {
    let c = UIAlertController(title: "Terrain and labels are up to date",
                              message: "The server has nothing newer.", preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "OK", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Download again", style: .default) { [weak self] _ in
      self?.didTapGetMeaningData(again: true)
    })
    present(c, animated: true, completion: nil)
  }

  /// Sends without saying how it went: the rows do.
  private func sendNow() {
    rerender()
    guard let store = store else { return }
    CaptureSession.pushNew(store) {
      DispatchQueue.main.async { [weak self] in self?.rerender() }
    }
  }

  private func didTapSendNow() {
    guard let store = store else { return }
    func say(_ message: String) {
      DispatchQueue.main.async { [weak self] in
        self?.showMessage(message)
        self?.rerender()
      }
    }
    func sent(_ n: Int) -> String { n == 1 ? "Sent 1 event." : "Sent \(n) events." }
    if CaptureSettings.syncPlace == .cloud {
      CaptureCloud.sendIfOn(store: store) { outcome in
        switch outcome {
        case let .sent(n): say(sent(n))
        case .nothingToSend: say("Nothing new to send.")
        case .busy: say("Already sending.")
        case .off: say("Sending is off.")
        case .slowed: say("iCloud has slowed this upload. \(Self.carriesOn)")
        case let .failed(message): say(message)
        }
      }
      return
    }
    CapturePush.pushIfEnabled(store: store) { outcome in
      switch outcome {
      case let .sent(n): say(sent(n))
      case .nothingToSend: say("Nothing new to send.")
      case .busy: say("Already sending.")
      case .off: say("Sending is off.")
      case let .failed(message): say(message)
      }
    }
  }

  /// The sink's certificate is its own, not signed by anyone the phone knows. Accepting it pins
  /// it: from then on only that exact certificate is trusted for sending (`CertificatePin`).
  private func offerCertificate(_ fingerprint: String) {
    // A certificate that differs from the accepted one is what an impostor would present, so it
    // is never offered as though it were the first.
    let changed = !CaptureSettings.pushCertificate.isEmpty
    let c = UIAlertController(title: changed ? "The server's certificate has changed"
      : "Accept the server's certificate?",
      message: (changed
        ? "Nothing was sent. Accept this one only if you made a new " +
        "certificate on the server yourself. It must match the fingerprint " +
        "the server printed when it started:\n\n"
        : "It is the server's own, not signed by a known authority. " +
        "Check it matches the fingerprint the server printed when it " +
        "started:\n\n") + fingerprint,
      preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Accept", style: .default) { [weak self] _ in
      CaptureSettings.pushCertificate = fingerprint
      self?.rerender()
      self?.didTapTestConnection()
    })
    present(c, animated: true, completion: nil)
  }

  private func forgetCertificate() {
    guard !CaptureSettings.pushCertificate.isEmpty else { return }
    let c = UIAlertController(title: "Forget the accepted certificate?",
                              message: CaptureSettings.pushCertificate,
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Cancel", style: .cancel, handler: nil))
    c.addAction(UIAlertAction(title: "Forget", style: .destructive) { [weak self] _ in
      CaptureSettings.pushCertificate = ""
      self?.rerender()
    })
    present(c, animated: true, completion: nil)
  }

  private func showMessage(_ message: String) {
    let c = UIAlertController(title: nil, message: message, preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "OK", style: .default, handler: nil))
    present(c, animated: true, completion: nil)
  }

  // MARK: - Actions

  private func recordAnswersSwitchChanged(_ sender: UISwitch) {
    if sender.isOn {
      CaptureSettings.setEnabled(true, store: store)
      rerender()
      return
    }

    let c = UIAlertController(title: "Stop recording?",
                              message: "Answers you give while this is off are not recoverable. " +
                                "The log will note that recording was off.",
                              preferredStyle: .alert)
    c.addAction(UIAlertAction(title: "Stop recording", style: .destructive) { [weak self] _ in
      CaptureSettings.setEnabled(false, store: self?.store)
      self?.rerender()
    })
    c.addAction(UIAlertAction(title: "Keep recording", style: .cancel) { [weak self] _ in
      self?.rerender()
    })
    present(c, animated: true, completion: nil)
  }

  private func didTapShareEverything() {
    guard let store = store else { return }
    share("capture-all") { _ = try store.writeEverything(to: $0) }
  }

  private func didTapExportDrawings() {
    share("drawings") { try DrawStore.shared?.writeEverything(to: $0) }
  }

  /// Writes a file named for today and opens the share sheet on it.
  private func share(_ prefix: String, write: (URL) throws -> Void) {
    let name = "\(prefix)-\(CaptureStore.day(for: Date())).jsonl"
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(name)
    do {
      try write(url)
    } catch {
      let c = UIAlertController(title: "Could not write the file",
                                message: String(describing: error), preferredStyle: .alert)
      c.addAction(UIAlertAction(title: "OK", style: .default, handler: nil))
      present(c, animated: true, completion: nil)
      return
    }
    let c = UIActivityViewController(activityItems: [url], applicationActivities: nil)
    c.popoverPresentationController?.sourceView = view
    c.popoverPresentationController?.sourceRect = CGRect(x: view.bounds.midX, y: view.bounds.midY,
                                                         width: 0, height: 0)
    present(c, animated: true, completion: nil)
  }
}
