# macOS 26 Minimum Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Raise Wilco's minimum macOS from 15 to 26 and remove the code that only existed for older systems.

**Architecture:** The owner decided (2026-11-29) that Wilco is for new macOS installs only. Apple's speech engines (`SpeechAnalyzer`, macOS 26) then always have their APIs present (a model or language can still be unavailable, so `.unavailable` handling stays), so every `#available(macOS 26, *)` check and `@available(macOS 26, *)` annotation goes, and the "falls back to Whisper before macOS 26" path goes with them. Whisper and Parakeet stay as engines a channel can choose. No file format changes.

**Tech Stack:** Xcode project settings, SwiftPM (tools version 6.2 for `.v26`), Swift.

**Spec:** this plan (small change; no separate design). Owner's words: "I'm ok with this being for new macOS installs only."

## Global Constraints

- Minimum **macOS 26.0**, not 27: CI builds with Xcode 26.6, which has no macOS 27 SDK. Keep CLAUDE.md's rule about guarding Xcode 27 / macOS 27 APIs.
- Shows that name an Apple engine keep opening unchanged; `SpeechEngine` raw values don't change.
- No dependency, entitlement or guardrail changes.
- Don't name the reference app; the spec's line about the reference app's minimum (macOS 15) stays as evidence.

## Review Focus

1. **Testers on macOS 15 with the 0.3.0 test build.** An update they can't launch must not be offered. → Task 2: there is no feed yet, so RELEASING.md's "Later" section says feed items must carry `<sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>`, and release notes tell macOS 15 testers they can keep 0.3.0.
2. **A show with `defaultEngine` absent.** Expect `.longForm`, as on macOS 26 today. → Task 1 test `platformDefaultIsLongForm`.

---

### Task 1: Raise the target and remove the checks

**Files:**
- Modify: `Wilco.xcodeproj/project.pbxproj` (both `MACOSX_DEPLOYMENT_TARGET = 15.0;` → `26.0;`), `Packages/WilcoCore/Package.swift` (`// swift-tools-version: 6.2`, `platforms: [.macOS(.v26)]`)
- Modify (remove the check, keep the macOS 26 branch): `Sources/WilcoBench/BenchEngine.swift:84`, `Sources/WilcoCore/Model/ChannelConfig.swift:114,125` (`platformDefault` → `.longForm`; doc comment on `whisper` no longer says "the only engine before macOS 26"), `Sources/WilcoTranscription/AppleChannelTranscriber.swift:10`, `ChannelTranscriber.swift:108,136`, `Learning/ClipVoters.swift:64,143`, `LanguageCatalog.swift:21`, `SpeechAssets.swift:25,41,48,55,59,76`; tests `TranscriptionTests.swift:153,177`, `LanguageCatalogTests.swift:78,83`, `VoiceAnnotatorTests.swift:558,569,579,595`, `ClipVoterTests.swift:29` (all paths under `Packages/WilcoCore/`)
- Modify (found 2026-12-03): `Model/ShowDocument.swift:52-55` (`newChannelEngine` becomes `defaultEngine ?? .platformDefault`), `Wilco/Inspector/ChannelInspector.swift:105,269-270` (comment; picker names lose "(macOS 26)"), `Wilco/Settings/SpeechModelsSettingsView.swift:205` ("Needs macOS 26" → "Not available on this Mac")
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ChannelEditingTests.swift` (also drop the `isApple` condition in `detectAutomaticallyIsOnlyKeptForEnginesThatCanDetect`)

- [x] **Step 1: Write the failing test** `platformDefaultIsLongForm`: `#expect(SpeechEngine.platformDefault == .longForm)` and a decode of a show with no `defaultEngine` gives `.longForm` for a new channel.
- [x] **Step 2:** Run `cd Packages/WilcoCore && swift test --filter platformDefaultIsLongForm`. Expected: PASS already on this Mac (macOS 27); that's fine — it pins the behaviour once the branch is gone.
- [x] **Step 3:** Change the targets, then remove every check listed above. `grep -rn "available(macOS 26" Packages Wilco` must print nothing. Where a check paired with `engine.isApple`, keep `engine.isApple`.
- [x] **Step 4:** Search for and reword comments that describe older systems: `grep -rn "before macOS 26\|older systems\|macOS 15" Packages/WilcoCore/Sources Wilco`.
- [x] **Step 5:** Run `swift test`, then the app build from CLAUDE.md. Expected: all PASS, `** BUILD SUCCEEDED **`, no new warnings (watch for "unnecessary check" warnings and fix them).
- [x] **Step 6: Commit** `git commit -m "Require macOS 26" -m "Apple's speech APIs are always present now, so the availability checks and the Whisper fallback for older systems are gone. Owner decision: new macOS installs only."`

### Task 2: Docs and release notes

**Files:**
- Modify: `CLAUDE.md` (CI rule: "the deployment target is macOS 26"; drop "Apple's speech APIs need `@available(macOS 26, *)`"; layout table "Apple speech (macOS 26+)" → "Apple speech"), `README.md:15,24,50` ("macOS 26 or later"), `docs/SPEC.md` (lines 35–36: add "Wilco requires macOS 26" after the reference app's minimum and reword the Whisper fallback; line 231 drop "macOS 26 and later"; lines 410–411 drop "(macOS 26)"; line 287 drop the "falls back to Whisper before macOS 26" clause; §speech table line 412 drop "The only engine below macOS 26."; lines 230–232 learning voters: drop the whole "Before macOS 26" sentence but keep "At least two must be installed"), `docs/RELEASING.md:93` (release notes say macOS 26 and that macOS 15 testers can keep 0.3.0; under "Later": appcast items carry `<sparkle:minimumSystemVersion>26.0</sparkle:minimumSystemVersion>` so macOS 15 testers aren't offered an update that won't open)

- [x] **Step 1:** Make the edits. `grep -rn "macOS 15" CLAUDE.md README.md docs/RELEASING.md` prints only the notes about 0.3.0 and update-feed items; in `docs/SPEC.md` only the reference-app evidence line remains.
- [x] **Step 2:** Run `swift test` (forbidden-words check). Expected: PASS.
- [x] **Step 3: Commit** `git commit -m "Docs: macOS 26 minimum"`
