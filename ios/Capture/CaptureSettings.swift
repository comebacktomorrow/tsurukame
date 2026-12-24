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

// FORK-ONLY. Runtime switches for attempt capture (CAPTURE.md section 2.6).
//
// These use the same `@Setting` wrapper as everything in `Settings.swift`, but live here rather
// than in it: every line added to an upstream file is a line to merge forever.
enum CaptureSettings {
  /// Whether answers are written to the log at all. On by default, and turning it off is
  /// irrecoverable data loss for as long as it stays off: it is a kill switch for if capture
  /// ever misbehaves during a real review, not a routine preference.
  @Setting(true, "captureEnabled") static var enabled: Bool

  /// Whether the post-reveal "what did you mean?" affordance appears (CAPTURE.md section 2.3,
  /// stage 5). On by default. `enabled` still writes rows with this off -- turning it off only
  /// removes the UI, for a day when the review matters more than the record.
  @Setting(true, "captureAnnotationUI") static var annotationUIEnabled: Bool

  /// Whether the post-review summary shows the device's own label beside each wrong attempt
  /// (CAPTURE.md section 2.8). **Off by default**, and for development: anything answered while
  /// the label is on screen is anchored by it, so those rows are kept apart from the unanchored
  /// ones, which are the ground truth the labels are checked against.
  ///
  /// An app with no tests has nothing to check the labels against, so there it is on until turned
  /// off.
  static var showSystemLabels: Bool {
    get { showSystemLabelsSetting.wrappedValue }
    set {
      var setting = showSystemLabelsSetting
      setting.wrappedValue = newValue
    }
  }

  /// Tests replace it.
  static var showSystemLabelsKey = "captureShowSystemLabels"
  private static var showSystemLabelsSetting: Setting<Bool> {
    Setting(TestPlan.hasNoTests, showSystemLabelsKey)
  }

  /// Review-flow prototype (David, 2026-11-21): the crane picture at the top of Session complete
  /// can be hidden, so the missed answers start higher up.
  @Setting(true, "summaryShowPicture") static var showSessionCompletePicture: Bool

  /// Post-review flags (spec 2026-11-22, David): which wrong answers "Review n" walks through
  /// after a review. `all` (today's behaviour, the default), `flagged` (no account, or worth a
  /// look), or `warn_only` (no account). Under the last two, one in five is walked all the same
  /// (`PostReviewFlag.isInAuditShare`).
  enum PostReview: String, CaseIterable {
    case all
    case flagged
    case warnOnly = "warn_only"

    var title: String {
      switch self {
      case .all: return "All"
      case .flagged: return "Flagged and unlabelled"
      case .warnOnly: return "Unlabelled only"
      }
    }
  }

  @Setting("all", "capturePostReview") static var postReviewRaw: String

  /// The old "Name near misses" switch (2026-11-23, David; was "Ask more after a mistake",
  /// 2026-11-22: "'off' means don't ask - so it's opt in, not opt out"), on its old key. Read
  /// only as the starting point for `afterNearMiss` and the tile count. Name it still records
  /// `named` and `ticks_asked` on each account, and `capture-state` says
  /// `settings.name_near_misses` / `settings.which_part_near_misses`.
  @Setting(false, "captureAskMore") static var askMoreStored: Bool

  /// After a near miss (2026-11-24, David): what a Near Miss in review offers, all of it
  /// optional, since what was typed already gives the part and the kind of slip. `nothing`;
  /// `name_it`, the naming chips on a reading (was the "Name near misses" switch); or
  /// `which_part`, the word's kanji to tap, on a word of two kanji or more, reading or meaning,
  /// recorded as the account's `weak_part`. The setting chooses what a word of two kanji or more
  /// gets; a kanji or a one-kanji word always gets Name it, unless the setting is Nothing (David,
  /// 2026-12-01: Which part doesn't apply to kanji). Until chosen it follows the old switch: on
  /// is `which_part`, off `nothing`.
  enum AfterNearMiss: String, CaseIterable {
    case whichPart = "which_part"
    case nameIt = "name_it"
    case nothing

    var title: String {
      switch self {
      case .nothing: return "Nothing"
      case .nameIt: return "Name it"
      case .whichPart: return "Which part"
      }
    }

    /// What a Near Miss on this item asks, `onWord` being a word of two kanji or more.
    func asks(onWord: Bool) -> AfterNearMiss {
      self == .whichPart && !onWord ? .nameIt : self
    }
  }

  @Setting("", "captureAfterNearMiss") static var afterNearMissRaw: String
  static var afterNearMiss: AfterNearMiss {
    get { AfterNearMiss(rawValue: afterNearMissRaw) ?? (askMoreStored ? .whichPart : .nothing) }
    set { afterNearMissRaw = newValue.rawValue }
  }

  /// For `capture-state`: whether naming is asked on any item (kanji always, unless Nothing), and
  /// whether words get Which part.
  static var nameNearMisses: Bool { afterNearMiss != .nothing }
  static var whichPartNearMisses: Bool { afterNearMiss == .whichPart }
  /// What a Near Miss asks on this item (`AfterNearMiss.asks`).
  static func nearMissAsks(onWord: Bool) -> AfterNearMiss { afterNearMiss.asks(onWord: onWord) }

  /// Items to pick from after a mistake (2026-11-23, David): 0, 4 or 8 tiles. 0 leaves Search.
  /// Default 4 (one row); a phone that had "Ask more" on starts at 8.
  @Setting(-1, "captureTileCount") static var tileCountRaw: Int
  static var tileLimit: Int {
    get { [0, 4, 8].contains(tileCountRaw) ? tileCountRaw : (askMoreStored ? 8 : 4) }
    set { tileCountRaw = newValue }
  }

  static var postReview: PostReview { PostReview(rawValue: postReviewRaw) ?? .all }

  /// Recorded like the other switches: it changes what an untouched row means.
  static func setPostReview(_ value: PostReview, store: CaptureStore?) {
    postReviewRaw = value.rawValue
    let info = Bundle.main.infoDictionary
    store?.append(CaptureStatePayload(trigger: "changed",
                                      sessionId: nil,
                                      captureEnabled: enabled,
                                      annotationUiEnabled: annotationUIEnabled,
                                      practiceSession: nil,
                                      settings: nil,
                                      appVersion: info?["CFBundleShortVersionString"] as? String,
                                      appBuild: info?["CFBundleVersion"] as? String,
                                      forkRevision: forkRevision,
                                      showSystemLabels: showSystemLabels,
                                      postReview: value.rawValue))
  }

  /// Where a copy of the log goes besides this phone (Capture settings › Sync; Dave, 2026-12-24).
  /// One place at a time, so a phone that uses a server never sends anything to iCloud.
  enum SyncPlace { case phone, server, cloud }

  /// `pushEnabled` stays the server's own switch, which everything the server sends back also goes
  /// by; this sets the two so that only one is on.
  static var syncPlace: SyncPlace {
    get { pushEnabled ? .server : cloudEnabled && CaptureCloud.isInThisBuild ? .cloud : .phone }
    set {
      pushEnabled = newValue == .server
      cloudEnabled = newValue == .cloud
    }
  }

  @Setting(false, "captureCloudEnabled") private static var cloudEnabled: Bool

  /// Stage 7: post each export to the sink as well (Capture settings › Sync).
  /// Set through `syncPlace`. Off by default, and only ever on with an address and the sink's token
  /// (kept in the Keychain, `PushToken`): turning it on is the decision CAPTURE.md section 2.7
  /// requires.
  @Setting(false, "capturePushEnabled") static var pushEnabled: Bool
  /// The receiver, e.g. `http://192.0.2.20:8787`. Empty until the learner types one.
  @Setting("", "capturePushAddress") static var pushAddress: String
  /// The host this build lets the app accept a sink's own certificate from (`FORK_SINK_HOST`), for
  /// the example beside the address.
  static let sinkHost: String = {
    let transport = Bundle.main.infoDictionary?["NSAppTransportSecurity"] as? [String: Any]
    let hosts = transport?["NSExceptionDomains"] as? [String: Any]
    return hosts?.keys.sorted().first ?? "sink.example.com"
  }()

  /// The fingerprint of the sink's certificate the learner accepted (`CertificatePin`), or empty.
  /// Not secret: it is what the sink prints when it starts.
  @Setting("", "capturePushCertificate") static var pushCertificate: String

  /// Lessons recommended today (D67, japanese-apps docs/LESSON-PACING.md): the review load the
  /// recommendation keeps the 7-day average under. 0 is Off, the switch: with it Off the Lessons
  /// card is as it always was. Advice only: it never stops lessons or reviews.
  @Setting(0, "pacingDailyReviewTarget") static var dailyReviewTarget: Int

  /// The review stacks (F3; japanese-apps docs/CUSTODY-STACKS-QUESTIONS.md, "Layer 1"). Fallen and
  /// Leeches are switches, **both off by default**, and off means today's single queue: their
  /// reviews stay in Reviews, and with Fallen off there is no D26 reinforcement either (no hash,
  /// no plan item). Fallen is due on 11 Jan 2027, Leeches on 1 Feb 2027 (calls 1 and 2).
  ///
  /// The stored values. What is in force is `fallenStackOn`, `leechesStackOn` and
  /// `recoveryPlacement`: the test plan holds each off until its day (TestPlan.swift), and the
  /// custody test fixes Fallen and Recovery once it has started. Only those are read elsewhere.
  @Setting(false, "stackFallenOn") static var fallenStackStored: Bool
  @Setting(false, "stackLeechesOn") static var leechesStackStored: Bool

  private static var today: String { CaptureStore.day(for: Date()) }

  /// Fallen, as in force: on for as long as the custody test runs, as Recovery is In Reviews then
  /// (Dave, 2026-12-23); before its day, off whatever is stored. A change that isn't allowed now
  /// is ignored.
  static var fallenStackOn: Bool {
    get { fallen(stored: fallenStackStored, lockFrom: recoveryLockFrom, today: today) }
    set { if fallenLockReason == nil { fallenStackStored = newValue } }
  }

  static func fallen(stored: Bool, lockFrom: String, today: String,
                     plan: TestPlan? = .current) -> Bool {
    (plan?.isNone != true && isLocked(from: lockFrom, today: today)) ||
      TestPlan.inForce(stored, \.fallen, today: today, plan: plan)
  }

  /// The Leeches stack's own switch, as in force. `leechesOn` is whether the stack is on.
  static var leechesStackOn: Bool {
    get { TestPlan.inForce(leechesStackStored, \.leeches, today: today) }
    set { if leechesLockReason == nil { leechesStackStored = newValue } }
  }

  /// Why each can't be changed now, for its row; nil when it can.
  static var fallenLockReason: String? {
    TestPlan.lockReason(\.fallen, testLocked: recoveryLocked, today: today)
  }

  static var leechesLockReason: String? { TestPlan.lockReason(\.leeches, today: today) }
  static var recoveryLockReason: String? {
    TestPlan.lockReason(\.recovery, testLocked: recoveryLocked, today: today)
  }

  /// Turns off, for good, a switch left on from before its day, so that it doesn't turn itself on
  /// when the day comes: each is turned on by hand. Run once at launch.
  static func clearSwitchesSetEarly(today: String = CaptureStore.day(for: Date()),
                                    plan: TestPlan? = .current) {
    guard let switches = plan?.switches else { return }
    if fallenStackStored, today < switches.fallen.notBefore { fallenStackStored = false }
    if leechesStackStored, today < switches.leeches.notBefore { leechesStackStored = false }
    if recoveryPlacementRaw != RecoveryPlacement.off.rawValue,
       today < switches.recovery.notBefore {
      recoveryPlacementRaw = RecoveryPlacement.off.rawValue
    }
  }

  /// Where Recovery (custody) sessions are served (Dave, 2026-12-20, D68): off (nothing custody
  /// runs: no fetch, no holds, no sessions), woven into the main review flow, or a stack of its
  /// own on the main screen. Recovery is a scheduled review held out of the main flow, not extra
  /// study.
  enum RecoveryPlacement: String, CaseIterable {
    case off
    case reviews
    case own

    var title: String {
      switch self {
      case .off: return "Off"
      case .reviews: return "In Reviews"
      case .own: return "Own stack"
      }
    }
  }

  @Setting(RecoveryPlacement.off.rawValue, "stackRecoveryPlacement")
  private static var recoveryPlacementRaw: String
  static var recoveryPlacement: RecoveryPlacement {
    get {
      placement(stored: RecoveryPlacement(rawValue: recoveryPlacementRaw) ?? .off,
                lockFrom: recoveryLockFrom, today: CaptureStore.day(for: Date()))
    }
    set {
      guard recoveryLockReason == nil else { return }
      recoveryPlacementRaw = newValue.rawValue
      NotificationCenter.default.post(name: .custodyCountsChanged, object: nil)
    }
  }

  /// The day (`YYYY-MM-DD`) from which the custody test fixes the placement, or empty. Set from
  /// the sink's plans (`CustodyPlans.lockFrom`), so it can only be set once Recovery is on.
  @Setting("", "stackRecoveryLockFrom") static var recoveryLockFrom: String

  /// Whether the custody test is fixing the placement now.
  static var recoveryLocked: Bool {
    !TestPlan.hasNoTests && isLocked(from: recoveryLockFrom, today: CaptureStore.day(for: Date()))
  }

  static func isLocked(from lockFrom: String, today: String) -> Bool {
    !lockFrom.isEmpty && today >= lockFrom
  }

  /// The placement in force: In Reviews for as long as the test runs (Dave, 2026-12-21, from the
  /// test's spec review). Off would release the held reviews while the sink still entered items,
  /// and changing between the others could change how often sessions get done. Before its day in
  /// the test plan, Off.
  static func placement(stored: RecoveryPlacement, lockFrom: String, today: String,
                        plan: TestPlan? = .current) -> RecoveryPlacement {
    if plan?.isNone == true { return .off } // Recovery sessions are the custody test's
    if isLocked(from: lockFrom, today: today) { return .reviews }
    return TestPlan.inForce(true, \.recovery, today: today, plan: plan) ? stored : .off
  }

  /// Whether anything custody runs: plans fetched, reviews held, sessions offered, outcomes
  /// written.
  static var recoveryOn: Bool { recoveryPlacement != .off }
  /// The boxes in the Reviews card and Start all (ReviewBoxes.swift). On, but does nothing before
  /// `ReviewBoxes.firstDay`; off, Start and the stack rows are as they were.
  @Setting(true, "reviewBoxesOn") static var reviewBoxesOn: Bool
  /// Whether leeches are in a stack of their own now: always with the boxes, else by the switch.
  static var leechesOn: Bool { leechesStackOn || ReviewBoxes.isOn() }
  /// How many of a stack's due reviews one opening hands over: a pacing unit, not a ration. 0 is
  /// all of them. Leeches: 10 (D57). Reviews keeps the app's own "Limit session size".
  @Setting(0, "stackFallenBatch") static var fallenBatchSize: Int
  @Setting(10, "stackLeechesBatch") static var leechesBatchSize: Int
  /// The Leeches count can be hidden from the main screen (D57).
  @Setting(true, "stackLeechesShowCount") static var showLeechesCount: Bool

  /// One leech threshold (D70, 2026-12-22). The Leeches stack, the health grades and the shared
  /// rules always use the fixed `LeechRules.sharedLeechThreshold` (1.0). Upstream's setting,
  /// shown once in Review Settings, drives only "Review all leeches", which is hidden once
  /// Recovery is on; while the tests run it is read-only at 1.0 too.
  static var leechThresholdLocked: Bool { TestPlan.current?.leechThresholdLocked ?? true }
  static var leechThreshold: Double { LeechRules.sharedLeechThreshold }

  /// What "Review all leeches" uses: 1.0 while locked, whatever upstream's setting holds.
  static var reviewAllLeechesThreshold: Float {
    leechThresholdLocked ? Float(LeechRules.sharedLeechThreshold) : Settings.leechThreshold
  }

  /// The upcoming graph by health, and the bar that flips to it (HomeHealth.swift). On, but shows
  /// nothing before `HomeHealth.firstDay`; off, the graph is as it was.
  @Setting(true, "homeHealthOn") static var homeHealthOn: Bool

  /// History's timeline: each column as tall as its stage (Dave, 22 Dec), or, off, all full height
  /// as before. On by default while Dave decides.
  @Setting(true, "timelineHeightByStage") static var timelineHeightByStage: Bool
  /// Which of the two the graph showed last.
  @Setting(HomeHealth.View.level.rawValue, "homeGraphView") private static var homeGraphRaw: String
  static var homeGraph: HomeHealth.View {
    get { HomeHealth.View(rawValue: homeGraphRaw) ?? .level }
    set { homeGraphRaw = newValue.rawValue }
  }

  /// Whether health could be worked out last time, so the bar's place is kept while it is again.
  @Setting(false, "homeHealthKnown") static var homeHealthKnown: Bool

  /// The fork's git revision, written into the app bundle by the "Stamp Capture Fork Revision"
  /// build phase ("-dirty" when built from uncommitted changes); nil in a build without it.
  static let forkRevision: String? = Bundle.main
    .url(forResource: "capture-fork-revision", withExtension: "txt")
    .flatMap { try? String(contentsOf: $0, encoding: .utf8) }

  /// Changes the switch and records that it changed. The record is written whichever way the
  /// switch is going, and is not itself subject to it: a gap in the log has to be able to say
  /// that capture was off, or it reads as a stretch of not reviewing, and the two mean opposite
  /// things to every baseline computed from exposure.
  static func setEnabled(_ enabled: Bool, store: CaptureStore?) {
    let info = Bundle.main.infoDictionary
    store?.append(CaptureStatePayload(trigger: "changed",
                                      sessionId: nil,
                                      captureEnabled: enabled,
                                      annotationUiEnabled: annotationUIEnabled,
                                      practiceSession: nil,
                                      settings: nil,
                                      appVersion: info?["CFBundleShortVersionString"] as? String,
                                      appBuild: info?["CFBundleVersion"] as? String,
                                      forkRevision: forkRevision,
                                      showSystemLabels: showSystemLabels,
                                      postReview: postReview.rawValue))
    self.enabled = enabled
  }

  /// Same reasoning as `setEnabled`, for the other switch.
  static func setAnnotationUIEnabled(_ annotationUIEnabled: Bool, store: CaptureStore?) {
    let info = Bundle.main.infoDictionary
    store?.append(CaptureStatePayload(trigger: "changed",
                                      sessionId: nil,
                                      captureEnabled: enabled,
                                      annotationUiEnabled: annotationUIEnabled,
                                      practiceSession: nil,
                                      settings: nil,
                                      appVersion: info?["CFBundleShortVersionString"] as? String,
                                      appBuild: info?["CFBundleVersion"] as? String,
                                      forkRevision: forkRevision,
                                      showSystemLabels: showSystemLabels,
                                      postReview: postReview.rawValue))
    self.annotationUIEnabled = annotationUIEnabled
  }

  /// Same reasoning again. This row is what tells anchored reflections from unanchored ones even
  /// if a reflection's own `labels_shown` were ever lost.
  static func setShowSystemLabels(_ showSystemLabels: Bool, store: CaptureStore?) {
    let info = Bundle.main.infoDictionary
    store?.append(CaptureStatePayload(trigger: "changed",
                                      sessionId: nil,
                                      captureEnabled: enabled,
                                      annotationUiEnabled: annotationUIEnabled,
                                      practiceSession: nil,
                                      settings: nil,
                                      appVersion: info?["CFBundleShortVersionString"] as? String,
                                      appBuild: info?["CFBundleVersion"] as? String,
                                      forkRevision: forkRevision,
                                      showSystemLabels: showSystemLabels,
                                      postReview: postReview.rawValue))
    self.showSystemLabels = showSystemLabels
  }
}
