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

// FORK-ONLY. The retry loop (CAPTURE.md section 2.3, PLAN.md stage 3).
//
// With "show answer immediately" off, a wrong answer does not reveal the answer at once. Upstream
// then disabled the field, and the only way to try again was a hardware-keyboard Backspace that
// sent the retry through `markAnswer` like any answer. Here the field stays editable, so a retry
// works on the on-screen keyboard too, and a retry is evidence only: it is captured and never
// marked, so the counters WaniKani sees are exactly what they would be without it. A retry is not
// clean recall (the user has been told they were wrong), which is why it is kept apart.
//
// This is the loop's state, kept out of `ReviewViewController` so it is one small value with no
// UIKit in it. It replaces asking `answerField.isEnabled`, which upstream overloads as state.
struct RetryLoop: Equatable {
  /// A marked wrong answer is on screen and the answer has not been revealed. Any submit while
  /// this is set is a retry.
  private(set) var pending = false
  /// The field has been changed since the wrong answer. Until it has, the submit button and Enter
  /// mean "continue" as they always did; once it has, they mean "submit this go".
  private(set) var edited = false
  private var shownText = ""
  /// Wrong gos since the marked wrong answer that started the loop.
  private var wrongRetries = 0
  /// Typo was chosen for the marked wrong answer (David, 2026-09-27): a correct retype forgives
  /// it. The attempt that is forgiven, so the override can name it.
  private(set) var typoClaim: UUID?

  /// Whether Enter and the submit button should move on rather than submit a retry.
  var isContinue: Bool { pending && !edited }

  /// A wrong answer was marked and the field left for another go. `text` is what the field
  /// holds now: empty since 2026-09-23, when the field began to be cleared after a wrong answer
  /// (the wrong text stays visible as its placeholder).
  mutating func wrongAnswerShown(text: String) {
    // A wrong go while the loop is already running is a retry, and a wrong retype ends any claim
    // that the marked answer was a typo: the mistake stands.
    if pending {
      wrongRetries += 1
      typoClaim = nil
    } else {
      wrongRetries = 0
    }
    pending = true
    edited = false
    shownText = text
  }

  /// The field's text changed. Returns true when this is the change that turns "continue" into
  /// "submit a retry", so the caller can update the button and text colour once.
  @discardableResult
  mutating func textChanged(to text: String) -> Bool {
    guard pending else { return false }
    let nowEdited = text != shownText
    let changed = nowEdited != edited
    edited = nowEdited
    return changed
  }

  /// Typo was chosen for `attemptId`. Only the marked wrong answer can be forgiven: a Typo on a
  /// wrong retry claims nothing, because the retry never counted and the marked answer was not
  /// said to be a typo.
  mutating func typoChosen(for attemptId: UUID) {
    guard pending, wrongRetries == 0 else { return }
    typoClaim = attemptId
  }

  /// A retry was wrong too: back to "continue", showing this text.
  mutating func wrongAgain(text: String) {
    wrongAnswerShown(text: text)
  }

  /// The loop is over: the answer was revealed, a retry was right, or the task changed.
  mutating func reset() {
    self = RetryLoop()
  }
}
