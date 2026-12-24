# Capture brief — attempt logging in the tsurukame fork

**For a session starting cold in this repository.** Everything needed is here; the
background documents are linked but you should not need to read them to start.

Written 2026-09-20 for `comebacktomorrow/tsurukame` (David's fork of davidsansome/tsurukame, Apache 2.0).

**Source read at `d7e2ce5`**, after fast-forwarding to `upstream/master` on 2026-09-20. The
default branch is `master`, not `main`, on both remotes. An `upstream` remote is now
configured. Every line number below was re-verified against this commit.

> **A note on references.** This file and the code's comments cite `PLAN.md`, `HANDOVER.md`,
> `docs/ITEM-HISTORY.md`, `japanese-apps`, Sumi's documents and decisions numbered D1 onwards. They
> are David's private working notes and are not in this repository. This file is meant to stand
> without them, and stays the authority on what and why.
>
> **Update, 2026-09-20 (later the same day).** The build blocker described at the end of §11
> is **fixed** — the app now compiles and runs. The fork has since gained five commits on
> branch `fix/xcode-27-build`; none of them touch any Swift file cited below, so every line
> number here still resolves, and the cited files are byte-identical to `d7e2ce5`. See §3.3,
> which has been rewritten, and §3.6, which is new. Two line numbers were wrong in the
> original and have been corrected in place (§2.2, §3.1).
>
> **Stage 1 is built** (2026-09-20), and building it departed from this file in several places.
> §3.1 (the Anki row), §3.2 (storage), §3.4 (where the export hooks in), §4.3 (what the log
> actually contains) and §7 (the file layout) record where, and say why. Where an older passage
> elsewhere disagrees with one of those, they win.
>
> **Open `ios/Tsurukame.xcworkspace`, never `ios/Tsurukame.xcodeproj`.** This project uses
> CocoaPods; the bare project cannot resolve FMDB, Reachability or MMDrawerController and
> fails with `Unable to resolve module dependency`. This is the single most likely way to
> lose an hour here.

---

## 1. The goal, in one paragraph

WaniKani tells you *that* you got something wrong, never *why*: its API has never exposed
what you typed, and it permanently disabled its own `Get All Reviews` endpoint in April 2023
because reading that table live became an operational risk. So the only way to ever know why
a mistake happened is to **capture it at the moment it happens, on the device, and keep it**.
This fork is already a daily-driver review client with working, tested answer checking and
submission. The job is to make it write down what it already knows and currently throws away.

**This is the only work in the wider project that collects irrecoverable data.** Every week
it does not exist is review history permanently lost. That is the entire argument for doing
it now rather than later.

## 2. Scope — read this twice

**In scope:** capture each submitted answer durably, capture what the user chooses to say
about a mistake, keep submitting reviews exactly as today, and export automatically.

Two kinds of "out of scope" below, and they are different. Some things never belong on the
device at all; others are simply somebody else's session.

**Never, at any point:**

- **In-flight assistance.** No hints, no nudges, no "did you mean X?" *while an answer is
  being given*. Help shown during an attempt changes what a subsequent correct answer means
  as evidence, and would corrupt the signal this exists to produce.
- **Classification on the review hot path**, and **any routine read of the raw log**. The
  founding lesson applies to a phone as much as to WaniKani's servers: the append-only log is
  never scanned on a path someone is waiting on.
- **A derived verdict as the only copy.** Anything classified is re-derivable by definition,
  so the raw events are still what gets exported, whatever else is computed.

> **Correction (David, 2026-09-20):** an earlier draft said classification must *never* happen
> on the device. That was overstated. Much of it is cheap and local — `.OtherKanjiReading` is
> literally on-device classification that this app already does, and a reverse index over
> cached subjects is what the Leech Board runs in a browser. The real constraints are the
> three above, plus one of sequencing: **a classifier cannot be designed before there is data
> to design it against**, so building one into the capture session means building it blind.
> That is why it is out of scope *here* — not because a phone cannot do it.

**Out of scope for this session, but wanted later:**

- **The sink and any push to it** (§8). It is its own repository and its own brief. This
  session ends at "a file exists on disk and round-trips".
- **Lessons.** Reviews only. **Corrected 2026-09-21:** the quiz at the end of a batch of lessons
  runs on the review screen, so its answers *are* captured (`review_kind: lesson_quiz`, §4.6). Only
  the teaching pages before it are not.
- **Candidate suggestions above rung 1.** See the correction immediately below — the *first*
  rung is in scope and cheap; the rest wait for the analysis tier.

> **Correction (2026-09-20): rung 1 of candidate suggestion is in scope.** An earlier draft put
> all suggestions behind the analysis tier. That was wrong about this app's own capabilities.
> If the answer typed for 未 was まつ, and まつ is a real reading of 末, **that is a lookup, not a
> prediction** — and `LocalCachingClient.getAllSubjects()` already returns every subject with
> its readings and meanings, while `AnswerChecker` already takes the caching client and already
> performs cross-subject lookups. A reverse index built once per session is the whole
> implementation, and it is the highest-precision signal the system will ever have, because it
> is behavioural evidence rather than inference.
>
> This runs on **both axes** — typed reading → subjects with that reading, typed meaning →
> subjects with that meaning — and there are two more local sources beside it, "shares a kanji"
> and phonological near-miss. See §4.1, a real example that needs all three.
>
> Build the annotation UI against a **local candidate provider** that returns a ranked list.
> At this rung it reads the subject cache; later rungs swap in the artefact the sink publishes,
> and **the UI does not change**. The full ladder is in
> `sumi-kanji/docs/wanikani-mistake-tracking-proposal.md` §7a.
>
> **The escape from the list has three tiers, not two** (David, 2026-09-20):
> 1. **Pick from what was offered.** Anchored.
> 2. **Search the whole library and pick something that was not offered.** Structured and
>    unanchored — a resolved `subject_id`, exactly as usable as a suggested candidate, and the
>    most valuable row in the system (see below). **This screen already exists**:
>    `ios/SearchResultViewController.swift` has a search bar and a
>    `searchResultSelected(subject:)` delegate that hands back a `TKMSubject`.
> 3. **Free text.** For when it was not another character at all — a blank, an okurigana slip,
>    a mnemonic collision.
>
> **Tier 2 is how recall gets measured, and nothing else measures it.** Accepting a suggestion
> tells you the list was *precise*. Someone searching past the list to find 末 tells you the
> list **missed** — that the right answer existed, was findable, and the generator did not
> propose it. Without that row you can climb the ladder optimising precision while quietly
> getting worse at offering the right answer at all.
>
> And: **tag every annotation with which rung produced the list it saw**, including "no list",
> so anchored and unanchored evidence can be told apart later rather than after a year of
> collecting them mixed.

**Not to be touched:**

- **Answer checking.** A bug there does not annoy, it silently mislabels real mistakes and
  poisons the dataset. Reuse `AnswerChecker.swift` untouched. (David: agreed, 2026-09-20.)

### 2.1 The UI line is before/after, not UI/no-UI

An earlier draft of this brief said "no UI for any of it". That was cut on the wrong axis
(David, 2026-09-20). The line that matters is **whether the answer is already locked in**:

- **Before** the answer is submitted, anything the app shows is assistance, and assistance
  changes the meaning of the result. Out, permanently.
- **After** it is submitted, asking the user what happened is not assistance — it is *the best
  evidence in the whole system*, because it is the only source that knows what they intended.
  tsurukame already reveals the answer at that point, so nothing is given away that isn't.

And it is irrecoverable in exactly the sense §1 describes: you cannot ask, three months later,
why a particular answer went wrong on a particular Tuesday. So a minimal annotation belongs in
this session — optional, skippable, unprompted, no candidate suggestions — and is captured as
its own event (§4). The clever version of that screen comes later; the chance to record the
answer does not come back.

**Build it for several answers, not one** (David, 2026-09-20). A kanji can be confused with
more than one other kanji, so an annotation is a *set*, never a single choice: the data model
takes a list, and when suggestions eventually appear the question is "did you mean any of
these?" with multi-select. **"None of these" must be a first-class answer** rather than an
empty result — it is the unclassified residual, and the rate at which it happens is the honest
measure of whether the taxonomy is keeping up.

### 2.2 In-review, directly after the mistake — not at the end

**The annotation belongs immediately after the wrong answer** (David, 2026-09-20), not on the
end-of-session summary. The reason is the value of the thing being captured: the annotation is
worth having because it records *intent*, and intent decays within minutes. Forty items later,
"what was I thinking on 済?" is reconstruction rather than recall — and reconstructed evidence
is precisely what the rest of this design refuses to accept.

> **Correction (2026-09-23): the mnemonic reveal is the wrong surface for this.** This section
> originally said `subjectDetailsView` — the mnemonic/reveal screen — was "the place," because
> the answer is already on screen there and nothing further is given away. That reasoning holds
> for what the reveal shows, but not for *when classification should happen*: with
> `showAnswerImmediately` off (§2.3, this fork's own recommendation), several wrong attempts can
> pile up behind the retry loop before a reveal ever happens, and waiting for that moment to
> classify all of them at once, cold, is exactly the reconstruction-instead-of-recall problem
> this section opened by refusing to accept. David, after using it: classification needs its own
> screen, pushed right after each wrong attempt, not folded into the reveal. Built as
> `ios/Capture/AttemptAnnotationViewController.swift`, visually matching the review card
> (same gradient, same big character) rather than the mnemonic table. See PLAN.md's stage 5
> section for the full account. The reveal itself is unaffected — still purely informational,
> still gated by `showAnswerImmediately` exactly as upstream built it.

Two constraints on building it, and the first is not negotiable:

- **It must not slow a review down.** This app was chosen as the host precisely because it is
  the one used daily, on the reasoning that a tool uncomfortable to use daily produces worse
  data than a comfortable one. A modal, a required step, or anything that must be dismissed
  would trade the dataset's quality for its detail. **Make it an affordance, not a prompt** —
  ignorable at full reviewing speed (an explicit "Skip"), and that costs one tap when there is
  something to say.
- **Annotating primes the re-ask, and that must be recorded.** A wrong item comes back in the
  same session. If the user has just written "I confused this with 末", they have rehearsed
  the distinction, and the next attempt at that subject is no longer unprompted recall. So:
  **any attempt on a subject after an annotation in the same session carries a context marking
  it as primed** (§4). It is still captured, it is simply not clean strength evidence — the
  same treatment `assisted` gets, for the same reason. Getting this wrong would let the system
  quietly reward its own interventions.

The governing rule: **what is captured is irrecoverable and must be right; what it means is
revisable and can wait.** Spend effort accordingly.

### 2.3 The reveal is the boundary, and it can wait (new 2026-09-20)

An earlier draft assumed the answer is revealed the moment you get it wrong, because that is
what the app does today. **It does not have to be** (David, 2026-09-20), and deferring it buys
more evidence than anything else in this design.

A wrong answer, before the correct one is shown, can be tried again — and a second attempt is
another real datum. The distance between the two is often the whole story: まつ then あじ for 未
names two competing neighbours, unprompted, with nothing offered. That is the strongest
*unanchored* evidence the system can get (§2.1 tier 2), and it costs no UI at all.

**Half the surface already exists.** `Settings.showAnswerImmediately` (default `true`) already
has a deferred-reveal mode: at `ios/ReviewViewController.swift:1216` a wrong answer turns the
field red, shows `revealAnswerButton` and leaves the details view closed. What it does *not* do
is allow another go — it sets `answerField.isEnabled = false`.

**The cost, and it is smaller than it first looks** (corrected 2026-09-20 — an earlier version
of this section got it wrong). `readingWrongCount` does increment on *every* wrong answer
(`ios/ReviewSession.swift:207`) and is sent to WaniKani verbatim as
`incorrect_reading_answers` (`WaniKaniAPI/Sources/WaniKaniAPI/APIClient.swift:381`), where it
decides how far the SRS stage drops. **But `Settings.minimizeReviewPenalty` defaults to `true`
and clamps that count to 1 immediately before the send** (`ios/ReviewSession.swift:260`). On
stock settings WaniKani therefore sees 0 or 1 however many attempts were made: retries are
already free. `didLevelUp` was never count-based either — it reads the `readingWrong` *boolean*,
set on the first answer only.

**Capture retries without marking them anyway.** The clamp is a user setting and can be turned
off, and a retry routed through `markAnswer` would then be a real, silent extra penalty.
Skipping the mark makes retries free under *every* configuration rather than only the default
one, and it costs nothing: it is exactly what the four non-marking checker results of §3.1
already do. Record it explicitly (`marked` in §4) so the log states for itself which attempts
moved WaniKani.

**A retry is not clean recall.** You have been told the first answer was wrong, which is
information. It gets its own `context` value (`retry`) and the same treatment as `primed`:
excluded from every strength measure, kept for topology.

> **Correction (2026-09-23): this ordering is reversed.** This section originally required
> **wrong → retry, nothing shown → reveal → what happened**, on the grounds that candidates are
> assistance and even a bare category list leaks. That held as long as classification waited for
> the reveal — but §2.2's own correction (above) settled that it can't: with the retry loop
> active, waiting for the reveal means classifying several stale attempts at once. The sequence
> is now **wrong → what happened (this attempt only) → retry, if any → ... → reveal**,
> classification firing after every wrong attempt, not deferred past any of them. The leak this
> paragraph warned about is real and unchanged: seeing "did you mean 末?" right before a retry
> primes that retry exactly the way seeing the reveal's related subjects does (§2.5). Accepted,
> the same way `primed`/`retry`/`assisted` are already accepted elsewhere — captured, tagged,
> excluded from clean-recall measures, never silently treated as unprompted. A retry that follows
> a classification pass is still recorded as `retry` (§4) — not a distinct value from an ordinary
> retry, since both are already in the same "not clean evidence" bucket for their own reasons.

**The unit is the attempt, not the encounter** (David, 2026-09-20). An earlier draft had one
annotation covering a whole encounter, entered through a menu of categories. That is not how
anyone thinks about it: *"for まつ I meant 末; for あじ I meant 味"* — each attempt is its own
account, and a category was never the thought. So the reveal lists the attempts, and each one
is answered on its own.

**Candidates come first; categories are the escape hatch.** Because まつ resolves to 末 through
the rung-1 index, the likely suspects **collapse straight into the selector** — an attempt goes
directly to "which one did you mean?" with 末 already in front of you, and one tap finishes it.
The category list (`misremembered`, `typo`, `drew a blank`, `something else` — see the correction
below) appears only
behind *"none of these"*, for the attempts nothing resolves. It is a fallback, never the
entry.

> **Correction (David, 2026-09-23): "Wrong reading type" is replaced by "Misremembered it".**
> A wrong reading type is fully detectable from the typed string (on'yomi vs kun'yomi against
> the item's typed readings), so asking it added nothing. The one distinction the string cannot
> make is **a slip of the finger versus a sound or meaning remembered wrong** — a dropped う is
> either — so "Misremembered it" sits beside "Typo" and the pair is what the learner is asked.
> Stored value `misremembered`. No real rows used the old value: stage 5 was not yet on the
> phone. Full reasoning: `practice-sink/docs/specifications/TAXONOMY.md` §10.
>
> **Superseded in review (David, 2026-09-24): one screen, and only "which item?".** After a UI
> walkthrough on his own items: the in-review screen asked one question for every kind of
> mistake, and only "I thought it was another item" fits it. It is now one page, with Search
> above tiles filled with their type's colour, each tagged with why it is there ("same English",
> "looks alike", "part of it", "shares 本"), and **Forgot** (`drew_a_blank`) and **Other**
> (`something_else`, with an optional note) below; Skip at the top right. "Misremembered it" and
> "Typo" are gone from it: apart from a typo every mistake is a misremembering, so the first
> said nothing, and a typo is "My answer was correct" on the answer card (counted as B3 by the
> sink). A one-character answer shows no tiles; Forgot goes straight to the answer card. A repeat
> of an already-accounted wrong answer at the same encounter skips the screen. Search from it
> leaves out the asked item and anything not learnt, and shows characters only (it had shown the
> asked 領's reading and meaning). The post-review pair screen keeps the four categories until
> its own redesign. Stored values are unchanged.
>
> **Typo is back, 2026-09-27 (David).** He wrote "Typo" into Other's note four times in two days
> (産業, 空き家, 素敵, 回復): answers that were wrong and that he did not want to mark correct. So
> the bottom row is **Forgot**, **Typo** (`typo`) and **Other**. Typo does not open the answer card:
> the question is asked again, as after choosing a tile. "My answer was correct" stays for an
> answer that was right, which the sink counts as B3 too.
>
> **Typo forgives, on a correct retype (David, 2026-09-27).** Choosing Typo used to be a label
> only: the wrong answer had already been marked, so WaniKani was told (羊, 待機 and 判断する each
> went down a stage). Now, if Typo was chosen for the *marked* wrong answer and the next go at the
> same question is right, the mistake is undone exactly as "My answer was correct" undoes one
> (`OverrideAnswerCorrect`), and an `override` with `how: typo_retyped` names the forgiven attempt.
> The retype is the proof, so a real miss cannot be waved away without knowing the answer. A wrong
> retype ends the claim; Typo on a wrong retry claims nothing (the retry never counted); and when
> the session cannot undo the mark (a second mistake on the same half), the retype is marked
> correct as before and nothing is forgiven. "Ask again later" was the old way out, but it
> resets the whole item, a real mistake on the other half included (`ReviewItem.reset`).
>
> **Tile order and position, 2026-09-28 (David).** Every annotation records `tile_order`
> (`ranked`, or `shuffled` for a fixed one attempt in five, byte 1 of the attempt id) and
> `chosen_positions` (each chosen item's 0-based place among the tiles shown; null when found by
> search). The shuffled share shows the same eight tiles in an order seeded by the attempt id, so
> position carries no information there: it measures how much position alone sways a choice, and
> lets a future ranking be scored against unsteered accounts (practice-sink PLAN.md M7). It is
> meant to end once that is measured.
>
> A forgiven typo is left out of the post-review summary's "Wrong answers" (David: "a no-op"). It
> was never wrong as far as WaniKani knows, and the Typo tap in the log is all the sink needs: it
> is the ground truth the keyboard-slip model (practice-sink READING-SPLIT.md) is checked against.
>
> **Near Miss, Note, Forgot, Ask Again, 2026-09-29 (David; practice-sink
> docs/proposals/LABELS-V3-AND-NEAR-MISS.md).** The bottom row is **Near Miss** (`near_miss`),
> **Note** (was Other; `something_else`) and **Forgot**, with **Ask Again** (was Typo, still
> recorded `typo`, still forgiving on a correct retype) under them the width of the screen. Near
> Miss is "I had the right item; my answer came out off": nothing chosen, back to the question as a
> tile does, counted wrong. A button, not a tile, so it is never ranked or shuffled and positions
> stay 1-8. The sink reads it as an account, not a class (TAXONOMY.md section 10.3). The summary
> now asks the sink about every labelled meaning too, and a sink label of class `other_direction`
> ("Other direction: 倒す (transitive)", meaning labels v3) replaces the device's own "Same
> English as 倒す"; any other sink meaning label still only fills an empty row.
>
> **The weak part, and what changed in a reading, 2026-10-04 (David; practice-sink
> docs/proposals/LABELS-V4.md).** Near Miss on a word with two or more kanji asks "Which part was
> weak?" with the word's kanji in written order and **Whole word**; the answer is `weak_part`
> (the kanji's id, or empty for the whole word), never `chosen`, since it is not a confusion (岩塩
> かんえん accounted 岩 meant "my weakness was 岩"). Cancel goes back. A kanji or a one-kanji word
> records Near Miss at once, with no `weak_part`. The device's reading labels now say what changed:
> "Different vowel (が → げ)", "Vowel extension (+う)", "Voicing (さ → ざ)"; the kind names that the
> sink mirrors (`SystemLabel.shortName`) are unchanged. And the after-review search leaves out the
> asked item, as in review (利く was reflected as 利く itself on 2026-10-03).
>
> **Forgot names a part too, 2026-11-19 (David; japanese-apps PAIR-SCREEN-SPEC §9).** Forgot on a
> word with two or more kanji asks "Which part did you forget?" the same way, and records the same
> `weak_part`; the answer is shown after. A kanji, a one-kanji word or kana only records Forgot at
> once. On 18 Nov every Forgot typed as あ on a two-kanji word was narrowed to one kanji on the pair
> screen (仏僧 to 僧, 努力 to 努, 公共 to 共). A Forgot still names no item: its typed text is a guess.

**Which means no taxonomy is ever presented**, and that finishes what §2 started: `route` in §4
stops being a question put to the user and becomes a label derived from what they picked. The
raw record is still the chosen `subject_id`s — the derived verdict is never the only copy.

### 2.4 Three existing settings that are themselves signals (new 2026-09-20)

Raised by David, verified in the source. All three change what a review *means*, and two of
them are currently invisible in the data.

- **`allowSkippingReviews`** (default `false`) produces `.AskAgainLater`
  (`ios/ReviewViewController.swift:1318`; also `:1073`, where submitting an empty field skips).
  `markAnswer` returns early on it: the task moves to the end of the queue, no counter is
  touched and no progress is sent. **A skip therefore writes nothing at all today.** It is the
  cleanest signal in the app — an explicit *"I do not know this"* with no SRS cost and no typed
  string to misread, and strictly better evidence than a guess. Capture it as an attempt with
  `context: skipped` and an empty `submitted_text`.
- **`enableCheats`** (default `true`) produces `.OverrideAnswerCorrect`
  (`ios/ReviewViewController.swift:1310`) — the ignore-typo and add-synonym path. It
  *decrements* the wrong count and clears `readingWrong` when it was the first answer
  (`ios/ReviewSession.swift:186`), so **the SRS outcome and what actually happened diverge by
  design.** David: not a strong signal, since it is usually a real typo or a legitimate
  synonym. So it is a flag on the attempt (`overridden` in §4), not a context of its own. What
  matters is only that nothing later reads an overridden attempt as a correct one.
- **`minimizeReviewPenalty`** (default `true`) clamps the wrong counts to 1 before sending
  (`ios/ReviewSession.swift:260`). See §2.3: this is why retries are already free on stock
  settings.

`.Exclude` (`:1323`) removes a task from the session entirely and is worth capturing on the
same footing as a skip.

**A consequence for `showAnswerImmediately`:** with it on (the default), you only ever get one
attempt per presentation, so the retry evidence of §2.3 never appears. **Turning it off is a
recommendation of this fork, not a forced default** (David, 2026-09-20) — the setting is the
user's, and capture must work correctly either way.

### 2.5 The reveal contaminates more than its own item (new 2026-09-20)

Raised by David, 2026-09-20: revealing an answer influences the *other* review of the same
subject, and any related one — a word containing the kanji, or the kanji inside a word already
seen. This is a second contamination path, wider than the `primed` one of §2.2, and it is worse
than it sounds, because the app does not merely imply the neighbours. **It shows them.**

`SubjectDetailsView` renders `componentSubjectIds` as a chip row (`:302`) and walks
`amalgamationSubjectIds` (`:348`), and `SubjectModelItem` draws each one with its reading and
meaning labels (`ios/Tables/SubjectModelItem.swift:139`). So revealing 未 can put 未来 *and its
reading* on screen. If 未来 comes up later in the same session, that answer is not recall at
all.

**Two mitigations already exist and both are partial.** `Settings.showFullAnswer` defaults to
`false`, and `SubjectDetailsView:555` hides the axis not yet attempted
(`meaningShown = !isReview || meaningAttempted`) — so the opposite-axis leak on the *same*
subject is handled by default. But it is a setting, the app actively prompts the user to turn
it on if they keep pressing the reveal button (`:448`), and **nothing whatsoever guards the
related subjects.**

**Capture the reveal; derive the contamination elsewhere.** The split is the usual one:

- **Irrecoverable, so capture it:** that a reveal happened and what was on screen when it did
  (`kind: reveal`, §4). What got displayed depends on `showFullAnswer`, on which axis had
  already been attempted, and on whether "Show all information" was tapped to unhide the
  collapsed sections (`addShowAllButton`, `:501`). None of that is reconstructable afterwards
  from the answer log.
- **Not irrecoverable, so leave it alone:** the relatedness graph itself.
  `componentSubjectIds` and `amalgamationSubjectIds` are static WaniKani data the app already
  caches and the sink can hold a copy of.

**Deliberately not a `context` value.** Marking an attempt contaminated at capture time would
need the relatedness lookup on the review hot path, which §2 forbids, and would fix a
definition of "related" before there is any data to test one against. Reveal events plus the
graph make it computable in the sink instead — at whatever strictness, revisable forever, and
recomputable over old data.

**And the exposure is axis-bound.** Seeing 未's *reading* before a later 未来 *reading* question
is strong; seeing its *meaning* before that same reading question is close to nothing. Whatever
the sink computes must carry the axis, exactly as §3 of the sink's brief demands of every edge.

### 2.6 Behind a toggle (David, 2026-09-20)

The feature ships behind a runtime switch. Not `FeatureFlags` — that enum is compile-time
developer options (`ios/FeatureFlags.swift`) — but a `@Setting` in `ios/Settings.swift` with a
`SwitchModelItem` in `ReviewSettingsViewController`, the pattern the other twenty use.

**Two switches, because they carry different risk:**

- **`captureEnabled`** — writes rows at all. Default **on** in this fork. Turning it off is
  irrecoverable data loss, in exactly the sense §1 describes; it exists as a kill switch if
  capture ever misbehaves during a real review, not as a routine preference.
- **`captureAnnotationUI`** — whether the post-reveal affordance appears (§2.3, stage 5).
  Default on. Turning it off costs nothing: capture continues, you simply do not annotate.
  This is the one that gets used — "not today, I just want to get through these."

**The switch state is itself captured, and this is the part that matters.** A gap in the log is
otherwise ambiguous between *"did not review"* and *"capture was off"*, and those two have
opposite meanings. The whole inference layer compares observed against **expected**, where
expected is computed from exposure (`wanikani-inference-model.md` §5.1) — so a week of missing
rows read as "no reviews" silently deflates exposure and every residual computed against it is
wrong.

So: record the switch state on the session, and write an event when it changes. **A gap must be
self-describing.** It costs two fields and it is not reconstructable afterwards by any means.

### 2.7 Pointing at the sink (David, 2026-09-20)

The sink lives on a home server now (its §8a), so its address is a parameter rather than a
constant. Two more settings: a **base URL** and a **push enabled** switch.

**Both default to off and empty, and that is not timidity.** §4 marks `submitted_text`,
`accepted_answers_snapshot`, `edit_trail` and any free text as *local-only, never leaving the
device without an explicit decision*. Writing an export into `Documents` is not leaving the
device; **POSTing to a server is.** Setting the URL and turning push on *is* that explicit
decision — which is exactly why it has to be an act rather than a default. The export path
works fully with push off, forever.

**One fork-owned settings screen**, holding `captureEnabled`, `captureAnnotationUI` (§2.6), the
URL, the push switch, a test-connection button and the manual share sheet. Not switches
scattered through upstream's settings screens: every line added to an upstream file is a line
to merge forever (§3.3), and this keeps the fork's whole surface in one new file.

**A test-connection button is worth its hour.** A mistyped host means personal data posted
somewhere unintended, or silently nowhere, and neither announces itself.

**Failure behaviour falls out of the sink's design.** Push happens once per session, at the
moment the file export does (§3.4), never on a review path. It is fire-and-forget: it must not block
the session ending, must not retry hard, and must not surface an error mid-review. No send
queue is needed either — the sink is **idempotent by event UUID** (its §5), so re-pushing
everything unacknowledged next session is harmless by construction.

**Three iOS details, the first two unverified and worth checking before estimating:**

- **App Transport Security blocks plain HTTP.** Pushing to `http://host:port` needs an
  `Info.plist` exception — `NSAllowsLocalNetworking`, or a named-domain exception. Whether
  `NSAllowsLocalNetworking` covers an address reached through a VPN is **not verified here.** A
  server with a real certificate may be the cheaper route than fighting ATS.
- **iOS 14+ local network permission.** Reaching a local address prompts the user and needs
  `NSLocalNetworkUsageDescription`. Whether traffic over a VPN interface triggers it at all is
  **also unverified.**
- **The token must not be in the payload.** It never is — the envelope carries no credential —
  but this is the one place where a mistake would send it off-device, so it gets an explicit
  test rather than an assumption.

**Settled by building it (2026-09-24):**
- **`NSAllowsLocalNetworking` is enough for plain HTTP to a LAN IP address.** A push from the
  simulator to the sink's LAN address went through with only that key.
- **The local-network prompt could not be seen in the simulator,** which does not enforce it.
  On the phone, expect iOS to ask once, at the first push or test; the text is in
  `NSLocalNetworkUsageDescription`.
- **The sink's push token is its own,** never WaniKani's, and on the phone it lives in the
  Keychain, not in UserDefaults like the other settings.

### 2.8 After the review: the pair, and your account of it (David, 2026-09-23)

David's first real annotated review showed a limit of in-review classification.
- **Some mistakes cannot be known before the answer.** Typing ゆやけ for ゆうやけ, he typed what
  he believed. He could not know he had dropped a う, because he did not yet know the answer.
- **Naming it would cause its own problem.** "Vowel length", shown during the review, reveals
  the answer and primes the retry. Shown at all, it anchors his own account.

So each question goes where it can be answered:

| When | Who | What it can answer |
|---|---|---|
| **In the review, before the answer** (§2.2) | the learner | Only **intent**: which item they were reaching for, or their state (misremembered, slipped, blank) |
| **After the session, answers known** | the learner | The **association**: seeing ゆやけ beside ゆうやけ, what it was, in their own terms |
| **In the sink, any time** | the system | The **mechanism**: vowel length, voicing, おう/おお spelling (`practice-sink/docs/specifications/TAXONOMY.md`) |

Which kind of mistake each layer can see:

| Mistake | In review | After |
|---|---|---|
| Confused with another item (検→険) | ✓ intent | confirms or amends |
| Sound or spelling of the right item (ゆやけ, とおさん) | ✗ not knowable yet | ✓ |
| Wrong reading chosen (on/kun, which kun) | ✗ | ✓ |
| Typo vs misremembered | ✓ only the learner knows | can amend |
| Blank | ✓ | — |
| English that WaniKani's list does not take | ✗ | ✓ (the list is visible then) |

**Rule: the in-review screen never depends on the correct answer.** Anything that does leaks it.
Even hiding the suggestion list when the typed answer was close to the right one would say "you
were close". The smarts stay out of that screen; its only job is intent.

**The post-review summary.** On the review summary screen, beside the 1–5 (§4, `observation`):
- **What it lists:** each wrong attempt of the session, what was typed next to what was
  accepted, and the in-review account if there was one.
- **Unlabelled by default.** The pair is shown, and no mechanism is named. The learner's
  unanchored account is the ground truth the sink's labels are checked against, and the
  taxonomy has no other source of it.
- **Wholly skippable,** like the 1–5. Nothing on it is required.

**Three things can be recorded there, each its own event and never an edit** (the log is
append-only):
- **A reflection** (`kind: reflection`): what the pair was, in the learner's terms (a category,
  an item it was associated with, or a note).
- **An amendment** (`kind: annotation-amend`): correcting the in-review account, e.g.
  "Misremembered it" that was really a typo, or a wrongly picked item. The original stays: the
  in-the-moment account and the retrospective one are both evidence, taken at different times.
  (David: "reclassify or amend an incorrect classification, which is its own record".)
- **A verdict on the system's label**, when labels are shown (below): right or wrong. That is a
  validation label for the detectors, free.

**Show the system's label: a switch** (David, 2026-09-23; `captureShowSystemLabels`, default
**off**, for development). With it on, each pair shows what the device's own detector thinks.
**Anything answered while labels are visible is anchored**, the same problem as a suggestion
list, so every reflection and amendment records `labels_shown`, and the switch's state goes in
`capture-state` like the others (§2.6). Rows made with it on are useful for developing the
detectors and are kept apart from the unanchored ones.

**This is the first logic that exists on both the device and the sink.** The device's label
comes from a kana diff (TAXONOMY.md §8.2) the sink also computes. It must ship with golden
vectors (`practice-data.md` §1b), and it records `label_version` beside the label, so the sink
can recompute every recorded label and flag any disagreement row by row. That check is free.

**Labels only the sink can make** (2026-09-25 meanings, 2026-09-26 readings). The summary asks the
sink (`POST /v1/labels`, with the learnt set) for a meaning's nearness in English, which needs its
language model, and for where a reading's sound came from, which needs the terrain's alignment
(practice-sink READING-SPLIT.md: "嫌 as in 機嫌 · 感 → 想 (感想)", "Looks like 困 (困る)"). A
sink meaning label fills a row the device left empty. A sink reading label replaces the device's
kana-diff words only when it names a source (`sourced`); the device's kana diff is still recorded
under it, so the sink's label check keeps working. Anything given with a sink label on screen
records `label_source: sink` and its version. Only with sending on; the unlabelled one in five
stays unlabelled; and any failure leaves the device's own label.

**It reopens §10's deferred end-of-session summary.** That was deferred as "not actionable". It
now has a job no other part of the system can do: confirming mechanisms, which cannot be known
in the review. The reconstruction worry of §2.2 does not apply. §2.2 is about intent, which
decays within minutes. This asks for recognition of a discrepancy, which needs the answer.

## 3. What I found in this codebase (verified 2026-09-20)

### 3.1 The capture point is `submit()`, not `markAnswer()`

This is the most important finding in the brief and it inverts the earlier plan.

`ReviewViewController.submit()` (`ios/ReviewViewController.swift:1094`) normalises the text,
then at `:1107` calls `AnswerChecker.checkAnswer(...)` and switches on a seven-case result.
**Only three of those seven cases call `markAnswer`:**

| `AnswerCheckerResult` | Reaches `markAnswer`? | What it means |
|---|---|---|
| `.Precise` | yes — `.Correct` | right |
| `.Imprecise` | yes, unless `Settings.exactMatch` | right, with a typo tolerated |
| `.Incorrect` | yes — `.Incorrect` | wrong |
| `.OtherKanjiReading` | **no** — shakes the field | on'yomi/kun'yomi mismatch: you gave a real reading of this kanji, of the wrong type |
| `.MismatchingOkurigana` | **no** — highlights and shakes | |
| `.ContainsInvalidCharacters` | **no** — highlights and shakes | |
| `.IsReadingButWantMeaning` | **no** — shakes, and silently marks the reading answered | |

Hooking `ReviewSession.markAnswer` (`ios/ReviewSession.swift:177`) would therefore miss four
of the seven outcomes — and they are the *interesting* ones. `.OtherKanjiReading` in
particular is the reading-type-mismatch classification the design wanted, already computed
here for free and currently discarded.

**So: capture in `submit()`, immediately after the `checkAnswer` call, where the submitted
text, the question asked, the subject and the full typed result are all in scope together.**
Record the `AnswerCheckerResult` case itself, not a correct/incorrect boolean — collapsing it
throws away exactly what took a working answer checker to compute.

Two wrinkles:

- `isAnkiModeActiveForCurrentTask` returns early at the top of `submit()`, before
  `checkAnswer` runs — so an Anki-mode answer never reaches the capture point below.
  (It is a per-task property now, not the old `Settings.ankiMode` flag.) **But a line inside that
  early branch is the wrong place** (corrected 2026-09-20, on building it): nothing is known
  there. `submit()` marks the answer incorrect only to put the details on screen, and the
  user's own grade arrives afterwards from the bottom sheet, as `markCorrect()` or
  `markIncorrect()`. The Anki row is written there. See §4.3.
- `markAnswer` (`ios/ReviewSession.swift:177`) takes `isPracticeSession: Bool`. That maps
  directly onto the `context` field in §4 and should be carried through rather than
  reinvented.

### 3.2 Storage is FMDB/SQLite — in its own file (revised 2026-09-20)

The original text said to append a schema version to `LocalCachingClient.swift` and not to
introduce a second storage engine. Stage 1 uses FMDB and SQLite as instructed, but in **its own
file**, `Application Support/capture/capture.sqlite` (`ios/Capture/CaptureStore.swift`). Three
reasons, all found by reading the code:

- `local-cache.db` is a cache, and the app treats it as disposable: `openDatabase()` deletes it
  and crashes when its schema is too old, and logout and full sync empty its tables. The log is
  the one thing in this app that cannot be re-downloaded.
- Upstream keeps adding schema versions to it. A fork-owned version 13 is a merge conflict, and
  worse a silent collision the day upstream ships its own 13.
- It puts no lines in `LocalCachingClient.swift` at all (§3.3).

Same engine, same library, so the intent of the original instruction holds. Reversible, since
the log exports to plain files either way.

### 3.3 The fork's divergence — five commits, all of them plumbing (rewritten 2026-09-20)

The original text here said the fork had no divergence and that signing still had to be
redone. Both are now out of date. Branch `fix/xcode-27-build` carries five commits, none of
which touch a Swift file cited in this brief:

| Commit | What |
|---|---|
| `543a7c5` | Charts pinned to upstream master; module renamed `Charts` → `DGCharts` |
| `c62557c` | Signing and bundle identifiers moved to David's team |
| `9f39d94` | Xcode's label normalisation for the rename above |
| `b9ed6e0` | swiftformat `fileHeader` rule disabled (fork-local, see §3.6) |
| `3046bf1` | Redundant `BlueprintName` dropped from two Complication schemes |

**Signing is done** (`c62557c`), and separately from any capture work as the original text
asked. Both now come from your own `ios/BuildConfigs/Local.xcconfig`. The watch plists
(`WKCompanionAppBundleIdentifier`, `WKAppBundleIdentifier`) needed the same rename; a
simulator build does not catch those. `ios/fastlane/` (Appfile, Matchfile, Fastfile) still
references the old `com.davidsansome.*` identifiers and will matter at release time.

**The capture work is still the fork's first *functional* divergence.** Everything above is
build plumbing. Keep capture code in new files wherever possible, and touch existing files in
as few, as small and as obvious places as you can: every line added to an upstream file is a
line to merge forever.

> **Why Charts had to move.** Charts 4.1.0 calls bare `log10`/`pow` inside an `extension
> Double`; Xcode 27 (Swift 6.4) resolves those to static members and rejects them, so the
> project would not compile at all. Upstream Charts fixed it in `afc7c983` but has tagged no
> release since v4.1.0, so the pin is a revision (`1bad5469`), not a version. A commit hash is
> immutable, so this is reproducible; **we deliberately did not fork Charts.** Revisit only if
> we ever need to patch Charts itself. Upstream tsurukame still pins 4.1.0 and has no issue or
> PR about this, so it will likely hit the same wall.

### 3.4 Upstream just added a useful screen

The fast-forward brought *"Show the review summary when ending a review session early (#902)"*
— there is now a `ios/ReviewSummaryViewController.swift`. **Two routes reach it, and only one
goes through `endReviewSession()`** (corrected 2026-09-20): finishing the last item calls
`finishedAllReviewItems` (`ReviewQuickSettings/ReviewContainerViewController.swift`), which
performs the segue directly; `endReviewSession()` is only the menu's early exit. Both arrive in
`ReviewViewController.prepare(for:)`'s `.reviewSummary` case. When nothing was completed,
`endReviewSession()` skips the summary altogether.

- **The automatic export** (§7) hooks `prepare(for:)`'s `.reviewSummary` case and
  `endReviewSession()`'s no-summary early return. Hooking `endReviewSession()` alone would have
  missed every session that ran to the end.
- **The 1–5 observation** (§4) goes here too, as a section above the per-level lists. It is the
  one thing that genuinely belongs on this screen: it is about the session, not about an item.
- **Annotation does not.** It belongs in-review, directly after each mistake (§2.2). This
  screen is at most a *secondary* sweep over mistakes that went un-annotated, and it is
  optional — worth building only if the in-review affordance turns out to be missed often. It
  carries the reconstruction problem §2.2 describes, so anything captured here should be
  distinguishable from an in-the-moment annotation.
- **A per-item summary of the confusions is possible here and is explicitly deferred** (David,
  2026-09-20): *"less important, ie. not actable."* Showing someone what they confused, at the
  end, changes nothing they can do about it — and it would be a *read* of the log on a screen
  someone is waiting on, which §2 rules out anyway. It costs nothing to skip and nothing is
  lost by skipping it, because the events are kept.

### 3.5 Other things already here

`similar_kanji/` carries look-alike tables (niai/noto, keisei, radical-based, a hand-curated
`manual.json`) from mwil's wanikani-userscripts. Not part of this work — noted because the
wider project wants them and **their licence has not been checked**.

### 3.6 Fork-local changes that must never go upstream (new 2026-09-20)

One commit exists purely for our own ergonomics and would be wrong to send upstream:

- **`b9ed6e0` — `--disable fileHeader` in `ios/.swiftformat`.** Upstream's `--header` template
  uses `{year}`, which expands to the *current* year, so the first build of each new year
  rewrites the licence header of every source file and leaves ~109 files dirty. That churn is
  very easy to sweep into a capture commit by accident. Pinning a literal year does not work —
  upstream carries a mix of 2025 and 2026 headers, so any single value rewrites one group or
  the other (an attempt at this silently downgraded 18 upstream 2026 headers to 2025 before a
  build caught it). Disabling the rule leaves every header exactly as upstream wrote it.
  **Trade-off: new files need their licence header added by hand** — worth remembering, since
  §3.3 asks for capture code to live in new files. The file carries a `FORK-LOCAL` comment
  saying to revert it before any upstream PR.

## 4. What to capture (the schema that must be right)

One row per submitted answer, plus one per encounter. Use the shared envelope so this log can
later be unioned with the handwriting app's without either owning the other: **client-made
UUID, timestamp, device, `producer` (`tsurukame`), `kind`.**

**`kind: answer`** — one per press of submit. **Written as `kind: trial` since the trial migration
(§4.8)**, with every field below kept as it was:

| Field | Notes |
|---|---|
| `subject_id` | from `session.activeSubject` |
| `axis` | meaning / reading, from `session.activeTaskType` |
| `submitted_text` | the normalised string, and the raw one if they differ |
| `checker_result` | the `AnswerCheckerResult` case, **not** a boolean (§3.1) |
| `is_correct` | derived, kept for convenience |
| `accepted_answers_snapshot` | what would have been accepted *at this moment*, including synonyms from `studyMaterials` — these change over time and cannot be reconstructed later |
| `timestamp` | |
| `encounter_id` | groups the attempts at one card |
| `session_id` | the review session. Cheap here, exact here; inferring it later from timestamps means a tuned window forever |
| `context` | `normal` / `triage` / `assisted` / `anki` / `primed` / `retry` / `skipped`, from `isPracticeSession`, Anki mode, whether this subject was annotated earlier in the same session (§2.2), and whether this was a second or later go before the reveal (§2.3). Anki mode is **a value here, not a skipped row** (David, 2026-09-20) — but note it is a different class of evidence: there is no typed answer, the user self-grades after seeing the result, so `submitted_text` is empty and `is_correct` is a self-report. Treat it like `assisted` when scoring later |
| `raw_text` | the string as typed, **before** `AnswerChecker.normalizedString` rewrites it. Distinct from the edit trail: this is the final committed form, the trail is the path taken to it |
| `first_input_at` | first keystroke; gives latency to first input and to submit. Capturing is not using — decide later whether it means anything |
| `edit_trail` | `(ms, text)` snapshots. See §5 |
| `overridden` | the user invoked ignore-typo or add-synonym on this attempt, so WaniKani was told it was correct while the typed string was not (§2.4). Weak as evidence, but it must never be read back as a correct answer |
| `marked` | whether this attempt reached `markAnswer` and so moved `readingWrongCount`/`meaningWrongCount`. Not the same as "WaniKani saw it": `minimizeReviewPenalty` clamps the count to 1 before sending (§2.4), so several marked attempts can reach WaniKani as one. `false` for every pre-reveal retry (§2.3), every skip (§2.4) and the four non-marking checker results (§3.1). Derivable in principle; recorded anyway, because "did this attempt touch my SRS?" must never be a reconstruction |

> **Correct answers are load-bearing, not overhead** (2026-09-20). A document called
> *mistake tracking* invites a reasonable-looking optimisation: only log the wrong ones. Do not.
> The inference layer compares observed behaviour against **expected** behaviour, and expected
> behaviour is computed from exposure — how many times each subject was seen, and how often a
> pair was told apart successfully. A log holding only failures cannot compute a baseline, so
> it cannot say whether anything is unusual; it can only count. It also cannot record the most
> reassuring state in the system, *this pair looks alike and you reliably distinguish them*.
> See `wanikani-inference-model.md` §5.1 and §13.

**`kind: annotation`** — zero or more per encounter, **one per attempt the user accounts for**
(§2.1, §2.3). Most are a single tap on a candidate that was already on screen:

| Field | Notes |
|---|---|
| `attempt_id`, `encounter_id`, `timestamp` | what it refers to. **The unit is the attempt** — one typed string, one account of what it was. `encounter_id` groups them; it does not own them |
| `route` | **derived, not asked** (David, 2026-09-20). No category is ever put to the user: picking a subject makes this `another_character` on its own. It is only *chosen* when "none of these" led to the fallback list (§2.3). Still **a list**, never a scalar — one route is the normal case and a one-element list reads fine forever, while a scalar that later needs two costs a migration plus every ambiguous row written until then. As a derived value it is a convenience: `chosen` and `chosen_via` remain the record |
| `chosen` | **a list of `subject_id`s**, never a single value. Usually one per attempt, since one typed string is usually one intention — but "I could not tell 末 from 味" is real and must be expressible |
| `chosen_via` | per choice: `typed` (the user's own attempt resolved to it, §2.3), `offered` (picked from the list) or `searched` (found via the library). `typed` is the strongest of the three: unanchored *and* behavioural, with nothing shown. The three must not be flattened — `offered` measures precision, `searched` measures recall, `typed` measures neither because no list was involved |
| `chosen_sources` | per choice, same order: the candidate sources that had proposed it, or `[]` if it was not on the list (a search past it). **Added 2026-09-23** after David's first real annotations: `offered` holds only the *rejected* candidates, so the sources behind every accepted one were being lost, and precision per source needs the hits as well as the misses. Absent on earlier rows, and when nothing was chosen |
| `offered` | the candidates that *were* shown and not chosen, each with the evidence source that proposed it — rejection is as informative as acceptance |
| `candidate_source` | which rung produced the list, or `none`. Tag every annotation with it, so anchored and unanchored evidence can be told apart later rather than after a year of collecting them mixed. **Values as built:** `rung1_local` (the first matching), `rung1_local_v2` from 2026-09-23 (meanings compared without the leading "to ", typed verbs exact only for verbs, ties by affinity; PLAN.md stage 5, "UI pass"), `rung1_local_v3` later that day (WaniKani's visually-similar kanji as a source, `visually_similar`, and first among structural ties; practice-sink TAXONOMY.md §11a), `rung1_local_v4` that evening (a two-mora reading one vowel or one voicing mark from what was typed, by the kana diff, as the source `reading_labelled_edit`; PLAN.md, "The next build", item 4), `rung1_local_v5` the next day (only subjects whose lesson has been started are offered; PLAN.md, same item), `rung1_local_v6` from 2026-10-07 (exact-English ties that nothing else separates go to the item whose matching English is its primary meaning, then a secondary, before the id: `Candidate.meaningRank`; tested on 80 recorded screens, practice-sink BATCHES.md 2026-10-07), `rung1_local_v7` from 2026-10-09 (among exact-English matches, one as typed comes before one matched only by dropping a verb's "to", ahead of the source count: `Candidate.asTyped`; 65 of the same 80 against 61, BATCHES.md 2026-10-09), `none` |
| `collapsed` | whether the selector opened straight onto resolved candidates (§2.3) or the user had to go through the fallback. It is the cheapest measure of whether rung 1 is actually carrying the weight |
| `note` | free text, local-only, and **demoted** (David, 2026-09-20): never a route of its own, only optional elaboration hanging off "none of these". It is not an analysis input — everything aggregated is structured. It exists as the diagnostic *on the routes themselves*: when the "none of these" rate climbs, someone reads the notes to find out what the routes are missing |

A `searched` choice with an empty `offered` list is the cheapest possible signal that the
ladder has a gap, and it costs nothing to record.

**`kind: encounter`** — one per card lifecycle: `subject_id`, `started_at`, `status`
(`in_progress` / `submitted` / `failed_to_submit`), `wk_review_submitted_at`,
`srs_stage_before`, `srs_stage_after`, `origin` (`native` / `external_inferred`).

Read the new SRS stage straight out of the submission response's
`resources_updated.assignment` — no follow-up request needed.

**While you are in that response, take the assignment's milestone dates too** — `unlocked_at`,
`started_at`, `passed_at`, `burned_at`. They cost nothing here and they are what "time since
learning" and "was this pair both available at the time" are computed from later
(`wanikani-inference-model.md` §5.1, §16). They remain fetchable from WaniKani afterwards, so
this is convenience rather than rescue — but a local copy means exposure can be computed from
the log alone, without a network call and without the sink ever needing a token.

**`kind: reveal`** — one each time the details view is populated with an answer (§2.5):
`subject_id`, `axis_asked`, `axes_shown` (which of meaning/reading were actually rendered),
`related_shown` (the `subject_id`s whose reading or meaning appeared on screen — the component
chips and the amalgamation rows), `expanded` (whether "Show all information" was tapped),
`show_full_answer` (the setting's state), `encounter_id`, `session_id`.

> Cheap, bounded, and the only record of what was on screen. Everything anyone wants from it —
> "was this answer contaminated by an earlier reveal" — is computed downstream, never here.

**`kind: observation`** — one answer per session, asked on the summary screen and freely
skippable (David, 2026-09-20): `session_id`, `scope` (`session`), `scale` (1–5), `scale_of`
(`self_rated_sharpness`), `max` (5). *As built (2026-09-23):* tapping another number writes
another row, and the latest for a session is its answer. A mis-tap is correctable and nothing is
edited.

> **A scale, and deliberately no "why".** Free text was rejected here for the same reason it is
> demoted above — it does not aggregate. A 1–5 does. And the obvious covariates behind a bad
> day are **not irrecoverable**: sleep, body temperature and HRV sit in HealthKit indefinitely,
> and every row here already carries a `timestamp`, so they can be joined after the fact,
> in the sink, where the statistics live. Time of day is free from the timestamp alone.
> **The only thing with a deadline is the subjective state**, because nothing else in the world
> records that you felt foggy on a particular Tuesday. So capture the number now and build no
> HealthKit integration at all.

**`kind: reflection`** — zero or more per session, from the post-review summary (§2.8):

| Field | Meaning |
|---|---|
| `attempt_id`, `encounter_id`, `session_id` | the wrong attempt this is about. Its delay after the attempt is `ts` minus that row's |
| `route` | the learner's account, from the same vocabulary as an annotation's categories, plus `another_character` when an item is associated. A list. Since v2 (2026-11-17) also `["as_labelled"]`: Yes to the label's question, always anchored (`labels_shown: true`). Empty when no account was given: a verdict on its own before v2, and from v2.1 (2026-11-18) a No, or a label chip, left without picking anything |
| `chosen`, `chosen_via` | items associated with the pair, if any (`searched` or `offered`; since v2 also `label`, the item a label named, said Yes to; a `kept` reflection repeats the annotation's own values) |
| `chosen_sources`, `offered`, `candidate_source`, `chosen_positions` | the tiles, as on an annotation, when the pair screen showed them (2026-10-05, below): the sources behind each pick, the tiles not picked in the order shown, which list made them, and each pick's place. Absent when no tiles were shown |
| `weak_part` | with route `near_miss`, or since v2.2 (2026-11-19) `drew_a_blank`, on a word of two or more kanji: the kanji it was weakest on or forgotten, empty for the whole word, as on an annotation |
| `note` | optional, local-only, as for annotations |
| `labels_shown` | whether the system's label was visible. `true` means anchored. With the switch on, a meaning attempt shows no label (there is none yet), so its rows say `false` |
| `system_label`, `label_version`, `label_verdict` | only when `labels_shown`: what was shown (`against`, `near`, `edits`: the kana diff, practice-sink KANA-DIFF.md), which diff version, and `agree` or `disagree` if the learner said. Since v2: Yes to "Is that what happened?" is `agree`, No `disagree`. With an in-review account the question is about that; from v2.1 the label is a second, optional question above it ("Is the guess right?", Right `agree` / Wrong `disagree`), recorded on the same reflection, and absent when neither was tapped |
| `label_text`, `label_source`, `label_source_version` | the words on screen, `device` or `sink`, and the sink's labels version (2026-09-24) |
| `review_answer` | v2: `kept` (Yes to "Still right?": the in-review account repeated) or `changed` (No, whether or not an account followed). Absent when there was no in-review account, or when only a label chip was tapped before leaving |
| `part`, `part_source` | v2: the kanji the account is about (its character) or `whole`, and whether it was `prefilled` (the sink's reading split, so possibly anchoring) or `asked`. Absent for one kanji, kana only, and a Yes on step 1. On a No left without an account, only an `asked` part is kept: a pre-fill left standing is not the learner's word |
| `part_prefilled` | v2.1: the kanji the screen pre-filled (its character), whenever a pre-fill was on screen, even if it was then changed, so the reading split's agreement with the learner can be measured. Absent when none was shown |
| `chosen_twins` | v2: for each pick shown as a twin tile (a kanji and a word with the same characters), the other twin's id, in the order of `chosen`. Absent when no pick was a twin |

`labels_shown` is `true` whenever a label or a pre-filled part was on screen. `candidate_source` on
the pair screen is `rung1_local_v8` from v2: v7's matching, twins merged into one tile, tiles that
relate to the named part ranked first (nothing hidden), one attempt in five shuffled
(`TileOrder`, byte 1; `chosen_positions` are in the order shown). The in-review screen stays on v7.

*As built:* until 2026-10-05 `chosen_via` was always `searched`, since no list was offered after
the review; the pair screen now offers the in-review tiles, so a tile pick is `offered`. Before v2
a verdict given without any account was its own reflection with an empty `route`, recorded again
only when it changed (2026-10-06). From v2 the screen writes exactly one reflection per account,
and leaving without one (Back, Next, a swipe) recorded nothing, a No included. From v2.1
(2026-11-18) leaving after a No, or after a label chip, records what was said on one reflection
with an empty `route`, no tiles and no `chosen`, as a verdict on its own was before v2: so a No
costs no more than a Yes, and `changed` and `disagree` are not under-counted (§4.7). Leaving with
nothing said still records nothing. The sink's readers skip an account that names nothing
(`landscape.accountsOf`), so after such a No they keep the in-review account as the latest.

**`kind: annotation-amend`** — **no longer sent from v2 (2026-11-17)**: a later reflection
supersedes the in-review account, as the sink's readers already take the latest account per attempt
(`review_answer: changed` marks one that disagrees with it). The sink still accepts the kind, for
older builds and the history. As it was: replaces nothing; supersedes an in-review annotation's account:
`amends` (the annotation's id), `attempt_id`, `session_id`, the corrected account in the
annotation's own fields (`route`, `chosen`, `chosen_via`, `note`), and `labels_shown`; since
2026-10-05 also the tiles it was chosen from (`chosen_sources`, `offered`, `candidate_source`,
`chosen_positions`) and `weak_part`, as on a reflection. Only offered for an attempt
that has an in-review annotation. The sink keeps both. "Current account" is the latest; the residual thresholds
are defined on the in-review annotation (practice-sink TAXONOMY.md §7), and amendments are
reported beside them, never silently merged in.

**Local-only, never leaves the device without an explicit decision:** `submitted_text`,
`accepted_answers_snapshot`, `edit_trail`, and any free text.

### 4.1 A worked example, from a real review (David, 2026-09-20)

The first real mistake datum this project has. Recorded because §10 says the taxonomy must be
designed against real submitted text, and because it is exactly the thing that is gone if it is
not written down. **One encounter, two attempts, two different kinds of wrong.**

The item was **外れ** (はずれ).

**Attempt 1 — typed はれ**, which is 晴れ. Rung 1 resolves this exactly: はれ *is* a reading of
another subject, so 晴れ arrives in the selector by lookup, no inference. But **the reason is
not what a classifier would have guessed.** David: *"I didn't mess the kanjis up"* — 外 and 晴
are not look-alikes. The mechanism was phonological, は…れ with the ず dropped; and he
separately offered a semantic hunch, that "outside" and "clear" feel conceptually close. **One
attempt, two independent routes.** §4 argued `route` should be a list on the grounds that two
routes were "rarer, and real". The first real example has two. Assume it is common.

**Attempt 2 — called it "disconnect"**, which is 外す: the same kanji and the same stem, the
transitive sibling of the intransitive 外れる/外れ. A different class again — not a look-alike,
not a phonological near-miss, a **word-family** confusion. And on the *meaning* axis, where
attempt 1 was on the reading axis.

**What it validates.** The annotation unit is the attempt (§2.3): one account covering this
encounter would have had to collapse a phonological slip and a word-family confusion into a
single answer. And the split between structured and free text (§4) holds — the structured
capture gets the durable topology (外れ↔晴れ on reading, 外れ↔外す on meaning), while the
*mechanism* — "both have は and れ" — is prose, arrives as prose, and is what the demoted note
exists for.

**Three gaps it exposes in the local candidate sources**, all cheap, all on-device, all
available from data `LocalCachingClient` already holds:

1. **Rung 1 must run on the meaning axis too.** Every illustration in this brief uses the
   reading direction (未 / まつ / 末). It is the same lookup over the same cache in the other
   direction — typed meaning → subjects carrying that meaning, including the user's own
   synonyms from `studyMaterials`. Attempt 2 is a meaning-axis case, and someone implementing
   from this brief could easily build only the reading half. (**Checked against a real cache,
   2026-09-20:** "disconnect" is not a primary or secondary meaning of 外す, it is the
   auxiliary-whitelist entry "To Disconnect", so rung 1 has to index those and tolerate the
   leading "to ". PLAN.md's stage 4 has the details.)
2. **"Shares a kanji" is its own source.** 外れ and 外す are siblings through 外, reachable by
   `componentSubjectIds` → `amalgamationSubjectIds` — both already cached, both already used by
   `SubjectDetailsView` (§2.5). It catches the whole word-family class, which exact-match
   lookup misses whenever the typed meaning is not a listed meaning of the sibling.
3. **Phonological near-miss is not on the ladder.** はれ happened to be an exact reading of a
   real subject. A near miss — wrong vowel length, wrong voicing, a dropped mora — resolves to
   nothing, and Japanese produces those constantly. Kana edit distance over the cached readings
   is cheap and local. The ladder has rung 1 as exact reading lookup and rung 2 as visual
   similarity; this sits between them.

### 4.2 Does this schema support the taxonomy? (audit, 2026-09-20)

> **Superseded as the standing audit (2026-09-23)** by `practice-sink/docs/specifications/TAXONOMY.md`,
> which carries these 14 rows forward (its §11 maps them) and adds the classes nobody had named.
> It still finds nothing irrecoverable missing from capture. Kept here as the record.

David, 2026-09-20, on being told the *mechanism* of a mistake lives in a free-text note: *"I'd
argue that 'both have は and れ' is something we want to identify in the analysis layer. It's
weird if we're not collecting vowel length or mora (or rendaku) — same goes for
transitive/intransitive pairs etc. — most of this should be detectable, should it not?"* Plus a
worry that this session had quietly dropped a taxonomy that already existed.

**He is right about detectability, and that is exactly why none of it is captured.** Every item
below is computable from the raw record, which makes it *revisable*, which puts it on the far
side of the sequencing rule (§2, §10). Nothing was dropped: the taxonomy was never in scope
here and still is not. But the older list is worth keeping for a different job — **as a
requirements check on the schema**. Run against §4, it is the best available answer to "are we
capturing enough?".

| # | Classification | What computing it needs | Where that comes from |
|---|---|---|---|
| 1 | Component/radical overlap | the confused pair, plus the component graph | `chosen` + the cached subject graph |
| 2 | Radical misinterpretation | as 1, where `chosen` ∈ components(asked) | as 1 |
| 3 | Semantic-cluster overlap | the pair, plus meanings *as they were* | `chosen` + `accepted_answers_snapshot` + the sink's `wk-snapshot` |
| 4 | Learning-proximity, semantic | co-learned, plus meaning distance | assignment milestone dates (§4) + snapshot |
| 5 | Learning-proximity, temporal | level and unlock/start dates | milestone dates; level is static per subject |
| 6 | Transitivity-pair confusion | shared components + okurigana shape | `chosen` + the cached graph (§4.1 gap 2) |
| 7 | On'yomi/kun'yomi failure, **including on correct answers** | the typed string plus every reading *with its type* | `submitted_text` on **every** answer + snapshot. This is precisely why §4 insists correct answers are load-bearing |
| 8 | Phonetic/vowel instability, mora, rendaku | typed versus accepted, compared at mora level | `submitted_text`, `raw_text`, `accepted_answers_snapshot` |
| 9, 10 | Weak reading / genuine gap / never stuck | exposure counts, and the blank distinguished from the guess | every answer captured + `context: skipped` (§2.4) |
| 11 | Typo, self-caught | the path taken to the final string | `edit_trail` — **the one weak point, see below** |
| 12 | Typo, submitted uncaught | final string plus the checker's verdict | `raw_text` + `checker_result: .Imprecise` |
| 13 | Vocab-derived kanji signal | the vocab→kanji edge, and which axis | `axis` + the cached graph. Axis-asymmetric by design, which matches the sink's §3 |
| 14 | Unclassified residual | the rate of "none of these" | `route`, an empty `chosen`, `collapsed` |

**Two things this audit turns up.**

- **`edit_trail` is load-bearing after all.** §5 currently ends "if it proves awkward, the field
  is nullable and nothing depends on it". That is no longer true: #11 versus #12 — a typo caught
  before submitting versus one submitted — is *only* distinguishable from the trail. Corrected
  in §5. It can still degrade under an IME; it can no longer be dropped silently.
- **Reading and meaning metadata drift, and per-answer capture does not cover it.**
  `accepted_answers_snapshot` records what would have been accepted for *this task*. Items 3, 4
  and 7 need more: every reading with its type, every meaning, as they stood at the time — and
  WaniKani revises those. That is not a hole in this schema; it belongs to the sink's dated
  `wk-snapshot` (its §8). Worth stating plainly, because it looks missing from here.

**What would actually be lost without the note.** Nothing on this list. The note carries the
*subjective* mechanism — "outside and clear feel close to me" (§4.1) — which no amount of
string analysis recovers, because it is about him and not about the strings. Mora distance,
rendaku and transitivity are all string and graph facts, and all of them survive.

### 4.3 What stage 1 writes beyond the tables above (2026-09-20)

Built, and watched running in a simulator (a practice review), so these are facts about the log:

- **Envelope:** `v` (1), `id`, `ts` (UTC ISO-8601, milliseconds), `device`, `producer`, `kind`.
  Every UUID is lowercase. **An answer row's envelope `id` is the `attempt_id`** an annotation
  refers to.
- **`context` so far:** `normal`, `practice`, `anki`, `retry`. **`practice` is new.**
  `isPracticeSession` has no value in the list in §4: `triage` and `assisted` belong to Sumi's
  mistake-tracking model, whereas a Tsurukame practice review never submits to WaniKani.
  `practice_session` is written as a boolean too, so a `retry` or `anki` row inside a practice
  session stays distinguishable. `retry` outranks `practice`. **The sink's brief lists the
  older vocabulary and needs `practice` added.** `primed` and `skipped` are still to come.
- **`attempt_index`** (new, 0-based): which go this is at one presentation of a task. It is the
  raw fact behind `retry`. **Retries already happen before stage 3 exists**: the four
  non-marking checker results leave the field editable, and with `showAnswerImmediately` off a
  hardware Backspace (`backspaceKeyPressed`) re-enables it after a wrong answer, and that path
  reaches `markAnswer` again (**from reading the code; it had not been run** at the time this was
  written, and §6's history is a reason to check). **Superseded:** stage 3's retry loop (§4.5)
  replaces this path entirely, so it no longer reaches `markAnswer`.
- **`presented_at`** (for a retry: when the previous attempt was submitted), **`first_input_at`**
  and **`edit_trail`**, capped at 300 snapshots with `edit_trail_truncated: true` when hit. The
  trail is in stage 1 because §4.2 makes it load-bearing; it was in no stage of PLAN.md.
- **`accepted_answers_snapshot`** is an object whose keys depend on the axis. Reading:
  `primary` and `alternate`, as `AnswerChecker` uses them (`alternate` is accepted outright for
  anything that is not a kanji). Meaning: `meanings` (not blacklisted), `synonyms`, `blacklist`.
- **Anki rows** are written when the user grades themselves (§3.1): `submitted_text` and
  `raw_text` empty, no `checker_result`, `is_correct` the self-report, `marked` true. Under
  `ankiModeCombineReadingMeaning` the app also grades the subject's *other* axis correct without
  asking. **That second grade is not captured as a row**; the row says so with
  `anki_combined: true`.
- **`kind: capture-state`** (§2.6) is written at a session's first question
  (`trigger: session_start`: `session_id`, `capture_enabled`, `practice_session`, app
  version/build, and the settings that change what a review means: `show_answer_immediately`,
  `show_full_answer`, `allow_skipping_reviews`, `enable_cheats`, `minimize_review_penalty`,
  `exact_match`, `group_meaning_reading`, `anki_mode`), and whenever the switch changes
  (`trigger: changed`). It is written whether or not capture is on. Verified: with capture off,
  a real wrong answer wrote no answer row and its session announced `capture_enabled: false`.
- **`overridden` cannot be a field on an answer row**, as §4's table has it. The override happens
  after the row was written, and the log is append-only. Stage 2 needs an event of its own that
  names the attempt.

### 4.4 Stage 2 events (2026-09-21)

Built and watched in a real session on a real cache:

- **`kind: reveal`** as in §4, with `axes_shown` (the subject's own axes readable at once),
  `hidden_until_expanded`, `show_full_answer`, `attempt_index` (attempts before the reveal) and
  **`related_shown` as a list of `{id, via, axes}`**, not bare ids. `via` is `component` (chips:
  only the primary **meaning**), `used_in` or `similar` (rows: **reading and meaning**, fewer for a
  radical or a vocabulary item with no reading). **A third source the brief did not name:**
  `similar`, the "Visually Similar Kanji" rows, filtered by the user's level. None of the three is
  hidden by "Show all information", so all are on screen at every reveal. The list comes from
  inside `SubjectDetailsView`, whose filters decide what appears; a copy of them elsewhere would
  drift (two independent attempts to predict the list were wrong before the recorded one matched).
- **`kind: reveal-expand`**: `reveal_id`, once per reveal, when "Show all information" unhides the
  subject's own remaining axes. It is a second event because the reveal row was already written.
- **Skips** are `answer` rows with `context: skipped`, `skipped_via` (`empty_submit` or `menu`),
  no `is_correct` (correctness does not apply) and no `checker_result`. A skip after a wrong
  answer leaves both rows; the skip's `attempt_index` counts the wrong one.
- **`kind: override`**: `attempt_id` (the latest attempt at the presentation; absent if none),
  `how` (`mark_correct`, `add_synonym`, or `typo_retyped`: a Typo forgiven by a correct retype,
  whose `attempt_id` is the forgiven wrong answer, not the latest attempt). Never written in Anki
  mode.
- **`kind: exclude`**: the item was removed from reviews. Not an `answer`, since it is a decision
  about the item, not an attempt at recalling it.
- **`related_shown` means rendered, not seen.** The "Used in" and look-alike rows sit below the
  fold when the subject's own sections are long, so whether one was actually scrolled into view is
  not recorded. Treat the list as what was available to be seen, and weight it accordingly.
- **Skips are not counted anywhere, and need not be.** Each skip is a row and a skipped item keeps
  its `encounter_id` when it returns, so "times skipped" is a count over rows per encounter or
  subject.
- **Open gap (§2.5), deliberately not built (David, 2026-09-21; PLAN.md "Parked"):** the "previous
  subject" button and tapping a related chip or row open the *full* details page of another
  subject mid-review (`didTapSubject`), which shows every reading, meaning and mnemonic. That
  exposure is larger than the reveal's and nothing records it. A `subject-view` event would; it
  is withheld until David has more experience with the app.

### 4.5 Stage 3: the retry loop (2026-09-21)

> **Changed 2026-09-23 (David): the field is cleared after a wrong answer.** Retyping over the
> old text produced a wrong attempt that was only leftovers (たばは for は). What was typed stays
> visible as a faint red placeholder until something is typed. An empty field there means
> "continue", never "skip".
>
> **A bug this exposed, present since the retry loop (stage 3, installed 2026-09-22).** An empty submit was a skip
> whenever "allow skipping reviews" was on, even straight after a wrong answer or a reveal.
> Upstream never met this, because it left the wrong text in a disabled field. So continuing
> past an answer already given could write `context: skipped`, `skipped_via: empty_submit`. It
> happened once in David's real log: 夕焼け, answer row `123e0a76`, after a marked wrong answer
> and a reveal at the same presentation. **Such a row is not an "I don't know"; read it as a
> continue.** Fixed: the skip branch now requires no wrong answer pending and an enabled field.
> The fix reached the phone at about 2026-09-23T05:34Z. **`app_build` cannot tell the two builds apart:** it
> read 1165 before and after, because the fork does not change the build number between its own
> installs. Identify an affected row by its pattern and its date: `context: skipped` with
> `skipped_via: empty_submit`, after a marked wrong answer or a reveal at the same presentation,
> from 2026-09-22 up to 2026-09-23T05:34Z. Recording the fork's own revision in `capture-state` would prevent this
> ambiguity; it is on the next build's list (practice-sink PLAN.md M1).

Built, and checked against a real submission (PLAN.md, State):

- With "show answer immediately" off, a wrong answer leaves the field editable. Each go after it,
  before the reveal, is a `retry` row with **`marked: false`**, and reaches neither `markAnswer`
  nor any counter. **A correct retry does not reveal the answer** (changed 2026-09-22, David: the
  first version did, and it interrupted the flow for no reason — the user's own retype is already
  the correct answer, nothing to show them). It plays the same confetti as an ordinary correct
  answer and moves straight to the next task, and still does not complete the item: it returns
  later like any wrong answer, exactly as before.
- **§2.3's claim that a retry only costs something if `minimizeReviewPenalty` is off holds, and the
  loop makes it moot:** retries are free under every configuration. Checked with the clamp off:
  three attempts, one marked, `reading_wrong_count: 1`.
- **Upstream already had a retry, and it counted.** It was reachable only by hardware-keyboard
  Backspace and went through `markAnswer` (from reading the code). The loop replaces it, so a
  hardware-keyboard retry is now free and no longer finishes the item.

### 4.6 Which kind of review, and the item's SRS state (2026-09-21, stage 3.1)

Prompted by custom reviews, which run outside the SRS schedule and so distort any spacing-based
analysis unless they can be told apart and placed against the item's state:

- **`review_kind` on `session_start`:** `srs` (scheduled), `lesson_quiz`, `recent_mistakes`,
  `recent_lessons`, `passed_apprentice`, `leeches`, `burned`, `katakana`, `subject_practice`, or
  `practice` (a practice session that did not say). Only the entry points know, so each says so; a
  session that says nothing and is not practice is `srs`. **`lesson_quiz` is its own kind
  because it is not practice (it submits) but is not a scheduled review either:** the item was
  just taught. Before this it was recorded as `context: normal`, indistinguishable from SRS.
- **`assignment` on every answer row** (answer, skip, Anki grade): `srs_stage` (0 unlocking to 9
  burned), `level`, `available_at`, `started_at`, `passed_at`, `burned_at`, each omitted when the
  assignment lacks it, the whole object omitted for a synthetic practice item. **It is the state
  before this session's outcome:** the session's copy is not updated as answers land. It is what
  tells an on-time review from an overdue one, or a custom review of an item due in two weeks
  from one due now.
- Verified on a real cache: an item at stage 6, due 2026-10-04, asked in a `leeches` custom
  review and then in an ordinary session. Both rows carried exactly the state decoded
  independently from the cache; the kinds and contexts differed as they should.
- ~~**Still not built, and it is a gap:** `kind: encounter` (§4) has no stage.~~ **Built
  2026-09-23**, as two events, because the two halves happen at different times and places:
  - **`kind: encounter`** (`status: queued`): written when a subject is finished and its result
    queued. It carries the encounter id, `srs_stage_before`, and the wrong counts exactly as
    they will be sent (after `minimizeReviewPenalty`'s clamp). The wire truth is now in the log.
  - **`kind: encounter-result`**: written by `LocalCachingClient` when WaniKani's answer is
    final. `submitted`, `lesson_started` or `rejected` (a 422, dropped as upstream always did);
    a network failure is not final and writes nothing. `after` is the assignment **as WaniKani
    updated it**: the real stage after, and the next review date. The local cache only guesses
    one stage up or down.
  - It is sent after the session, perhaps offline and much later, so it cannot know its
    encounter id. **It joins to its `encounter` by `assignment_id` and `created_at`** (the
    review's own timestamp, which both carry). `assignment_id` alone is not enough: only one
    result per subject is ever *pending*, but the same subject can be reviewed twice in a day.
    David's 得 was, on 2026-09-23: dropped to stage 1 at 16:53, due again at 20:00, answered at
    21:51. Where `created_at` is absent on both, take the first unused result after the
    encounter.
  - **Seen against the real server (2026-09-23 export):** 20 reviews queued, 20 answers from
    WaniKani, every one `submitted`, about half a second after queueing. Every stage change
    matched WaniKani's rules, e.g. 約 6→4 for one wrong meaning at stage 6, 得 2→1 at stage 2.
  - Upstream's `APIClient` decoded that response and threw it away. The fork adds
    `sendProgressKeepingResponse`; `sendProgress` is unchanged for upstream's callers.
  - Practice sessions send nothing, so write neither.

### 4.7 Stage 6: the post-review pass, as built (2026-09-23)

§2.8's design, built. What the design did not say:

- **Where it lives.** Two sections on the review summary, above the per-level lists:
  "How sharp did you feel?" (the 1–5) and "Wrong answers" (every plain wrong attempt of the
  session, in order). The upstream screen gained one optional `setup` parameter and one line in
  `doneClicked`. The rest is fork-owned: `PostReviewSummary.swift` (the sections and their
  cells) and `PostReviewPairViewController.swift` (one attempt).
- **What a row shows.** The typed text beside the primary readings or meanings, and the in-review
  account if one was given. **A reading shows `submitted_text`, not `raw_text`:** the field can
  still hold an unconverted romaji "n" (とざn) that submitting turns into ん, and the checked text
  is what the pair is about. A meaning shows what was typed.
- **Which wrong attempts.** `.Incorrect` only, the same rule as the in-review screen; retries
  included, since each attempt is its own unit. They are kept in memory for the session
  (`CaptureSession.reviewedAttempts`). Everything in them is already in the log.
- **The pair screen.** The subject's gradient, the pair, the four categories and "Another item"
  (search). One tap records a reflection and returns. **"Reclassify"** appears only when there
  was an in-review account; it turns the same grid into an amendment. With labels on, the
  device's label and Right/Wrong sit under the pair. A verdict goes into the next reflection;
  leaving with only a verdict records it on its own.
- **Which rows are done (2026-10-05, fork `7812cf4`, on the phone).** A row with anything recorded
  (a reflection, an amendment or a verdict) shows a grey tick in place of its chevron, still
  tappable. A label judged Right turns green with a tick; Wrong red, crossed and struck through.
  The pair screen fills Right or Wrong in the same colours, and reopened it shows the verdict
  already given.
- **The pair screen redesigned (2026-10-05, fork `51e07ed`, built and simulator-checked, NOT on
  the phone; David held it back).** The in-review screen's choices replace the four categories:
  Search, the same ranked tiles (`CaptureUI.candidateTile`, shared by both screens), then Near
  Miss (with "Which part was weak?" on a word), Note, Forgot and Typo ("Ask Again" in review;
  nothing is asked again here). "Misremembered it" goes, as it went from review on 2026-09-24.
  Recording one moves straight on to the next wrong answer not yet done, wrapping round, and back
  to the summary after the last; "Next · n left" at the top right moves on without recording.
  Tile picks record the tiles (§4, `kind: reflection`). Open (David, 2026-10-06): Reclassify's
  mode is now marked only by a caption line, easy to miss; make it unmistakable, or drop it.
- **Pair screen v2 (2026-11-17, branch `capture/pair-screen-v2`, on the phone as `2ba62e0` (D34);
  japanese-apps `docs/PAIR-SCREEN-SPEC.md`).** Supersedes the redesign above, keeping its tiles,
  Next and auto-advance. The screen leads with its own opinion:
  - **Step 1, one question.** With an in-review account: a white card with "In review: Near miss ·
    夕 was weak", the label under it when this attempt is labelled, and **Still right?** Without
    one but with a label: "Looks like: …" and **Is that what happened?** With neither, the screen
    starts at step 2. Yes records a reflection and moves on: the account repeated
    (`review_answer: kept`, its own route, chosen, chosen_via and weak_part), or the label as the
    account (`route: ["as_labelled"]`, `chosen` the item the label names via `ShownLabel.names`,
    `chosen_via: ["label"]`, `label_verdict: agree`). No collapses the card to one outlined line
    on the gradient ("… · not right", "… · no") and goes on.
  - **Step 2, which part**, on a word of two or more kanji (readings and meanings). Pre-filled
    ("Part: 夕, from the reading", with Change) from the sink label's optional `part` key, kept on
    the summary row (`ReviewedAttemptModelItem.prefilledPart`) whether or not the sink's words
    replace the device's, and only when it is one of the word's own kanji. Asked otherwise: each
    kanji with its reading and meaning, and "Both, or the whole word".
  - **Step 3, the options:** "Was it another item?" (the tiles), "Search for another item", then
    "Or what happened": Near Miss, Forgot, Typo, Note in a 2 × 2 grid, the in-review choice
    subtitled "(in review)". Tiles come from `CandidateProvider.pairTiles`: v7's ranking, a kanji
    and its same-character word merged into one tile captioned "kanji and word" (counted as the
    asked item's type unless only the other twin has the typed reading or meaning), the part's
    tiles moved to the front without dropping any, and `TileOrder`'s one-in-five shuffle on top.
    Near Miss takes its weak part from step 2 and does not ask again.
  - **Recording** writes the one reflection (§4), shows "Now: …" for 0.9 s, and moves on. Back,
    Next and a swipe back record nothing, a No included (changed in v2.1, below). Everything below the top scrolls and
    stops above the keyboard.
  - **Retired:** Reclassify, `annotation-amend` sending (`recordAmendment` is gone; the payload
    stays for the contract), the Right/Wrong buttons, and the verdict recorded on its own.
  - **Verified in the simulator** on the scrubbed cache (17 Nov's session: 夕焼け ゆやけ with Near
    Miss → 夕 in review, 倒産 とざん, 派 たば), with push off and the sink's `part` for 夕焼け
    stood in by a temporary harness. All five reflections matched spec §4.1. Screenshots and
    notes: `Japanese Projects/pair-screen-screenshots/v2/`.
- **Pair screen v2.1 (2026-11-18, branch `capture/pair-screen-v2-1`; japanese-apps
  `docs/PAIR-SCREEN-SPEC.md` §2, §4.1 and §8, from the independent review of v2).** Three changes,
  one phone build:
  - **A, the label as its own question.** When an in-review account and a label are both
    shown, the label leaves the account's card and becomes a second, optional question in an
    outlined box above it (guess first, then his answer, so what a No opens sits under the
    question it answers): "Looks like: …", then **Is the guess right?** with two small capsule
    chips, **Right** and **Wrong** (layout split, and the guess put on top, at David's word, 2026-11-18). A tap sets
    `label_verdict` on the reflection the screen writes; tapping the chosen one again clears it;
    the chosen one is filled green or red, the summary row's colours. "Still right?" stays about
    the account. After a No the box stays, above the collapsed account, so a verdict can still be
    given in steps 2 and 3. The label-only question has no chips: its Yes and No are the verdict.
    Under v2 verdicts fell to the few attempts with no in-review account (98% have one); this
    brings them back.
  - **B, a No is kept.** Leaving after a No (Back, Next, a swipe back), or after a chip, records a
    reflection with an empty route: `review_answer: changed` after a No to "Still right?",
    `label_verdict: disagree` after a No to the label, plus any chip. Recorded before Next steps
    on, so the summary already counts the row as done ("Now: not right"). The rules are
    `CaptureSession.PairAnswers` (`onAccount`, `onLeaving`), unit-tested.
  - **D, the pre-fill is kept.** `part_prefilled` names the pre-filled kanji whenever one was on
    screen, also when Change replaced it.
  - The sink's contract gains `part_prefilled` (practice-sink, `tsurukame-contract.json`); ingest
    needs no change. **Verified in the simulator** with a temporary harness pushing the screen on
    夕焼け typed ゆやけ (Near miss · 夕 in review, "Vowel shortened", 夕 pre-filled): the two
    questions, the boxes after No, Back after No and Wrong (recorded once, `not right` + `disagree`), a swipe
    back after No (once, `not right`), and Back on the label-only question with nothing said
    (nothing recorded). Screenshots: `Japanese Projects/pair-screen-screenshots/v2-1-*.png`.
- **Pair screen v2.2 (2026-11-19, branch `capture/pair-screen-v2-2`; japanese-apps
  `docs/PAIR-SCREEN-SPEC.md` §9).** Forgot names a part, never an item:
  - **In review**, Forgot on a word of two or more kanji asks "Which part did you forget?" (the
    kanji in written order, Whole word, Cancel), Near Miss's step shared
    (`AttemptAnnotationViewController.askPart`), and records `weak_part`. Cancel goes back
    without showing the answer.
  - **On the pair screen**, the in-review card reads "In review: Forgot · 僧" (Near Miss keeps
    "· 夕 was weak"), and Yes repeats `weak_part`. Step 3's Forgot takes the part from step 2 as
    Near Miss does ("Now: Forgot (僧)"). "(in review)" marks Near Miss or Forgot only when the
    part is the in-review account's too.
  - **When the in-review account is Forgot, a label that names another item is not shown** (no
    box, no chips); `labels_shown` then follows the pre-filled part alone. Labels that name no item
    still show, and the pre-fill still comes when the attempt is labelled.
  - The sink's feed stops making `match` pairs for a Forgot or a Near Miss with nothing chosen
    (practice-sink#36). Nothing new crosses the contract: `weak_part` was already a listed key.
- **The candidate index is built once per session (2026-10-05, fork `0ed0385`, on the phone).**
  `CaptureSession.prepareCandidates` builds it in the background when the review starts (subject
  rows read in the database queue, decoded outside it), and the review and its summary share it.
  It was rebuilt in the summary's segue before: about a second of decoding 9,410 subjects, the
  pause between the last review and the summary (simulator: 1,771 ms to 690 ms).
- **The device label** is `KanaDiff.swift`, the Swift copy of practice-sink's
  `src/kanadiff.js`. Both copies run the same golden vectors, and the sink can recompute any
  recorded label from the attempt's own row (`labelFor`). Meanings have no device label yet.
- **Export.** Tapping Done on the summary exports again, so what was said there reaches the file
  immediately rather than at the next session. Leaving the app does too, as before.
- **Verified in the simulator on the real cache:** two practice sessions on 夕焼け, 倒産 and 派,
  answered wrong the way David did (ゆやけ, とざん, とおさん, たば).
  - Unlabelled: the 1–5, a reflection with a note, a reflection associating 旅 (たび) by search,
    and an amendment of "Misremembered it" to "Typo" all wrote correct rows. The amendment named
    the annotation's own id, and every row said `labels_shown: false`.
  - Labelled: the switch wrote its `capture-state` row. The labels read "う dropped: vowel
    length · さ→ざ: voicing", "う→お: same sound, other spelling" and "not close to は". A Right
    with a category and a Wrong with nothing else both wrote anchored reflections.
  - **The JS copy recomputed both recorded labels from the exported answer rows and agreed
    exactly.** That is the cross-language check working on real device output, not just on
    vectors.

### 4.8 The answer as a `trial` (2026-10-30, the trial migration's step S2)

japanese-apps `docs/MIGRATION-PLAN.md` §2.1: every producer's judged attempt is one event kind,
`trial`. From this build the fork writes each answer as `kind: trial` (`TrialPayload` around the
unchanged `AnswerPayload`); no new line says `answer`. Every field of the answer above stays on
the line, flat, under its own name (`axis`, `is_correct`, `checker_result` and the rest), and these
are added beside them, exactly as the sink's `legacyToTrial` computes them from an old answer:

| field | value |
|---|---|
| `trial_v` | `1`. A payload field: the envelope's `v` stays `CaptureEnvelope.version` for every kind |
| `link` | the `axis` (`meaning` or `reading`) |
| `direction` | `from-form` |
| `mode` | `typed`, or `reported` for an Anki grade (`context: anki`) |
| `cue`, `target` | `{subject_id, facet: "form"}`, `{subject_id, facet: <link>}` |
| `correct` | `is_correct`, or `null` for a skip (which still omits `is_correct`) |
| `help`, `source` | `null` |
| `timing` | `{t0: presented_at, first_input: ms from it}`, in whole milliseconds between the two instants as written; `first_input` absent when nothing was typed |

No `from_legacy`: that marks a line converted on the sink. Lines already on the phone stay as
they were written, `answer`, which is why the push watermark must be at its last event before the
store swap (MIGRATION-PLAN.md S4). `TrialVectorTest` holds the fork to the sink's hand-written
vectors (copied byte for byte into `ios/Tests/Fixtures/`); `verify-export.py` checks both shapes.

### 4.9 The pair screen's tiles, and what a Near Miss asks (2026-11-30 to 12-01)

The full account is japanese-apps `docs/PAIR-SCREEN-SPEC.md` §10 (decisions D47 to D51). In
short, for this codebase:

- **Finders** (`CandidateProvider.pairTiles`, `PairFinder`): v8, v9 (radical fold; word-kanji
  sources ranked last; a swapped kanji high only when it looks like the one it replaces) and v10
  (`rankedByMistake`: bands by axis and item kind; exact readings by named-before, look-alike,
  evidence, nearest level; a meaning's likely typo only when one English is closest; a word reading
  of 3+ kana ranks its shared-kanji words, look-alikes and near misses by kana distance). A lone
  tap kana keeps v9's row.
- **Live split:** `PairFinder.of(attemptId)`, byte 2 even is v10; the arm is the account's
  `candidate_source`. `TileOrder` (byte 1) still shuffles one attempt in five; byte 0 is the
  unlabelled sample.
- **History:** `CaptureStore.namedBefore` (what this phone named for each item and axis), read once
  a session and again after each pick.
- **Inferred part:** `CandidateProvider.partPick` (`own_kanji`, `swap`, `look_alike`), recorded as
  `chosen_part` on annotations and reflections; the tile says "for 衣".
- **Kanji swapped before:** `KanjiSwaps` (in `CapturePush.swift`) fetches the sink's
  `GET /v1/kanji-swaps` once a run into Application Support; on the v10 arm `swapped_before` offers
  the kanji given before in place of the asked kanji or one of the asked word's.
- **After a near miss** (`CaptureSettings.afterNearMiss`, tsurukame-capture#24): Which part
  (default) asks words of two kanji or more which kanji and gives kanji Name it; Name it gives
  everything the chips; Nothing asks nothing. Each Near Miss records `near_miss_ask`.
- **How the chips are graded** after the eye: each kana-diff edit falls under one chip
  (`KanaDiff.Edit.namingChip`): Length for a long vowel, a beat dropped or added (っ, ん) and big
  or small kana (ゃゅょ size, つ ↔ っ; tsurukame-capture#23, 2026-12-01); Voicing for voicing,
  rendaku and handakuten; then Vowel; then Consonant. A found chip gets a green border, a pick it
  doesn't share a red one, and edits no chip covers (the same sound spelled otherwise, swapped
  order) are lines under the chips.
- **Replay:** `ios/Tests/TileReplayTest.swift` with `utils/tile_replay/{prepare,report}.py`
  (`report.py --pair=v9,v10`; `TILE_REPLAY_SWAPS` feeds the sink's swaps). Inputs and results hold
  what was typed and stay in the ignored `out/`.

## 5. The edit trail

`answerFieldValueDidChange()` (`ios/ReviewViewController.swift:1030`) already runs on every
change to the answer field — reached from the `.editingChanged` action at `:304` and from
`textField(_:shouldChangeCharactersIn:)` at `:1045`. Capture is an append inside a function
that is firing anyway.

**This is not the same thing as `raw_text` (§4)**, and both are wanted. `raw_text` is the
final string as typed before normalisation; the trail is how it got there. The trail is where
*instability* shows — restarts, backspaces, a switch between two candidate readings — which is
the evidence a single final string cannot carry (David, 2026-09-20).

Under a Japanese keyboard those snapshots are IME composition states, not keystrokes. **So
derive only what survives that:** the longest text reached versus the text submitted, and how
many times it got shorter. That answers the question it exists for — was a typo self-caught
before submitting — without pretending to keystroke fidelity.

**Something does depend on it** (corrected 2026-09-20). An earlier version of this section said
the field was nullable and nothing depended on it. The distinction between a typo caught before
submitting and a typo submitted uncaught is derivable from nothing else (§4.2, items 11 and
12). The trail may still degrade under an IME to just "longest reached versus submitted"; it
may not be dropped without losing that distinction.

## 6. Submission — keep it working

Submission already works. Do not rewrite it. The known pitfalls, for reference if you touch it:

- ~~Submit `subject_id` only; sending `assignment_id` alongside is a documented 422.~~
  **Wrong — struck 2026-09-20.** The working app does the opposite:
  `WaniKaniAPI/Sources/WaniKaniAPI/APIClient.swift:380` sends `assignment_id` and no
  `subject_id`, and has done daily without a 422. This bullet came from the session that could
  not compile. Do not "fix" the submission path to match it.
- `incorrect_meaning_answers` / `incorrect_reading_answers` are **per-session** counts, not
  lifetime totals.
- One review submitted per item, once it is finally answered correctly. Wrong attempts before
  that increment local counters only.
- A session interrupted mid-encounter must already be durable locally (`status: in_progress`).
  WaniKani has no concept of a partial review to recover.
- Bounded retries; **re-check the assignment's state before retrying** rather than blindly
  resubmitting, or a succeeded-but-unacknowledged submission double-counts.
- If setting `created_at` explicitly for offline-then-sync: **verify first** whether WaniKani
  rejects a `created_at` earlier than the assignment's `available_at`. The whole offline path
  depends on the answer and a 422 in the field is a poor place to learn it.

## 7. Export — not optional, and not later

> **The daily files stopped on 2026-12-23** (Dave: "if the phone is keeping copies, then there's no need
> to keep export files on device"). They were insurance from before the sink. Now the log itself is in
> the device's backup, the sink holds what was sent, and a new phone can be filled from it (§7.1). What
> stays is **Share everything…**, which writes the whole log to one file, in the same envelope.
> Leaving the app, and the ends of §3.4, still send to the sink. Files already on the phone stay until
> Dave deletes them on the Log page, which first checks that the log holds every event in them
> (`OldExportFiles.swift`). With sending off, the log and the device's backup are the only copies. The
> rest of this section is the record of how it was built.

Once capture works, the entire dataset lives in one iOS app's SQLite. That is durable against
a crash, not against a reinstall, a lost device, or a bad migration of your own. The founding
lesson of this project is that history cannot be recovered after the fact, and it applies to us
exactly as it applied to WaniKani.

**Export is automatic, on review completion** (David, 2026-09-20) — written at the end of a
review session, not only when someone remembers to press a button. Keep a manual share-sheet
control as well, for pulling the file off the device on demand.

Two decisions that matter more than they look:

- **Write it into the app's `Documents` directory.** That folder is included in the device's
  own backup, so an automatic export there is off-device insurance without writing a single
  line of sync code. Making it visible in the Files app (`UIFileSharingEnabled` +
  `LSSupportsOpeningDocumentsInPlace`) then makes "get it onto the Mac" a drag rather than a
  feature.
- **Export the shared envelope, not a table dump.** JSON lines, one event per line, in the
  §4 shape. The sink (§8) ingests two producers — this app and the handwriting app — and
  should not have to know either one's private schema. **This is the one part of the sink's
  design that has to be decided in this session,** because it is the format the file is
  written in, and files written now are read for years. Everything else about the sink can
  wait.

Roughly an hour of work, and it insures everything above it.

**Sanity-check an export with `ios/Capture/Tools/verify-export.py <file.jsonl>...`** before
trusting or analysing it: valid JSON, id uniqueness within a file, timestamp ordering, edit-trail
consistency, and the `marked`/checker-result/context rules this section states. It formalises
checks that were being redone by hand against real exports, twice; run it on any file given
`kind: answer` a serious look. It is read-only.

**As built (2026-09-20).** One file per local calendar day, `capture-YYYY-MM-DD.jsonl`, in
`Documents/capture/`. A day's file is **regenerated whole from the log, never appended to**, so
an interrupted or repeated export cannot duplicate a line or tear one. Only days holding events
newer than a stored watermark are rewritten, so earlier days stay byte-identical, and the
watermark moves only after every file has been written. The log is the source of truth, so the
trigger decides only how soon a file appears, never whether it is complete. Triggers: the end of
a session (§3.4), leaving the app, since a session is often abandoned rather than ended, and a
manual "Export now". "Share everything" writes one combined file for the share sheet.

### 7.1 Restore from the sink (Dave, 2026-12-23)

The phone's log is what History, Health and the pace read, with or without a sink. A new phone moved
over from the old one's backup brings the log with it. One set up without that starts empty, and
**Import history** (Capture settings › Sync) fills it: `CaptureRestore.swift`,
practice-sink READ-API.md `capture-history`.

- **Allowed on the sink first:** *Allow restore* beside the phone on the token page, for 24 hours.
- **By itself on a new phone:** with *Import history* ticked on the page's Add device, a phone with no
  answers starts as soon as it has connected, on the Sync page. The sink's ping says whether it may
  (`restore`); an older sink says nothing, which is no. The permission lasts an hour and one download.
- **All or nothing.** Pages wait in the `restoring` table until the last arrives, because half a history
  would make Health and the pace wrong. A cut-off download changes nothing.
- **Lines are kept as the sink holds them**, under their own ids, times and old device id. An event
  already in the log stays as it is. `events.restored` marks them, so they are never sent back, until
  the phone is paired with a different sink.
- **An event's local day** is worked out again from its time, in this phone's time zone.
- **Worked out from the events:** reinforcement plans, Recovery's sessions and ends
  (`CaptureStore.rebuildFromLog`), and which items are leeches (§7.3). Recovery's open items come from
  the sink's plans as before.
- **Not brought back,** because no event records it: items held out of recent mistakes that day, falls
  only a sync saw, how long a leech review has waited, and the settings. Anything the old phone never
  sent is not on the sink.

### 7.2 A copy in iCloud (Dave, 2026-12-24)

For a phone with no server: a backup, and the history for a new phone. `ios/Capture/CaptureCloud.swift`.

- **One place at a time.** Capture settings › Sync keeps a copy in *This phone only*, *My server* or
  *iCloud* (`CaptureSettings.syncPlace`). A phone that uses a server never sends anything to iCloud.
  `capturePushEnabled` is still the server's switch, so a phone that synced before this still does.
- **A build option, off by default.** `FORK_APPLE_SERVICES = ICLOUD` picks the entitlements and compiles
  the CloudKit code in. It needs a paid account, and registers the container `iCloud.<bundle id>`, which
  Apple lets you hide but never delete. `NONE` builds without iCloud or web links, for a free account.
- **What is kept.** One record an event in a zone of the private database: the event's id is the record's
  name, and its line is an encrypted field. One more record holds the copy's own id.
- **Sending** is the sink's way (§2.7): after each review and on leaving the app, everything after a
  watermark, oldest first, stopping at the first failure. iCloud's watermark is its own, so going back to
  a copy sends only what is new. `events.restored` says which copy a line came from (1 the sink, 2
  iCloud), so each is sent what the other gave, and neither what it gave itself.
- **When iCloud asks for a pause,** as it did in testing for a second upload of 25,000 events straight
  after the first, sending waits that long and carries on by itself while the app is open. After that it
  goes on at the next review. An import waits the same way, for up to two minutes at a time.
- **Importing** is §7.1's import, all or nothing.
- **It stops and asks** when the phone is signed in to another iCloud account, when the copy has been
  deleted (or deleted and made again by another phone, which its id shows), and when iCloud's keys were
  reset. Nothing is ever put back by itself. *Start a new copy* sends everything again.
- **The plain CloudKit calls, not CKSyncEngine,** which needs iOS 17 and push notifications to handle
  records that change. An event never does.
- **Two devices at once** can both send, and import each other's events by hand. Keeping their stacks and
  practice in step as they go is not built.

### 7.3 Which items are leeches (2026-12-24)

Membership of the Leeches stack is decided from WaniKani's statistics as they stand when an item reaches
Guru 1, so nothing can work it out again later. Two kinds record it, written with the table they
describe, all or nothing (`CaptureStore.recordLeeches`):

- `leech-seed`: `members` (every subject id in the stack), `threshold`, `rules_version`. Written once a
  phone, the first time a queue build runs with the stack on.
- `leech-change`: `subject_id`, `member` (true when it joined), `stage`, `threshold`, `rules_version`.

An import works the table out again from the merged log (`leechesFromLog`): the log's **first** seed, then
every change after it in order. A later seed is another phone's own guess, made before it had the history,
and is passed over. A log with no seed leaves the phone's own membership as it is.

## 8. The sink — its own repository, its own session

**Not part of this work.** Recorded here so the export format (§7) is built to fit it.

The rule stands: **the app never needs a server.** The device is complete on its own, and
nothing in a review depends on the sink being up. But *analysis* may well depend on it —
there is only so much that can be done on a phone — and those are different obligations.
Worth stating the distinction plainly, because conflating them is how a dev tool quietly
becomes a dependency:

- **Availability-critical: nothing.** Reviews, capture and export work with the sink switched
  off, forever.
- **Analysis-critical: possibly everything.** SQL and Python over the real log is the point,
  and that is a legitimate dependency as long as it never reaches back into the review path.

**It should be its own repository** (David, 2026-09-20), not an endpoint bolted onto
sumi-kanji's `server.js`. That file is a dev web server for the handwriting app that happens
to have a `/_capture` endpoint; the sink serves *two* producers and belongs to neither. A
separate repository also gives its data — which is real personal data — its own ignore rules,
rather than sharing them with a repository that gets pushed to GitHub.

Shape, when someone writes its brief: an `/_events` endpoint appending to SQLite,
**idempotent by the event UUID**, so resends and two sync paths are harmless and no conflict
resolution is needed — concurrent devices produce independent true facts. Fed from exported
files first, a live push only if that ever proves too slow. This is also where classification
runs (§2).

**Security, unchanged and non-negotiable:** the WaniKani token never reaches the sink.

**Security, non-negotiable:** the WaniKani token is a credential. It stays where tsurukame
already keeps it, on the device. **It is never sent to the sink, never written to a document,
never printed, never committed.** The sink receives `subject_id`s and the user's own derived
data, and its contents are real personal data living only in gitignored folders.

## 9. Definition of done

1. Every submitted answer produces a durable row, including the four cases that never reach
   `markAnswer` (§3.1).
2. Reviews still submit exactly as before, and answer checking is byte-for-byte unchanged.
3. The log survives force-quit mid-session.
4. A wrong answer can be tried again before the reveal, and every retry is captured with
   `context: retry` and `marked: false` — **`readingWrongCount` and `meaningWrongCount` are
   byte-for-byte what they would have been without this feature** (§2.3). Verify against a real
   submission, not by reading the code.
5. **Corrected 2026-09-23:** right after each wrong attempt, its own screen (not the mnemonic
   reveal) puts that attempt in front of the user, answerable on its own (§2.2, §2.3).
6. An attempt that resolves through the rung-1 index opens **straight onto the candidates** —
   no category is presented, and the category list appears only behind "none of these" (§2.3).
   One annotation per attempt, `route` derived from the pick.
7. A skipped review produces a durable row with `context: skipped` (§2.4) — today it writes
   nothing at all.
8. Every reveal writes a `kind: reveal` row naming the related subjects that appeared on
   screen with it (§2.5). No contamination is computed on the device.
9. A later attempt at a subject annotated earlier in the same session is captured with the
   `primed` context (§2.2).
10. The summary screen offers a skippable 1–5, written as `kind: observation` (§4), and the
    post-review list of the session's wrong attempts (§2.8): pairs unlabelled unless
    `captureShowSystemLabels` is on, with reflections and amendments as their own events,
    each recording `labels_shown`. **Built 2026-09-23 (§4.7).**
11. *(Until 2026-12-23, §7.)* A review session ending writes an export automatically, in the shared envelope, into a
    folder that the device backs up (§7). The manual share-sheet control also works.
12. The exported file opens on a Mac and round-trips.
13. The fork still merges cleanly from upstream, and signing is committed separately (§3.3).
14. No classification on a hot path, no sync, no assistance before an answer.
15. Both switches exist and work (§2.6), the session records their state, and a change to
    either writes an event — so a gap in the log can be told apart from a week of no reviews.
16. If push is built: it is off by default, the URL is configurable, a failed push never
    affects a review or blocks a session ending, and a test asserts no credential appears in
    the payload (§2.7). **Built 2026-09-24; not yet live** (PLAN.md, stage 7).
17. Every session's `capture-state` records the fork's own revision (the git commit, marked
    dirty when uncommitted), so each row can be tied to the code that wrote it. `app_build` does
    not change between the fork's own installs (§4.5, the skip artefact).

Then: use it daily and let data accumulate. The taxonomy that reads this log is deliberately
undecided, and should be designed against real submitted text some months from now, not now.

## 10. Answered, and still open

**Answered by David, 2026-09-20 — do not re-ask:**

- *Anki mode?* A context value on the row, not a skipped row or a separate path (§4).
- *Export manual or automatic?* Automatic, on review completion, plus a manual control (§7).
- *Raw pre-normalisation text?* Yes — and separately the edit trail, because instability is
  the thing worth capturing and a final string cannot show it (§4, §5).
- *Touch `AnswerChecker.swift`?* No.
- *Should the sink be its own repository?* Yes (§8).
- *What about a UI for the user's own account of a mistake?* In scope, minimal, after the
  answer is locked (§2.1).
- *What does the in-review affordance look like?* **Corrected 2026-09-23:** its own screen,
  pushed right after each wrong attempt — not folded into the mnemonic reveal, and not deferred
  until it. Candidates collapse straight into the selector; categories are the fallback behind
  "none of these" (§2.3). Never a category menu first.
- *Is the answer revealed as soon as you are wrong?* No — retries come first, captured and
  never marked (§2.3). **Changed 2026-09-25 (David):** a *correct* retry answers the task
  (`markAnswer(.Correct)`, marked), doing what the re-ask later in the session did, so a missed
  item is not asked twice. WaniKani keeps the first mistake; a wrong retry is still unmarked.
- *Export: one file rewritten, or dated files?* Dated (David's gut, 2026-09-20), and how is in
  §7 as built.
- *What does a fork-authored file's copyright line say?* `// Copyright 2026 comebacktomorrow`, with
  upstream's Apache header text otherwise unchanged (David: fine to say nothing, so this is
  the low-key option).
- *Is `route` a list?* Yes. Single-select in the UI is fine; the stored shape is a list (§4).
- *Free text?* Demoted to optional elaboration behind "none of these", never a route, never
  aggregated (§4).
- *Health data — sleep, temperature, time of day?* **Not captured.** It is joinable from
  HealthKit later on `timestamp`, so it is not irrecoverable. Only the subjective 1–5 is (§4).
- *Does the deferred reveal become this fork's default?* No — **a recommendation**, not a
  forced default. `Settings.showAnswerImmediately` stays the user's, and capture works either
  way; you simply get less evidence with it on (§2.4).
- *An end-of-session summary of what was confused?* ~~Deferred — not actionable (§3.4).~~
  **Reopened 2026-09-23 (David): yes, as the post-review summary (§2.8).** It confirms
  mechanisms that cannot be known in the review. It shows pairs, unlabelled unless a
  development switch is on, and lets an in-review account be amended as its own record.
- *Does a reveal contaminate related items?* Yes, and visibly — the details view shows the
  neighbours with their readings. Capture the reveal, derive the contamination in the sink,
  never on the device (§2.5).

**Still open — raise rather than guess:**

- Whether anything nudges toward the reveal after N retries, or the loop is purely voluntary.
- ~~Whether a secondary end-of-session sweep (§3.4) is built at all.~~ Answered: §2.8.
- Whether an annotation may be added later from the item page, or only in the moment.
  *Partly answered:* at the end of the session it can be amended or reflected on (§2.8); later
  than that is still open.

## 11. Background, if you want it

Not required reading. All in `sumi-kanji/docs/`:

- `wanikani-mistake-tracking-proposal.md` — the full design. §4's "1a" is the schema above.
- `practice-data.md` — the shared event envelope (§2), the layered model (§1), the sink (§5),
  and **§1a, the rule that writing and recognition are different abilities and evidence never
  crosses between them.**
- `plan.md` — where this sits relative to the handwriting app. They are peers: neither depends
  on the other, and either would be worth building alone.

**A note on Xcode (superseded 2026-09-20).** The session that wrote this brief could not
build — its Xcode tooling was unavailable, so nothing here had been compiled. **That is no
longer true.** As of 2026-09-20 the app:

- builds for the iOS Simulator and for a signed generic iOS device, both clean;
- installs and launches on an iPhone 17 Pro simulator, reaching the WaniKani sign-in screen.

Every line number in this brief was re-verified against the working tree on that date; two
were wrong and have been corrected (§2.2, §3.1). The Swift files this brief cites are
byte-identical to `d7e2ce5`.

**Still unverified:** the two DGCharts views (`CurrentLevelChartItem`,
`UpcomingReviewsChartItem`). They sit behind WaniKani sign-in, and the Charts pin jumped ~74
commits past 4.1.0, so their rendering has not been looked at by a human or a screenshot. If
you sign in, glance at them before trusting the chart tier.

Design claims remain unverified against a *running* app — nothing below the build level has
been exercised.

Source read at `d7e2ce5`; build state verified at `3046bf1`.
