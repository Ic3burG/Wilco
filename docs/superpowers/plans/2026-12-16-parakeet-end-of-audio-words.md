# Parakeet End-of-Audio Words Implementation Plan

**Goal:** Remove the words Parakeet invents on the last instant of an utterance.

**Architecture:** A pure function trims FluidAudio's word pieces.
`ParakeetRecognizer` calls it for finished lines (before the vocabulary step)
and previews. Parakeet Ultra gets it through the same recognizer.

**Spec:** `docs/superpowers/specs/2026-12-16-parakeet-end-of-audio-words-design.md`

## Global Constraints

- Two or more words on the latest word start, within the last 0.25 s.
- A line that is all pile-up stays unchanged.
- No show audio or text in the repo; tests use made-up words.

## Review Focus

- Punctuation that belongs to the last real word, on the same instant: kept.
- A full stop stamped after the invented words: removed with them.
- A first piece without a word marker: still counts as a word.
- No word pieces at all: the line is unchanged.

## Task 1: Trim the pile-up

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoTranscription/ParakeetEnding.swift`
- Modify: `Packages/WilcoCore/Sources/WilcoTranscription/ParakeetRecognizer.swift`
- Test: `Packages/WilcoCore/Tests/WilcoTranscriptionTests/ParakeetEndingTests.swift`

**Produces:** `ParakeetEnding.trimmed(_ tokens: [TokenTiming], audioSeconds: Double) -> [TokenTiming]?`
(nil when nothing is removed), `ParakeetEnding.text(of:) -> String` and
`ParakeetEnding.confidence(of:) -> Double`.

- [x] Write tests for each rule in Global Constraints and Review Focus; see them fail.
- [x] Implement; use it in `recognizeFinal` and `previewUnchecked`; tests pass.
- [x] Full `swift test`, and the app build from CLAUDE.md.
- [x] Re-run the day's 348 clips through `ParakeetRecognizer`: 10 lines change.
- [x] Progress entry, guide check, commit.
