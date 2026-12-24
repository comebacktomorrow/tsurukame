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

import CommonCrypto
import WaniKaniAPI
import XCTest

/// The drawing prototype (Draw/): that the judge is Sumi's own and still tells the pairs apart,
/// which kanji may be drawn, which look-alike is chosen, and that a drawing stays on the phone.
/// Subjects, meanings and logs are made up; the strokes are KanjiVG's.
class DrawTest: XCTestCase {
  private var directory: URL!
  private var store: CaptureStore!
  private var savedPlan: TestPlan?
  private static let data = DrawData.shared
  private static let judge = data.flatMap { DrawJudge(data: $0) }
  private let side: CGFloat = 377
  private let pointsPerMm: CGFloat = 6.04

  override func setUpWithError() throws {
    savedPlan = TestPlan.current
    directory = FileManager.default.temporaryDirectory
      .appendingPathComponent("draw-test-\(UUID().uuidString)", isDirectory: true)
    store = try XCTUnwrap(CaptureStore(databaseURL: directory.appendingPathComponent("c.sqlite"),
                                       deviceSeed: "test"))
  }

  override func tearDown() {
    TestPlan.current = savedPlan
    store = nil
    try? FileManager.default.removeItem(at: directory)
  }

  // MARK: - The judge

  private func ios(_ path: String) -> URL {
    URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
      .appendingPathComponent(path)
  }

  func testTheBundledFilesAreThePinnedOnes() throws {
    struct Pins: Decodable {
      var format: String
      var commit: String
      var files: [String: String]
    }
    let pins = try JSONDecoder().decode(Pins.self, from: Data(contentsOf: XCTUnwrap(Bundle.main
        .url(forResource: "draw-pins", withExtension: "json"))))
    XCTAssertEqual(pins.format, "draw_pins_v1")
    XCTAssertEqual(pins.commit.count, 40)
    XCTAssertEqual(Set(pins.files.keys), ["draw-judge.js", "draw-tells.json", "draw-strokes.json"])
    for (name, pinned) in pins.files {
      let url = try XCTUnwrap(Bundle.main.url(forResource: name, withExtension: nil), name)
      let data = try Data(contentsOf: url)
      XCTAssertEqual(sha256(data), pinned, name)
      XCTAssertEqual(data, try Data(contentsOf: ios("Draw/Data/\(name)")), name)
    }
  }

  private func sha256(_ data: Data) -> String {
    var hash = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    data.withUnsafeBytes { _ = CC_SHA256($0.baseAddress, CC_LONG(data.count), &hash) }
    return hash.map { String(format: "%02x", $0) }.joined()
  }

  /// The model of a kanji as a drawing in the square.
  private func ink(_ character: String) throws -> [[CGPoint]] {
    let model = try XCTUnwrap(Self.judge).model(character)
    XCTAssertFalse(model.isEmpty, character)
    return model.map { $0.map { CGPoint(x: $0.x * side, y: $0.y * side) } }
  }

  private func judged(_ drawn: String, as asked: String) throws -> DrawJudge.Result {
    try XCTUnwrap(Self.judge?.judge(ink(drawn), as: asked, against: drawn == asked ? "未" : drawn,
                                    side: side, pointsPerMm: pointsPerMm))
  }

  func testAModelPassesForItself() throws {
    let result = try judged("末", as: "末")
    XCTAssertTrue(result.shape)
    XCTAssertTrue(result.orderOk)
    XCTAssertGreaterThan(result.score, 95)
    XCTAssertEqual(result.strokes.map(\.user), [0, 1, 2, 3, 4])
    XCTAssertEqual(result.tells.first { $0.char == "未" }?.verdict, "own")
    XCTAssertEqual(DrawVerdict(result, partner: "未"), .right)
  }

  func testALookAlikePassesButReadsAsTheOther() throws {
    for (drawn, asked) in [("未", "末"), ("士", "土"), ("牛", "午"), ("堤", "提")] {
      let result = try judged(drawn, as: asked)
      XCTAssertTrue(result.shape, "\(drawn) passes for \(asked)")
      XCTAssertEqual(result.tells.first { $0.char == drawn }?.verdict, "other", drawn)
      let verdict = DrawVerdict(result, partner: drawn)
      XCTAssertEqual(verdict, .looksLike, drawn)
      XCTAssertEqual(DrawWords.verdict(verdict, result, drawn: 0, partner: drawn),
                     "Looks like \(drawn)")
    }
  }

  /// The look-alike is asked for from memory after the copy, so the copy's verdict can't show it.
  func testTheCopysWordsNeverShowTheLookAlike() throws {
    for (drawn, asked) in [("未", "末"), ("士", "土"), ("待", "持"), ("末", "末")] {
      let result = try judged(drawn, as: asked)
      for verdict in [DrawVerdict(result, partner: drawn), .looksLike, .isOther, .right, .order,
                      .wrong, .unjudged] {
        let words = DrawWords.copied(verdict, result, drawn: result.strokes.count)
        XCTAssertFalse(words.isEmpty)
        XCTAssertTrue(words.unicodeScalars.allSatisfy { $0.value < 0x3000 }, words)
      }
    }
  }

  func testADifferentKanjiFails() throws {
    let result = try judged("待", as: "持")
    XCTAssertFalse(result.shape)
    XCTAssertEqual(DrawVerdict(result, partner: "待"), .wrong)
  }

  func testOrderMissingStrokesAndNothing() throws {
    let strokes = try ink("末"), judge = try XCTUnwrap(Self.judge)
    func judged(_ strokes: [[CGPoint]]) -> DrawJudge.Result? {
      judge.judge(strokes, as: "末", against: "未", side: side, pointsPerMm: pointsPerMm)
    }
    let swapped = judged([strokes[1], strokes[0]] + strokes[2...])
    XCTAssertEqual(DrawVerdict(swapped, partner: "未"), .order)
    let short = judged(Array(strokes.dropLast()))
    XCTAssertEqual(DrawVerdict(short, partner: "未"), .wrong)
    XCTAssertEqual(DrawWords.verdict(.wrong, short, drawn: 4, partner: "未"),
                   "4 strokes, but it has 5")
    XCTAssertEqual(judged([])?.shape, false)
    // A touch is not a stroke.
    let touched = judged(strokes + [[CGPoint(x: 9, y: 9), CGPoint(x: 10, y: 9)]])
    XCTAssertEqual(touched?.dropped, [5])
    XCTAssertEqual(DrawVerdict(touched, partner: "未"), .right)
  }

  func testWhatTellsAPairApart() throws {
    let data = try XCTUnwrap(Self.data)
    func words(_ a: String, _ b: String) -> String? {
      DrawWords.telling(data.tells(a, against: b))?.words
    }
    func stroke(_ a: String, _ b: String) -> Int? {
      DrawWords.telling(data.tells(a, against: b))?.stroke
    }
    XCTAssertEqual(words("末", "未"), "Stroke 1 is longer than stroke 2")
    XCTAssertEqual(words("未", "末"), "Stroke 2 is longer than stroke 1")
    XCTAssertEqual(stroke("末", "未"), 0)
    XCTAssertEqual(stroke("未", "末"), 1)
    XCTAssertEqual(words("牛", "午"), "Stroke 4 goes through stroke 2")
    XCTAssertEqual(words("午", "牛"), "Stroke 4 starts at stroke 2")
    XCTAssertEqual(words("提", "堤"), "Stroke 2 goes through stroke 3")
    XCTAssertEqual(words("堤", "提"), "Stroke 2 doesn’t go through stroke 3")
    XCTAssertNil(words("末", "持"))
  }

  // MARK: - Which kanji may be drawn

  /// Each test that asks for it calls `needsPlan` first.
  private var plan: TestPlan { get throws { try XCTUnwrap(TestPlan.current) } }

  /// The day after round 7's last, and the last, from the plan.
  private func lastDay() throws -> String { try XCTUnwrap(plan.tests["round_7"]?.to) }

  private func noon(_ day: String, plus days: Double = 0) -> Date {
    LeechRules.date(LeechRules.parseInstant("\(day)T12:00:00.000Z")!)
      .addingTimeInterval(days * 86400)
  }

  private func may(_ change: (inout DrawEligibility.Item) -> Void, on day: String,
                   _ plan: TestPlan?) -> Bool {
    var item = DrawEligibility.Item(started: true, stage: 7, passed: true, leechScore: 0.2,
                                    leechMember: false, held: false, dueSoon: false,
                                    healthHidden: { false })
    change(&item)
    return DrawEligibility.mayDraw(item, today: day, plan: plan)
  }

  func testOnlyBurnedKanjiUntilRound7IsOver() throws {
    try needsPlan(anyPlan: true)
    let last = try lastDay(), after = CaptureStore.day(for: noon(last, plus: 1))
    let plan = try self.plan
    XCTAssertFalse(may({ _ in }, on: last, plan), "its last day still counts")
    XCTAssertTrue(may({ _ in }, on: after, plan))
    XCTAssertTrue(may({ $0.stage = 9 }, on: last, plan))
    // Burned needs nothing else, not even its log.
    XCTAssertTrue(may({
      $0.stage = 9
      $0.leechScore = nil
      $0.healthHidden = {
        XCTFail("not asked")
        return true
      }
      $0.dueSoon = true
    }, on: last, plan))
    XCTAssertFalse(may({ $0.stage = 1 }, on: last, plan), "brought back from burned")
  }

  func testWithoutAPlanOnlyBurnedKanji() {
    XCTAssertFalse(may({ _ in }, on: "2099-01-01", nil))
    XCTAssertTrue(may({ $0.stage = 9 }, on: "2099-01-01", nil))
  }

  func testWhatIsNeverDrawnAfterwards() throws {
    try needsPlan(anyPlan: true)
    let day = "2099-01-01", plan = try self.plan
    XCTAssertFalse(may({ $0.started = false }, on: day, plan), "not started")
    XCTAssertFalse(may({ $0.stage = 0 }, on: day, plan), "a lesson")
    XCTAssertFalse(may({ $0.stage = nil }, on: day, plan))
    XCTAssertFalse(may({ $0.healthHidden = { true } }, on: day, plan), "a test is reading it")
    XCTAssertFalse(may({ $0.leechScore = 1 }, on: day, plan), "at the leech threshold")
    XCTAssertTrue(may({ $0.leechScore = 0.99 }, on: day, plan))
    XCTAssertFalse(may({ $0.leechScore = nil }, on: day, plan), "never right, or not known")
    XCTAssertFalse(may({ $0.leechMember = true }, on: day, plan), "still a leech")
    XCTAssertFalse(may({ $0.stage = 4 }, on: day, plan), "fallen, not back at Guru")
    XCTAssertTrue(may({
      $0.stage = 4
      $0.passed = false
    }, on: day, plan), "on its first way up")
    XCTAssertFalse(may({ $0.held = true }, on: day, plan))
    XCTAssertFalse(may({ $0.dueSoon = true }, on: day, plan))
  }

  // MARK: - From the cache and the log

  private func kanji(_ id: Int64, _ character: String, _ meaning: String, _ reading: String,
                     similar: String = "") -> TKMSubject {
    var subject = TKMSubject()
    subject.id = id
    subject.japanese = character
    var m = TKMMeaning()
    m.meaning = meaning
    m.type = .primary
    subject.meanings = [m]
    var r = TKMReading()
    r.reading = reading
    r.isPrimary = true
    subject.readings = [r]
    var k = TKMKanji()
    k.visuallySimilarKanji = similar
    subject.kanji = k
    return subject
  }

  /// A cache with only these kanji in it.
  private final class Client: FakeLocalCachingClient {
    var statistics = [Int64: TKMReviewStatistic]()
    override func getSubject(id: Int64) -> TKMSubject? { subjectsById[id] }
    override func getSubject(japanese: String, type: TKMSubject.TypeEnum) -> TKMSubject? {
      subjectsById.values.first { $0.japanese == japanese && $0.subjectType == type }
    }

    override func getAssignment(subjectId: Int64) -> TKMAssignment? {
      assignmentsBySubjectId[subjectId]
    }

    override func getAllReviewStatistics() -> [Int64: TKMReviewStatistic] { statistics }
  }

  private func client(_ kanji: [(TKMSubject, stage: Int)]) -> Client {
    let client = Client()
    client.subjectsById = Dictionary(uniqueKeysWithValues: kanji.map { ($0.0.id, $0.0) })
    for (subject, stage) in kanji {
      var a = TKMAssignment()
      a.id = subject.id
      a.subjectID = subject.id
      a.subjectType = .kanji
      a.srsStageNumber = Int32(stage)
      a.startedAt = 1_600_000_000
      a.passedAt = 1_600_500_000
      if stage == 9 { a.burnedAt = 1_620_000_000 }
      if stage < 9 { a.availableAt = .max } // 2038
      client.assignmentsBySubjectId[subject.id] = a
      var s = TKMReviewStatistic()
      s.meaningCorrect = 8
      s.meaningCurrentStreak = 8
      s.meaningMaxStreak = 8
      s.readingCorrect = 8
      s.readingCurrentStreak = 8
      s.readingMaxStreak = 8
      client.statistics[subject.id] = s
    }
    return client
  }

  private func pair(_ subject: TKMSubject, _ client: Client, now: Date = Date()) throws
    -> DrawPair? {
    try DrawPair.find(for: subject, client: client, store: store, data: XCTUnwrap(Self.data),
                      now: now)
  }

  /// Answers in the log, right unless `typed` is given.
  private func log(_ subject: Int64, _ day: String, typed: String? = nil,
                   axis: String = "meaning", count: Int = 1) {
    for _ in 0 ..< count {
      let answer = AnswerPayload(subjectId: subject, axis: axis, submittedText: typed ?? "x",
                                 rawText: typed ?? "x", checkerResult: nil,
                                 isCorrect: typed == nil, marked: true,
                                 acceptedAnswersSnapshot: nil, encounterId: "e", sessionId: "s",
                                 context: "normal", practiceSession: false, attemptIndex: 0,
                                 presentedAt: noon(day), firstInputAt: nil, editTrail: [],
                                 editTrailTruncated: nil, ankiCombined: nil, skippedVia: nil,
                                 assignment: AssignmentSnapshot(srsStage: 5))
      store.append(TrialPayload(answer), at: noon(day))
    }
  }

  /// A log long enough to judge an item's health by, with nothing in it of the kanji here.
  private func longLog() { log(99, "2026-10-01", count: 300) }

  func testAnItemARunningTestReadsIsNotDrawn() throws {
    try needsPlan()
    let end = kanji(1, "末", "Made-up one", "あ"), not = kanji(2, "未", "Made-up two", "い")
    let cache = client([(end, 6), (not, 9)])
    let plan = try self.plan
    let after = try noon(lastDay(), plus: 2)
    let shaky = try XCTUnwrap(plan.tests["shaky_climb"]?.to)
    XCTAssertLessThan(CaptureStore.day(for: after), shaky, "the hold outlasts round 7")
    longLog()
    let may = { (now: Date) in
      DrawEligibility.Reader(client: cache, store: self.store, now: now).mayDraw(1)
    }
    XCTAssertTrue(may(after), "nothing holds it")
    XCTAssertFalse(try may(noon(lastDay())), "round 7 is still on")
    let before = HealthHold.shakyClimbCut.addingTimeInterval(-5 * 86400)
    store.append(EncounterResultPayload(subjectId: 1, assignmentId: 1, status: "submitted",
                                        createdAt: before, meaningWrongCount: 0,
                                        readingWrongCount: 0,
                                        after: AssignmentSnapshot(srsStage: 6, passedAt: before)),
                 at: before)
    XCTAssertFalse(may(after), "one the test reads")
    XCTAssertNil(try pair(end, cache, now: after))
    XCTAssertNil(try pair(not, cache, now: after), "nor as a look-alike")
    TestPlan.current = nil
    XCTAssertFalse(may(noon("2099-01-01")), "no plan")
    XCTAssertTrue(DrawEligibility.Reader(client: cache, store: store).mayDraw(2), "burned")
  }

  func testLeechesAndHeldItemsAreNotDrawn() throws {
    try needsPlan(anyPlan: true)
    let cache = client([(kanji(1, "末", "Made-up one", "あ"), 6)])
    let after = noon("2037-01-01")
    longLog()
    let may = { DrawEligibility.Reader(client: cache, store: self.store, now: after).mayDraw(1) }
    XCTAssertTrue(may())
    store.recordLeeches([1: .init(member: true, stage: 6)], threshold: 1)
    XCTAssertFalse(may(), "in the leeches")
    store.recordLeeches([:], threshold: 1)
    XCTAssertTrue(may())
    for arm in ["reinforce", "none"] {
      store.heldFalls = [1: CaptureStore.HeldFall(subjectId: 1, arm: arm, missAt: 0)]
      XCTAssertFalse(may(), arm)
    }
    store.heldFalls = [:]
    XCTAssertTrue(may())
    cache.statistics[1]?.meaningIncorrect = 9
    cache.statistics[1]?.meaningCurrentStreak = 1
    XCTAssertFalse(may(), "over the threshold")
    cache.statistics[1] = nil
    XCTAssertFalse(may())
    cache.statistics[1] = client([(kanji(1, "末", "Made-up one", "あ"), 6)]).statistics[1]
    XCTAssertTrue(may())
    store.insertPlan(CaptureStore.Plan(planId: "p", subjectId: 1, track: "d26", axes: ["meaning"],
                                       opensAt: 0, closesAt: 1))
    XCTAssertFalse(may(), "practice is owed on it")
  }

  /// The rule and the two days are practice's: `PracticeIndex.dueSoon`.
  func testNeitherOfAPairIsDrawnWhenItsReviewIsNear() throws {
    try needsPlan(anyPlan: true)
    let end = kanji(1, "末", "Made-up one", "あ"), not = kanji(2, "未", "Made-up two", "い")
    let after = noon("2037-01-01"), hour = 3600.0
    longLog()
    let window = PracticeIndex.dueSoonWithin
    for id in [Int64(1), 2] {
      let cache = client([(end, 6), (not, 6)])
      let found = { (due: Date) -> (DrawPair?, DrawPair?) in
        cache.assignmentsBySubjectId[id]?.availableAt = Int32(due.timeIntervalSince1970)
        return try (self.pair(end, cache, now: after), self.pair(not, cache, now: after))
      }
      for due in [-24 * hour, 0, hour, window - hour, window] {
        let (one, two) = try found(after.addingTimeInterval(due))
        XCTAssertNil(one, "\(id) due in \(due / hour) h")
        XCTAssertNil(two, "\(id) due in \(due / hour) h")
      }
      for due in [window + 1, window + hour] {
        let (one, two) = try found(after.addingTimeInterval(due))
        XCTAssertEqual(one?.partner.character, "未", "\(id) due in \(due / hour) h")
        XCTAssertEqual(two?.partner.character, "末", "\(id) due in \(due / hour) h")
      }
      cache.assignmentsBySubjectId[id]?.clearAvailableAt()
      XCTAssertNil(try pair(end, cache, now: after), "no telling when \(id)'s review is")
      XCTAssertNil(try pair(not, cache, now: after), "no telling when \(id)'s review is")
    }
    // Burned: no review is near, whatever the date says.
    let cache = client([(end, 9), (not, 9)])
    for id in [Int64(1), 2] {
      cache.assignmentsBySubjectId[id]?.availableAt = Int32(after.timeIntervalSince1970)
    }
    XCTAssertNotNil(try pair(end, cache, now: after))
  }

  // MARK: - The look-alike

  func testChoosing() {
    var asked = [String]()
    let choose = { (known: [String], similar: [String], usable: Set<String>,
                    counts: [String: Int]) in
        DrawPair.choose(known: known, similar: similar, usable: usable.contains) {
          asked = $0
          return counts
        }
    }
    XCTAssertEqual(choose(["a", "b", "c"], ["z"], ["a", "b", "c", "z"], ["b": 1, "c": 3]), "c")
    XCTAssertEqual(asked, ["a", "b", "c"])
    XCTAssertEqual(choose(["a", "b", "c"], ["z"], ["a", "b", "z"], ["b": 1, "c": 3]), "b")
    XCTAssertEqual(choose(["a", "b"], ["z"], ["a", "b", "z"], [:]), "a")
    XCTAssertEqual(choose(["a", "b"], ["b"], ["a", "b"], ["a": 2, "b": 2]), "a", "the first of two")
    XCTAssertEqual(choose(["a"], ["y", "z"], ["z"], [:]), "z", "WaniKani's, if none of the table's")
    XCTAssertNil(choose(["a"], ["z"], [], [:]))
  }

  func testThePairForAPage() throws {
    let earth = kanji(1, "土", "Made-up one", "あ"), man = kanji(2, "士", "Made-up two", "い")
    let craft = kanji(3, "工", "Made-up three", "う")
    let cache = client([(earth, 9), (man, 9), (craft, 9)])
    XCTAssertEqual(try pair(earth, cache)?.partner.character, "士", "the closest in the table")
    XCTAssertEqual(try pair(earth, cache)?.partner.meaning, "Made-up two")
    // 工's meaning typed for 土, once, and 土's reading for 工.
    log(1, "2026-01-02", typed: "made-up three ")
    log(3, "2026-01-03", typed: "ア", axis: "reading")
    XCTAssertEqual(DrawPair.confusions(of: earth, with: [man, craft], store: store), ["工": 2])
    XCTAssertEqual(try pair(earth, cache)?.partner.character, "工", "the one mixed up with it")
    cache.assignmentsBySubjectId[3]?.srsStageNumber = 5
    XCTAssertEqual(try pair(earth, cache)?.partner.character, "士", "工 may not be drawn")
    cache.assignmentsBySubjectId[2] = nil
    XCTAssertNil(try pair(earth, cache), "no look-alike, no button")
  }

  func testWaniKanisSimilarKanjiAndMeaningsThatDoNotTell() throws {
    let hold = kanji(1, "持", "Made-up one", "あ", similar: "待")
    let wait = kanji(2, "待", "Made-up two", "い")
    let cache = client([(hold, 9), (wait, 9)])
    XCTAssertTrue(Self.data?.tells("持", against: "待").isEmpty ?? false)
    XCTAssertEqual(try pair(hold, cache)?.partner.character, "待")
    cache.subjectsById[2] = kanji(2, "待", "made-up one", "い")
    XCTAssertNil(try pair(hold, cache), "the same prompt for both")
  }

  // MARK: - A session, and its log

  private let endAndNot = DrawPair(kanji: .init(subjectId: 1, character: "末", meaning: "End"),
                                   partner: .init(subjectId: 2, character: "未",
                                                  meaning: "Not yet"))

  func testTheStepsAndTheirPrompts() {
    var session = DrawSession(pair: endAndNot) { $0.reversed() }
    XCTAssertEqual(session.prompt, "Copy: end")
    XCTAssertEqual(session.current?.character, "末")
    session.next()
    XCTAssertEqual(session.prompt, "Draw: not yet")
    session.next()
    XCTAssertEqual(session.prompt, "Draw: end")
    session.next()
    XCTAssertEqual(session.step, .results)
    XCTAssertNil(session.current)
    session.again { $0 }
    XCTAssertEqual(session.step, .memory(0), "the copy isn't asked for again")
    XCTAssertEqual(session.prompt, "Draw: end")
  }

  func testADrawingIsKeptOnThePhoneAndNotInTheCaptureLog() throws {
    let drawings = try XCTUnwrap(DrawStore(url: directory.appendingPathComponent("d.sqlite")))
    let events = store.stats().eventCount
    let shared = CaptureStore.shared?.stats().eventCount
    var session = DrawSession(pair: endAndNot) { $0 }
    session.next()
    var drawing = DrawSession.Drawing()
    drawing.strokes = try ink("未").enumerated().map { i, stroke in
      DrawStore.Stroke(touch: "finger", points: stroke.enumerated().map {
        [Double($1.x), Double($1.y), Double(i * 500 + $0 * 8)]
      })
    }
    drawing.side = side
    drawing.pointsPerMm = pointsPerMm
    drawing.undos = 2
    drawing.clears = 1
    var record = try XCTUnwrap(session.judged(drawing, by: Self.judge, source: "abc"))
    XCTAssertTrue(drawings.save(record))
    session.keep(record)
    XCTAssertEqual(session.results["末"], record)

    session.next()
    let gaveUp = try XCTUnwrap(session.judged(.init(gaveUp: true), by: Self.judge, source: "abc"))
    XCTAssertEqual(gaveUp.verdict, .gaveUp)
    XCTAssertEqual(gaveUp.pairId, record.pairId)
    XCTAssertTrue(drawings.save(gaveUp))

    // The switch changes its own drawing's line and adds none.
    record.judgeWrong = true
    XCTAssertTrue(drawings.save(record))
    XCTAssertEqual(drawings.count, 2)
    let file = directory.appendingPathComponent("out.jsonl")
    try drawings.writeEverything(to: file)
    let lines = try String(contentsOf: file, encoding: .utf8).split(separator: "\n")
    XCTAssertEqual(lines.count, 2)
    let line = try XCTUnwrap(JSONSerialization
      .jsonObject(with: Data(lines[0].utf8)) as? [String: Any])
    XCTAssertEqual(line["format"] as? String, "drawing_v1")
    XCTAssertEqual(line["char"] as? String, "末")
    XCTAssertEqual(line["partner"] as? String, "未")
    XCTAssertEqual(line["step"] as? String, "memory")
    XCTAssertEqual(line["prompt"] as? String, "Draw: end")
    XCTAssertEqual(line["verdict"] as? String, "looks_like")
    XCTAssertEqual(line["judge_wrong"] as? Bool, true)
    XCTAssertEqual(line["judge_source"] as? String, "abc")
    XCTAssertEqual(line["undos"] as? Int, 2)
    XCTAssertEqual(line["clears"] as? Int, 1)
    XCTAssertEqual(try XCTUnwrap(line["cell_mm"] as? Double), 62.4, accuracy: 0.1)
    XCTAssertEqual((line["strokes"] as? [[String: Any]])?.count, 5)
    let result = try XCTUnwrap(line["result"] as? [String: Any])
    XCTAssertEqual((result["strokes"] as? [Any])?.count, 5)
    XCTAssertNotNil(result["tells"])

    XCTAssertEqual(store.stats().eventCount, events)
    XCTAssertEqual(CaptureStore.shared?.stats().eventCount, shared)
  }
}
