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

/// FORK-ONLY. One item's history (docs/ITEM-HISTORY.md), opened from "View history" on its page:
/// the Stats card with health's split bar, the timeline (step 2), then the mistakes by type and the
/// mix-ups (step 3); the lens comes between them in step 4. Shows only where the Stats card does
/// (`ItemHistory.mayShow`).
final class ItemHistoryViewController: UITableViewController, TKMViewController {
  private let subject: TKMSubject
  private let services: TKMServices
  private var model: TableModel?
  /// The timeline and the mistakes, once worked out off the main thread (`loadTimeline`).
  private var timeline: (layout: ItemTimeline.Layout, recovery: ItemTimeline.Recovery?,
                         glyphs: [Int64: String], mistakes: ItemMistakesPage,
                         lens: ItemLensPage?, left: ItemTimeline.LeftOut)?
  private var loadingTimeline = false

  init(subject: TKMSubject, services: TKMServices) {
    self.subject = subject
    self.services = services
    super.init(style: .insetGrouped)
  }

  @available(*, unavailable) required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// Pushes the page over `page`, the item page it is about.
  static func open(_ subject: TKMSubject, services: TKMServices, from page: UIViewController) {
    page.navigationItem.backButtonTitle = subject.japanese
    page.navigationController?.pushViewController(ItemHistoryViewController(subject: subject,
                                                                            services: services),
                                                  animated: true)
  }

  var canSwipeToGoBack: Bool { true }

  override func viewDidLoad() {
    super.viewDidLoad()
    navigationItem.title = "History"
    navigationItem.largeTitleDisplayMode = .never
    tableView.backgroundColor = TKMStyle.Color.background
    tableView.separatorColor = TKMStyle.Color.separator
    tableView.cellLayoutMarginsFollowReadableWidth = false
    tableView.insetsLayoutMarginsFromSafeArea = false
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    // Back from Capture settings › Terrain and labels with the split's data downloaded: work it out
    // again.
    if let t = timeline, t.mistakes.hasSplit != TerrainSlice.isOnPhone { timeline = nil }
    reload()
  }

  /// The item page's margins, so the cards don't change width between the two pages
  /// (SubjectDetailsView.swift `readableHorizontalMargins`: 16 from each side, and never wider than
  /// 740).
  override func viewWillLayoutSubviews() {
    super.viewWillLayoutSubviews()
    let insets = view.safeAreaInsets
    let centred = floor((view.bounds.width - 740) / 2)
    let left = max(16 + insets.left, centred), right = max(16 + insets.right, centred)
    let isRTL = view.effectiveUserInterfaceLayoutDirection == .rightToLeft
    var margins = tableView.directionalLayoutMargins
    margins.leading = isRTL ? right : left
    margins.trailing = isRTL ? left : right
    if margins != tableView
      .directionalLayoutMargins { tableView.directionalLayoutMargins = margins }
  }

  private func reload() {
    let client = services.localCachingClient!
    let history = ItemHistory(subject: subject,
                              assignment: client.getAssignment(subjectId: subject.id),
                              client: client,
                              browsing: ItemHistory
                                .isBrowsing(under: navigationController?.viewControllers))
    let model = MutableTableModel(tableView: tableView)
    ItemStatsCard.add(history, to: model, withSplitBar: true)
    if history.showsTimeline {
      if let t = timeline {
        let glyphs = t.glyphs
        ItemStatsCard.addTimeline(t.layout, recovery: t.recovery,
                                  me: t.mistakes.glyph, left: t.left,
                                  glyph: { glyphs[$0] ?? "?" }, to: model)
        // Neighbours straight after the timeline, then the mistakes (Dave, 22 Dec).
        if let lens = t.lens {
          ItemStatsCard.addLens(lens, left: t.left, open: { [weak self] in self?.openItem($0) },
                                list: { [weak self] in self?.openKind($0, lens) },
                                terrain: { [weak self] in self?.openTerrain() }, to: model)
        }
        ItemStatsCard.addMistakes(t.mistakes, left: t.left,
                                  open: { [weak self] in self?.openItem($0) },
                                  terrain: { [weak self] in self?.openTerrain() }, to: model)
      } else {
        loadTimeline(client)
      }
    }
    self.model = model
    tableView.reloadData()
  }
}

extension ItemHistoryViewController {
  /// Another item's page, from a mistake or a mix-up: pushed on top, so Back returns here.
  private func openItem(_ id: Int64) {
    guard let other = services.localCachingClient?.getSubject(id: id) else { return }
    let vc = StoryboardScene.SubjectDetails.initialScene.instantiate()
    vc.setup(services: services, subject: other)
    navigationController?.pushViewController(vc, animated: true)
  }

  /// A kind of link's every item, from the lens's button.
  private func openKind(_ kind: String, _ lens: ItemLensPage) {
    navigationController?.pushViewController(ItemLensKindViewController(page: lens, kind: kind,
                                                                        services: services),
                                             animated: true)
  }

  /// Capture settings › Terrain and labels, from the symbol after a section title that lacks its
  /// data.
  private func openTerrain() {
    let settings = CaptureSettingsViewController(atTerrain: true)
    settings.services = services
    navigationController?.pushViewController(settings, animated: true)
  }

  /// Works the timeline out off the main thread (reading every subject for the exact matches takes
  /// about a second), then shows it.
  private func loadTimeline(_ client: LocalCachingClient) {
    guard !loadingTimeline, let store = CaptureStore.shared,
          let assignment = client.getAssignment(subjectId: subject.id) else { return }
    loadingTimeline = true
    let id = subject.id
    let cached = ItemTimeline.freshIndex()
    let cachedSource = WaniKaniLensSource.fresh()
    DispatchQueue.global(qos: .userInitiated).async { [weak self] in
      let all = cached == nil || cachedSource == nil ? client.getAllSubjectsDecodedOffQueue() : []
      let index = cached ?? ItemTimeline.Index(subjects: all,
                                               assignments: client.getAllAssignments(),
                                               timeZone: .current)
      let wanikani = cachedSource ?? WaniKaniLensSource(subjects: all) {
        MeaningBundle.strongestRelations(of: $0)
      }
      // The terrain's own links when the bundle carries them; WaniKani's and the bundle's
      // strongest link otherwise.
      let source: ItemLensSource = MeaningBundle.hasLinkTypes()
        ? BundleLensSource { MeaningBundle.linkTypes(of: $0) ?? [:] } : wanikani
      // The reading split, over the saved bundle's own tables; none without them.
      let data = ReadingSplitData.saved()
      let split = data.map { data in
        { (w: CaptureStore.TimelineWrong) in
          ReadingSplit.label(data, asked: w.subjectId, typed: w.text) {
            index.learntDay[$0] != nil
          }
        }
      }
      // Without what names an item a running test hides: its own page doesn't show it either.
      let (mixups, left) = ItemTimeline.Mixups(wrongs: store.timelineWrongs(),
                                               accounts: store.timelineAccounts(),
                                               forgiven: store.timelineForgiven(), index: index,
                                               split: split)
        .leavingOut(for: id) {
          HealthHold.healthHidden(subject: $0,
                                  assignment: client.getAssignment(subjectId: $0) ??
                                    TKMAssignment(), store: store)
        }
      let layout = ItemTimeline.layout(ItemTimeline.input(subjectId: id, assignment: assignment,
                                                          store: store, mixups: mixups))
      let recovery = ItemTimeline.recovery(subjectId: id, store: store)
      var glyphs = [Int64: String]()
      for c in layout.columns {
        for t in c.mixups.compactMap({ $0.target }) + c.takenBy where glyphs[t] == nil {
          glyphs[t] = client.getSubject(id: t)?.japanese ?? "?"
        }
      }
      // Read once for the page, and only if a mix-up needs them: Mixed up with and the lens say
      // the same of each.
      lazy var neighbours = source.neighbours(of: id)
      lazy var via = LensVia.Source(lookup: { client.getSubject(id: $0) },
                                    kanjiNamed: { wanikani.kanji(named: $0) },
                                    bundle: LensViaBundle())
      let mistakes = client.getSubject(id: id).map { subject in
        ItemMistakesPage.make(subject: subject, mixups: mixups, hasSplit: data != nil,
                              lookup: { client.getSubject(id: $0) },
                              learnt: { index.learntDay[$0] != nil },
                              neighbours: { neighbours }, via: { via })
      }
      let lens = client.getSubject(id: id).map { subject in
        ItemLensPage.make(subject: subject, source: source, mixups: mixups,
                          lookup: { client.getSubject(id: $0) },
                          assignment: { client.getAssignment(subjectId: $0) },
                          via: { via })
      }
      DispatchQueue.main.async {
        if cached == nil { ItemTimeline.keep(index) }
        if cachedSource == nil { WaniKaniLensSource.keep(wanikani) }
        guard let self = self, let mistakes = mistakes else { return }
        self.timeline = (layout, recovery, glyphs, mistakes, lens, left)
        self.loadingTimeline = false
        self.reload()
      }
    }
  }
}

extension ItemHistory {
  /// Whether an item page on top of these screens is reached by browsing: everything under it is a
  /// list, a search or another item. Anything else (a review, its summary, the pair screen, the
  /// account card, a practice session, a lesson, a screen added later) is not, and a page that
  /// can't tell what is under it isn't either.
  static func isBrowsing(under stack: [UIViewController]?) -> Bool {
    guard let stack = stack, !stack.isEmpty else { return false }
    return stack.allSatisfy {
      $0 is MainViewController || $0 is SubjectCatalogueViewController ||
        $0 is SubjectsByLevelViewController || $0 is SubjectsByCategoryViewController ||
        $0 is SubjectsRemainingViewController || $0 is SubjectsExcludedViewController ||
        $0 is StackListViewController || $0 is SubjectDetailsViewController ||
        $0 is ItemHistoryViewController || $0 is ItemLensKindViewController
    }
  }
}
