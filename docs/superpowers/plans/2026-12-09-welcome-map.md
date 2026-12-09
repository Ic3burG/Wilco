# Welcome Map Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** On first launch, show a seven-page map of Wilco's window that points out where things are (above all, choosing the input) and says speech models are a download. Help › Welcome to Wilco reopens it.

**Architecture:** The page text, the blocks and the rule for when the map opens itself live in `WilcoCore` as plain data and are tested there. The app adds a sheet on the main window (a drawing made of SwiftUI shapes plus the current page), a Help menu item, an `AppModel` flag that both of them share, and `Guide.open(anchor:)`.

**Tech Stack:** Swift 6 (strict concurrency), SwiftUI on macOS 26, Swift Testing.

**Spec:** `docs/superpowers/specs/2026-12-09-welcome-map-design.md`

## Global Constraints

- Deployment target macOS 26; CI builds with Xcode 26.6, so use no macOS 27-only API.
- Swift 6 language mode; fix warnings, don't silence them.
- Tests use Swift Testing (`@Suite`, `@Test`), not XCTest.
- No new dependency, entitlement or Info.plist key. No logging.
- The only thing written is the `UserDefaults` bool `welcome.shown`.
- Page text is plain Swift strings shown with `Text`. Never render markup in the app; the guide opens in the browser.
- Never name the reference app or the app in the user's screenshots anywhere (code, comments, docs, commits).
- No commit attribution lines (no Co-Authored-By, no "Generated with").
- The map never opens by itself while capture is running or when **Start capture when Wilco opens** is on.

## Review Focus

1. **Capture starts while the map is open** (for example the launch auto-start racing the first window). Expected: the sheet closes itself and doesn't block Start. → Task 2, step 5 (manual check) plus the `onChange(of: model.isCapturing)` requirement.
2. **Closing with Esc or by clicking outside, not Done.** Expected: still counts as shown, so it never opens again by itself. → Task 2 sets the flag in `onDisappear`, not in the Done action; manual check in step 5.
3. **A guide heading is renamed later.** Expected: a test fails rather than a dead link shipping. → Task 1, `everyPageLinksToARealGuideHeading`.
4. **Open Speech Models while the sheet is up.** Expected: the sheet closes and Settings opens on Speech Models, in front. → Task 2, step 5.
5. **The smallest main window (760×480).** Expected: the sheet fits without clipping the buttons. → Task 2, the sheet's frame is 720×420; screenshot check in step 5.

---

### Task 1: Welcome map data and auto-open rule (WilcoCore)

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Guides/WelcomeMap.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/WelcomeMapTests.swift`

**Interfaces:**
- Consumes: `SettingsPage` (existing), `GuidePage.slug(_:)` (existing, internal, same module), `GuideCoverageTests.markdown(_:)` (existing test helper).
- Produces:
  ```swift
  public enum WelcomeMap {
      public enum Block: String, CaseIterable, Sendable { case sidebar, inspector, transcript, toolbar, speechModels, rules }
      public struct Page: Sendable, Equatable, Identifiable {
          public let id: Int                 // 0-based position
          public let title: String
          public let summary: String
          public let bullets: [String]
          public let guideHeading: String     // exact heading text in UserGuide.md
          public let block: Block?            // nil = nothing highlighted
          public let settingsPage: SettingsPage?  // shows "Open <page title>" button
          public var guideAnchor: String { get }  // GuidePage.slug(guideHeading)
      }
      public static let pages: [Page]
      public static func pageIndex(for block: Block) -> Int
      public static let shownKey = "welcome.shown"
      public static func opensAutomatically(in defaults: UserDefaults = .standard, capturing: Bool) -> Bool
      public static func markShown(in defaults: UserDefaults = .standard)
  }
  ```

- [ ] **Step 1: Write the failing tests** in `WelcomeMapTests.swift` (`@Suite("Welcome map")`). Each defaults test uses its own suite name `UserDefaults(suiteName: "WelcomeMapTests.\(UUID())")!`.

  ```swift
  @Test func sevenPagesInOrder() {
      #expect(WelcomeMap.pages.map(\.title) == ["Welcome to Wilco", "Show device & sidebar", "Inspector",
          "Transcript & Matrix", "Toolbar & status bar", "Speech models", "Rules & destinations"])
      #expect(WelcomeMap.pages.map(\.id) == Array(0..<7))
  }
  @Test func everyBlockHasExactlyOnePage() {
      for block in WelcomeMap.Block.allCases {
          #expect(WelcomeMap.pages.filter { $0.block == block }.count == 1)
      }
      #expect(WelcomeMap.pages[0].block == nil)
      #expect(WelcomeMap.pageIndex(for: .speechModels) == 5)
  }
  @Test func onlyTheModelsPageOpensSettings() {
      #expect(WelcomeMap.pages.compactMap(\.settingsPage) == [.speechModels])
  }
  @Test func pagesAreShort() {
      for page in WelcomeMap.pages {
          #expect((1...5).contains(page.bullets.count), "\(page.title)")
          #expect(page.summary.count <= 110, "\(page.title)")
          for bullet in page.bullets { #expect(bullet.count <= 90, "\(bullet)") }
      }
  }
  @Test func everyPageLinksToARealGuideHeading() throws {
      let lines = Set(try GuideCoverageTests.markdown(.userGuide).components(separatedBy: "\n"))
      for page in WelcomeMap.pages {
          #expect(lines.contains("# \(page.guideHeading)") || lines.contains("## \(page.guideHeading)"),
                  "No heading “\(page.guideHeading)” in UserGuide.md")
      }
      #expect(WelcomeMap.pages[5].guideAnchor == "install-a-speech-model")
  }
  @Test func opensByItselfOnFirstLaunch()          // fresh defaults, capturing false → true
  @Test func doesNotOpenOnceShown()                // markShown, then → false
  @Test func doesNotOpenWhenCaptureStartsOnLaunch() // set GeneralPreferences.startsCaptureOnLaunchKey true → false
  @Test func doesNotOpenWhileCapturing()           // capturing: true → false
  ```

- [ ] **Step 2: Run them to see them fail**

  Run: `cd Packages/WilcoCore && swift test --filter "Welcome map"`
  Expected: build error, `WelcomeMap` not found.

- [ ] **Step 3: Implement `WelcomeMap`** in `WelcomeMap.swift`. `opensAutomatically` is true only when `shownKey` is unset (or false), `GeneralPreferences.startsCaptureOnLaunch(in:)` is false, and `capturing` is false. `markShown` sets `shownKey` to true. The doc comment says the flag lives on this Mac and no show file can set it. Page text, exact:

  | # | title | summary | bullets | guideHeading | block | settingsPage |
  |---|---|---|---|---|---|---|
  | 0 | Welcome to Wilco | Wilco listens to your comms, writes down what is said, and can fire cues when it hears the right words. | Click a block on the map, or use ← and →, to see what each part does. · Everything runs on this Mac. No audio leaves it. · Open this again any time from Help › Welcome to Wilco. | Your first show | nil | nil |
  | 1 | Show device & sidebar | Pick your interface, then add a channel for each comms line. | Choose the show device in the menu at the top of the sidebar. · Press ⌘N or click + for each channel. ⇧⌘N makes a group. · Drag channels to reorder them or to put them in a group. · A moving bar is the level. A cable with a slash means not patched. | Choose the show device | sidebar | nil |
  | 2 | Inspector | Click a channel to patch it and choose how it is transcribed. | Hardware Channel picks the input that feeds the channel. · Device gives one channel a different interface. · Engine and Language choose how speech becomes text. · Mute transcription keeps the meter but stops writing words. | Inspector | inspector | nil |
  | 3 | Transcript & Matrix | What was said, on every channel, as it happens. | Italic words are still being heard. The finished line replaces them. · Click a channel's button above the transcript to show only it. · Matrix gives each channel or group its own column. | Transcript and channel matrix | transcript | nil |
  | 4 | Toolbar & status bar | Start the show, and keep an eye on your devices while it runs. | Start and Stop capture. Show Report opens the report afterwards. · Configurations saves and loads whole show setups (⇧⌘O). · The status bar shows each device: green is capturing, orange is reconnecting. | Status bar and Activity | toolbar | nil |
  | 5 | Speech models | A speech model turns sound into text on this Mac. Most are a download. | Dictation uses the model macOS already has. · Long-form needs one model per language. · Parakeet is about 600 MB. Whisper is 75 MB to about 3 GB. · Download before show day, while you have a good connection. | Install a speech model | speechModels | .speechModels |
  | 6 | Rules & destinations | Turn a call such as “go” into a cue. | Settings › Destinations: where cues go, by OSC, MIDI or webhook. · Settings › Rules & Highlights: the words to listen for. · Rules use finished lines only. · Activity in the sidebar shows what each rule did. | Make and test a rule | rules | nil |

- [ ] **Step 4: Run the tests to see them pass**

  Run: `cd Packages/WilcoCore && swift test --filter "Welcome map"`
  Expected: 9 tests pass.

- [ ] **Step 5: Commit**

  ```bash
  git add Packages/WilcoCore/Sources/WilcoCore/Guides/WelcomeMap.swift Packages/WilcoCore/Tests/WilcoCoreTests/WelcomeMapTests.swift
  git commit -m "Welcome map: pages and when it opens by itself"
  ```

### Task 2: The sheet, the Help item and opening a guide section (app)

**Files:**
- Create: `Wilco/Guides/WelcomeMapView.swift`
- Modify: `Wilco/Guides/Guide+Open.swift` (add `open(anchor:)`)
- Modify: `Wilco/AppModel.swift` (add `var showsWelcomeMap = false` near `isCapturing`, line ~48)
- Modify: `Wilco/MainWindowView.swift` (attach the sheet and the first-launch check)
- Modify: `Wilco/WilcoApp.swift:88-92` (Help menu)

**Interfaces:**
- Consumes: everything Task 1 produces; `SettingsPage.storageKey`; `@Environment(\.openSettings)`; `AppModel.isCapturing`.
- Produces: `extension Guide { func open(anchor: String) }`; `AppModel.showsWelcomeMap: Bool`; `struct WelcomeMapView: View`.

- [ ] **Step 1: `Guide.open(anchor:)`.** Build the bundled file URL with `#anchor` (via `URLComponents.fragment`). `NSWorkspace.shared.open(url)` can drop a `file://` fragment. So look up `NSWorkspace.shared.urlForApplication(toOpen: url)` and call `open([url], withApplicationAt:configuration:)`. If there is no browser, fall back to `open()`. Keep the doc comment saying the guide is shown in the browser, never in a Wilco window.

- [ ] **Step 2: `WelcomeMapView`.**
  - **State:** `@State var index = 0`.
  - **Layout:** a 720×420 frame. The title "Welcome to Wilco" and the subtitle "Where everything is, and what to do before show day." sit on top. The body is an HStack: on the left a `MapDrawing` (a private view, about 330 wide), on the right the page.
  - **The page:** a row of dots for progress and "N of 7", then the title (headline), the summary (secondary), and the bullets as `Text` with a leading "•".
  - **Buttons:** "User Guide" opens `Guide.userGuide.open(anchor: page.guideAnchor)`. When `page.settingsPage` is set, an "Open Speech Models" button sets the `@AppStorage(SettingsPage.storageKey)` value, dismisses the sheet, then calls `openSettings()`. Then come Back (disabled on page 0) and Next (`.keyboardShortcut(.defaultAction)`). Next reads "Done" on the last page, and Done dismisses.
  - **Keys:** ← and → step through pages with `.onKeyPress(.leftArrow/.rightArrow)`. Esc closes via `.keyboardShortcut(.cancelAction)` on a hidden button or the sheet default.
  - **`MapDrawing` layout:** rounded rectangles for the toolbar strip (top), sidebar ("Device ▾ / Sidebar"), transcript ("Transcript / Matrix") and inspector (middle row), and the status-bar strip (bottom). Below them, a small "Settings" caption over two boxes: "Speech Models" and "Rules · Destinations".
  - **`MapDrawing` behaviour:** each box shows its page number. The box (or boxes, for `.toolbar`, which covers the toolbar and the status bar) whose `Block` matches the current page fills with `Color.accentColor` and white text; the others are outlined and secondary. Clicking a box sets `index = WelcomeMap.pageIndex(for:)`. Each box has an accessibility label ("Speech Models, page 6") and the `.isButton` trait.
  - **Closing:** `.onDisappear { WelcomeMap.markShown() }`.

- [ ] **Step 3: Hook it up.**
  - In `MainWindowView`, add `.sheet(isPresented: $model.showsWelcomeMap) { WelcomeMapView() }` (via `@Bindable`).
  - Add `.task { if WelcomeMap.opensAutomatically(capturing: model.isCapturing) { model.showsWelcomeMap = true } }`.
  - Add `.onChange(of: model.isCapturing) { _, capturing in if capturing { model.showsWelcomeMap = false } }`.
  - In `WilcoApp`'s Help group, add `Button("Welcome to Wilco") { model.showsWelcomeMap = true }` above the guides, followed by a `Divider()`.

- [ ] **Step 4: Build**

  Run: `xcodebuild build -project Wilco.xcodeproj -scheme Wilco -configuration Debug -destination 'platform=macOS' CODE_SIGNING_ALLOWED=NO CODE_SIGN_IDENTITY="" 2>&1 | grep -E "warning:|error:|BUILD"`
  Expected: `** BUILD SUCCEEDED **` and no new warnings.

- [ ] **Step 5: Check it in the app** (quit the user's own Wilco first, and back up `defaults read` for the app's domain).
  1. `defaults delete <bundle id> welcome.shown`, then launch. The map opens. Screenshot pages 1, 2 and 6 with `screencapture`.
  2. Press → to page 6, then click **Open Speech Models**. The sheet closes and Settings opens on Speech Models.
  3. Relaunch. The map doesn't open.
  4. Use Help › Welcome to Wilco: it opens. Press Esc, relaunch: it doesn't open.
  5. Delete the key again, set `launch.startsCapture` true, and relaunch. The map doesn't open (restore the setting afterwards).
  6. Click **User Guide** on page 3. The browser opens at the Inspector section.
  7. Shrink the window to its smallest size and reopen the map. Nothing is clipped.

- [ ] **Step 6: Commit**

  ```bash
  git add Wilco/Guides/WelcomeMapView.swift Wilco/Guides/Guide+Open.swift Wilco/AppModel.swift Wilco/MainWindowView.swift Wilco/WilcoApp.swift
  git commit -m "Welcome map: first-launch sheet and Help › Welcome to Wilco"
  ```

### Task 3: User guide, progress log

**Files:**
- Modify: `docs/UserGuide.md` (under **Install Wilco**, after the numbered list)
- Modify: `Packages/WilcoCore/Tests/WilcoCoreTests/WelcomeMapTests.swift`
- Regenerated: `Wilco/Guides/UserGuide.html`
- Modify: `docs/PROGRESS.md`

**Interfaces:** consumes Task 1's tests file.

- [ ] **Step 1: Failing test** `@Test func guideMentionsTheHelpItem()`: the user guide's Markdown contains `"Help › Welcome to Wilco"`.

- [ ] **Step 2: Run it.** `swift test --filter "Welcome map"` fails on that test.

- [ ] **Step 3: Add to UserGuide.md** after the Install Wilco steps: "The first time Wilco opens, a short map shows where everything is and which downloads you need. Open it again with **Help › Welcome to Wilco**."

- [ ] **Step 4: Run `cd Packages/WilcoCore && swift test` twice.** The first run rebuilds the shipped HTML; the second must pass with no failures. `git status` shows `Wilco/Guides/UserGuide.html` changed.

- [ ] **Step 5: Progress entry.** Append a dated section to `docs/PROGRESS.md` covering the feature, its tests, and "tested, not yet verified in the app by the user". Note that Quick Answers and OSC need no change.

- [ ] **Step 6: Commit**

  ```bash
  git add docs/UserGuide.md Wilco/Guides/UserGuide.html Packages/WilcoCore/Tests/WilcoCoreTests/WelcomeMapTests.swift docs/PROGRESS.md
  git commit -m "Guides: Help › Welcome to Wilco"
  ```
