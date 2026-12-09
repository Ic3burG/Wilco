# Welcome map — design

Date: 2026-12-09. Size: a small feature. Status: awaiting approval.

## Intent

New Wilco users are professionals connecting an intercom system or talkback
mics, often at a concert. They won't get stuck, but on first launch they
should see where the useful controls are (above all, choosing the input),
and learn early that speech models are a separate download that is best done
before show day. The map complements the user guide. It does not replace it.

## Goals, non-goals, anti-goals

- **Goals:** a one-window map of Wilco with 7 short pages. Each page links to
  the matching guide section. The models page opens Settings › Speech Models
  directly. It can be reopened from Help.
- **Non-goals:** a setup wizard; checking whether the user is ready (device
  chosen, model installed, microphone allowed); callouts drawn over the real
  window.
- **Anti-goals:** anything that appears during a show or delays capture; a
  second copy of the guide that drifts out of step with it.

## Approaches

| | Approach | Trade-off |
|---|---|---|
| **A (picked)** | A map in a sheet: a drawing of the window with numbered blocks, one page per block, Back/Next | Cheap; not affected by layout changes; a professional can skip it in seconds |
| B | A plus a live "ready for show" page that checks device, model and microphone | More useful once, but more code and more states to keep correct |
| C | Callouts on the real window | Points at the real controls, but breaks when the inspector is closed or the layout moves; feels intrusive |

The user picked A on 2026-12-09.

## Design

**Window.** A sheet on the main window, about 760×440. The left side is a
drawing of Wilco built from SwiftUI shapes, with no screenshots. The right
side holds the current page. The bottom row has **User Guide** (opens this
page's section), **Back**, and **Next**, which becomes **Done** on the last
page. ← and → step through the pages, and Esc closes the sheet. Clicking a
block in the drawing jumps to its page.

```
┌ Main window ─────────────────────────────────────┐
│ 5 Toolbar: Start · Report · Configurations        │
├──────────┬──────────────────────────┬────────────┤
│ 2 Device │ 4 Transcript / Matrix     │ 3 Inspector│
│ Sidebar  │                           │            │
├──────────┴──────────────────────────┴────────────┤
│ 5 Status bar                                      │
└───────────────────────────────────────────────────┘
┌ Settings ─────────────────────────────────────────┐
│ 6 Speech Models          │ 7 Rules · Destinations │
└───────────────────────────────────────────────────┘
```

**Pages** (headline, one sentence, 3–5 bullets each):

| # | Page | Points out | Guide anchor | Extra button |
|---|---|---|---|---|
| 1 | Welcome to Wilco | What it does: comms in, text out, cues fired | `your-first-show` | — |
| 2 | Show device & sidebar | The device menu at the top of the sidebar; ⌘N for a channel; groups; the level and patch marks | `choose-the-show-device` | — |
| 3 | Inspector | **Hardware Channel** (the input patch), a device per channel, Engine, Language, Mute | `inspector` | — |
| 4 | Transcript & Matrix | Italic means still being heard; channel filter buttons; Matrix columns | `transcript-and-channel-matrix` | — |
| 5 | Toolbar & status bar | Start/Stop, Show Report, Configurations; device states and reconnects | `status-bar-and-activity` | — |
| 6 | Speech models | Each engine's download size; everything runs on this Mac; **download before show day** | `install-a-speech-model` | **Open Speech Models** |
| 7 | Rules & destinations | Turning a call such as "go" into OSC, MIDI or a webhook; Activity shows what fired | `make-and-test-a-rule` | — |

**When it shows.** *(Revised 2026-12-09 at the user's request; it first
opened only once.)* It opens each time the main window first appears, if all
of these are true:

- `welcome.showsOnLaunch` is on (the default);
- **Start capture when Wilco opens** is off;
- capture isn't running;
- the move-to-Applications notice isn't due on this launch (added after the
  final review).

A **Don't show this again on launch** checkbox on the sheet turns
`welcome.showsOnLaunch` off. Settings › General has the same setting as
**Show welcome map when Wilco opens**, plus **Show Welcome Map…**. **Help ›
Welcome to Wilco** reopens the map at any time, above the three guide items.
Both bring the main window forward first.

**Code layout.**
- `WilcoCore/Guides/WelcomeMap.swift` holds the page data: title, summary,
  bullets, guide anchor, block id, and an optional settings page. It also
  holds `shouldShowAutomatically(defaults:captureRunning:)`.
- `Wilco/Guides/WelcomeMapView.swift` holds the sheet and the drawing.
- `Guide.open(anchor:)` adds a section anchor. Opening a `file://` URL with
  a `#fragment` through `NSWorkspace.open` may lose the fragment. If it does,
  open it with the default browser's application URL instead, and fall back
  to the top of the page.

**Tests (Swift Testing).**
- Every page's anchor is the slug of a heading in `UserGuide.md`.
- Every page has 1–5 bullets, and each bullet is short enough for the page.
- The auto-show rule covers four cases: first launch; already shown; starts
  capture on launch; capture running.
- The Help menu item is listed in `UserGuide.md`.

**User guide.** Add a line under **Install Wilco**: "The first time Wilco
opens, a short map shows where everything is. Open it again with Help ›
Welcome to Wilco." Add a row to Keyboard shortcuts only if a shortcut is
added (none is planned). Quick Answers and OSC need no change.

## Security checklist (SECURITY-MODEL §5)

1. Reads anything new? No. The text is built into the app.
2. Can a show switch it on or point it somewhere? No.
3. Sends anything? No. It opens a bundled HTML file, which is the same as the
   existing Help items.
4. Listens? No.
5. Acts on speech? No.
6. Shows text from a show or speech? No. The text is built-in only.
7. Can it stall the main thread? No. It shows static data.
8. Adds a dependency, entitlement or Info.plist key? No.
9. Writes anything new? One `UserDefaults` bool, `welcome.showsOnLaunch` (this Mac only; a show can't set it).

## Calls made by Claude (check these)

- Existing installs also see the map once after updating, because the flag is
  missing for them too. This is harmless, and it shows current users the new
  help item.
- ~~There's no "don't show again" checkbox.~~ Replaced by the user's call:
  the map shows on every launch until its checkbox (or the General setting)
  turns it off.
- The drawing is made of shapes, not screenshots, so it doesn't go stale when
  the interface changes.
- The page text lives in Swift, not in the Markdown guide. The anchor test
  ties the two together.
