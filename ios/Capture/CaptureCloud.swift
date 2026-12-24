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

#if FORK_SERVICES_ICLOUD
  import CloudKit
#endif

#if !FORK_SERVICES_NONE && !FORK_SERVICES_STANDARD && !FORK_SERVICES_ICLOUD
  #error("FORK_APPLE_SERVICES in BuildConfigs/Local.xcconfig must be NONE, STANDARD or ICLOUD")
#endif

// FORK-ONLY. A copy of the log in the learner's own iCloud (Dave, 2026-12-24), for a phone with no
// server: a backup, and the history for a new phone.
//
// - **Only in a build that asks for it** (`FORK_APPLE_SERVICES = ICLOUD` in
//   BuildConfigs/Fork.xcconfig), because it needs a paid Apple account and registers a CloudKit
//   container that can never be deleted. Other builds have no CloudKit code (`ICloudCopy`, at the
//   end) and never offer it.
// - **The log stays the phone's.** iCloud gets what the sink would: each event's own line, once,
//   under its own id. An event never changes, so sending one twice puts the same thing there.
// - **As CapturePush sends.** Everything after iCloud's own watermark, oldest first, in batches;
//   the watermark moves only when a batch is saved; stops at the first failure and tries again
//   after the next review; the same credential check. When iCloud asks for a pause, as it does
//   after a very large upload, sending waits that long and carries on by itself.
// - **It never decides for the learner.** Another iCloud account, or a copy that is gone, stops it
//   (`Stop`) until they choose Start a new copy.
// - **The plain CloudKit calls, not CKSyncEngine**, which needs iOS 17 and push notifications to
//   handle records that change. These never do.

/// What sending and importing need of iCloud. `ICloudCopy` is the real one; the tests have their
/// own.
protocol CloudCopy {
  /// The signed-in account, as CloudKit names it to this app alone.
  func account() async throws -> String
  /// The id the account's copy was given when it was made, or nil when there is none. A copy that
  /// was deleted and made again, perhaps by another phone, has another id: it lacks what this phone
  /// had sent to the old one.
  func copyId() async throws -> String?
  /// Makes an empty copy and returns its id. One that exists is left as it is.
  func make() async throws -> String
  /// Deletes the copy. None there is not a failure.
  func delete() async throws
  func save(_ events: [CaptureStore.Unsent]) async throws
  /// The copy's lines after `cursor`, in no particular order; nil starts from the beginning.
  func page(after cursor: Any?) async throws -> CloudPage
}

struct CloudPage {
  let lines: [String]
  /// Where the next page starts, or nil on the last.
  let next: Any?
}

enum CloudProblem: Error, Equatable {
  case signedOut
  case full
  /// The batch was too large: send fewer at a time.
  case tooLarge
  /// iCloud asks this app to wait this long before it tries again.
  case busy(seconds: Double)
  /// The copy is not there: it was deleted, or iCloud's keys were reset and it can't be read.
  case gone(keysReset: Bool)
  /// Anything else, which the next try may get past.
  case failed(String)

  var message: String {
    switch self {
    case .signedOut: return "Sign in to iCloud in the Settings app first."
    case .full: return "Your iCloud storage is full."
    case .tooLarge: return "iCloud would not take an event this large."
    case .busy: return "iCloud is busy. Try again in a few minutes."
    case let .gone(keysReset): return (keysReset ? CaptureCloud.Stop.keysReset : .deleted).message
    case let .failed(why): return why
    }
  }
}

enum CaptureCloud {
  /// Posted on the main thread when a batch has gone, and when a paused upload has carried on.
  static let didChange = Notification.Name("captureCloudChanged")

  /// Whether this build has iCloud at all.
  static var isInThisBuild: Bool { copy != nil }

  #if FORK_SERVICES_ICLOUD
    static var copy: CloudCopy? = ICloudCopy()
  #else
    static var copy: CloudCopy?
  #endif

  /// CloudKit refuses a request over a limit it doesn't promise, about 250 records. One it refuses
  /// is halved.
  static let batchLimit = 200

  /// Why sending waits for the learner. Kept in the store by its raw value.
  enum Stop: String {
    case otherAccount = "account"
    case deleted
    case keysReset = "keys"

    var message: String {
      switch self {
      case .otherAccount: return "This phone is signed in to a different iCloud account."
      case .deleted: return "The iCloud copy has been deleted."
      case .keysReset: return "iCloud's encryption keys were reset, so the copy can't be read."
      }
    }
  }

  enum Outcome: Equatable {
    case off
    case busy
    case nothingToSend
    case sent(Int)
    /// iCloud asked for a pause. Not a failure: `sendIfOn` carries on after it.
    case slowed(until: Date)
    case failed(String)
  }

  static func stop(_ store: CaptureStore) -> Stop? {
    store.cloudStopped.flatMap(Stop.init(rawValue:))
  }

  private static let lock = NSLock()
  private static var inFlight = false
  private static var resumeAt: Date?

  /// When a paused upload carries on; nil when none is waiting.
  static var slowedUntil: Date? {
    lock.lock()
    defer { lock.unlock() }
    return resumeAt
  }

  private static func setSlowed(until date: Date?) {
    lock.lock()
    resumeAt = date
    lock.unlock()
  }

  /// Runs something after a pause. By the wall clock, so time spent asleep or in the background
  /// counts. The tests have their own.
  static var later: (Double, @escaping () -> Void) -> Void = { seconds, work in
    DispatchQueue.global(qos: .utility).asyncAfter(wallDeadline: .now() + seconds, execute: work)
  }

  /// Waits inside an import. The tests have their own.
  static var pause: (Double) async throws -> Void = { seconds in
    try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
  }

  private static func changed() {
    DispatchQueue.main.async { NotificationCenter.default.post(name: didChange, object: nil) }
  }

  /// One thing at a time: sending, or changing the copy that is sent to.
  private static func take() -> Bool {
    lock.lock()
    defer { lock.unlock() }
    guard !inFlight else { return false }
    inFlight = true
    return true
  }

  private static func release() {
    lock.lock()
    inFlight = false
    lock.unlock()
  }

  private static func problem(_ error: Error) -> CloudProblem {
    error as? CloudProblem ?? .failed(error.localizedDescription)
  }

  // MARK: - Sending

  /// Sends if Sync is set to iCloud. `completion` runs off the main thread. If iCloud asks for a
  /// pause, `completion` runs then, and the rest is sent after it while the app is open, or after
  /// the next review if the app has been closed. Nothing is asked of iCloud during the pause.
  static func sendIfOn(store: CaptureStore, completion: ((Outcome) -> Void)? = nil) {
    guard CaptureSettings.syncPlace == .cloud, let copy = copy else {
      completion?(.off)
      return
    }
    if let until = slowedUntil {
      completion?(.slowed(until: until))
      return
    }
    Task.detached {
      let outcome = await send(store: store, to: copy)
      if case let .slowed(until) = outcome {
        setSlowed(until: until)
        later(max(0, until.timeIntervalSinceNow)) {
          setSlowed(until: nil)
          sendIfOn(store: store) { _ in changed() }
        }
      }
      completion?(outcome)
    }
  }

  /// The core, with everything passed in.
  static func send(store: CaptureStore, to copy: CloudCopy,
                   limit: Int = batchLimit) async -> Outcome {
    guard take() else { return .busy }
    defer { release() }
    return await sendAll(store: store, to: copy, limit: limit)
  }

  private static func sendAll(store: CaptureStore, to copy: CloudCopy,
                              limit: Int) async -> Outcome {
    if let stop = stop(store) { return .failed(stop.message) }
    var limit = limit
    var sent = 0
    do {
      if let stop = try await mismatch(store, copy) { return halt(stop, store) }
      while true {
        let batch = store.unsent(.cloud, limit: limit)
        guard let last = batch.last else { break }
        let body = Data(batch.map(\.line).joined(separator: "\n").utf8)
        if CapturePush.containsCredential(body) {
          throw CloudProblem.failed("Not sent: a line looked like it held a credential")
        }
        do {
          try await copy.save(batch)
        } catch CloudProblem.tooLarge where batch.count > 1 {
          limit = batch.count / 2
          continue
        }
        store.markPushed(.cloud, through: last.seq)
        sent += batch.count
        changed()
      }
    } catch {
      let what = problem(error)
      if case let .busy(seconds) = what {
        store.recordPushError("", .cloud)
        return .slowed(until: Date(timeIntervalSinceNow: seconds))
      }
      if case let .gone(keysReset) = what {
        return halt(keysReset ? .keysReset : .deleted, store)
      }
      store.recordPushError(what.message, .cloud)
      return .failed(what.message)
    }
    if sent == 0 { store.recordPushError("", .cloud) } // whatever failed before is over
    return sent == 0 ? .nothingToSend : .sent(sent)
  }

  /// Why the copy there now is not the one this phone has been using; nil when it is.
  private static func mismatch(_ store: CaptureStore, _ copy: CloudCopy) async throws -> Stop? {
    guard try await copy.account() == store.cloudAccount else { return .otherAccount }
    return try await copy.copyId() == store.cloudCopyId ? nil : .deleted
  }

  private static func halt(_ stop: Stop, _ store: CaptureStore) -> Outcome {
    store.cloudStopped = stop.rawValue
    store.recordPushError(stop.message, .cloud)
    return .failed(stop.message)
  }

  // MARK: - Choosing iCloud

  /// What turning iCloud on found.
  enum Start: Equatable {
    /// Ready. `holdsHistory`: the account already had a copy that this phone did not make or
    /// import, so there may be history to bring here.
    case ready(holdsHistory: Bool)
    case failed(String)
  }

  /// Gets the signed-in account's copy ready to send to, making it if there is none. The learner
  /// has just chosen iCloud, or Start a new copy, so whatever had stopped it is settled. Doesn't
  /// change `CaptureSettings.syncPlace`.
  static func start(store: CaptureStore, with copy: CloudCopy) async -> Start {
    guard take() else { return .failed("iCloud is busy. Try again in a moment.") }
    defer { release() }
    do {
      let account = try await copy.account()
      var found: String?
      do {
        found = try await copy.copyId()
      } catch let CloudProblem.gone(keysReset) {
        // Unreadable for good: clear it away, so that a new one can be made.
        if keysReset { try await copy.delete() }
      }
      let known = found != nil && found == store.cloudCopyId && account == store.cloudAccount
      let id: String
      if let found = found { id = found } else { id = try await copy.make() }
      if !known { store.resetPushWatermark(.cloud) }
      store.cloudAccount = account
      store.cloudCopyId = id
      store.cloudStopped = nil
      store.recordPushError("", .cloud)
      return .ready(holdsHistory: found != nil && !known)
    } catch {
      return .failed(problem(error).message)
    }
  }

  // MARK: - Import

  /// Imports the copy into the log, all or nothing (CaptureRestore.swift).
  static func restore(store: CaptureStore,
                      from copy: CloudCopy) async -> CaptureRestore.Outcome {
    guard CaptureRestore.begin() else { return .busy }
    defer { CaptureRestore.set(nil) }
    store.beginRestore()
    do {
      if let stop = try await mismatch(store, copy) {
        return .failed(stop.message + " Nothing was changed.")
      }
      var cursor: Any?
      var got = 0
      repeat {
        let page = try await nextPage(copy, after: cursor)
        guard store.stageRestored(page.lines) else {
          store.beginRestore()
          return .failed("One of iCloud's events could not be read. Nothing was changed.")
        }
        got += page.lines.count
        CaptureRestore.set(0, count: got)
        cursor = page.next
      } while cursor != nil
      guard let added = store.finishRestore(from: .cloud) else {
        store.beginRestore()
        return .failed("The history could not be written. Nothing was changed.")
      }
      DispatchQueue.main.async {
        NotificationCenter.default.post(name: .custodyCountsChanged, object: nil)
      }
      return .restored(added: added, total: got)
    } catch {
      store.beginRestore()
      return .failed(problem(error).message + " Nothing was changed.")
    }
  }

  /// Waits when iCloud asks, rather than lose the pages that have come: an import is all or
  /// nothing. Gives up after ten refusals in a row, or when asked to wait more than two minutes.
  private static func nextPage(_ copy: CloudCopy, after cursor: Any?) async throws -> CloudPage {
    var refusals = 0
    while true {
      do {
        return try await copy.page(after: cursor)
      } catch let CloudProblem.busy(seconds) where refusals < 10 && seconds <= 120 {
        refusals += 1
        try await pause(seconds)
      }
    }
  }

  // MARK: - Deleting the copy

  /// Deletes the iCloud copy, for good. Nil when done, or why not. The log is untouched. Only ever
  /// the copy this phone uses: another account's is refused.
  static func delete(store: CaptureStore, from copy: CloudCopy) async -> String? {
    guard take() else { return "iCloud is busy. Try again in a moment." }
    defer { release() }
    do {
      guard try await copy.account() == store.cloudAccount else {
        return Stop.otherAccount.message + " Nothing was deleted."
      }
      try await copy.delete()
    } catch {
      return problem(error).message + " Nothing was deleted."
    }
    store.resetPushWatermark(.cloud)
    store.cloudAccount = nil
    store.cloudCopyId = nil
    store.cloudStopped = nil
    return nil
  }
}

#if FORK_SERVICES_ICLOUD
  /// The copy itself: one record an event, in a zone of its own in the account's private database.
  /// The record's name is the event's id, and its line is an encrypted field, which only its
  /// owner, signed in, can read. Apple's console and web services show it to them alone, never to
  /// the developer.
  struct ICloudCopy: CloudCopy {
    private static let zone = CKRecordZone.ID(zoneName: "Capture",
                                              ownerName: CKCurrentUserDefaultName)
    private static let recordType = "CaptureEvent"
    private static let lineField = "line"
    /// The one record that isn't an event: the copy's id.
    private static let copyRecord = CKRecord.ID(recordName: "copy", zoneID: zone)
    private static let copyType = "CaptureCopy"
    private static let copyField = "copy_id"

    /// As Tsurukame-iCloud.entitlements names it. Made only when it is used, never when the Sync
    /// page asks whether this build has iCloud: CloudKit stops the app if the entitlement is
    /// missing.
    private var container: CKContainer {
      CKContainer(identifier: "iCloud." + (Bundle.main.bundleIdentifier ?? ""))
    }

    private var database: CKDatabase { container.privateCloudDatabase }

    func account() async throws -> String {
      try await translated {
        switch try await container.accountStatus() {
        case .available: break
        case .temporarilyUnavailable:
          throw CloudProblem.failed("iCloud needs you to sign in again. Open the Settings app.")
        case .restricted: throw CloudProblem.failed("iCloud isn't allowed on this device.")
        case .noAccount: throw CloudProblem.signedOut
        case .couldNotDetermine: throw CloudProblem.failed("iCloud could not be reached.")
        @unknown default: throw CloudProblem.failed("iCloud could not be reached.")
        }
        return try await container.userRecordID().recordName
      }
    }

    func copyId() async throws -> String? {
      do {
        return try await translated {
          try await database.record(for: Self.copyRecord)[Self.copyField] as? String
        }
      } catch CloudProblem.gone(keysReset: false) {
        return nil
      }
    }

    func make() async throws -> String {
      try await translated {
        let made = try await database.modifyRecordZones(saving: [CKRecordZone(zoneID: Self.zone)],
                                                        deleting: [])
        _ = try made.saveResults[Self.zone]?.get()
      }
      let record = CKRecord(recordType: Self.copyType, recordID: Self.copyRecord)
      let id = UUID().captureString
      record[Self.copyField] = id
      do {
        _ = try await database.save(record)
      } catch let error as CKError where error.code == .serverRecordChanged {
        // Another phone made it at the same moment.
        if let theirs = try await copyId() { return theirs }
        throw Self.problem(error)
      } catch let error as CKError {
        throw Self.problem(error)
      }
      return id
    }

    func delete() async throws {
      do {
        try await translated {
          let done = try await database.modifyRecordZones(saving: [], deleting: [Self.zone])
          _ = try done.deleteResults[Self.zone]?.get()
        }
      } catch CloudProblem.gone {} // there was none
    }

    func save(_ events: [CaptureStore.Unsent]) async throws {
      let records = events.map { event -> CKRecord in
        let record = CKRecord(recordType: Self.recordType,
                              recordID: CKRecord.ID(recordName: event.id, zoneID: Self.zone))
        record.encryptedValues[Self.lineField] = event.line
        return record
      }
      try await translated {
        // `allKeys`: one already there is written over with the same line, not a conflict.
        let saved = try await database.modifyRecords(saving: records, deleting: [],
                                                     savePolicy: .allKeys, atomically: true)
        for result in saved.saveResults.values { _ = try result.get() }
      }
    }

    func page(after cursor: Any?) async throws -> CloudPage {
      try await translated {
        let changes = try await database
          .recordZoneChanges(inZoneWith: Self.zone, since: cursor as? CKServerChangeToken)
        let lines = try changes.modificationResultsByID.values.compactMap { result -> String? in
          let record = try result.get().record
          guard record.recordType == Self.recordType else { return nil }
          guard let line = record.encryptedValues[Self.lineField] as? String else {
            throw CloudProblem.failed("One of iCloud's events could not be read.")
          }
          return line
        }
        return CloudPage(lines: lines, next: changes.moreComing ? changes.changeToken : nil)
      }
    }

    private func translated<T>(_ work: () async throws -> T) async throws -> T {
      do {
        return try await work()
      } catch let error as CKError {
        throw Self.problem(error)
      }
    }

    static func problem(_ error: CKError) -> CloudProblem {
      switch error.code {
      case .notAuthenticated: return .signedOut
      case .quotaExceeded: return .full
      case .limitExceeded: return .tooLarge
      // `unknownItem`: a zone with no copy id, whose making was cut off.
      case .userDeletedZone, .unknownItem: return .gone(keysReset: false)
      case .zoneNotFound:
        return .gone(keysReset: error.userInfo[CKErrorUserDidResetEncryptedDataKey] != nil)
      case .networkUnavailable, .networkFailure:
        return .failed("iCloud could not be reached. It will try again after the next review.")
      case .serviceUnavailable, .requestRateLimited, .zoneBusy:
        if let seconds = error.retryAfterSeconds { return .busy(seconds: max(1, seconds)) }
        return .failed("iCloud is busy. It will try again after the next review.")
      case .partialFailure:
        if let seconds = error.retryAfterSeconds { return .busy(seconds: max(1, seconds)) }
        // An atomic batch fails whole: the others only say that one of them did.
        let errors = (error.partialErrorsByItemID ?? [:]).values.compactMap { $0 as? CKError }
        guard let first = errors.first(where: { $0.code != .batchRequestFailed }) else {
          return .failed(error.localizedDescription)
        }
        return problem(first)
      default: return .failed(error.localizedDescription)
      }
    }
  }
#endif
