# Viewer Matrix and Channel Pills Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Give the browser viewer channel pills on every screen and a one-column-per-channel matrix on screens at least 900 px wide, using a channel list the show Mac sends.

**Architecture:** WilcoCore gains `ViewerChannel`, a `channels` SSE event and `channelID` on `ViewerLine`. `ViewerServer` keeps the current list and sends it first on every stream and again when it changes. `SharingController` pushes the list from the show. The page (`ViewerPage`) gets pills, a List | Matrix switch and the matrix layout.

**Tech Stack:** Swift 6, Network.framework (existing server), vanilla JS/CSS in `ViewerPage`, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-03-viewer-matrix-and-pills-design.md` (and the original `2026-11-29-web-viewer-design.md` for everything not changed).

## Global Constraints

- Everything in the original viewer plan's Global Constraints still applies (no dependencies, no logging, no regex on network input, `WilcoJSON` encoder/decoder, no `try!`/`as!`/`fatalError`, Swift 6 strict concurrency, CSP by hash, `textContent` only, no inline handlers, nothing external, no attribution lines in commits).
- Channel list limits: ≤ 256 channels; names cut to 64 characters on a character boundary.
- Event framing: `event: channels\ndata: <json>\n\n`; JSON `{"channels":[{"id","name","tint"}]}`.
- Matrix threshold: page width ≥ 900 CSS px; column min width 240 px.
- `localStorage`: `wilco.channels` holds hidden channel **ids**; `wilco.view` is `list` | `matrix`.
- Page line cap stays 1,000 rows total.
- Do not launch the app in automated steps (the owner's data is shared); use package tests, the app build, and headless Chrome against a throwaway local server for page screenshots.

## Review Focus

1. **Show edited while viewers watch** (channel renamed, recoloured, reordered, added, deleted). Expect columns and pills to update in place without losing lines; a deleted channel's lines move to "Other". → Task 4 page test `channelsEventUpdatesInPlace` (script contains the update path) and Task 2 server test `changedListIsBroadcast`.
2. **Two channels with the same name.** Expect two columns and two pills, lines routed by id. → Task 1 test `linesCarryChannelID`, Task 4 page check.
3. **A 32-channel show on an iPad.** Expect columns ≥ 240 px with sideways scroll, no squashed text. → Task 4 screenshot with 32 fake channels.
4. **Reconnect after a drop.** Expect the channel list to arrive before replayed lines so lines land in the right columns. → Task 2 test `channelsComeBeforeBacklog`.
5. **Old stored filter (names) from the previous page version.** Expect it ignored, all channels shown. → Task 4 test that the script parses `wilco.channels` as ids only and ignores non-UUID entries.

---

### Task 1: `ViewerChannel`, `channels` event, `channelID` on lines

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Viewer/ViewerChannel.swift`
- Modify: `Packages/WilcoCore/Sources/WilcoCore/Viewer/ViewerLine.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ViewerChannelTests.swift`, `ViewerLineTests.swift`

**Interfaces:**
- Produces:
  - `public struct ViewerChannel: Codable, Equatable, Sendable { public var id: UUID; public var name: String; public var tint: String }`
  - `public static func list(for show: ShowDocument) -> [ViewerChannel]` — `show.matrixColumns(.channels)` order, ≤ 256, names cut to 64 characters.
  - `public static func event(_ channels: [ViewerChannel]) -> Data` — exactly `"event: channels\ndata: " + json + "\n\n"`, JSON `{"channels":[…]}` from `WilcoJSON.encoder()`.
  - `ViewerLine` gains `public var channelID: UUID` set from `segment.channelID`.

- [ ] **Step 1: Write failing tests**: `listFollowsShowOrder`, `listIsCapped` (300 channels → 256; 100-char name → 64), `eventFraming` (4 newline-separated parts: `event: channels`, `data: …`, "", ""; decodes back), `namesCannotForgeEvents` (names with `\n`, `\r`, `event:` → same framing), `linesCarryChannelID`.
- [ ] **Step 2:** `cd Packages/WilcoCore && swift test --filter "ViewerChannelTests|ViewerLineTests"` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run → PASS; full `swift test`.
- [ ] **Step 5: Commit** `Viewer: channel list event and channel id on lines`.

### Task 2: Server keeps and sends the list

**Files:**
- Modify: `Packages/WilcoCore/Sources/WilcoControl/ViewerServer.swift`
- Test: `Packages/WilcoCore/Tests/WilcoControlTests/ViewerServerTests.swift`

**Interfaces:**
- Consumes: `ViewerChannel.event(_:)` (Task 1).
- Produces: `public func setChannels(_ channels: [ViewerChannel])` — async onto the server queue; stores; if different from the last list, sends the event to every open stream (through the same per-stream budget path as lines).
- On a new `/stream`: after `streamHead()`, send the current `channels` event (if any list has been set), then the backlog, then live lines.

- [ ] **Step 1: Write failing tests** (existing TLS harness): `channelsComeBeforeBacklog` (setChannels, publish 2 lines, open stream → first event is `channels`, then the 2 lines); `changedListIsBroadcast` (open stream, setChannels A, then B → stream receives both; setChannels B again → no third event); `noChannelsBeforeSet` (open stream without setChannels → no channels event, lines still flow).
- [ ] **Step 2:** `swift test --filter ViewerServerTests` → FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run 3× → PASS; full `swift test`.
- [ ] **Step 5: Commit** `Viewer server: send the channel list first and on change`.

### Task 3: App pushes the list from the show

**Files:**
- Modify: `Wilco/Sharing/SharingController.swift`, `Wilco/AppModel.swift` (where `document` changes)

**Interfaces:**
- Consumes: `ViewerChannel.list(for:)`, `ViewerServer.setChannels`.
- Produces: `SharingController.showChanged(_ show: ShowDocument)` — computes the list, remembers it, and calls `server?.setChannels` when on; on switch-on (after the server is created) send the remembered list.

- [ ] **Step 1:** Call `sharing.showChanged(document)` from `AppModel.document`'s `didSet` and once at startup. Keep it cheap: compare with the last list before calling the server.
- [ ] **Step 2:** Full `swift test` and the app build (no warnings).
- [ ] **Step 3: Commit** `Sharing: send the show's channel list to viewers`.

### Task 4: Page — pills, List | Matrix switch, matrix layout

**Files:**
- Modify: `Packages/WilcoCore/Sources/WilcoCore/Viewer/ViewerPage.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ViewerPageTests.swift`

**Behaviour:** as the design's "Page" section. Specifics the builder must keep:
- Handle `channels` events: build/update pills and columns in place by id (rename/recolour/reorder without clearing lines); channels removed from the list → their existing rows move to an "Other" column (Matrix) / stay with grey (List).
- Before the first `channels` event, pills and columns are built from lines as they arrive (backwards-compatible with a show Mac that never sends the list).
- `wilco.channels`: parse as JSON array of strings, keep only 36-char UUID-shaped strings (check by characters, no regex needed in JS is fine but keep it simple), ignore anything else.
- Matrix only when `matchMedia("(min-width: 900px)")` matches and `wilco.view` isn't `list`; listen for changes.
- 1,000-row cap total; Pause and per-column "↓".
- Accessibility: pills are `<button aria-pressed>`; the switch is two buttons with `aria-pressed`; each column has `role="log"` and an `aria-label` with the channel name.

- [ ] **Step 1: Write failing tests** (string-level, like the existing ones, plus the CSP hash test still green): `handlesChannelsEvent`, `pillsAreButtonsWithAriaPressed`, `matrixOnlyAtWideWidths` (script contains `min-width: 900px`), `storesHiddenIDsNotNames`, `otherColumnExists`, `noUnsafeDOMSinks` still green, `everyTintHasAColour` still green.
- [ ] **Step 2:** `swift test --filter ViewerPageTests` → FAIL.
- [ ] **Step 3:** Implement. Keep the script readable (it will grow; ≤ ~450 lines total).
- [ ] **Step 4:** Run → PASS; `node --check` on the extracted script.
- [ ] **Step 5: Visual check** (no app launch): serve the page from a throwaway Python server in `/Users/ojdavis/.claude/jobs/5100561d/tmp/` with a fake `/me` (204) and `/stream` that sends a `channels` event (6 channels incl. two named "SM"; then a 32-channel variant) and a few lines per channel. Headless Chrome screenshots at 1180×820 (iPad landscape) Matrix light + dark, 1180×820 List, 390×844 (iPhone) List with pills, and the 32-channel Matrix. Save to the SDD workspace as `matrix-*.png`.
- [ ] **Step 6: Commit** `Viewer page: channel pills and a matrix view on wide screens`.

### Task 5: Docs

**Files:** `docs/SPEC.md` §10.4 (the `channels` event, `channelID`, pills, matrix), `docs/superpowers/specs/2026-11-29-web-viewer-design.md` "Changes during build" (one line pointing at the new design), `docs/SECURITY-MODEL.md` (§5-style note: the channel list is sent to paired viewers, owner-approved 2026-12-03), README status row unchanged ("tested" → still pending owner verification of the new views).

- [ ] **Step 1:** Edit docs; full `swift test` (forbidden-words check).
- [ ] **Step 2: Commit** `Docs: viewer channel list, pills and matrix`.

### Task 6: Owner check

- [ ] Rebuild, relaunch Wilco with sharing on; owner reloads iPhone and iPad: pills on both; Matrix on iPad landscape and desktop; rename a channel in the app and watch the column update; delete one and see "Other".
