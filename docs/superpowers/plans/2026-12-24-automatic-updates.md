# Automatic Updates Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: superpowers:executing-plans.

**Goal:** Wilco finds and installs signed updates without ever touching a show.

**Architecture:** pure rules in the package, a thin Sparkle delegate in the
app, a signed feed made by a script.

**Tech Stack:** Swift 6, Sparkle 2.11.1, zsh.

**Spec:** `docs/superpowers/specs/2026-12-24-automatic-updates-design.md`

## Global Constraints

- Sparkle ≥ 2.11.1; deployment target macOS 26; must build on Xcode 26.6.
- Quiet time after Stop: 600 s. Check interval: Sparkle's default, 24 h.
- Never write the private key to the repository.

## Review Focus

1. Capture starts between "Install" and "Relaunch": no restart.
2. Capture starts while a check is in flight: no window.
3. Daily check always lands in a show: it still happens afterwards.
4. The wall clock steps back after Stop: checks aren't blocked for long.
5. A Mac that starts capture on open: never asked.

### Task 1: Rules (package)

Files: create `Sources/WilcoCore/Updates/UpdateRules.swift`,
`Tests/WilcoCoreTests/UpdateRulesTests.swift`.

Produces: `UpdateRules.mayCheck(byUser:now:capturing:lastCaptureStop:) -> Bool`,
`mayAsk(openedBefore:capturing:startsCaptureOnLaunch:) -> Bool`,
`restart(capturing:alreadyHeld:) -> Restart` (`.now`, `.whenQuitting`, `.refuse`).

- [ ] Tests for each line of Review Focus, then the rules, then commit.

### Task 2: App

Files: `Wilco/Updates/Updater.swift`, `WilcoApp.swift`,
`Settings/GeneralSettingsView.swift`, `Config/Info.plist`, `SettingsIndex`,
`SecurityGuardrailTests` (pins the six keys), Sparkle 2.11.1.

- [ ] Guardrail test first, then the code; package tests and app build pass.

### Task 3: Feed script

Files: `scripts/make-appcast.sh <dmg> <version> <notes.md> <output folder>`.

- [ ] Refuses a wrong version name, a missing key or an unsigned feed.

### Task 4: Trial

Two local copies (version N and N+1) with a throwaway key, a local feed and
their own data folder.

- [ ] Asks on second open; updates and reopens; a tampered feed is refused;
  held during capture and installed on quit.

### Task 5: Docs and the real key

- [ ] User guide, Quick Answers, spec, security model, `RELEASING.md`, README;
  `swift test` twice. Real key made, backed up by the owner, public half in
  `Info.plist`. Pages turned on by the owner. Publishing waits for a release.
