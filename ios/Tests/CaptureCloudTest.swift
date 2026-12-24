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

/// iCloud, as CloudKit behaves for `CaptureCloud`: a copy an account, with an id of its own.
private final class FakeCloud: CloudCopy {
  struct Zone {
    var id: String
    var lines = [String: String]()
    var order = [String]()
  }

  var signedIn: String? = "account-1"
  var zones = [String: Zone]()
  /// Thrown by the next calls of `save`, first to last; nil lets one through.
  var saveProblems = [CloudProblem?]()
  /// Thrown by whatever reads the copy.
  var unreadable: CloudProblem?
  /// Thrown by the next calls of `page`, first to last.
  var pageProblems = [CloudProblem]()
  /// Pages after this many fail.
  var failAfterPages: Int?
  var pageSize = 2
  /// Refuses a batch larger than this.
  var largest = Int.max
  private(set) var batches = [Int]()
  private var made = 0

  func account() async throws -> String {
    guard let account = signedIn else { throw CloudProblem.signedOut }
    return account
  }

  func copyId() async throws -> String? {
    if let problem = unreadable { throw problem }
    return try await zones[account()]?.id
  }

  func make() async throws -> String {
    let account = try await account()
    if let zone = zones[account] { return zone.id }
    made += 1
    zones[account] = Zone(id: "copy-\(made)")
    return "copy-\(made)"
  }

  func delete() async throws {
    try zones[await account()] = nil
    unreadable = nil
  }

  func save(_ events: [CaptureStore.Unsent]) async throws {
    if !saveProblems.isEmpty, let problem = saveProblems.removeFirst() { throw problem }
    guard events.count <= largest else { throw CloudProblem.tooLarge }
    let account = try await account()
    guard zones[account] != nil else { throw CloudProblem.gone(keysReset: false) }
    batches.append(events.count)
    for event in events {
      if zones[account]!.lines[event.id] == nil { zones[account]!.order.append(event.id) }
      zones[account]!.lines[event.id] = event.line
    }
  }

  func page(after cursor: Any?) async throws -> CloudPage {
    if !pageProblems.isEmpty { throw pageProblems.removeFirst() }
    let start = cursor as? Int ?? 0
    if let limit = failAfterPages, start / pageSize >= limit {
      throw CloudProblem.failed("iCloud could not be reached.")
    }
    guard let zone = try await zones[account()] else { throw CloudProblem.gone(keysReset: false) }
    let ids = zone.order.dropFirst(start).prefix(pageSize)
    let next = start + ids.count
    return CloudPage(lines: ids.map { zone.lines[$0]! }, next: next < zone.order.count ? next : nil)
  }

  var lines: Set<String> { Set((zones[signedIn ?? ""]?.lines ?? [:]).values) }
}

// FORK-ONLY. The log's copy in iCloud (CaptureCloud.swift), and choosing where a copy goes.
class CaptureCloudTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!
  private var cloud: FakeCloud!
  private var savedCopy: CloudCopy?
  private var savedPlace: CaptureSettings.SyncPlace!
  private var savedLater: ((Double, @escaping () -> Void) -> Void)!
  private var savedPause: ((Double) async throws -> Void)!

  override func setUpWithError() throws {
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("capture-cloud-test-\(UUID().uuidString)", isDirectory: true)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    store = try newStore("phone")
    cloud = FakeCloud()
    savedCopy = CaptureCloud.copy
    savedPlace = CaptureSettings.syncPlace
    savedLater = CaptureCloud.later
    savedPause = CaptureCloud.pause
  }

  override func tearDownWithError() throws {
    CaptureCloud.copy = savedCopy
    CaptureSettings.syncPlace = savedPlace
    CaptureCloud.later = savedLater
    CaptureCloud.pause = savedPause
    try? FileManager.default.removeItem(at: directory)
  }

  private func newStore(_ name: String) throws -> CaptureStore {
    try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("\(name).sqlite"),
                               deviceSeed: name))
  }

  private func observe(_ n: Int = 1, in store: CaptureStore? = nil) {
    for _ in 0 ..< n {
      (store ?? self.store).append(ObservationPayload(sessionId: "s", scope: "session", scale: 3,
                                                      scaleOf: "self_rated_sharpness", max: 5))
    }
  }

  private func log(_ store: CaptureStore? = nil) throws -> [String] {
    let file = directory.appendingPathComponent("all.jsonl")
    _ = try (store ?? self.store).writeEverything(to: file)
    return try String(contentsOf: file, encoding: .utf8).split(separator: "\n").map(String.init)
  }

  @discardableResult
  private func start(_ store: CaptureStore? = nil) async -> CaptureCloud.Start {
    await CaptureCloud.start(store: store ?? self.store, with: cloud)
  }

  @discardableResult
  private func send(_ store: CaptureStore? = nil, limit: Int = 200) async -> CaptureCloud.Outcome {
    await CaptureCloud.send(store: store ?? self.store, to: cloud, limit: limit)
  }

  @discardableResult
  private func restore(_ store: CaptureStore? = nil) async -> CaptureRestore.Outcome {
    await CaptureCloud.restore(store: store ?? self.store, from: cloud)
  }

  // MARK: - Where a copy goes

  func testOnlyOnePlaceIsEverOn() {
    CaptureCloud.copy = cloud
    CaptureSettings.syncPlace = .cloud
    XCTAssertEqual(CaptureSettings.syncPlace, .cloud)
    XCTAssertFalse(CaptureSettings.pushEnabled, "nothing goes to the server")
    CaptureSettings.syncPlace = .server
    XCTAssertTrue(CaptureSettings.pushEnabled)
    CaptureSettings.pushEnabled = false // a new address: sending stops
    XCTAssertEqual(CaptureSettings.syncPlace, .phone, "and doesn't fall back to iCloud")
  }

  func testAPhoneThatSyncedWithItsServerStillDoes() {
    CaptureSettings.syncPlace = .phone
    CaptureSettings.pushEnabled = true // as every build before this one left it
    XCTAssertEqual(CaptureSettings.syncPlace, .server)
  }

  func testABuildWithoutICloudNeverUsesIt() {
    CaptureCloud.copy = cloud
    CaptureSettings.syncPlace = .cloud
    CaptureCloud.copy = nil
    XCTAssertFalse(CaptureCloud.isInThisBuild)
    XCTAssertEqual(CaptureSettings.syncPlace, .phone)
  }

  func testNothingGoesToICloudUnlessItIsChosen() {
    CaptureCloud.copy = cloud
    CaptureSettings.syncPlace = .server
    observe()
    let done = expectation(description: "send")
    CaptureCloud.sendIfOn(store: store) {
      XCTAssertEqual($0, .off)
      done.fulfill()
    }
    wait(for: [done], timeout: 5)
    XCTAssertTrue(cloud.zones.isEmpty)
  }

  // MARK: - Sending

  func testEverythingIsSentInBatchesThenOnlyWhatIsNew() async throws {
    observe(5)
    let started = await start()
    XCTAssertEqual(started, .ready(holdsHistory: false))
    XCTAssertEqual(store.stats(.cloud).unpushedCount, 5)
    let first = await send(limit: 2)
    XCTAssertEqual(first, .sent(5))
    XCTAssertEqual(cloud.batches, [2, 2, 1])
    XCTAssertEqual(cloud.lines, try Set(log()))
    let again = await send()
    XCTAssertEqual(again, .nothingToSend)
    observe()
    let more = await send()
    XCTAssertEqual(more, .sent(1))
    XCTAssertNotNil(store.stats(.cloud).lastPushAt)
    XCTAssertEqual(store.stats().unpushedCount, 6, "the server's own marker hasn't moved")
  }

  func testATooLargeBatchIsHalved() async throws {
    observe(5)
    cloud.largest = 1
    await start()
    let sent = await send(limit: 4)
    XCTAssertEqual(sent, .sent(5))
    XCTAssertEqual(cloud.batches, [1, 1, 1, 1, 1])
    cloud.largest = 0
    observe()
    let refused = await send()
    XCTAssertEqual(refused, .failed(CloudProblem.tooLarge.message), "one event can't be halved")
  }

  func testAFailureKeepsItsPlace() async throws {
    observe(4)
    await start()
    cloud.saveProblems = [nil, .full]
    let failed = await send(limit: 2)
    XCTAssertEqual(failed, .failed(CloudProblem.full.message))
    XCTAssertEqual(store.stats(.cloud).unpushedCount, 2, "the first batch counts")
    XCTAssertEqual(store.stats(.cloud).lastPushError, CloudProblem.full.message)
    XCTAssertNil(store.stats().lastPushError, "not the server's failure")
    let sent = await send()
    XCTAssertEqual(sent, .sent(2))
    XCTAssertNil(store.stats(.cloud).lastPushError)

    cloud.signedIn = nil
    let out = await send()
    XCTAssertEqual(out, .failed(CloudProblem.signedOut.message))
    XCTAssertNil(CaptureCloud.stop(store), "signing in again is enough")
    cloud.signedIn = "account-1"
    let back = await send()
    XCTAssertEqual(back, .nothingToSend)
    XCTAssertNil(store.stats(.cloud).lastPushError)
  }

  private func sendIfOn() async -> CaptureCloud.Outcome {
    await withCheckedContinuation { done in
      CaptureCloud.sendIfOn(store: store) { done.resume(returning: $0) }
    }
  }

  func testAPausedUploadCarriesOnByItself() async throws {
    observe(3)
    await start()
    CaptureCloud.copy = cloud
    CaptureSettings.syncPlace = .cloud
    var waits = [Double]()
    var carryOn: (() -> Void)?
    CaptureCloud.later = { seconds, work in
      waits.append(seconds)
      carryOn = work
    }
    cloud.saveProblems = [.busy(seconds: 40)]
    guard case .slowed = await sendIfOn() else { return XCTFail("iCloud asked for a pause") }
    XCTAssertEqual(try XCTUnwrap(waits.first), 40, accuracy: 5)
    XCTAssertNotNil(CaptureCloud.slowedUntil)
    XCTAssertEqual(store.stats(.cloud).unpushedCount, 3)
    XCTAssertNil(store.stats(.cloud).lastPushError, "a pause is not a failure")

    observe()
    guard case .slowed = await sendIfOn() else { return XCTFail("still paused") }
    XCTAssertEqual(cloud.batches, [], "iCloud isn't asked again before the pause is over")
    XCTAssertEqual(waits.count, 1)

    let sent = expectation(forNotification: CaptureCloud.didChange, object: nil) { [store] _ in
      store?.stats(.cloud).unpushedCount == 0
    }
    try XCTUnwrap(carryOn)()
    await fulfillment(of: [sent], timeout: 5)
    XCTAssertNil(CaptureCloud.slowedUntil)
    XCTAssertEqual(cloud.batches, [4], "with what was recorded during the pause")
    XCTAssertEqual(cloud.lines, try Set(log()))
  }

  func testAPausedUploadDoesNotCarryOnOnceICloudIsNotChosen() async throws {
    observe(3)
    await start()
    CaptureCloud.copy = cloud
    CaptureSettings.syncPlace = .cloud
    var carryOn: (() -> Void)?
    CaptureCloud.later = { carryOn = $1 }
    cloud.saveProblems = [.busy(seconds: 40)]
    _ = await sendIfOn()
    CaptureSettings.syncPlace = .phone
    try XCTUnwrap(carryOn)()
    XCTAssertNil(CaptureCloud.slowedUntil)
    let after = await sendIfOn()
    XCTAssertEqual(after, .off)
    XCTAssertEqual(cloud.batches, [])
  }

  func testAnImportWaitsWhenICloudAsks() async throws {
    observe(5)
    await start()
    await send()
    let new = try newStore("new")
    await start(new)
    var waits = [Double]()
    CaptureCloud.pause = { waits.append($0) }
    cloud.pageProblems = [.busy(seconds: 30), .busy(seconds: 60)]
    let imported = await restore(new)
    XCTAssertEqual(imported, .restored(added: 5, total: 5))
    XCTAssertEqual(waits, [30, 60])

    let other = try newStore("other")
    await start(other)
    cloud.pageProblems = [.busy(seconds: 3600)]
    let refused = await restore(other)
    XCTAssertEqual(refused, .failed(CloudProblem.busy(seconds: 0).message +
        " Nothing was changed."))
    XCTAssertEqual(waits.count, 2, "an hour is too long to wait")
    XCTAssertEqual(other.stats().eventCount, 0)
  }

  func testALineThatLooksLikeACredentialIsNotSent() async throws {
    store.append(ObservationPayload(sessionId: "Authorization: x", scope: "session", scale: 3,
                                    scaleOf: "self_rated_sharpness", max: 5))
    await start()
    guard case .failed = await send() else { return XCTFail("sent") }
    XCTAssertTrue(cloud.lines.isEmpty)
  }

  // MARK: - Moving between the copies

  func testServerToICloudAndBackSendsEachOnlyWhatItLacks() async throws {
    // Three imported from the server, and two recorded here and sent there.
    let old = try newStore("old")
    observe(3, in: old)
    XCTAssertTrue(try store.stageRestored(log(old)))
    XCTAssertEqual(store.finishRestore(), 3)
    observe(2)
    let batch = try XCTUnwrap(store.nextPushBatch(limit: 100))
    XCTAssertEqual(batch.count, 2)
    store.markPushed(through: batch.throughSeq)

    await start()
    let sent = await send()
    XCTAssertEqual(sent, .sent(5), "iCloud has none of it, the server's included")
    observe()
    await send()
    XCTAssertEqual(store.stats().unpushedCount, 1, "back on the server: only what is new")
    XCTAssertEqual(cloud.lines, try Set(log()))
  }

  func testWhatCameFromICloudGoesToAServerButNotBack() async throws {
    let old = try newStore("old")
    observe(3, in: old)
    await start(old)
    await send(old)

    await start()
    let restored = await restore()
    XCTAssertEqual(restored, .restored(added: 3, total: 3))
    XCTAssertEqual(store.stats(.cloud).unpushedCount, 0)
    XCTAssertEqual(store.nextPushBatch(limit: 100)?.count, 3)
  }

  // MARK: - A new phone

  func testANewPhoneIsOfferedTheHistoryAndGetsItExactly() async throws {
    observe(5)
    await start()
    await send()
    let new = try newStore("new")
    observe(in: new)
    let started = await start(new)
    XCTAssertEqual(started, .ready(holdsHistory: true))
    let restored = await restore(new)
    XCTAssertEqual(restored, .restored(added: 5, total: 5))
    XCTAssertEqual(try Set(log(new)).subtracting(log()).count, 1)
    XCTAssertTrue(try Set(log(new)).isSuperset(of: log()))
    XCTAssertNil(CaptureRestore.progress)
    XCTAssertNil(CaptureRestore.count)
    let sent = await send(new)
    XCTAssertEqual(sent, .sent(1), "only its own")
    let again = await restore(new)
    XCTAssertEqual(again, .restored(added: 0, total: 6))
    let back = await start(new)
    XCTAssertEqual(back, .ready(holdsHistory: false), "it knows this copy now")
  }

  func testACutOffImportChangesNothing() async throws {
    observe(5)
    await start()
    await send()
    let new = try newStore("new")
    observe(in: new)
    let before = try log(new)
    await start(new)
    cloud.failAfterPages = 1
    guard case .failed = await restore(new) else { return XCTFail("restored") }
    XCTAssertEqual(try log(new), before)
    XCTAssertEqual(new.finishRestore(), 0, "nothing left waiting")
    cloud.failAfterPages = nil
    let restored = await restore(new)
    XCTAssertEqual(restored, .restored(added: 5, total: 5))
  }

  // MARK: - What stops it

  func testAnotherAccountStopsItUntilTheLearnerChooses() async throws {
    observe(3)
    await start()
    await send()
    cloud.signedIn = "account-2"
    observe()
    let stopped = await send()
    XCTAssertEqual(stopped, .failed(CaptureCloud.Stop.otherAccount.message))
    XCTAssertEqual(CaptureCloud.stop(store), .otherAccount)
    XCTAssertNil(cloud.zones["account-2"], "nothing was made there")
    let refused = await CaptureCloud.delete(store: store, from: cloud)
    XCTAssertNotNil(refused, "and nothing of theirs is deleted")
    guard case .failed = await restore() else { return XCTFail("imported from another account") }

    let started = await start()
    XCTAssertEqual(started, .ready(holdsHistory: false))
    let sent = await send()
    XCTAssertEqual(sent, .sent(4))
    XCTAssertEqual(cloud.zones["account-1"]?.lines.count, 3, "the first copy is as it was")
  }

  func testADeletedCopyIsNotPutBackByItself() async throws {
    observe(3)
    await start()
    await send()
    cloud.zones["account-1"] = nil
    observe()
    for _ in 0 ..< 2 {
      let stopped = await send()
      XCTAssertEqual(stopped, .failed(CaptureCloud.Stop.deleted.message))
      XCTAssertNil(cloud.zones["account-1"])
    }
    await start()
    let sent = await send()
    XCTAssertEqual(sent, .sent(4))
  }

  func testACopyAnotherPhoneMadeAgainIsNotTakenForTheOldOne() async throws {
    observe(3)
    await start()
    await send()
    // The other phone deletes the copy and starts a new one with its own answers.
    let other = try newStore("other")
    observe(in: other)
    await start(other)
    let deleted = await CaptureCloud.delete(store: other, from: cloud)
    XCTAssertNil(deleted)
    await start(other)
    await send(other)
    observe()
    let stopped = await send()
    XCTAssertEqual(stopped, .failed(CaptureCloud.Stop.deleted.message))
    let started = await start()
    XCTAssertEqual(started, .ready(holdsHistory: true))
    let sent = await send()
    XCTAssertEqual(sent, .sent(4), "all of it, not only what is new")
    XCTAssertEqual(cloud.lines.count, 5)
  }

  func testAfterAKeychainResetTheCopyIsMadeAgainFromThePhone() async throws {
    observe(3)
    await start()
    await send()
    cloud.unreadable = .gone(keysReset: true)
    let stopped = await send()
    XCTAssertEqual(stopped, .failed(CaptureCloud.Stop.keysReset.message))
    let started = await start()
    XCTAssertEqual(started, .ready(holdsHistory: false))
    let sent = await send()
    XCTAssertEqual(sent, .sent(3))
  }

  func testDeletingLeavesTheLogAndStartsOver() async throws {
    observe(3)
    await start()
    await send()
    let before = try log()
    let problem = await CaptureCloud.delete(store: store, from: cloud)
    XCTAssertNil(problem)
    XCTAssertTrue(cloud.zones.isEmpty)
    XCTAssertEqual(try log(), before)
    XCTAssertNil(store.cloudAccount)
    XCTAssertEqual(store.stats(.cloud).unpushedCount, 3)
  }

  func testICloudOutOfReachChangesNothing() async throws {
    cloud.signedIn = nil
    let started = await start()
    XCTAssertEqual(started, .failed(CloudProblem.signedOut.message))
    XCTAssertNil(store.cloudAccount)
  }

  // MARK: - Leeches (`leech-seed`, `leech-change`)

  private typealias Membership = ReviewStacks.Membership
  private let t0 = Date(timeIntervalSince1970: 1_790_000_000)

  private func members(_ store: CaptureStore) -> [Int64] {
    store.leechMembership().filter { $0.value.member }.keys.sorted()
  }

  private func events(_ kind: String, _ store: CaptureStore? = nil) throws -> [[String: Any]] {
    try log(store).compactMap {
      try JSONSerialization.jsonObject(with: Data($0.utf8)) as? [String: Any]
    }.filter { $0["kind"] as? String == kind }
  }

  func testLeechesAreWrittenDownOnceThenAsTheyJoinAndLeave() throws {
    let first: [Int64: Membership] = [1: .init(member: true, stage: 6),
                                      2: .init(member: false, stage: 4),
                                      3: .init(member: true, stage: 5)]
    store.recordLeeches(first, threshold: 1, at: t0)
    store.recordLeeches(first, threshold: 1, at: t0) // the next build, with nothing new
    let seeds = try events("leech-seed")
    XCTAssertEqual(seeds.count, 1)
    XCTAssertEqual(seeds[0]["members"] as? [Int], [1, 3])
    XCTAssertEqual(seeds[0]["threshold"] as? Double, 1)
    XCTAssertEqual(seeds[0]["rules_version"] as? String, LeechRules.rulesVersion)

    store.recordLeeches([1: .init(member: true, stage: 7), 2: .init(member: true, stage: 5),
                         3: .init(member: false, stage: 4)], threshold: 1,
                        at: t0.addingTimeInterval(60))
    let changes = try events("leech-change")
    XCTAssertEqual(changes.map { $0["subject_id"] as? Int }, [2, 3])
    XCTAssertEqual(changes.map { $0["member"] as? Bool }, [true, false])
    XCTAssertEqual(changes.map { $0["stage"] as? Int }, [5, 4])
    XCTAssertEqual(members(store), [1, 2])
    XCTAssertEqual(try events("leech-seed").count, 1)
  }

  func testANewPhoneTakesTheOldOnesLeechesNotItsOwnGuess() async throws {
    store.recordLeeches([1: .init(member: true, stage: 6), 2: .init(member: false, stage: 4),
                         3: .init(member: true, stage: 5)], threshold: 1, at: t0)
    store.recordLeeches([1: .init(member: true, stage: 6), 2: .init(member: true, stage: 5),
                         3: .init(member: false, stage: 4)], threshold: 1,
                        at: t0.addingTimeInterval(60))
    await start()
    await send()

    // The new phone's first queue build came before the import, and guessed.
    let new = try newStore("new")
    new.recordLeeches([1: .init(member: false, stage: 6), 4: .init(member: true, stage: 7)],
                      threshold: 1, at: t0.addingTimeInterval(3600))
    await start(new)
    await restore(new)
    XCTAssertEqual(members(new), [1, 2])
    XCTAssertTrue(new.leechesSeeded)
    XCTAssertTrue(new.leechesFromLog)

    // Its next build: 5 scores as a leech today, but the old phone never had it as one.
    let built = ReviewStacks.updatedMembership(new.leechMembership(), observed: [
      .init(subjectId: 1, stage: 6, passed: true, enhanced: 0.2),
      .init(subjectId: 2, stage: 5, passed: true, enhanced: 0.2),
      .init(subjectId: 4, stage: 7, passed: true, enhanced: 3),
      .init(subjectId: 5, stage: 7, passed: true, enhanced: 3),
    ], seeded: new.leechesSeeded, fromLog: new.leechesFromLog)
    XCTAssertEqual(built.filter { $0.value.member }.keys.sorted(), [1, 2])
    new.recordLeeches(built, threshold: 1, at: t0.addingTimeInterval(7200))
    XCTAssertFalse(new.leechesFromLog)
    XCTAssertEqual(try events("leech-change", new).count, 2, "nothing joined or left")
  }

  func testAReviewSinceTheLastChangeDoesNotDecideAgain() async throws {
    // 1 reached Guru 1 without becoming a leech, so nothing recorded it but the review.
    store.recordLeeches([1: .init(member: false, stage: 4), 2: .init(member: true, stage: 5)],
                        threshold: 1, at: t0)
    for (id, stage) in [(Int64(1), 5), (2, 3)] {
      store.append(EncounterResultPayload(subjectId: id, assignmentId: id, status: "submitted",
                                          createdAt: nil, meaningWrongCount: 0,
                                          readingWrongCount: 0,
                                          after: AssignmentSnapshot(srsStage: stage)),
                   at: t0.addingTimeInterval(60))
    }
    await start()
    await send()
    let new = try newStore("new")
    await start(new)
    await restore(new)
    XCTAssertEqual(new.leechMembership()[1], Membership(member: false, stage: 5))
    XCTAssertEqual(new.leechMembership()[2], Membership(member: false, stage: 3),
                   "fallen below Guru 1: out")
  }

  func testAHistoryFromBeforeLeechesWereRecordedChangesNothing() async throws {
    observe(3)
    await start()
    await send()
    let new = try newStore("new")
    new.recordLeeches([4: .init(member: true, stage: 7)], threshold: 1, at: t0)
    await start(new)
    await restore(new)
    XCTAssertEqual(members(new), [4])
  }
}
