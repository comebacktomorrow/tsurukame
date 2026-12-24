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

private let kSRSStagesURL = URL(string: "https://knowledge.wanikani.com/wanikani/srs-stages/")!

private func setTableViewCellCount(_ item: BasicModelItem, count: Int,
                                   disabledMessage: String? = nil) -> Bool {
  item.subtitle = count < 0 ? "-" : "\(count)"
  item.isEnabled = count > 0 && (disabledMessage == nil)

  if let message = disabledMessage {
    item.title = "\(item.title!) (\(message))"
  }

  return item.isEnabled
}

private let kWideDashboardBreakpoint: CGFloat = 720
private let kMaxDashboardContentWidth: CGFloat = 820

class MainWaniKaniTabViewController: UITableViewController {
  protocol Delegate: AnyObject {
    func didPullToRefresh()
  }

  var services: TKMServices!
  var model: TableModel!
  weak var delegate: Delegate?

  var selectedSubjectCatalogLevel = -1
  var selectedSrsStageCategory = SRSStageCategory.apprentice

  var hasLessons = false
  var hasReviews = false
  private var isUsingWideHeroLayout = false
  private var defaultHorizontalMargins: (leading: CGFloat, trailing: CGFloat)?

  private var isWideLayout: Bool {
    view.bounds.width >= kWideDashboardBreakpoint
  }

  /// FORK-ONLY (review stacks, F3): the stack the next "startReviews" segue opens.
  private var stackToOpen: LeechRules.Stack? // nil: what Start serves

  func setup(services: TKMServices, delegate: Delegate?) {
    self.services = services
    self.delegate = delegate
  }

  override func viewDidLoad() {
    super.viewDidLoad()
    tableView.cellLayoutMarginsFollowReadableWidth = false

    // Add a refresh control for when the user pulls down.
    let refreshControl = UIRefreshControl()
    refreshControl.tintColor = TKMStyle.Color.label
    refreshControl.backgroundColor = nil
    refreshControl.attributedTitle = NSMutableAttributedString(string: "Pull to refresh...")
    refreshControl.addAction(for: .valueChanged) { [unowned self, unowned refreshControl] in
      refreshControl.endRefreshing()
      self.delegate?.didPullToRefresh()
    }
    tableView.refreshControl = refreshControl
  }

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    // Rebuild before appearing so returning from Lesson Settings updates the hero immediately.
    recreateTableModel()
  }

  override func viewDidLayoutSubviews() {
    super.viewDidLayoutSubviews()
    updateReadableMargins()
    if services != nil, isWideLayout != isUsingWideHeroLayout,
       services.localCachingClient.getUserInfo() != nil {
      recreateTableModel()
    } else if let fits = healthKeyFits, fits != (HomeHealth.Key.gap(in: healthKeyWidth) != nil) {
      recreateTableModel() // FORK-ONLY: the health key now takes one line, or two
    }
  }

  // FORK-ONLY: the room for the graph's health key, and whether it fitted one line when drawn.
  private var healthKeyWidth: CGFloat {
    view.bounds.width - 2 * HomeHealth.Key.inset
  }

  private var healthKeyFits: Bool?

  private func updateReadableMargins() {
    if defaultHorizontalMargins == nil {
      defaultHorizontalMargins = (tableView.directionalLayoutMargins.leading,
                                  tableView.directionalLayoutMargins.trailing)
    }
    let defaults = defaultHorizontalMargins ?? (16, 16)
    let leadingMargin: CGFloat
    let trailingMargin: CGFloat
    if tableView.bounds.width > kMaxDashboardContentWidth + defaults.leading + defaults.trailing {
      let centered = floor((tableView.bounds.width - kMaxDashboardContentWidth) / 2)
      leadingMargin = max(defaults.leading, centered)
      trailingMargin = max(defaults.trailing, centered)
    } else {
      leadingMargin = defaults.leading
      trailingMargin = defaults.trailing
    }
    if abs(tableView.directionalLayoutMargins.leading - leadingMargin) > 0.5 ||
      abs(tableView.directionalLayoutMargins.trailing - trailingMargin) > 0.5 {
      var margins = tableView.directionalLayoutMargins
      margins.leading = leadingMargin
      margins.trailing = trailingMargin
      tableView.directionalLayoutMargins = margins
    }
  }

  func update() {
    recreateTableModel()
  }

  private func recreateTableModel() {
    guard let user = services.localCachingClient.getUserInfo() else { return }
    let useWideHero = isWideLayout
    isUsingWideHeroLayout = useWideHero

    // make sure that the selected subject level is reset each time table is loaded in case things
    // change
    selectedSubjectCatalogLevel = -1
    selectedSrsStageCategory = SRSStageCategory.apprentice

    services.localCachingClient.expireReviewCountsForCustody() // FORK-ONLY (F4)
    let lessons = services.localCachingClient.availableLessonCount
    // FORK-ONLY (F3): with a stack switched on, the hero's reviews are the Reviews stack's. With
    // both off, nil, and everything below is as it always was.
    let stacks = StackQueues.build(services.localCachingClient, store: CaptureStore.shared)
    // FORK-ONLY (D68): Recovery woven into the main flow counts its open sessions there.
    let wovenRecovery = stacks?.recoveryServed(with: .reviews,
                                               placement: CaptureSettings.recoveryPlacement)
      .count ?? 0
    var reviews = (stacks?.due.reviews.count ?? services.localCachingClient.availableReviewCount)
      + wovenRecovery
    // FORK-ONLY: from 1 February, every stack's due reviews, with a box for each (ReviewBoxes.swift).
    var boxes = [ReviewBoxes.Box]()
    if let due = stacks?.due, ReviewBoxes.isOn() {
      boxes = ReviewBoxes.boxes(reviews: due.reviews.count, leeches: due.leeches.count,
                                fallen: due.fallen.count, recovery: wovenRecovery)
      reviews += due.leeches.count + due.fallen.count
    }
    // FORK-ONLY (F3, F4): with Fallen on, D26 falls and custody holds are left out of recent
    // mistakes.
    let heldFalls = CustodyPlans.heldFromRecentMistakes(store: CaptureStore.shared)
    var recentMistakes = services.localCachingClient.getRecentMistakesCount()
    if !heldFalls.isEmpty {
      let listed = Set(services.localCachingClient.getAllRecentMistakeAssignments()
        .map { $0.subjectID })
      recentMistakes = max(0, recentMistakes - listed.intersection(heldFalls).count)
    }
    let recentLessonCount = services.localCachingClient.recentLessonCount
    let leechCount = services.localCachingClient.leechCount
    let upcomingReviews = services.localCachingClient.upcomingReviews
    let reviewComposition = services.localCachingClient.availableSubjects.reviewComposition
    let currentLevelAssignments = services.localCachingClient.getAssignmentsAtUsersCurrentLevel()

    let model = MutableTableModel(tableView: tableView)

    if !user.hasVacationStartedAt {
      model.addSection()
      let apprenticeCount = services.localCachingClient.apprenticeCount
      let limit = Settings.apprenticeLessonsLimit
      let apprenticeLimitReached = apprenticeCount >= limit
        ? HomeHeroItem.ApprenticeLimitReached(count: apprenticeCount, limit: limit) : nil
      let alreadyPassedButApprenticeCount = apprenticeCount - recentLessonCount
      hasLessons = lessons > 0 && apprenticeLimitReached == nil
      hasReviews = reviews > 0

      let now = services.dateProvider.now
      // FORK-ONLY (D67): lessons recommended today; .off unless the Daily review target is set.
      let pacing = LessonPacing.card(client: services.localCachingClient,
                                     store: CaptureStore.shared, unlocked: lessons,
                                     apprentice: apprenticeCount, now: now) { [weak self] in
        self?.update()
      }
      if useWideHero {
        let hero = WideHomeHeroItem(reviewCount: reviews, recoveryCount: wovenRecovery,
                                    lessonCount: lessons,
                                    apprenticeLimitReached: apprenticeLimitReached,
                                    upcomingReviews: upcomingReviews, date: now,
                                    dateProvider: services.dateProvider)
        hero.startReviews = { [unowned self] in self.startReviews() }
        hero.boxes = boxes // FORK-ONLY
        hero.openBox = { [unowned self] in self.openBox($0) }
        hero.startLessons = { [unowned self] in self.startLessons() }
        hero.showLessonPicker = { [unowned self] in self.showLessonPicker() }
        hero.showLessonSettings = { [unowned self] in self.showLessonSettings() }
        hero.pacing = pacing
        model.add(hero)
      } else {
        let hero = HomeHeroItem(reviewCount: reviews, recoveryCount: wovenRecovery,
                                lessonCount: lessons,
                                apprenticeLimitReached: apprenticeLimitReached,
                                upcomingReviews: upcomingReviews, date: now,
                                dateProvider: services.dateProvider)
        hero.startReviews = { [unowned self] in self.startReviews() }
        hero.boxes = boxes // FORK-ONLY
        hero.openBox = { [unowned self] in self.openBox($0) }
        hero.startLessons = { [unowned self] in self.startLessons() }
        hero.showLessonPicker = { [unowned self] in self.showLessonPicker() }
        hero.showLessonSettings = { [unowned self] in self.showLessonSettings() }
        hero.pacing = pacing
        model.add(hero)
      }
      if let stacks = stacks { addStackRows(model: model, stacks: stacks) }

      model.add(section: "Upcoming reviews")
      let upcomingChart = UpcomingReviewsChartItem(reviewComposition: reviewComposition,
                                                   date: now,
                                                   services: services) { [unowned self] in
        self.showTableForecast()
      }
      addHealth(to: upcomingChart) // FORK-ONLY
      model.add(upcomingChart)
      model
        .add(createCurrentLevelReviewTimeItem(services: services,
                                              currentLevelAssignments: currentLevelAssignments))

      // Practice sessions over particular sets of items, each shown only when it has some.
      // FORK-ONLY (F3, D68): leech practice ("Review apprentice leeches", "Review all leeches")
      // is hidden while the Leeches stack or Recovery is on: practice on a test item taints its
      // real review. With Fallen on, "Recent mistakes" is Fallen's timing-aware practice, greyed
      // out with when the next opens when none is ready. Recovery is a review stack, not extra
      // study (Dave, 2026-12-20).
      let fallenOn = CaptureSettings.fallenStackOn
      let leechPracticeHidden = CaptureSettings.recoveryOn
      let showAllLeeches = leechCount > 0 && !CaptureSettings.leechesOn &&
        !leechPracticeHidden
      let showPassedApprentice = alreadyPassedButApprenticeCount > 0 && !fallenOn &&
        !leechPracticeHidden
      if fallenOn || recentLessonCount > 0 || recentMistakes > 0 || showPassedApprentice ||
        showAllLeeches {
        model.add(section: "Extra study")
      }

      if recentLessonCount > 0 {
        let recentLessonsItem = BasicModelItem(style: .value1,
                                               title: "Review recent lessons",
                                               subtitle: "",
                                               accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self.startRecentLessonReviews()
        }
        _ = setTableViewCellCount(recentLessonsItem, count: recentLessonCount)
        model.add(recentLessonsItem)
      }

      if fallenOn {
        addFallenStudyRows(model: model, now: now)
      } else if recentMistakes > 0 {
        let recentMistakesItem = BasicModelItem(style: .value1,
                                                title: "Review recent mistakes",
                                                subtitle: "",
                                                accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self.startRecentMistakeReviews()
        }
        _ = setTableViewCellCount(recentMistakesItem, count: recentMistakes)
        model.add(recentMistakesItem)
      }

      if showPassedApprentice {
        let alreadyPassedApprenticeItem = BasicModelItem(style: .value1,
                                                         title: "Review apprentice leeches",
                                                         subtitle: "",
                                                         accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self.startAlreadyPassedApprenticeReviews()
        }
        _ = setTableViewCellCount(alreadyPassedApprenticeItem,
                                  count: alreadyPassedButApprenticeCount)
        model.add(alreadyPassedApprenticeItem)
      }

      if showAllLeeches {
        let allLeechItem = BasicModelItem(style: .value1,
                                          title: "Review all leeches",
                                          subtitle: "",
                                          accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self.startAllLeechReviews()
        }
        _ = setTableViewCellCount(allLeechItem,
                                  count: leechCount)
        model.add(allLeechItem)
      }
    }

    if Settings.showPreviousLevelGraph, user.currentLevel > 1,
       !services.localCachingClient.hasCompletedPreviousLevel() {
      let previousLevel = Int(user.currentLevel) - 1
      model
        .add(section: "Previous level (\(user.currentLevel - 1))")
      let currentGraphLevelAssignments = services.localCachingClient
        .getAssignments(level: previousLevel)
      model.add(CurrentLevelChartItem(currentLevelAssignments: currentGraphLevelAssignments))
      addShowRemainingAllItems(model: model, level: previousLevel)
      // add header for next section; graph and other items will be added after this if/else block
      model.add(section: "Current level (\(user.currentLevel))")
    } else {
      model.add(section: "Current level")
    }

    model.add(CurrentLevelChartItem(currentLevelAssignments: currentLevelAssignments))

    if !user.hasVacationStartedAt {
      model
        .add(createLevelTimeRemainingItem(services: services,
                                          currentLevelAssignments: currentLevelAssignments))
    }
    addShowRemainingAllItems(model: model, level: Int(user.currentLevel))

    model.add(section: "All levels")
    model.sections[model.sections.count - 1].headerInfoButton = TableModel
      .HeaderInfoButton(accessibilityLabel: "About SRS stages",
                        accessibilityIdentifier: "allLevelsInfoButton") {
        UIApplication.shared.open(kSRSStagesURL)
      }
    var srsCounts = [SRSStageCategory: Int]()
    for category in SRSStageCategory.apprentice ... SRSStageCategory.burned {
      srsCounts[category] = Int(services.localCachingClient.srsCategoryCounts[category.rawValue])
    }
    model.add(SRSBreakdownItem(counts: srsCounts))
    for category in SRSStageCategory.apprentice ... SRSStageCategory.burned {
      let count = services.localCachingClient.srsCategoryCounts[category.rawValue]
      let item = SRSStageCategoryItem(stageCategory: category, count: Int(count),
                                      accessoryType: count > 0 ? .disclosureIndicator : .none)
      if count > 0 {
        item.tapHandler = { [weak self] in
          if let self = self {
            self.selectedSrsStageCategory = category
            self.perform(segue: StoryboardSegue.Main.viewItemsInSrsCategory, sender: self)
          }
        }
      }
      model.add(item)
      if category == SRSStageCategory.burned, count > 0 {
        model.add(BasicModelItem(style: .value1,
                                 title: "Review burned items",
                                 subtitle: "",
                                 accessoryType: .disclosureIndicator) { [unowned self] in
            self.startBurnedItemReviews()
          })
      }
      // FORK-ONLY (D68): every unburned leech, for browsing, beside Burned.
      if category == SRSStageCategory.burned { addLeechesList(model: model) }
    }

    if Settings.allowExcludeItems {
      let excludedCount = services.localCachingClient.excludedCount()
      if excludedCount > 0 {
        let excludedItems = BasicModelItem(style: .value1,
                                           title: "Excluded items",
                                           accessoryType: .disclosureIndicator) { [
          unowned self
        ] in
          self
            .perform(segue: StoryboardSegue.Main.showExcluded,
                     sender: self)
        }

        _ = setTableViewCellCount(excludedItems, count: excludedCount)
        model.add(excludedItems)
      }
    }

    self.model = model
    tableView.reloadData()
  }

  private func addShowRemainingAllItems(model: MutableTableModel, level: Int) {
    model.add(BasicModelItem(style: .default,
                             title: "Show remaining",
                             subtitle: nil,
                             accessoryType: .disclosureIndicator) { [weak self] in
        if let self = self {
          self.selectedSubjectCatalogLevel = level
          self.perform(segue: StoryboardSegue.Main.showRemaining, sender: self)
        }
      })
    model.add(BasicModelItem(style: .default,
                             title: "Show all",
                             subtitle: "",
                             accessoryType: .disclosureIndicator) { [weak self] in
        if let self = self {
          if let splitVC = self.visibleSidebarSplitViewController {
            splitVC.showSubjectCatalogue(level: level)
          } else {
            self.selectedSubjectCatalogLevel = level
            self.perform(segue: StoryboardSegue.Main.showAll, sender: self)
          }
        }
      })
  }

  // MARK: - UIViewController

  override func prepare(for segue: UIStoryboardSegue, sender _: Any?) {
    switch StoryboardSegue.Main(segue) {
    case .startReviews:
      let assignments = services.localCachingClient.getNonExcludedAssignments()
      var items = ReviewItem.readyForReview(assignments: assignments,
                                            localCachingClient: services.localCachingClient)
      if items.count == 0 {
        return
      }

      items = sortReviewItems(items: items, services: services)

      // FORK-ONLY (F3): with a stack switched on, open the one chosen, in its order and batch.
      let chosen = stackToOpen
      stackToOpen = nil
      if let stacks = StackQueues.build(services.localCachingClient, store: CaptureStore.shared,
                                        items: items) {
        let vc = segue.destination as! ReviewContainerViewController
        if chosen == nil, ReviewBoxes.isOn() { // Start all
          let all = ReviewBoxes.startAll(stacks.due, sorted: items)
          if all.items.isEmpty { return }
          vc.setup(services: services, items: all.items, reviewStacks: all.stacks)
          return
        }
        let stack = chosen ?? .reviews
        items = StackQueues.opening(stack, of: stacks.due[stack])
        if items.isEmpty { return }
        vc.setup(services: services, items: items, reviewStack: stack)
        return
      }

      if Settings.reviewItemsLimitEnabled && items.count > Settings.reviewItemsLimit {
        print("Truncating \(items.count) review items to \(Settings.reviewItemsLimit)")
        items = Array(items[0 ..< Int(Settings.reviewItemsLimit)])
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items)

    case .startRecentMistakeReviews:
      let assignments = services.localCachingClient.getAllRecentMistakeAssignments()
      // FORK-ONLY (F3, F4): with Fallen on, D26 falls and custody holds are left out.
      let held = CustodyPlans.heldFromRecentMistakes(store: CaptureStore.shared)
      let items = ReviewItem.readyForRecentMistakesReview(assignments: assignments,
                                                          localCachingClient: services
                                                            .localCachingClient)
        .filter { !held.contains($0.assignment.subjectID) }.shuffled()
      if items.count == 0 {
        return
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items, isPracticeSession: true,
               reviewKind: .recentMistakes)

    case .startRecentLessonReviews:
      let assignments = services.localCachingClient.getAllRecentLessonAssignments()
      let items = ReviewItem.readyForRecentLessonReview(assignments: assignments,
                                                        localCachingClient: services
                                                          .localCachingClient).shuffled()
      if items.count == 0 {
        return
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items, isPracticeSession: true,
               reviewKind: .recentLessons)

    case .startAlreadyPassedApprenticeReviews:
      // load apprentice items, then keep the ones that have been passed.
      let apprenticeItems = services.localCachingClient
        .getAssignmentsInCategory(category: SRSStageCategory.apprentice)
      let items = ReviewItem.readyForAlreadyPassedApprenticeReview(assignments: apprenticeItems,
                                                                   localCachingClient: services
                                                                     .localCachingClient).shuffled()
      if items.count == 0 {
        return
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items, isPracticeSession: true,
               reviewKind: .passedApprentice)

    case .startAllLeechReviews:
      let leechItems = services.localCachingClient.getAllLeeches()
      let items = ReviewItem.readyForLeechReview(assignments: leechItems,
                                                 localCachingClient: services
                                                   .localCachingClient).shuffled()
      if items.count == 0 {
        return
      }

      let vc = segue.destination as! ReviewContainerViewController
      vc.setup(services: services, items: items, isPracticeSession: true,
               reviewKind: .leeches)

    case .startBurnedItemReviews:
      let vc = segue.destination as! BurnedReviewFiltersViewController
      vc.setup(services: services)

    case .startLessons:
      let assignments = services.localCachingClient.getNonExcludedAssignments()
      var items = ReviewItem.readyForLessons(assignments: assignments,
                                             localCachingClient: services.localCachingClient)
        .shuffled()
      if items.count == 0 {
        return
      }

      items = items.sorted(by: { a, b in a.compareForLessons(other: b) })
      if items.count > Settings.lessonBatchSize {
        items = Array(items[0 ..< Int(Settings.lessonBatchSize)])
      }

      let vc = segue.destination as! LessonsViewController
      vc.setup(services: services, items: items)

    case .showLessonPicker:
      let vc = segue.destination as! LessonPickerViewController
      vc.setup(services: services)

    case .showAll:
      let vc = segue.destination as! SubjectCatalogueViewController
      vc.setup(services: services, level: selectedSubjectCatalogLevel)

    case .showRemaining:
      let vc = segue.destination as! SubjectsRemainingViewController
      vc.setup(services: services, level: selectedSubjectCatalogLevel)

    case .showExcluded:
      let vc = segue.destination as! SubjectsExcludedViewController
      vc.setup(services: services, category: selectedSrsStageCategory,
               showAnswers: Settings.subjectCatalogueViewShowAnswers)

    case .tableForecast:
      let vc = segue.destination as! UpcomingReviewsViewController
      vc.setup(services: services)

    case .viewItemsInSrsCategory:
      let vc = segue.destination as! SubjectsByCategoryViewController
      vc.setup(services: services, category: selectedSrsStageCategory,
               showAnswers: Settings.subjectCatalogueViewShowAnswers)

    default:
      break
    }
  }

  // MARK: - Keyboard navigation

  override var keyCommands: [UIKeyCommand]? {
    var ret = [UIKeyCommand]()

    // Press return to keep studying, first lessons then reviews
    if hasLessons, !hasReviews {
      ret.append(UIKeyCommand(input: "\r",
                              modifierFlags: [],
                              action: #selector(startLessons),
                              discoverabilityTitle: "Continue lessons"))
    } else if hasReviews {
      ret.append(UIKeyCommand(input: "\r",
                              modifierFlags: [],
                              action: #selector(startReviews),
                              discoverabilityTitle: "Continue reviews"))
    }

    // Command L to start lessons, if any
    if hasLessons {
      ret.append(UIKeyCommand(input: "l",
                              modifierFlags: [.command],
                              action: #selector(startLessons),
                              discoverabilityTitle: "Start lessons"))
    }

    // Command R to start reviews, if any
    if hasReviews {
      ret.append(UIKeyCommand(input: "r",
                              modifierFlags: [.command],
                              action: #selector(startReviews),
                              discoverabilityTitle: "Start reviews"))
    }

    return ret
  }

  @objc func startReviews() {
    serve(nil)
  }

  /// FORK-ONLY: what the card's Start serves (`stack` nil: from 1 February, every stack), or its
  /// Standard box (`.reviews`): Recovery, then owed practice, then the due reviews.
  private func serve(_ stack: LeechRules.Stack?) {
    stackToOpen = stack
    // FORK-ONLY (D68): with Recovery woven into the main flow, its open sessions come first and
    // the reviews follow straight on. Owed Fallen practice whose window is open goes in between
    // (Dave, 2026-12-21): served from D26's first day, and counted nowhere.
    guard let stacks = StackQueues.build(services.localCachingClient, store: CaptureStore.shared)
    else {
      if services.localCachingClient.availableReviewCount > 0 {
        perform(segue: StoryboardSegue.Main.startReviews, sender: self)
      }
      return
    }
    let woven = stacks.recoveryServed(with: .reviews, placement: CaptureSettings.recoveryPlacement)
    let all = stack == nil && ReviewBoxes.isOn()
    let nothingDue = stacks.due.reviews.isEmpty &&
      (!all || stacks.due.leeches.isEmpty && stacks.due.fallen.isEmpty)
    let openReviews: (() -> Void)? = nothingDue ? nil : { [weak self] in
      self?.stackToOpen = stack
      self?.perform(segue: StoryboardSegue.Main.startReviews, sender: self)
    }
    if woven.isEmpty, stacks.reinforcements.isEmpty {
      openReviews?()
    } else {
      startRun(recovery: woven, owed: stacks.reinforcements, then: openReviews)
    }
  }

  @objc func startLessons() {
    perform(segue: StoryboardSegue.Main.startLessons, sender: self)
  }

  @objc func showLessonPicker() {
    perform(segue: StoryboardSegue.Main.showLessonPicker, sender: self)
  }

  @objc func showLessonSettings() {
    let vc = StoryboardScene.LessonSettings.initialScene.instantiate()
    navigationController?.pushViewController(vc, animated: true)
  }

  private var visibleSidebarSplitViewController: MainSplitViewController? {
    guard let splitVC = splitViewController as? MainSplitViewController,
          !splitVC.isCollapsed,
          splitVC.displayMode == .oneBesideSecondary else {
      return nil
    }
    return splitVC
  }

  @objc func showTableForecast() {
    if let splitVC = visibleSidebarSplitViewController {
      splitVC.selectDestination(.upcomingReviews)
    } else {
      perform(segue: StoryboardSegue.Main.tableForecast, sender: self)
    }
  }

  @objc func startRecentMistakeReviews() {
    perform(segue: StoryboardSegue.Main.startRecentMistakeReviews, sender: self)
  }

  @objc func startRecentLessonReviews() {
    perform(segue: StoryboardSegue.Main.startRecentLessonReviews, sender: self)
  }

  @objc func startAlreadyPassedApprenticeReviews() {
    perform(segue: StoryboardSegue.Main.startAlreadyPassedApprenticeReviews, sender: self)
  }

  @objc func startAllLeechReviews() {
    perform(segue: StoryboardSegue.Main.startAllLeechReviews, sender: self)
  }

  @objc func startBurnedItemReviews() {
    if let splitVC = visibleSidebarSplitViewController {
      splitVC.selectDestination(.burnedReview)
    } else {
      perform(segue: StoryboardSegue.Main.startBurnedItemReviews, sender: self)
    }
  }
}

// MARK: - Adaptive Wide Hero Row

private let kWideHeroCardSpacing: CGFloat = 12
private let kWideHeroCardHeight: CGFloat = 96
private let kWideHeroButtonHeight: CGFloat = 44

private func wideHeroArrowImage(pointSize: CGFloat) -> UIImage? {
  UIImage(systemName: "arrow.right",
          withConfiguration: UIImage.SymbolConfiguration(pointSize: pointSize, weight: .bold))
}

private func wideHeroCaptionText(_ text: String, color: UIColor) -> NSAttributedString {
  NSAttributedString(string: text, attributes: [
    .font: UIFont.systemFont(ofSize: 12, weight: .bold),
    .foregroundColor: color,
    .kern: 2,
  ])
}

// Side-by-side Reviews and Lessons hero cards used on wide (regular / macOS) layouts so the top
// banners aren't stretched full-width and more of the dashboard fits above the fold.
private class WideHomeHeroItem: TableModelItem {
  let reviewCount: Int
  let recoveryCount: Int // FORK-ONLY: as in HomeHeroItem
  var boxes = [ReviewBoxes.Box]() // FORK-ONLY: as in HomeHeroItem
  var openBox: ((LeechRules.Stack) -> Void)?
  let lessonCount: Int
  let apprenticeLimitReached: HomeHeroItem.ApprenticeLimitReached?
  let nextReviewDate: Date?
  let nextReviewCount: Int
  let dateProvider: DateProvider
  var pacing: LessonPacing.Card? // FORK-ONLY (D67): as in HomeHeroItem

  var startReviews: (() -> Void)?
  var startLessons: (() -> Void)?
  var showLessonPicker: (() -> Void)?
  var showLessonSettings: (() -> Void)?

  init(reviewCount: Int, recoveryCount: Int, lessonCount: Int,
       apprenticeLimitReached: HomeHeroItem.ApprenticeLimitReached?,
       upcomingReviews: [Int], date: Date,
       dateProvider: DateProvider = SystemDateProvider()) {
    self.reviewCount = reviewCount
    self.recoveryCount = recoveryCount
    self.lessonCount = lessonCount
    self.apprenticeLimitReached = apprenticeLimitReached
    self.dateProvider = dateProvider

    if let index = upcomingReviews.firstIndex(where: { $0 > 0 }) {
      let startOfHour = dateProvider.calendar.dateInterval(of: .hour, for: date)?.start ?? date
      nextReviewDate = startOfHour.addingTimeInterval(Double(index + 1) * 3600)
      nextReviewCount = upcomingReviews[index]
    } else {
      nextReviewDate = nil
      nextReviewCount = 0
    }
  }

  var cellFactory: TableModelCellFactory {
    .fromDefaultConstructor(cellClass: WideHomeHeroCell.self)
  }
}

private class WideHomeHeroCell: TableModelCell {
  @TypedModelItem var item: WideHomeHeroItem

  private let reviewsCard = WideHomeReviewsCard()
  private let caughtUpCard = WideHomeCaughtUpCard()
  private let lessonsCard = WideHomeLessonsCard()
  private var height: NSLayoutConstraint!

  override init(style: UITableViewCell.CellStyle, reuseIdentifier: String?) {
    super.init(style: style, reuseIdentifier: reuseIdentifier)
    selectionStyle = .none

    reviewsCard.addAction(UIAction { [weak self] _ in self?.item.startReviews?() },
                          for: .touchUpInside)
    lessonsCard.startButton.addAction(UIAction { [weak self] _ in self?.item.startLessons?() },
                                      for: .touchUpInside)
    lessonsCard.pickButton.addAction(UIAction { [weak self] _ in self?.item.showLessonPicker?() },
                                     for: .touchUpInside)

    let stack = UIStackView(arrangedSubviews: [reviewsCard, caughtUpCard, lessonsCard])
    stack.axis = .horizontal
    stack.distribution = .fillEqually
    stack.alignment = .fill
    stack.spacing = kWideHeroCardSpacing
    stack.translatesAutoresizingMaskIntoConstraints = false
    contentView.addSubview(stack)

    height = stack.heightAnchor.constraint(equalToConstant: kWideHeroCardHeight)
    NSLayoutConstraint.activate([
      stack.topAnchor.constraint(equalTo: contentView.topAnchor, constant: 4),
      stack.leadingAnchor.constraint(equalTo: contentView.leadingAnchor),
      stack.trailingAnchor.constraint(equalTo: contentView.trailingAnchor),
      stack.bottomAnchor.constraint(equalTo: contentView.bottomAnchor, constant: -4),
      height,
    ])
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  override func update() {
    backgroundConfiguration = UIBackgroundConfiguration.clear()

    let hasReviews = item.reviewCount > 0
    reviewsCard.isHidden = !hasReviews
    caughtUpCard.isHidden = hasReviews
    reviewsCard.recovery = item.recoveryCount
    reviewsCard.count = item.reviewCount
    showBoxes()
    caughtUpCard.setNextReview(date: item.nextReviewDate,
                               count: item.nextReviewCount,
                               dateProvider: item.dateProvider)

    lessonsCard.count = item.lessonCount
    if let pacing = item.pacing, pacing.headline != .off {
      lessonsCard.setPacing(pacing)
      return
    }
    lessonsCard.clearPacing()
    if let limit = item.apprenticeLimitReached {
      lessonsCard.detail = "paused (\(limit.count)/\(limit.limit) Apprentice)"
    } else {
      lessonsCard.detail = "ready"
    }
    lessonsCard.setEnabled(item.lessonCount > 0 && item.apprenticeLimitReached == nil)
  }

  /// FORK-ONLY: the card's boxes, which make the row taller.
  private func showBoxes() {
    height.constant = kWideHeroCardHeight +
      (item.boxes.isEmpty ? 0 : ReviewBoxesRow.height + ReviewBoxesRow.bottom)
    reviewsCard.boxes.show(item.boxes) { [weak self] in self?.item.openBox?($0) }
    reviewsCard.boxesChanged()
  }
}

private class WideHomeReviewsCard: UIControl, UIPointerInteractionDelegate {
  /// FORK-ONLY: the Recovery sessions in `count`; set before it.
  var recovery = 0

  var count = 0 {
    didSet {
      countLabel.text = StackScreens.countText(reviews: count, recovery: recovery)
      accessibilityLabel = recovery > 0
        ? "Start \(count - recovery) reviews and \(recovery) recovery"
        : "Start \(count) reviews"
    }
  }

  private let waves = WavesView()
  private let captionLabel = UILabel()
  private let countLabel = UILabel()
  private let readyLabel = UILabel()
  private let startPill = UIView()
  private let startLabel = UILabel()
  /// FORK-ONLY: a box per stack under the rest of the card, from 1 February (ReviewBoxes.swift).
  let boxes = ReviewBoxesRow()
  private var topBottom: NSLayoutConstraint!

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = TKMStyle.Color.night
    layer.cornerRadius = 22
    layer.cornerCurve = .continuous
    clipsToBounds = true
    isAccessibilityElement = true
    accessibilityTraits = .button

    waves.isAccessibilityElement = false

    captionLabel.attributedText = wideHeroCaptionText("REVIEWS",
                                                      color: TKMStyle.Color.onNightSecondary)
    countLabel.font = UIFont.systemFont(ofSize: 40, weight: .heavy)
    countLabel.textColor = TKMStyle.Color.onNight
    countLabel.adjustsFontSizeToFitWidth = true
    countLabel.minimumScaleFactor = 0.75
    readyLabel.text = "ready now"
    readyLabel.font = UIFont.systemFont(ofSize: 15)
    readyLabel.textColor = TKMStyle.Color.onNightSecondary
    readyLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let countRow = UIStackView(arrangedSubviews: [countLabel, readyLabel])
    countRow.alignment = .firstBaseline
    countRow.spacing = 8
    let text = UIStackView(arrangedSubviews: [captionLabel, countRow])
    text.axis = .vertical
    text.alignment = .leading

    startPill.backgroundColor = TKMStyle.Color.onNight
    startPill.layer.cornerRadius = 12
    startPill.layer.cornerCurve = .continuous
    startLabel.text = "Start"
    startLabel.font = UIFont.systemFont(ofSize: 16, weight: .bold)
    startLabel.textColor = TKMStyle.Color.night
    let arrow = UIImageView(image: wideHeroArrowImage(pointSize: 14))
    arrow.tintColor = TKMStyle.Color.night
    let pillContent = UIStackView(arrangedSubviews: [startLabel, arrow])
    pillContent.alignment = .center
    pillContent.spacing = 6
    pillContent.translatesAutoresizingMaskIntoConstraints = false
    startPill.addSubview(pillContent)
    startPill.setContentCompressionResistancePriority(.required, for: .horizontal)
    startPill.setContentHuggingPriority(.required, for: .horizontal)

    for view in [waves, text, startPill] {
      view.translatesAutoresizingMaskIntoConstraints = false
      view.isUserInteractionEnabled = false
      addSubview(view)
    }
    // What the card held before the boxes stays in its top part, above them.
    let top = UILayoutGuide()
    addLayoutGuide(top)
    topBottom = top.bottomAnchor.constraint(equalTo: bottomAnchor)
    boxes.pin(to: self)
    NSLayoutConstraint.activate([
      top.topAnchor.constraint(equalTo: topAnchor),
      topBottom,
      waves.leadingAnchor.constraint(equalTo: leadingAnchor),
      waves.trailingAnchor.constraint(equalTo: trailingAnchor),
      waves.bottomAnchor.constraint(equalTo: bottomAnchor),
      waves.heightAnchor.constraint(equalToConstant: 52),
      text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      text.centerYAnchor.constraint(equalTo: top.centerYAnchor),
      text.trailingAnchor.constraint(lessThanOrEqualTo: startPill.leadingAnchor, constant: -12),
      startPill.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -16),
      startPill.centerYAnchor.constraint(equalTo: top.centerYAnchor),
      startPill.heightAnchor.constraint(equalToConstant: kWideHeroButtonHeight),
      pillContent.leadingAnchor.constraint(equalTo: startPill.leadingAnchor, constant: 16),
      pillContent.trailingAnchor.constraint(equalTo: startPill.trailingAnchor, constant: -16),
      pillContent.centerYAnchor.constraint(equalTo: startPill.centerYAnchor),
    ])

    addInteraction(UIPointerInteraction(delegate: self))
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  /// FORK-ONLY: with boxes, the card is a button to start everything and one per box.
  func boxesChanged() {
    let on = !boxes.isHidden
    topBottom.constant = on ? -(ReviewBoxesRow.height + ReviewBoxesRow.bottom) : 0
    startLabel.text = on ? "Start all" : "Start"
    isAccessibilityElement = !on
    startPill.isAccessibilityElement = on
    startPill.accessibilityTraits = .button
    startPill.accessibilityLabel = on ? accessibilityLabel?
      .replacingOccurrences(of: "Start ", with: "Start all, ") : nil
    accessibilityElements = on ? [startPill] + boxes.arrangedSubviews : nil
  }

  override var isHighlighted: Bool {
    didSet {
      UIView.animate(withDuration: 0.15) {
        self.transform = self.isHighlighted ? CGAffineTransform(scaleX: 0.98, y: 0.98) : .identity
      }
    }
  }

  func pointerInteraction(_: UIPointerInteraction,
                          styleFor _: UIPointerRegion) -> UIPointerStyle? {
    UIPointerStyle(effect: .hover(UITargetedPreview(view: self),
                                  preferredTintMode: .overlay,
                                  prefersShadow: false,
                                  prefersScaledContent: false))
  }
}

private class WideHomeCaughtUpCard: UIView {
  private let iconCircle = UIView()
  private let titleLabel = UILabel()
  private let subtitleLabel = UILabel()

  private var formatter: DateFormatter = SystemDateProvider().dateFormatter(template: "ha")

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = TKMStyle.Color.cellBackground
    layer.cornerRadius = 22
    layer.cornerCurve = .continuous
    layer.borderWidth = 1
    isAccessibilityElement = true

    iconCircle.backgroundColor = TKMStyle.Color.night
    iconCircle.layer.cornerRadius = 18
    let icon = UIImageView(image: UIImage(systemName: "checkmark",
                                          withConfiguration: UIImage
                                            .SymbolConfiguration(pointSize: 14, weight: .bold)))
    icon.tintColor = TKMStyle.Color.onNight
    icon.translatesAutoresizingMaskIntoConstraints = false
    iconCircle.addSubview(icon)

    titleLabel.text = "All caught up on reviews"
    titleLabel.font = UIFont.systemFont(ofSize: 15, weight: .bold)
    titleLabel.textColor = TKMStyle.Color.label
    subtitleLabel.font = UIFont.systemFont(ofSize: 13)
    subtitleLabel.textColor = TKMStyle.Color.grey33
    subtitleLabel.adjustsFontSizeToFitWidth = true
    subtitleLabel.minimumScaleFactor = 0.8

    let text = UIStackView(arrangedSubviews: [titleLabel, subtitleLabel])
    text.axis = .vertical
    text.spacing = 2

    for view in [iconCircle, text] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      iconCircle.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 18),
      iconCircle.centerYAnchor.constraint(equalTo: centerYAnchor),
      iconCircle.widthAnchor.constraint(equalToConstant: 36),
      iconCircle.heightAnchor.constraint(equalToConstant: 36),
      icon.centerXAnchor.constraint(equalTo: iconCircle.centerXAnchor),
      icon.centerYAnchor.constraint(equalTo: iconCircle.centerYAnchor),
      text.leadingAnchor.constraint(equalTo: iconCircle.trailingAnchor, constant: 12),
      text.trailingAnchor.constraint(lessThanOrEqualTo: trailingAnchor, constant: -16),
      text.centerYAnchor.constraint(equalTo: centerYAnchor),
    ])
    updateColors()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setNextReview(date: Date?, count: Int, dateProvider: DateProvider) {
    if let date = date {
      formatter = dateProvider.dateFormatter(template: "ha")
      let items = count == 1 ? "1 item" : "\(count) items"
      subtitleLabel.text = "Next review at \(formatter.string(from: date)) (\(items))"
    } else {
      subtitleLabel.text = "No reviews in the next few days"
    }
    accessibilityLabel = "\(titleLabel.text!). \(subtitleLabel.text!)"
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateColors()
  }

  private func updateColors() {
    layer.borderColor = TKMStyle.Color.cardBorder.resolvedColor(with: traitCollection).cgColor
  }
}

private class WideHomeLessonsCard: UIView {
  let pickButton = UIButton(type: .system)
  let startButton = UIButton(type: .system)

  var count = 0 {
    didSet {
      countLabel.text = "\(count)"
      updateAccessibility()
    }
  }

  var detail = "" {
    didSet {
      detailLabel.text = detail
      updateAccessibility()
    }
  }

  private let captionLabel = UILabel()
  private let countLabel = UILabel()
  private let detailLabel = UILabel()
  private weak var textAccessibilityElement: UIView?

  override init(frame: CGRect) {
    super.init(frame: frame)
    backgroundColor = TKMStyle.Color.cellBackground
    layer.cornerRadius = 22
    layer.cornerCurve = .continuous
    layer.borderWidth = 1

    captionLabel.attributedText = wideHeroCaptionText("LESSONS", color: TKMStyle.Color.grey33)
    countLabel.font = UIFont.systemFont(ofSize: 40, weight: .heavy)
    countLabel.textColor = TKMStyle.Color.label
    countLabel.adjustsFontSizeToFitWidth = true
    countLabel.minimumScaleFactor = 0.75
    detailLabel.font = UIFont.systemFont(ofSize: 15)
    detailLabel.textColor = TKMStyle.Color.grey33
    detailLabel.adjustsFontSizeToFitWidth = true
    detailLabel.minimumScaleFactor = 0.7
    detailLabel.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)

    let countRow = UIStackView(arrangedSubviews: [countLabel, detailLabel])
    countRow.alignment = .firstBaseline
    countRow.spacing = 8
    let text = UIStackView(arrangedSubviews: [captionLabel, countRow])
    text.axis = .vertical
    text.alignment = .leading
    text.isAccessibilityElement = true
    textAccessibilityElement = text

    var pickConfig = UIButton.Configuration.filled()
    pickConfig.baseBackgroundColor = TKMStyle.Color.background
    pickConfig.baseForegroundColor = TKMStyle.Color.label
    pickConfig.cornerStyle = .fixed
    pickConfig.background.cornerRadius = 12
    pickConfig.background.strokeWidth = 1
    pickConfig.background.strokeColor = TKMStyle.Color.grey80
    pickConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 12, bottom: 0,
                                                       trailing: 12)
    pickConfig.image = UIImage(systemName: "list.bullet",
                               withConfiguration: UIImage.SymbolConfiguration(pointSize: 13,
                                                                              weight: .semibold))
    pickConfig.imagePadding = 6
    pickConfig.attributedTitle = AttributedString("Pick", attributes: AttributeContainer([
      .font: UIFont.systemFont(ofSize: 15, weight: .bold),
    ]))
    pickButton.configuration = pickConfig
    pickButton.accessibilityLabel = "Lesson picker"
    pickButton.accessibilityHint = "Choose exactly what to learn next"
    pickButton.isPointerInteractionEnabled = true

    var startConfig = UIButton.Configuration.filled()
    startConfig.baseBackgroundColor = TKMStyle.Color.night
    startConfig.baseForegroundColor = TKMStyle.Color.onNight
    startConfig.cornerStyle = .fixed
    startConfig.background.cornerRadius = 12
    startConfig.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 14, bottom: 0,
                                                        trailing: 14)
    startConfig.image = wideHeroArrowImage(pointSize: 14)
    startConfig.imagePlacement = .trailing
    startConfig.imagePadding = 6
    startConfig.attributedTitle = AttributedString("Start", attributes: AttributeContainer([
      .font: UIFont.systemFont(ofSize: 16, weight: .bold),
    ]))
    startButton.configuration = startConfig
    startButton.accessibilityLabel = "Start lessons"
    startButton.isPointerInteractionEnabled = true

    for button in [pickButton, startButton] {
      button.setContentCompressionResistancePriority(.required, for: .horizontal)
      button.setContentHuggingPriority(.required, for: .horizontal)
    }

    let buttons = UIStackView(arrangedSubviews: [pickButton, startButton])
    buttons.spacing = 8

    for view in [text, buttons] {
      view.translatesAutoresizingMaskIntoConstraints = false
      addSubview(view)
    }
    NSLayoutConstraint.activate([
      text.leadingAnchor.constraint(equalTo: leadingAnchor, constant: 20),
      text.centerYAnchor.constraint(equalTo: centerYAnchor),
      text.trailingAnchor.constraint(lessThanOrEqualTo: buttons.leadingAnchor, constant: -8),
      buttons.trailingAnchor.constraint(equalTo: trailingAnchor, constant: -14),
      buttons.centerYAnchor.constraint(equalTo: centerYAnchor),
      pickButton.heightAnchor.constraint(equalToConstant: kWideHeroButtonHeight),
      startButton.heightAnchor.constraint(equalToConstant: kWideHeroButtonHeight),
    ])
    updateColors()
  }

  @available(*, unavailable)
  required init?(coder _: NSCoder) {
    fatalError("init(coder:) has not been implemented")
  }

  func setEnabled(_ enabled: Bool) {
    pickButton.isEnabled = enabled
    startButton.isEnabled = enabled
  }

  // FORK-ONLY (D67): the pacing headline, as on the phone's card.
  private var pacingLabel: String?
  private lazy var prominentStart = startButton.configuration

  func clearPacing() {
    pacingLabel = nil
    captionLabel.attributedText = wideHeroCaptionText("LESSONS", color: TKMStyle.Color.grey33)
    startButton.configuration = prominentStart
    countLabel.textColor = TKMStyle.Color.label
    detailLabel.isHidden = false
    startButton.isHidden = false
    pickButton.isHidden = false
  }

  func setPacing(_ card: LessonPacing.Card) {
    _ = prominentStart
    pacingLabel = card.accessibilityLabel
    captionLabel.attributedText = wideHeroCaptionText(card.caption, color: TKMStyle.Color.grey33)
    countLabel.text = card.big
    countLabel.textColor = card.showsButtons ? TKMStyle.Color.label : TKMStyle.Color.grey33
    detailLabel.text = card.detail
    detailLabel.isHidden = card.detail == nil
    pickButton.isHidden = !card.showsButtons
    startButton.isHidden = !card.showsButtons
    var config = prominentStart
    if !card.startProminent {
      config?.baseBackgroundColor = TKMStyle.Color.background
      config?.baseForegroundColor = TKMStyle.Color.label
      config?.background.strokeWidth = 1
      config?.background.strokeColor = TKMStyle.Color.grey80
    }
    startButton.configuration = config
    setEnabled(card.buttonsEnabled)
    updateAccessibility()
  }

  override func traitCollectionDidChange(_ previousTraitCollection: UITraitCollection?) {
    super.traitCollectionDidChange(previousTraitCollection)
    updateColors()
  }

  private func updateColors() {
    layer.borderColor = TKMStyle.Color.cardBorder.resolvedColor(with: traitCollection).cgColor
  }

  private func updateAccessibility() {
    textAccessibilityElement?.accessibilityLabel = pacingLabel ?? "Lessons: \(count), \(detail)"
  }
}

// MARK: - FORK-ONLY: the upcoming graph by health (HomeHealth.swift)

private extension MainWaniKaniTabViewController {
  /// The graph's health view and the bar that flips to it, from 11 January 2027. The grades are
  /// worked out again behind every draw, and the screen is drawn once more only if they changed.
  func addHealth(to chart: UpcomingReviewsChartItem) {
    guard HomeHealth.isOn() else { return }
    chart.health = HomeHealth.state(chart.reviewComposition)
    chart.graph = CaptureSettings.homeGraph
    chart.keyWidth = healthKeyWidth
    healthKeyFits = HomeHealth.Key.gap(in: healthKeyWidth) != nil
    chart.flip = { [weak self] in
      CaptureSettings.homeGraph = CaptureSettings.homeGraph == .health ? .level : .health
      self?.update()
    }
    HomeHealth.refresh(chart.reviewComposition, client: services.localCachingClient,
                       store: CaptureStore.shared) { [weak self] in self?.update() }
  }
}

// MARK: - FORK-ONLY: the review stacks (F3)

private extension MainWaniKaniTabViewController {
  /// Under the hero, one row per stack switched on: Fallen and Leeches. With Reviews above them,
  /// the main screen has at most three stacks. Fallen's number is its due reviews; a tap opens any
  /// owed practice first (`fallenOpening`), which no count mentions (Dave, 2026-12-21).
  func addStackRows(model: MutableTableModel, stacks: StackQueues) {
    let recoveryOwn = CaptureSettings.recoveryPlacement == .own
    // The boxes in the card take the place of the rows for Fallen and Leeches.
    let boxes = ReviewBoxes.isOn()
    let fallenOn = CaptureSettings.fallenStackOn && !boxes
    let leechesOn = CaptureSettings.leechesOn && !boxes
    guard fallenOn || leechesOn || recoveryOwn else { return }
    model.add(section: "Review stacks")
    if recoveryOwn {
      let recovery = BasicModelItem(style: .value1, title: "Recovery", subtitle: "",
                                    accessoryType: .disclosureIndicator) { [unowned self] in
        self.startRecoveryStack()
      }
      _ = setTableViewCellCount(recovery, count: stacks.custody.count)
      model.add(recovery)
    }
    if fallenOn {
      let fallen = BasicModelItem(style: .value1, title: "Fallen", subtitle: "",
                                  accessoryType: .disclosureIndicator) { [unowned self] in
        self.openFallen()
      }
      _ = setTableViewCellCount(fallen, count: stacks.due.fallen.count)
      model.add(fallen)
    }
    if leechesOn {
      let leeches = BasicModelItem(style: .value1, title: "Leeches", subtitle: "",
                                   accessoryType: .disclosureIndicator) { [unowned self] in
        self.startStack(.leeches)
      }
      _ = setTableViewCellCount(leeches, count: stacks.due.leeches.count)
      if !CaptureSettings.showLeechesCount { leeches.subtitle = "" }
      model.add(leeches)
    }
  }

  /// The All leeches list under All levels, just above Burned (D68, named in D70): every unburned
  /// item whose leech
  /// score is 1 or more, whatever the stack switches say. Shown whenever there is one.
  func addLeechesList(model: MutableTableModel) {
    let count = StackListViewController.everyLeechList(services.localCachingClient).count
    guard count > 0 else { return }
    let item = BasicModelItem(style: .value1, title: "All leeches", subtitle: "",
                              accessoryType: .disclosureIndicator) { [unowned self] in
      let vc = StackListViewController(style: .insetGrouped)
      vc.setup(services: self.services, stack: .leeches, everyLeech: true)
      self.navigationController?.pushViewController(vc, animated: true)
    }
    _ = setTableViewCellCount(item, count: count)
    model.add(item)
  }

  /// Extra study with Fallen on: "Recent mistakes" starts the reinforcement open now (soonest
  /// closing first). With nothing ready it is greyed out, with when the next opens.
  func addFallenStudyRows(model: MutableTableModel, now: Date) {
    guard let store = CaptureStore.shared else { return }
    let rows: [(String, StackScreens.StudyRow, () -> Void)] = [
      ("Recent mistakes", StackScreens.practiceRow(store.owedPlans(), now: now), {
        [unowned self] in
        guard let plan = Reinforcement.offered(store: store)
          .min(by: { $0.closesAt < $1.closesAt }) else { return self.update() }
        self.startReinforcement(planId: plan.planId)
      }),
    ]
    for (title, row, start) in rows {
      // Nothing ready: greyed out, no chevron, and a tap does nothing.
      let item = BasicModelItem(style: .value1, title: title, subtitle: row.detail(now: now),
                                accessoryType: row.ready > 0 ? .disclosureIndicator : .none,
                                tapHandler: start)
      item.isEnabled = row.ready > 0
      model.add(item)
    }
  }

  /// A tap on Fallen, read against the queue as it is now: reinforcement first, then the reviews.
  func openFallen() {
    switch StackQueues.build(services.localCachingClient, store: CaptureStore.shared)?
      .fallenOpening {
    case let .practice(planId)?: startReinforcement(planId: planId)
    case .reviews?: startStack(.fallen)
    default: update()
    }
  }

  /// A tap on a box in the Reviews card: that stack alone. Fallen's owed practice comes before its
  /// reviews, in one run.
  func openBox(_ stack: LeechRules.Stack) {
    switch stack {
    case .reviews: serve(.reviews)
    case .leeches: startStack(.leeches)
    case .fallen:
      guard let stacks = StackQueues.build(services.localCachingClient, store: CaptureStore.shared)
      else { return update() }
      if stacks.reinforcements.isEmpty { return startStack(.fallen) }
      startRun(recovery: [], owed: stacks.reinforcements,
               then: stacks.due.fallen.isEmpty ? nil : { [weak self] in self?.startStack(.fallen) })
    }
  }

  func startStack(_ stack: LeechRules.Stack) {
    stackToOpen = stack
    perform(segue: StoryboardSegue.Main.startReviews, sender: self)
  }

  /// An offered reinforcement: typed recall of the failed sides, through F2's runner, its
  /// plan-outcome written when the session closes.
  func startReinforcement(planId: String) {
    guard let store = CaptureStore.shared,
          let plan = Reinforcement.offered(store: store).first(where: { $0.planId == planId }),
          let subject = services.localCachingClient.getSubject(id: plan.subjectId) else {
      update()
      return
    }
    let session = reinforcementSession(plan, subject: subject, store: store)
    let nav = UINavigationController(rootViewController: session)
    nav.modalPresentationStyle = .fullScreen
    present(nav, animated: true)
  }

  func reinforcementSession(_ plan: CaptureStore.Plan, subject: TKMSubject,
                            store: CaptureStore) -> PracticeSessionViewController {
    let practice = PracticePlan(planId: plan.planId, subjectId: plan.subjectId,
                                failedSides: plan.axes
                                  .map { $0 == "reading" ? .reading : .meaning },
                                steps: [])
    let session = PracticeSessionViewController(services: services,
                                                index: PracticeIndex(subjects: [subject],
                                                                     learnt: []),
                                                plan: practice,
                                                seed: UInt64.random(in: .min ... .max))
    session.navigationItem.title = "Recent mistakes · practice"
    session.onEnd = { [weak self] outcome, sessionId, answered in
      Reinforcement.sessionEnded(plan, outcome: outcome, sessionId: sessionId,
                                 answered: answered, store: store)
      self?.update()
    }
    return session
  }

  /// The Recovery row (Recovery as its own stack): every session open now, one after another,
  /// then home.
  func startRecoveryStack() {
    guard let store = CaptureStore.shared else { return update() }
    let open = CustodyPlans.openSessions(CustodyPlans.states(store: store))
    guard !open.isEmpty else { return update() }
    startRun(recovery: open, owed: [], then: nil)
  }

  /// The practice served like reviews (D68), one item after another on the review screen, the bar
  /// showing the whole run, then `then` (the reviews) or home. First Recovery's open sessions
  /// (F4), each the v1 family rule's chosen step, then typed recall of the failed sides; a session
  /// done is kept and sent as a plan-outcome, and the plans are fetched again once it has been
  /// pushed. Then `owed`, D26's reinforcement (typed recall only), soonest-closing first, one
  /// whose window has closed by its turn passed over. Closing a session ends the run; a session
  /// not finished counts nothing. Recovery's practice index decodes every subject, so it is built
  /// off the main thread.
  func startRun(recovery states: [CustodyPlans.State], owed: [CaptureStore.Plan],
                then: (() -> Void)?) {
    guard let store = CaptureStore.shared, !(states.isEmpty && owed.isEmpty) else {
      return update()
    }
    let services = self.services!
    let cache = services.localCachingClient!
    DispatchQueue.global(qos: .userInitiated).async {
      let index = states.isEmpty ? nil : PracticeIndex.learner(cache, store: store)
      let runs = states.compactMap { state -> (CustodyPlans.State, PracticePlan)? in
        guard let index = index else { return nil }
        let plan = CustodyPlans.practicePlan(state, index: index)
        return index.subject(plan.subjectId) == nil ? nil : (state, plan)
      }
      let extra = owed.compactMap { plan in
        cache.getSubject(id: plan.subjectId).map { (plan, $0) }
      }
      DispatchQueue.main.async { [weak self] in
        guard let self = self else { return }
        guard !(runs.isEmpty && extra.isEmpty) else {
          // Nothing here can be shown: straight to the reviews.
          return then.map { $0() } ?? self.update()
        }
        if !runs.isEmpty { CustodyPlans.sitting = [] }
        let total = runs.reduce(0) { $0 + $1.1.steps.count + $1.1.failedSides.count }
          + extra.reduce(0) { $0 + $1.0.axes.count }
        var before = 0
        var sessions = [(vc: PracticeSessionViewController, offered: () -> Bool)]()
        for (state, plan) in runs {
          let session = PracticeSessionViewController(services: services, index: index!,
                                                      plan: plan,
                                                      seed: UInt64.random(in: .min ... .max))
          session.navigationItem.title = "Recovery"
          session.runProgress = (before, total)
          before += plan.steps.count + plan.failedSides.count
          var wrote = false
          session.onEnd = { [weak self] outcome, sessionId, _ in
            wrote = CustodyPlans.sessionEnded(state, outcome: outcome, sessionId: sessionId,
                                              store: store) != nil
            if outcome.done {
              let result = CustodyPlans.SessionResult(outcome).rawValue
              CustodyPlans.sitting.append(StackScreens.RecoveryWorked(subjectId: state.subjectId,
                                                                      results: state.results +
                                                                        [result]))
            }
            self?.update()
          }
          session.afterPush = {
            if wrote { CustodyPlans.refresh(force: true) }
          }
          sessions.append((session, { true }))
        }
        for (plan, subject) in extra {
          let session = self.reinforcementSession(plan, subject: subject, store: store)
          session.runProgress = (before, total)
          session.typedIsPractice = true
          before += plan.axes.count
          sessions.append((session, {
            Reinforcement.offered(store: store).contains { $0.planId == plan.planId }
          }))
        }
        for (i, session) in sessions.enumerated() {
          session.vc.onDone = { [weak self] done in
            if let next = sessions[(i + 1)...].first(where: { $0.offered() }) {
              done.navigationController?.setViewControllers([next.vc], animated: true)
            } else if let then = then {
              // The reviews open underneath, then the run slides away over them: no glimpse of
              // the main screen in between (Dave, 2026-12-21).
              then()
              done.dismiss(animated: true) { self?.update() }
            } else if runs.isEmpty {
              done.dismiss(animated: true) { self?.update() }
            } else {
              // No reviews follow: the run ends on the review summary, with only its Recovery
              // block (Dave, 2026-12-21).
              let summary = StoryboardScene.ReviewSummary.initialScene.instantiate()
              summary.setup(services: services, items: [])
              done.navigationController?.setViewControllers([summary], animated: true)
              self?.update()
            }
          }
        }
        let nav = UINavigationController(rootViewController: sessions[0].vc)
        nav.modalPresentationStyle = .fullScreen
        self.present(nav, animated: true)
      }
    }
  }
}
