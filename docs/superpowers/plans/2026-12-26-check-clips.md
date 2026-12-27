# Check Clips Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let a person settle, in a couple of minutes, the few clips the models disagreed on that hold a name, so the Review's names, fix-ups and accuracy get better evidence.

**Architecture:** A person's answers live in their own small file beside the clips and are laid over the models' labels as they are read, so every check that uses labels gets them without changing. A pure function in WilcoCore picks which clips to show, and a small value type holds where you are in the list. The app adds a quiet card in the Review, a sheet and a player.

**Tech Stack:** Swift 6, SwiftUI, AVFoundation (`AVAudioPlayer`), Swift Testing. No new dependency, model or entitlement.

**Spec:** `docs/superpowers/specs/2026-11-23-real-show-clips-design.md`, section 4 (approved 2026-11-23). This is its part 3, the last. It builds on fix-ups (`docs/superpowers/plans/2026-12-26-fix-ups.md`), so start once those are approved and on `main`.

## Global Constraints

- Only disputed clips whose candidates hold something name-like, at most **15** a session, names on the most clips first.
- Never a prompt, badge or notification. A card in the Review that can be ignored, shown only when there is something to check.
- A person's answer beats the models', and survives relabelling.
- Nothing plays by itself, and nothing plays during capture.
- Clips and answers stay on this Mac. **Delete All Clips** and **Keep sessions** remove answers with the clips.
- Existing `.clips` folders keep opening. `clips.json` and `labels.json` don't change.
- Nothing on the audio thread changes.
- Deployment target macOS 26; CI builds with Xcode 26.6. Swift 6 strict concurrency, no warnings.
- Never quote real show text in tests, docs or commit messages. Use the spec's "T Time" / "Tea Time".
- No attribution lines in commits.

## What real sessions say

Counted on 2026-12-26, numbers only. The name count is a rough one (a capital letter away from the start of a sentence).

| | |
|---|---|
| Labelled clips | 1,395 |
| Agreed by the models | 774 |
| Disputed | 621 |
| Disputed with something name-like | about 87 |
| Most of those in one session | 24 |
| Sessions with more than 15 | 2 |
| Their middle length | 4 s |

So the limit of 15 rarely cuts anything, and a full list is about 2 to 4 minutes.

## Decisions the spec left open

1. **Answers get their own file, `answers.json`.** The spec put them in `labels.json`. Labelling holds that file in memory and rewrites it after every clip, so an answer saved while it runs would be lost. With one writer per file that can't happen.
2. **The field starts empty.** A filled-in guess is easy to wave through, and a person's answer beats the models'. Save works once a candidate is picked or something is typed.
3. **What Wilco wrote on the night isn't shown.** It would lean the answer towards the engine being scored.
4. **The clips are chosen once labelling has finished** for the session, so the list doesn't shift underneath.
5. **Off during capture.** Playback goes to the Mac's output, which may feed comms. The card's button is disabled, and starting capture stops the sound at once.
6. **Back is added.** The spec has no way to undo a wrong answer, and an answered clip leaves the list.
7. **Space plays unless you are typing; ⌘P plays any time.** The spec's Space would otherwise type a space. ⌘R isn't used because it starts capture.

## Review Focus

- **Labelling is running, or models change later.** The person expects their answer to stay. (Task 1)
- **Capture starts while a clip plays.** The person expects silence at once. (Task 3)
- **The clips are deleted while the sheet is open.** Saving says so and must not bring the folder back. (Tasks 1, 3)
- **A damaged clip or answers file.** The clip can't play but can be skipped; a damaged answers file is never overwritten. (Tasks 1, 3)
- **A name typed without capitals.** "standby tea time" still counts for Tea Time if the show or vocabulary has the name; a name nobody knows needs its capital, so the sheet says to keep them. (Tasks 2, 3)

---

### Task 1: A person's answers

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Learning/ClipAnswers.swift`
- Modify: `Packages/WilcoCore/Sources/WilcoCore/Learning/ClipFiles.swift` (`ClipsFolder`), `Packages/WilcoCore/Sources/WilcoCore/Report/Review/ClipAccuracy.swift` (`SessionClips`)
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ClipAnswersTests.swift`, `HostileInputTests.swift`

**Interfaces:**
- Produces:
  - `public struct ClipAnswer: Codable, Equatable, Sendable { public var clip: UUID; public var text: String?; public init(clip: UUID, text: String?) }`. No `text` means "Not speech".
  - `public struct ClipAnswers: Codable, Equatable, Sendable { public var version = 1; public private(set) var answers: [ClipAnswer]; public mutating func set(_ answer: ClipAnswer) }`: one per clip, a later one replaces the earlier.
  - `ClipAnswer.maximumLength = 500`, `ClipAnswers.maximumRead = 1_000`
  - `public static func ClipAnswer.cleaned(_ text: String) -> String?`: as `FixUp.cleaned`, with this length. Share the code rather than copying it.
  - `public static func ClipsFolder.loadAnswers(in folder: URL) throws -> ClipAnswers`: empty when there is no file; throws when there is one that can't be read.
  - `public static func ClipsFolder.record(_ answer: ClipAnswer, in folder: URL) throws`: reads, sets, writes atomically. Throws when the folder is gone and never creates it.
  - `SessionClips.answered: Set<UUID>`

File, beside `labels.json`:

```json
{"version":1,
 "answers":[{"clip":"<uuid>","text":"Standby Tea Time cue five"},
            {"clip":"<uuid>"}]}
```

`SessionClips.load` lays answers over the labels it has read:
- with text: `words = .checked`, `checked = text`, candidates kept. A clip with no label gets one.
- not speech: `words = .disputed`, `text` and `checked` nil, so `answer` is nil even if the models agree later.
- An unreadable answers file counts as none here.
- An answer for a clip not in `clips.json` is ignored.

- [ ] **Step 1: Write the failing tests**

| Test | Expects |
|---|---|
| `answerBeatsAgreedText` | `answer` is the person's text; `words == .checked` |
| `notSpeechHasNoAnswer` | `answer == nil` on a clip labelled `agreed`; its ID is in `answered` |
| `aLaterAnswerReplacesTheEarlier` | one entry, the second text |
| `answersOutliveRelabelling` | record, then `ClipsFolder.save` new labels with other voters, load: the answer stands |
| `recordNeverCreatesTheFolder` | throws with the folder missing; the folder still doesn't exist |
| `aDamagedFileIsNotOverwritten` | `answers.json` holding `{`: `record` throws, the bytes are unchanged, `SessionClips.load` still returns the labels |
| `answersAreCleaned` | newlines and control characters become spaces; blank and 501 characters give nil |
| `noAnswersFile` | `SessionClips.load` equals today's result |

In `HostileInputTests`: 5,000 entries stop at 1,000 read; unreadable entries are skipped and always advance; repeated clip IDs keep one; a huge `text` is dropped.

- [ ] **Step 2: Run** `swift test --filter 'ClipAnswers|HostileInput'` from `Packages/WilcoCore`. Expected: fails to build, `ClipAnswer` not found.
- [ ] **Step 3: Implement.** Read the list as `ShowDocument.fixUps(in:)` does: unkeyed container, fixed number of entries, `superDecoder()` to step over a bad one. Clean on reading as well as on saving.
- [ ] **Step 4: Run** the same filter plus `ClipFiles|ClipAccuracy|MisheardNames|SessionRetention|RealShow|ClipLabeller`. Expected: pass.
- [ ] **Step 5: Commit** `Check Clips: a person's answers beside the clips`

---

### Task 2: Which clips to ask about

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Report/Review/ClipsToCheck.swift`
- Modify: `Packages/WilcoCore/Sources/WilcoCore/Report/Review/ShowReview.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ClipsToCheckTests.swift`

**Interfaces:**
- Consumes: `SessionClips.answered`; `NameCounts.found(in:)`, `MisheardNames.cleaned(_:)`, `MisheardNames.showNames(in:)`, `ShowDocument.vocabulary(for:)`
- Produces:
  - `public struct ClipToCheck: Identifiable, Equatable, Sendable { public var id: UUID; public var channel: UUID; public var sessionOffset: Double; public var duration: Double; public var candidates: [Candidate] }` with `public struct Candidate: Equatable, Sendable { public var voter: String; public var text: String }`
  - `public static func ClipVoterID.name(for id: String) -> String`: "Parakeet Ultra", "Apple Long-form", "Whisper large-v3", and "Another model" for an ID it doesn't know. `Candidate.voter` is this name.
  - `public enum ClipsToCheck { public static let maximum = 15; public static func list(clips: SessionClips, show: ShowDocument, names: Set<String>) -> [ClipToCheck] }`
  - `ShowReview.clipsToCheck: [ClipToCheck]`

Rules:
- Nothing until `labels.finished`.
- A clip qualifies when the models disputed it and any candidate holds a name: a capitalised term away from the start of a sentence, a channel or group name, a term in that channel's vocabulary, or one of `names` (names known from earlier sessions). Terms pass through `cleaned`, so "Cue Five" isn't a name.
- A clip a person has answered was disputed too, and still counts for ranking and the limit. Otherwise answering one would bring in a sixteenth.
- Order: by the number of qualifying clips that hold its commonest name, then by time in the session. Take 15, then leave out the answered ones.
- Candidates with the same words after `TranscriptNormalizer` are shown once, in a fixed order of voters. Blank ones are left out.

- [ ] **Step 1: Write the failing tests**

| Test | Expects |
|---|---|
| `onlyDisputedClipsWithNames` | a disputed "standby Tea Time" is in; agreed, `notEnoughVoters` and disputed "standby cue five" are out |
| `aFirstWordAloneIsNotAName` | "Enzo, stand by" is out; in once `names` or the vocabulary has "Enzo" |
| `vocabularyIsPerChannel` | a term on channel A's own list doesn't qualify channel B's clip |
| `commonestNamesFirst` | a name on 3 clips comes before one on 1, whatever their times |
| `fifteenAtMostEvenAfterAnswering` | 20 qualify: 15 listed; after answering 5, 10 remain and none is new |
| `notSpeechLeavesTheList` | gone after an answer without text |
| `sameWordsShownOnce` | "Tea Time." and "tea time" give one candidate |
| `nothingWhileLabelling` | `finished == false` gives an empty list |
| `answersFeedTheReview` | three answered clips where the live text had "T Time" and the vocabulary had "Tea Time": `ShowReview.make` offers the fix-up; without the answers it doesn't |

- [ ] **Step 2: Run** `swift test --filter ClipsToCheck`. Expected: fails to build.
- [ ] **Step 3: Implement**, and fill `clipsToCheck` in `ShowReview.make`, passing `misheard.names` after history has been added. Skip a candidate longer than `MisheardNames.maximumWords * 20` bytes, as `count` does, so a made-up file stays quick.
- [ ] **Step 4: Run** `swift test --filter 'ClipsToCheck|Review|MisheardNames|FixUp|HostileInput'`. Expected: pass.
- [ ] **Step 5: Commit** `Check Clips: choose the clips worth asking about`

---

### Task 3: The card, the sheet and the player

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Learning/ClipCheck.swift`, `Wilco/Report/CheckClipsView.swift`, `Wilco/Report/ClipPlayer.swift`
- Modify: `Wilco/Report/ReviewView.swift`, `Wilco/Report/ReportModel.swift`, `ClipFiles.swift`, `ClipLabeller.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ClipCheckTests.swift`

**Interfaces:**
- Consumes: `ClipToCheck`, `ClipAnswer.cleaned`, `ClipsFolder.record`
- Produces:
  - `public struct ClipCheck: Sendable { public init(clips: [ClipToCheck]); public let clips: [ClipToCheck]; public private(set) var index: Int; public var draft: String; public var current: ClipToCheck?; public var canSave: Bool; public var canGoBack: Bool; public mutating func skip(); public mutating func saved(_ answer: ClipAnswer); public mutating func back(); public func answer() -> ClipAnswer? }`. `saved` and `skip` move on and empty the draft; `back` returns with the earlier answer in the draft.
  - `public static func ClipsFolder.samples(for id: UUID, in folder: URL) -> [Float]?`: mono 16-bit at 16 kHz or nil, and nil for a file over 2 MB. `ClipLabeller` uses it in place of its own copy.
  - `@MainActor @Observable final class ClipPlayer { var isPlaying: Bool; func play(_ samples: [Float]); func stop() }`
  - `ReportModel.record(_ answer: ClipAnswer) async throws`

The card, below the findings and above **This show over time**:

> **6 clips the models couldn't settle, with names in them.** About 2 minutes. *[Check Clips]*

- The time is the clips' length plus 10 s each, rounded up to a whole minute.
- It isn't a `Finding`, so it has no severity dot or Dismiss, and isn't counted in the summary.
- While capturing, the button is off with the help "Stop capture to play clips".

The sheet, about 520 points wide:

- Title **Check Clips**, "2 of 6", then the channel's name and the time as the Chat log shows it.
- **Play (3.2 s)**, which reads **Stop** while playing.
- One radio row per candidate with its text and the voter's name. Picking one fills the field.
- The field, and under it: "Write what was said. Keep capitals on names."
- **Back**, **Skip**, **Not Speech**, **Save** (Return, the default button), and **Done** (Escape).
- After the last clip: "All done. Names and accuracy are up to date." and **Done**.

- [ ] **Step 1: Write the failing tests** for `ClipCheck` and the reader

| Test | Expects |
|---|---|
| `savingMovesOnWithAnEmptyDraft` | `index` 1, `draft == ""` |
| `cannotSaveNothing` | `canSave` false for "" and "  "; true for "standby Tea Time" |
| `backBringsTheAnswerBack` | save, back: the draft holds the saved text |
| `backAfterSkipOrNotSpeech` | an empty draft on that clip |
| `skipMovesOn` | `index` goes up by 1 and what was typed is dropped |
| `theEnd` | `current == nil` after the last; `back()` returns to it |
| `samplesRefuseOtherFormats` | nil for 48 kHz, stereo, a cut-off file, a missing file and one over 2 MB |

- [ ] **Step 2: Run** `swift test --filter ClipCheck`. Expected: fails to build.
- [ ] **Step 3: Implement the package part.** Run the filter plus `ClipLabeller`. Expected: pass.
- [ ] **Step 4: Build the player.** Read and check the file off the main thread with `ClipsFolder.samples`, then hand `AVAudioPlayer(data:)` a fresh `WAV.encode` of those samples, so the system never parses a file from disk. A clip that can't be read shows "This clip can't be played." and can still be skipped.
- [ ] **Step 5: Build the card and sheet.**
  - The sheet takes a copy of the list as it opens, so a rebuilt Review can't reshuffle it.
  - Show clip text with `Text(verbatim:)`, and give each row a label with its voter and text.
  - Stop playback on moving on, closing, changing session, and `app.isCapturing` becoming true. `play` refuses while capturing.
  - Space plays when the field doesn't have focus; ⌘P plays any time. The sheet opens with focus outside the field.
- [ ] **Step 6: Save and refresh.** `ReportModel.record` writes off the main thread, one at a time, then reloads this session's clips and rebuilds the Review. Move on only once the write has succeeded; otherwise stay and show "Couldn't save: …". When the sheet closes after any answer, read the history again, so other sessions' reviews count it.
- [ ] **Step 7: Run all package tests and the app build.** Expected: pass, no warnings.
- [ ] **Step 8: Look at it** in a trial copy with its own data folder and made-up clips: light and dark, a 350-character candidate, one and three candidates, keyboard only, VoiceOver. Check `pmset -g assertions | grep -i "capturing comms"` first.
- [ ] **Step 9: Commit** `Check Clips: a card in the Review and a sheet to answer in`

---

### Task 4: Guides, spec and the last checks

**Files:**
- Modify: `docs/UserGuide.md` (Review; Learning), `docs/SPEC.md` ("Session clips folder"; Review), `docs/SECURITY-MODEL.md` (§4.7), `README.md`, `docs/PROGRESS.md`, and the shipped pages in `Wilco/Guides`

- [ ] **Step 1: User guide.** What the card is, that it is optional, the keys, that answers beat the models', and that it is off during capture. Under **Delete All Clips**, say it removes your answers too. Quick Answers needs no change, since nothing here is used during a show; say so in the progress entry.
- [ ] **Step 2: Spec.** Add `answers.json`, its fields, limits and how it is laid over the labels. Correct the `clips[].checked` row, and add the choosing rules. Note in the design document that answers moved out of `labels.json`, and why.
- [ ] **Step 3: Security model §4.7.** Add: kept audio plays only on a click or key press, never during capture.
- [ ] **Step 4: README** status table: move Check Clips to the built column.
- [ ] **Step 5: Run `swift test` twice** so the shipped pages are rebuilt, then the app build, and Thread and Address Sanitizer on the clip and Review suites.
- [ ] **Step 6: Security.** Run `/security-review`. If it can't run in a worktree, go through the checklist below by hand and say which was done.
- [ ] **Step 7: Count again on real sessions,** numbers only: clips offered per session, and names and fix-ups offered.
- [ ] **Step 8: Commit** `Check Clips: guides, spec and security model`, with the progress entry.
- [ ] **Step 9: Ask the user to try it** on a real session:
  1. Answer a few clips by keyboard and see the Review's figures change.
  2. Mark one Not Speech and skip one. Close and reopen: the first is gone, the second is back.
  3. Start capture while a clip plays. It stops at once.

## Security checklist (security model §5)

1. **Reads anything new?** `answers.json`, through `WilcoJSON`, limited and cleaned as it is read, and in `HostileInputTests`. Clip audio is played only after Wilco's own reader has accepted it.
2. **Can a show switch it on?** No. Nothing about it is in a show file.
3. **Sends anything?** No.
4. **Listens?** No.
5. **Uses what was heard to decide something?** Only which clips to show. The worst a speaker can do is put an odd name in the list. An answer changes nothing in the show; a vocabulary word or fix-up still needs its own click.
6. **Shows text from speech?** Candidates, as plain text.
7. **Can it stall or crash?** Reading, choosing and saving run off the main thread, with limits on entries, text and file size.
8. **Dependency, entitlement or Info.plist key?** None. Playback needs no permission.
9. **Writes anything new?** `answers.json`, which holds what people said, in the same private folder as the transcript. It goes when the clips go.
