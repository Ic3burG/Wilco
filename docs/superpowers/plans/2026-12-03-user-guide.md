# Wilco User Guide Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Ship a User Guide and Show-Day Quick Answers beside the OSC guide, opened from Help and from a ? on every Settings page, with tests that catch missing settings and broken links.

**Architecture:** The list of guides and each Settings page's guide section move into WilcoCore, where tests can reach them. `GuidePage` gains parts and links between guides. The app only opens finished HTML files.

**Tech Stack:** Swift 6, SwiftUI, Swift Testing, Markdown.

**Spec:** `docs/superpowers/specs/2026-12-03-user-guide-design.md`

## Global Constraints

- No screenshots. No unfinished features: MCP server, MOS, automatic updates.
- Control names match the app exactly. British spelling.
- Check every claim in code or the running app, not only in `SPEC.md`.
- Never mention the reference app. Never name a real show or person.
- All text escaped. The page loads and runs nothing. The content security policy doesn't change.
- Links go only to `#anchor`, `https://` or a guide on the fixed list.
- Don't widen any list in `SecurityGuardrailTests`.
- No attribution lines in commits.
- Before launching the app: check the user's Wilco isn't running, and back up its data.

## Review Focus

1. **A link to a file that isn't a guide** (`../SPEC.md`, `OSC.md.exe`, `Other.md`): shown as plain text. → Task 2
2. **Two sections with the same heading:** a ? would jump to the wrong one. Each anchor appears once per page. → Task 2
3. **A `#` line inside a code block:** stays code and starts no part. → Task 2
4. **A heading with punctuation** ("Rules & Highlights"): the ? anchor matches the page's anchor. → Task 1
5. **A setting mentioned only in another section:** still counts as missing from its own. → Task 3

## File map

| File | Job |
|---|---|
| `Packages/WilcoCore/Sources/WilcoCore/Guides/Guide.swift` (new) | The list of guides, and each Settings page's guide link |
| `Packages/WilcoCore/Sources/WilcoCore/Guides/GuidePage.swift` | Parts, links between guides, contents list |
| `Packages/WilcoCore/Tests/WilcoCoreTests/GuidePageTests.swift` | Page builder and shipped pages |
| `Packages/WilcoCore/Tests/WilcoCoreTests/GuideCoverageTests.swift` (new) | Every setting is in the guide |
| `Wilco/Guides/Guide.swift` → `Guide+Open.swift` | Opens a guide, at a section if given |
| `Wilco/Settings/SettingsPageHeader.swift` | The ? button |
| `docs/UserGuide.md`, `docs/QuickAnswers.md` (new) | The writing |
| `Wilco/Guides/UserGuide.html`, `QuickAnswers.html` | Made by the tests |

All test commands run from `Packages/WilcoCore`.

---

### Task 0: Check what browsers do

**Files:** none kept. Work in `$CLAUDE_JOB_DIR/tmp`.

**Produces:** two yes/no answers, added to the spec under "Check first": *jumps work* and *links between guides work*, for Safari and for Chrome.

- [ ] **Step 1:** Make `A.html` and `B.html`. Each has a tall page, a section `id="two"` far down, and a link to the other file's `#two`.
- [ ] **Step 2:** Write a small Swift script that gives `A.html`'s file URL the fragment `two`, then calls `NSWorkspace.shared.open` on it, as the app would. Run it for the default browser. Repeat for the other browser with `NSWorkspace.shared.open(_:withApplicationAt:configuration:)`.
- [ ] **Step 3:** In each browser, note whether the page opens at `two`, and whether the link reaches B's `two`.
- [ ] **Step 4:** Record the answers in the spec. If jumps fail in the default browser, `open(at:)` in Task 1 ignores its anchor. If links between guides fail in either browser, Task 2 turns guide links into their label only.
- [ ] **Step 5: Commit** `Docs: what browsers do with guide links`

### Task 1: One list of guides, and a ? on every Settings page

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Guides/Guide.swift`
- Create: `Packages/WilcoCore/Tests/WilcoCoreTests/GuideTests.swift`
- Create: `docs/UserGuide.md`, `docs/QuickAnswers.md` (title and one line each, so the menu items open a page)
- Rename: `Wilco/Guides/Guide.swift` → `Wilco/Guides/Guide+Open.swift`
- Modify: `Wilco/Settings/SettingsPageHeader.swift`, `Wilco/WilcoApp.swift` (Help menu)
- Modify: `GuidePageTests.swift`: `shippedPageMatchesTheGuide` runs over `Guide.allCases`

**Produces:**
- `public enum Guide: String, CaseIterable, Sendable`, in this order: `userGuide = "UserGuide"`, `quickAnswers = "QuickAnswers"`, `osc = "OSC"`
- `public var title: String`: "Wilco User Guide", "Show-Day Quick Answers", "Using OSC with Wilco"
- `extension SettingsPage { public var guideHeading: String }`: `"Settings: " + title`
- `extension SettingsPage { public var guideLink: (guide: Guide, anchor: String?) }`: Destinations and Rules give `(.osc, nil)`; the rest give `(.userGuide, GuidePage.slug(guideHeading))`
- App: `extension Guide { func open(at anchor: String? = nil) }`

- [ ] **Step 1: Write failing tests** in `GuideTests`:
  - `helpMenuOrder`: `Guide.allCases == [.userGuide, .quickAnswers, .osc]`
  - `titles`: the three exact titles
  - `oscPagesOpenTheOSCGuide`: `.destinations` and `.rules` → `.osc`, `nil`
  - `otherPagesOpenTheirSection`: `.audio` → `.userGuide`, `"settings-audio"`; `.speechModels` → `"settings-speech-models"`
  - `punctuationInAnchors`: `GuidePage.slug(SettingsPage.rules.guideHeading) == "settings-rules--highlights"`
- [ ] **Step 2:** `swift test --filter GuideTests` → fails to build
- [ ] **Step 3:** Implement. Remove the app's own `SettingsPage.guide`. `open(at:)` sets the URL's fragment with `URLComponents`.
- [ ] **Step 4:** `swift test --filter "GuideTests|GuidePageTests"`. The first run writes the two new pages and fails once; the second passes.
- [ ] **Step 5:** App build from `CLAUDE.md` → succeeds with no new warnings. Both HTML files are in the built app's `Contents/Resources`.
- [ ] **Step 6: Commit** `Help: three guides, and a ? on every Settings page`

### Task 2: Parts and links between guides

**Files:**
- Modify: `GuidePage.swift`, `GuidePageTests.swift`

**Consumes:** `Guide.allCases`.

**Produces:** `GuidePage.html(markdown:)`, same signature, with these additions:
- A `# Heading` after the title starts a part. The body gets `<h2 class="part" id="slug">`. The contents list gets `<li class="part">` with the heading as text, before that part's sections.
- Text between a part heading and its first `##` appears under the part heading.
- `[text](OSC.md)` and `[text](OSC.md#rules)` become `OSC.html` and `OSC.html#rules`, only when the part before `.md` is exactly a `Guide` raw value. Anchors may hold only lowercase letters, digits and `-`.
- The contents list scrolls when taller than the window: `max-height:calc(100vh - 48px);overflow-y:auto` on `nav`, removed under 860 px.
- A `flow` drawing is readable outside the header: in `main` it uses `--ink`, `--muted` and `--surface`, not the header colours.

- [ ] **Step 1: Write failing tests:**
  - `guideLinksBecomePages`: `OSC.md` → `href="OSC.html"`; `OSC.md#rules` → `href="OSC.html#rules"`
  - `otherFilesStayText`: `../SPEC.md`, `Other.md`, `OSC.md.exe`, `OSC.html`, `x/OSC.md` and `OSC.md#A"b` → no `href`
  - `partsGroupTheContents`: two parts with two sections each → parts and sections in order in `<nav>`
  - `hashInsideCodeIsNotAPart`: a fenced `# comment` → no `class="part"`
  - `anchorsAreUnique(_ guide: Guide)`, over all guides: every `id` appears once
  - `everyLinkHasATarget(_ guide: Guide)`, over all guides: each `#x` is an `id` on the page, and each `Other.html#x` is an `id` on that page. Build pages from `docs/`, not from `Wilco/Guides`, so this can't race the rewriting test. Replaces `everyAnchorInTheOSCGuideHasAHeading`.
- [ ] **Step 2:** `swift test --filter GuidePageTests` → new tests fail
- [ ] **Step 3:** Implement
- [ ] **Step 4:** Run twice (the first run rewrites pages) → passes
- [ ] **Step 5: Commit** `Guides: parts, and links between guides`

### Task 3: Write the User Guide

**Files:**
- Create: `GuideCoverageTests.swift`
- Modify: `docs/UserGuide.md`

**Consumes:** `SettingsPage.guideHeading`, `SettingsIndex.entries`.

**Produces:** the finished guide, with these headings exactly:

| Part (`#`) | Sections (`##`) |
|---|---|
| Your first show | Install Wilco · Install a speech model · Choose the show device · Add channels and groups · Set up transcription · Make and test a rule · Save a configuration · Start capture · Read the report |
| Every screen | Main window · Transcript and channel matrix · Inspector · Status bar and Activity · Configurations |
| Settings | Settings: Audio … Settings: Sharing, one per page in sidebar order |
| After and around the show | Watch in a browser · Show Report · Review |
| Good to know | Files · Privacy · Shows from other people · Keyboard shortcuts · Not in Wilco yet |

- [ ] **Step 1: Write failing tests** in `GuideCoverageTests`. `missing(from markdown: String) -> [String]` is a test helper that splits at `##`. It lists each page without a section, and each entry title not in its own page's section (ignoring case).
  - `everySettingIsInTheUserGuide`: `missing(from: UserGuide.md)` is empty. Failure message: *"docs/UserGuide.md doesn't cover: … Add it to the section named."*
  - `aSettingInTheWrongSectionIsMissing`: "Theme" only under Settings: Audio → reported
  - `settingsSectionsAreInSidebarOrder`
- [ ] **Step 2:** `swift test --filter GuideCoverageTests` → fails, listing settings
- [ ] **Step 3: Write Your first show.** Read first: `MainWindowView`, `Sidebar/`, `Capture/`, `ChannelInspector`, `SpeechModelsSettingsView`, `AutomationSettingsView`. Header `flow`: Comms channel → Wilco transcribes → A rule matches → Cue fires → Report.
- [ ] **Step 4: Write Every screen and After and around the show.** Read first: `Transcript/`, `Inspector/`, `Automation/`, `Configurations/`, `Report/`, `Sharing/`, SPEC §10.4.
- [ ] **Step 5: Write Settings.** Read each page's view. A table per page: setting, what it does, when to change it. Destinations and Rules link to `OSC.md`. Rules covers MIDI and webhooks fully.
- [ ] **Step 6: Write Good to know.** Files from SPEC §3. Privacy from security model §4.7, naming everything that leaves this Mac and when. Shows from other people from SPEC §12.2. Shortcuts from every `keyboardShortcut` in `Wilco/`.
- [ ] **Step 7: Fact check.** Search `Wilco/` for each control name in bold → found, or fixed. Run the humanizer skill over the text.
- [ ] **Step 8:** `swift test` twice → passes
- [ ] **Step 9: Commit** `Docs: Wilco User Guide`

### Task 4: Write Show-Day Quick Answers

**Files:**
- Modify: `docs/QuickAnswers.md`, `GuideCoverageTests.swift`

| Part | Sections |
|---|---|
| Before doors | Checklist (at most eight lines) |
| Right now | No meter moving · No text appearing · Text is late · Wrong words · A cue didn't fire · A cue fired twice · The device vanished · A viewer can't join |
| Handy | Turn off a rule fast · Shortcuts |

Each problem has its own section, so the contents list is the index.

- [ ] **Step 1: Write failing tests:**
  - `quickAnswersAreShort`: each section in Right now has 1 to 3 numbered steps, each at most 160 characters
  - `quickAnswersLinkOn`: each section in Right now links to `UserGuide.md#` or `OSC.md#`
  - `checklistIsShort`: at most 8 lines
- [ ] **Step 2:** `swift test --filter GuideCoverageTests` → fails
- [ ] **Step 3:** Write the page. Take each fix from the code that causes the problem: capture health and recovery, transcriber status, cooldown and channel limits on rules, sharing's stopped messages. State the first thing to look at, then the action. Don't suggest an action that stops capture without saying so.
- [ ] **Step 4:** `swift test` twice → passes
- [ ] **Step 5: Commit** `Docs: Show-Day Quick Answers`

### Task 5: Make it stick

**Files:** `CLAUDE.md`, `docs/SPEC.md` (Guides paragraph), `README.md`, memory folder

- [ ] **Step 1:** Add to `CLAUDE.md` Rules: "**Keep the user guide current.** A change to what the user sees or does updates `docs/UserGuide.md` in the same branch, and `docs/QuickAnswers.md` if it affects a running show (`docs/OSC.md` for OSC). Run `swift test` twice so the shipped pages are rebuilt, and commit them. Add new settings to `SettingsIndex`; `GuideCoverageTests` then requires them in the guide. If no guide needs a change, say so in the progress entry." Add to End of session: "Check the user guide covers the session's changes."
- [ ] **Step 2:** Update SPEC's Guides paragraph: three guides, parts, links between guides, coverage test, ? on every page. Update the README's status row and Layout table.
- [ ] **Step 3:** Write memory `user-guide-stays-current.md` (type feedback, with why and how to apply) and its line in `MEMORY.md`.
- [ ] **Step 4:** `swift test` → passes, including the guardrails
- [ ] **Step 5: Commit** `Docs: new features update the user guide`

### Task 6: Look at it, then the user tries it

- [ ] **Step 1:** Screenshot all three pages in headless Chrome: 1280×900 light and dark, and 390×844. Look for a contents list that overflows, wide tables, and unreadable drawings. Fix what's wrong.
- [ ] **Step 2:** App build, then launch. Check that Help lists three guides in order and that all ten ? buttons open the right place. Screenshot Help and one Settings page.
- [ ] **Step 3:** Security: repeat the §5 checklist by hand and try `/security-review`. Report what ran.
- [ ] **Step 4:** Full `swift test` → passes. Push the branch.
- [ ] **Step 5:** The user reads the pages in the build. Nothing goes to `main` until they approve.
