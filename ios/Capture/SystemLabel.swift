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
import WaniKaniAPI

// FORK-ONLY. Stage 6 (CAPTURE.md section 2.8): the device's own label for a wrong reading, as the
// post-review summary shows it when `CaptureSettings.showSystemLabels` is on.

/// The kana diff against the nearest accepted reading (practice-sink KANA-DIFF.md). The sink
/// recomputes it from the attempt's own row; a disagreement is a cross-language bug.
struct SystemLabel: Encodable, Equatable {
  /// The accepted reading it was diffed against.
  var against: String
  var near: Bool
  var edits: [KanaDiff.Edit]
}

extension CaptureSession.ReviewedAttempt {
  /// The kana diff against the nearest accepted reading (practice-sink KANA-DIFF.md), primary
  /// readings first. Readings only: the meaning axis has no device label yet.
  var systemLabel: SystemLabel? {
    guard axis == .reading else { return nil }
    let readings = (accepted.primary ?? []) + (accepted.alternate ?? [])
    guard let d = KanaDiff.diff(accepted: readings, typed: submittedText) else { return nil }
    return SystemLabel(against: d.target, near: d.near, edits: d.edits)
  }
}

extension SystemLabel {
  /// "う dropped: vowel length · さ→ざ: voicing", or "not close to は".
  var summary: String {
    guard near else { return "not close to \(against)" }
    return edits.map { edit in
      let what: String
      switch edit.op {
      case "del": what = "\(edit.target) dropped"
      case "ins": what = "\(edit.typed) added"
      default: what = "\(edit.target)→\(edit.typed)"
      }
      let names = edit.labels.compactMap(SystemLabel.name)
      return names.isEmpty ? what : "\(what): \(names.joined(separator: ", "))"
    }.joined(separator: " · ")
  }

  private static func name(_ label: String) -> String? {
    switch label {
    case "vowel_length": return "vowel length"
    case "vowel_quality": return "vowel"
    case "voicing": return "voicing"
    case "small_kana": return "small kana"
    case "yoon": return "contraction"
    case "same_sound": return "same sound, other spelling"
    case "gemination": return "small っ"
    case "nasal": return "ん"
    case "transposed": return "swapped"
    case "consonant": return "consonant"
    case "different": return "different mora"
    default: return nil // dropped_mora, added_mora: the edit's own wording says it
    }
  }
}

// MARK: - What the summary shows (2026-09-24)

extension SystemLabel {
  /// A few words (David, 2026-09-24: "saying 'Vowel extension' is enough"): the kind of each of
  /// the first two edits, or "Different reading" when the typed kana are not near. Since
  /// 2026-10-04 each says what changed ("Different vowel (が → げ)", "Vowel extension (+う)"):
  /// David couldn't tell a vowel change from a lengthening or rendaku by the name alone.
  var short: String {
    guard near else { return "Different reading" }
    if edits.count > 2 { return "Several sounds" }
    var names = [String]()
    for edit in edits {
      let detail = Self.change(edit)
      // "Vowel" alone read like a lengthening (practice-sink readingsplit.js mirrors shortName, so
      // the longer name is given here, on screen only).
      let kind = Self.shortName(edit) == "Vowel" ? "Different vowel" : Self.shortName(edit)
      let name = kind + (detail.map { " (\($0))" } ?? "")
      if !names.contains(name) { names.append(name) }
    }
    return names.joined(separator: " · ")
  }

  /// The kana an edit changes: "が → げ", "+う", "−う"; nil when there is nothing to show.
  static func change(_ edit: KanaDiff.Edit) -> String? {
    switch edit.op {
    case "sub", "swap":
      return edit.target.isEmpty || edit.typed.isEmpty ? nil : "\(edit.target) → \(edit.typed)"
    case "ins":
      return edit.typed.isEmpty ? nil : "+\(edit.typed)"
    case "del":
      return edit.target.isEmpty ? nil : "−\(edit.target)"
    default:
      return nil
    }
  }

  static func shortName(_ edit: KanaDiff.Edit) -> String {
    let labels = Set(edit.labels)
    if labels.contains("vowel_length") {
      switch edit.op {
      case "ins": return "Vowel extension"
      case "del": return "Vowel shortened"
      default: return "Vowel length"
      }
    }
    if labels.contains("voicing") { return "Voicing" }
    if labels.contains("small_kana") { return "Small kana" }
    if labels.contains("yoon") { return "Contraction" }
    if labels.contains("same_sound") { return "Same sound, other spelling" }
    if labels.contains("gemination") { return "Small っ" }
    if labels.contains("nasal") {
      switch edit.op {
      case "ins": return "ん added"
      case "del": return "ん dropped"
      default: return "ん"
      }
    }
    if labels.contains("transposed") { return "Swapped order" }
    if labels.contains("vowel_quality") { return "Vowel" }
    if labels.contains("consonant") { return "Consonant" }
    switch edit.op {
    case "del": return "Sound dropped"
    case "ins": return "Sound added"
    default: return "Different sound"
    }
  }
}

/// The label the post-review summary shows for one wrong attempt, and what is recorded with an
/// account given while it was on screen.
struct ShownLabel: Equatable {
  let text: String
  /// For a reading, the kana diff behind it, recorded so the sink can recompute and check it.
  let kana: SystemLabel?
  /// `device`, or `sink` when the sink's labels service made it (a meaning's nearness in
  /// English, which needs its language model), with that service's version.
  var source = "device"
  var version: String? = nil
  /// The item the label names, when it names one ("Same reading as 束", "Kanji's meaning (資)"):
  /// what Yes to "Is that what happened?" records as `chosen` (pair screen v2).
  var names: Int64? = nil

  /// One wrong attempt in five is shown without a label (David, 2026-09-24): an account given
  /// with a label on screen is steered by it, and the unlabelled ones are what the labels are
  /// measured against. Chosen from the attempt's own id, so it is fixed and needs no state.
  static func isInUnlabelledSample(_ attemptId: UUID) -> Bool {
    attemptId.uuid.0 % 5 == 0
  }

  /// Nil when there is nothing to say: a give-up, or a meaning that matches no other item.
  /// - Readings: the kana diff's words when near an accepted reading; otherwise "Same reading as
  ///   X" when the kana are exactly a learnt item's reading, or "Different reading".
  /// - Meanings: another learnt item's exact English, named by how the two are built: "Kanji's
  ///   meaning (資)" for a word's own kanji (M5), "Longer word's meaning (丁度いい)", or "Same
  ///   English as 域".
  static func make(for attempt: CaptureSession.ReviewedAttempt, asked: TKMSubject,
                   provider: CandidateProvider?) -> ShownLabel? {
    let blank = provider?.isBlank(attempt.rawText, axis: attempt.axis, asked: asked)
      ?? CandidateProvider.isGiveUp(attempt.rawText)
    guard !blank else { return nil }
    let exact: CandidateSource = attempt.axis == .reading ? .readingExact : .meaningExact
    let other = provider.flatMap { provider -> TKMSubject? in
      // One tap kana: the look-alike it was let through for (2026-11-29).
      if attempt.axis == .reading,
         let id = provider.oneKanaLookAlikes(attempt.rawText, asked: asked).first {
        return provider.subject(id)
      }
      return provider.ranked(provider.candidates(forTypedText: attempt.rawText, axis: attempt.axis,
                                                 askedSubjectId: asked.id),
                             askedSubjectId: asked.id)
        .first { $0.sources.contains(exact) }
        // A radical is named as the kanji drawn the same, as its folded tile is (v9).
        .flatMap { provider.subject(provider.asTileShowsIt($0.subjectId, asked: asked.id)!) }
    }
    if attempt.axis == .reading {
      guard let kana = attempt.systemLabel else { return nil }
      if !kana.near, let other = other {
        return ShownLabel(text: "Same reading as \(other.japanese)", kana: kana, names: other.id)
      }
      return ShownLabel(text: kana.short, kana: kana)
    }
    guard let other = other else { return nil }
    let mine = asked.japanese, theirs = other.japanese
    if !theirs.isEmpty, mine.contains(theirs) {
      let kind = other.subjectType == .kanji ? "Kanji" : "Part"
      return ShownLabel(text: "\(kind)'s meaning (\(theirs))", kana: nil, names: other.id)
    }
    if !mine.isEmpty, theirs.contains(mine) {
      return ShownLabel(text: "Longer word's meaning (\(theirs))", kana: nil, names: other.id)
    }
    return ShownLabel(text: "Same English as \(theirs)", kana: nil, names: other.id)
  }
}

// MARK: - When there is no label (2026-11-30)

/// Why a wrong attempt's card has no label, when it has none for a reason. Recorded with the
/// account given on that card (`label_absent`, practice-sink schema 10), so an unlabelled account
/// can be told from one where the device had nothing to say. The card shows a marker for the first
/// two, where the label would sit (David, 2026-11-30: "add a 'verdict withheld' marker beside
/// 'Another item'"). The marker says only that there is no label and why: never the label's words
/// or whether it would have agreed, which would undo the sample.
enum LabelAbsence: String, Equatable {
  /// One attempt in five, held back on purpose (`ShownLabel.isInUnlabelledSample`).
  case withheld = "label_withheld"
  /// The sink, or its labels service, didn't answer for it (no connection, sending off, the
  /// service down: the sink's `unavailable`), and the device had no label of its own.
  case unavailable = "label_unavailable"
  /// An answer that says nothing about another item (`CandidateProvider.isBlank`: one tap kana
  /// with no look-alike behind it, a one-letter meaning). No marker: there is nothing to withhold.
  case noCandidate = "no_candidate"

  /// What the card shows, or nil for none.
  var marker: (text: String, symbol: String, spoken: String)? {
    switch self {
    case .withheld:
      return ("Label withheld", "tag.slash", "Label withheld on this one")
    case .unavailable:
      return ("Label unavailable", "icloud.slash", "No label: the server didn't answer")
    case .noCandidate:
      return nil
    }
  }

  /// Why an attempt starts with no label, before the sink is asked: a blank answer first (it
  /// would have none anyway), then the unlabelled sample unless every attempt is labelled. Nil
  /// when it is labelled, whether or not there turns out to be anything to say.
  static func of(_ attempt: CaptureSession.ReviewedAttempt, asked: TKMSubject,
                 provider: CandidateProvider?, labelEvery: Bool) -> LabelAbsence? {
    let blank = provider?.isBlank(attempt.rawText, axis: attempt.axis, asked: asked)
      ?? CandidateProvider.isGiveUp(attempt.rawText)
    if blank { return .noCandidate }
    if !labelEvery, ShownLabel.isInUnlabelledSample(attempt.attemptId) { return .withheld }
    return nil
  }
}
