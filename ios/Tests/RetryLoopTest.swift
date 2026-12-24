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

import XCTest

// FORK-ONLY. The retry loop's state (PLAN.md stage 3).
class RetryLoopTest: XCTestCase {
  func testAFreshLoopIsNotPendingAndNothingMeansContinue() {
    let loop = RetryLoop()
    XCTAssertFalse(loop.pending)
    XCTAssertFalse(loop.edited)
    XCTAssertFalse(loop.isContinue, "outside the loop Enter submits, as it always did")
  }

  func testAfterAWrongAnswerEnterMeansContinueUntilTheFieldIsEdited() {
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "まつ")
    XCTAssertTrue(loop.pending)
    XCTAssertTrue(loop.isContinue, "unchanged text: the arrow moves on, as upstream's did")

    XCTAssertFalse(loop.textChanged(to: "まつ"), "the same text is not an edit")
    XCTAssertTrue(loop.isContinue)

    XCTAssertTrue(loop.textChanged(to: "ま"), "the first real change flips the button's meaning")
    XCTAssertTrue(loop.edited)
    XCTAssertFalse(loop.isContinue, "now Enter submits this go")
  }

  func testFurtherEditsDoNotReportAnotherTransition() {
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "まつ")
    XCTAssertTrue(loop.textChanged(to: "ま"))
    XCTAssertFalse(loop.textChanged(to: "み"), "already editing: nothing new to redraw")
    XCTAssertFalse(loop.textChanged(to: "みつ"))
    XCTAssertFalse(loop.isContinue)
  }

  func testTypingBackToTheWrongAnswerIsContinueAgain() {
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "まつ")
    XCTAssertTrue(loop.textChanged(to: "ま"))
    XCTAssertTrue(loop.textChanged(to: "まつ"), "back to what was shown: the transition reverses")
    XCTAssertTrue(loop.isContinue)
  }

  func testAWrongRetryStartsAgainFromTheTextItWasGiven() {
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "まつ")
    XCTAssertTrue(loop.textChanged(to: "あじ"))
    loop.wrongAgain(text: "あじ")
    XCTAssertTrue(loop.pending, "still before the reveal")
    XCTAssertTrue(loop.isContinue)
    XCTAssertFalse(loop.textChanged(to: "あじ"))
    XCTAssertTrue(loop.textChanged(to: "み"), "edits are measured against the latest wrong text")
    XCTAssertFalse(loop.isContinue)
  }

  func testAnEmptiedFieldIsContinueUntilSomethingIsTyped() {
    // The field is emptied after a wrong answer (ReviewViewController.clearForRetry), so the
    // loop starts from "": Enter on it moves on, and deleting back to empty moves on again.
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "")
    XCTAssertTrue(loop.isContinue)
    XCTAssertTrue(loop.textChanged(to: "み"))
    XCTAssertFalse(loop.isContinue, "something typed: Enter submits this go")
    XCTAssertTrue(loop.textChanged(to: ""))
    XCTAssertTrue(loop.isContinue, "deleted back to nothing: Enter moves on, never a skip")
  }

  func testTextChangesOutsideTheLoopAreIgnored() {
    var loop = RetryLoop()
    XCTAssertFalse(loop.textChanged(to: "anything"))
    XCTAssertFalse(loop.edited)
    XCTAssertFalse(loop.pending)
  }

  func testResetEndsTheLoopWhateverItsState() {
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "まつ")
    _ = loop.textChanged(to: "み")
    loop.reset()
    XCTAssertEqual(loop, RetryLoop())
    XCTAssertFalse(loop.isContinue)
  }

  // MARK: - Typo, forgiven by a correct retype (David, 2026-09-27)

  func testTypoOnTheMarkedWrongAnswerIsClaimed() {
    var loop = RetryLoop()
    let marked = UUID()
    loop.wrongAnswerShown(text: "")
    loop.typoChosen(for: marked)
    XCTAssertEqual(loop.typoClaim, marked)
  }

  func testAWrongRetypeEndsTheClaim() {
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "")
    loop.typoChosen(for: UUID())
    loop.wrongAnswerShown(text: "")
    XCTAssertNil(loop.typoClaim, "the retype was wrong too: the mistake stands")
  }

  func testTypoOnAWrongRetryClaimsNothing() {
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "")
    loop.wrongAnswerShown(text: "")
    loop.typoChosen(for: UUID())
    XCTAssertNil(loop.typoClaim,
                 "the retry never counted, and the marked answer was not called a typo")
  }

  func testTypoOutsideTheLoopClaimsNothing() {
    var loop = RetryLoop()
    loop.typoChosen(for: UUID())
    XCTAssertNil(loop.typoClaim, "answer shown at once: there is no retype to prove it")
  }

  func testResetClearsTheClaim() {
    var loop = RetryLoop()
    loop.wrongAnswerShown(text: "")
    loop.typoChosen(for: UUID())
    loop.reset()
    XCTAssertEqual(loop, RetryLoop())
  }
}
