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
import UIKit

class LessonSettingsViewController: SettingsTableViewController, TKMViewController {
  private var model: TableModel?

  // MARK: - TKMViewController

  var canSwipeToGoBack: Bool { true }

  // MARK: - UIViewController

  override func viewWillAppear(_ animated: Bool) {
    super.viewWillAppear(animated)
    navigationController?.isNavigationBarHidden = false
    rerender()
  }

  private func rerender() {
    let model = MutableTableModel(tableView: tableView)

    model.add(section: "Lessons")
    model.add(BasicModelItem(style: .value1,
                             title: "Order",
                             subtitle: lessonOrderValueText,
                             accessoryType: .disclosureIndicator) {
        [unowned self] in self.didTapLessonOrder()
      })
    model.add(BasicModelItem(style: .value1,
                             title: "Batch size",
                             subtitle: lessonBatchSizeText,
                             accessoryType: .disclosureIndicator) {
        [unowned self] in self.didTapLessonBatchSize()
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Prioritize current level",
                              subtitle: "Teach items from the current level first",
                              on: Settings.prioritizeCurrentLevel) {
        [unowned self] in
        self.prioritizeCurrentLevelChanged($0)
      })
    model.add(BasicModelItem(style: .value1,
                             title: "Apprentice limit",
                             subtitle: apprenticeLessonsLimitText,
                             accessoryType: .disclosureIndicator) {
        [unowned self] in self.didTapApprenticeLessonsLimit()
      })
    // FORK-ONLY (D67): the switch and second limit for lessons recommended today.
    model.add(BasicModelItem(style: .value1,
                             title: "Daily review target",
                             subtitle: dailyReviewTargetText,
                             accessoryType: .disclosureIndicator) {
        [unowned self] in self.didTapDailyReviewTarget()
      })

    model.add(section: "Vocabulary")
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Show kana-only vocabulary",
                              subtitle: "Include lessons for kana-only vocabulary" +
                                " that were added in May 2023",
                              on: Settings.showKanaOnlyVocab) {
        [unowned self] in
        self.showKanaOnlyVocabChanged($0)
      })
    model.add(SwitchModelItem(style: .subtitle,
                              title: "Allow excluding vocabulary items",
                              subtitle: "Allow excluding vocabulary items from lessons, reviews, etc.",
                              on: Settings.allowExcludeItems) {
        [unowned self] in
        self.allowExcludeVocabChanged($0)
      })

    self.model = model
    styleRows(model)
    model.reloadTable()
  }

  // MARK: - Text rendering

  private var lessonOrderValueText: String {
    var parts = [String]()
    for subjectType in Settings.lessonOrder {
      parts.append(subjectType.description)
    }
    return parts.joined(separator: ", ")
  }

  private var lessonBatchSizeText: String {
    "\(Settings.lessonBatchSize)"
  }

  private var apprenticeLessonsLimitText: String {
    Settings.apprenticeLessonsLimit != Int.max ?
      "\(Settings.apprenticeLessonsLimit)" : "None"
  }

  private var dailyReviewTargetText: String {
    CaptureSettings.dailyReviewTarget > 0 ? "\(CaptureSettings.dailyReviewTarget)" : "Off"
  }

  // MARK: - Switch change handlers

  private func prioritizeCurrentLevelChanged(_ switchView: UISwitch) {
    Settings.prioritizeCurrentLevel = switchView.isOn
  }

  private func showKanaOnlyVocabChanged(_ switchView: UISwitch) {
    Settings.showKanaOnlyVocab = switchView.isOn
  }

  private func allowExcludeVocabChanged(_ switchView: UISwitch) {
    Settings.allowExcludeItems = switchView.isOn
  }

  // MARK: - Tap handlers

  private func didTapLessonOrder() {
    perform(segue: StoryboardSegue.LessonSettings.lessonOrder, sender: self)
  }

  private func didTapLessonBatchSize() {
    navigationController?.pushViewController(makeLessonBatchSizeViewController(), animated: true)
  }

  private func didTapApprenticeLessonsLimit() {
    navigationController?.pushViewController(makeApprenticeLessonLimitViewController(),
                                             animated: true)
  }

  private func didTapDailyReviewTarget() {
    navigationController?.pushViewController(makeDailyReviewTargetViewController(),
                                             animated: true)
  }
}

func makeLessonBatchSizeViewController() -> UIViewController {
  let vc = SettingChoiceListViewController(setting: Settings.$lessonBatchSize,
                                           title: "Lesson Batch Size",
                                           helpText: "Set the number of new lessons to be " +
                                             "introduced before the quiz session.")
  vc.addChoice(name: "1 lesson", value: 1)
  vc.addChoicesFromRange(2 ... 10, suffix: " lessons")

  return vc
}

func makeApprenticeLessonLimitViewController() -> UIViewController {
  let vc = SettingChoiceListViewController(setting: Settings.$apprenticeLessonsLimit,
                                           title: "Apprentice Lessons Limit",
                                           helpText: "Stop yourself from starting new lessons " +
                                             "if you have more than this number of " +
                                             "Apprentice-level items already")
  vc.addChoice(name: "No limit", value: Int.max)
  vc.addChoicesFromRange(stride(from: 25, through: 200, by: 25), suffix: "")
  return vc
}

/// FORK-ONLY (D67, japanese-apps docs/LESSON-PACING.md decision 2): Off first, which is the switch
/// for the home page's lessons recommendation, then steps of 25.
func makeDailyReviewTargetViewController() -> UIViewController {
  let vc = SettingChoiceListViewController(setting: CaptureSettings.$dailyReviewTarget,
                                           title: "Daily Review Target",
                                           helpText: "Used only for the lessons " +
                                             "recommendation on the home page. It never stops " +
                                             "lessons or reviews.")
  vc.addChoice(name: "Off", value: 0)
  vc.addChoicesFromRange(stride(from: 50, through: 300, by: 25), suffix: "")
  return vc
}
