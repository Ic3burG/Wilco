# Wilco User Guide: design

Date: 2026-12-03. Status: approved.

## What we're making

A full user guide in Wilco's Help menu, in the style of the OSC guide. It has
two jobs:

- **First-time setup:** take someone from a fresh install to a tested show.
- **Quick answers mid-show:** give someone under pressure the fix in seconds.

It must also stay current. Adding a feature has to prompt a guide update.

## Goals

- A new user can set up a show using the guide alone.
- Someone mid-show can reach a fix in one click from Help.
- Every page works with no network and matches the installed version.
- Forgetting to document a new setting makes a test fail, if it is in the
  Settings search list or is a labelled control on a Settings screen.

## Not included

- Screenshots. They go stale whenever a screen changes, and pages can't show
  pictures today.
- Features that don't work yet: the MCP server, MOS and automatic updates.
- Developer topics: file layouts, building the app and benchmarks.
- Translations.

It would be a failure if the guide named controls that aren't in the app,
promised things Wilco doesn't do, or made Quick Answers slow to read.

## Approaches considered

| Approach | Good | Bad |
|---|---|---|
| A. One long page | ⌘F finds everything | Slow mid-show |
| **B. Three linked pages (chosen)** | Fast page for shows, ⌘F covers the manual | Some fixes appear twice |
| C. A page per topic | Each ? lands on its subject | ⌘F covers one topic; about ten pages |

We also ruled out Apple's help viewer (a second format to maintain) and a
window in Wilco (the app never renders markup).

## The three pages

Each page is written in `docs/` and shipped in `Wilco/Guides/`.

| Help menu item, in order | Written in | For |
|---|---|---|
| Wilco User Guide | `docs/UserGuide.md` | Setup and reference |
| Show-Day Quick Answers | `docs/QuickAnswers.md` | Mid-show |
| Using OSC with Wilco | `docs/OSC.md` (exists) | OSC in depth |

### Wilco User Guide

**Part 1: Your first show.** Numbered steps, in order:

1. Install Wilco and allow the microphone
2. Install a speech model
3. Choose the show device
4. Add channels and groups
5. Choose how channels are transcribed, and add vocabulary
6. Make a rule and test it
7. Save a configuration
8. Start capture
9. Read the report

**Part 2: Every screen and setting**

- Main window: sidebar, transcript, channel matrix, inspector, status bar,
  activity log
- Configurations
- Settings: one section per page, in sidebar order, from Audio to Sharing
- Watching the transcript in a browser (the paired viewer)
- Show Report and Review

**Part 3: Good to know**

- Where files live
- Privacy: what stays on this Mac, and what is sent and when
- Opening a show from someone else
- Keyboard shortcuts
- What Wilco doesn't do yet

Destinations and Rules give the basics, then link to the OSC guide. MIDI and
webhooks are covered here, because they have no guide of their own.

### Show-Day Quick Answers

```
Before doors      a checklist of about eight lines
Right now         What you see       What to do
                  No meter moving    1. … 2. …   More: User Guide › Audio
                  No text            …
                  Text is late       …
                  Wrong words        …
                  Cue didn't fire    …
                  Cue fired twice    …
                  Device vanished    …
                  Viewer can't join  …
Stop a rule       how to turn one off fast
Shortcuts         the few that matter in a show
```

A fix has at most three short steps, then a link to the full explanation.

## Changes to the app

1. **Links between guides.** `GuidePage` turns `OSC.md#rules` into
   `OSC.html#rules`, but only for guides on a fixed list. In `docs/` the same
   link works on GitHub. Every other kind of link stays blocked.
2. **Parts.** A `#` heading after the title starts a part. The contents list
   groups sections under it, and scrolls by itself when it's long.
3. **Help menu.** Two new `Guide` cases. The menu is already built from them.
4. **? buttons.** Every Settings page gets one. Destinations and Rules keep
   opening the OSC guide. The others open the User Guide at that page's
   section.

**Check first, before writing:** do Safari and Chrome keep the `#section` when
Wilco opens a file, and follow links from one guide to another? If `#section`
is dropped, ? opens the top of the guide. If links between guides fail, they
become plain text naming the guide and section.

**Checked 2026-12-03:** links between guides work in Safari and Chrome, with
the section. Both drop the `#section` when an app opens a file, so every ?
opens the top of its guide, where the contents list is one click away.

## Keeping it current

| Safeguard | Catches |
|---|---|
| Test: every `SettingsPage` has a section, and every `SettingsIndex` title for that page appears in it | A new or renamed setting in the search list |
| Test: every labelled control in `Wilco/Settings` is in bold in its page's section, and every file there has a page | A setting left out of the search list |
| Test: every link, inside a page or between pages, has a target | Broken links |
| Test: each shipped page matches its `docs/` file (exists today, extended) | A forgotten rebuild |
| `CLAUDE.md` rule, in Rules and in End of session | Windows, menus and changed behaviour |
| Memory note | A reminder on this Mac only |

The `CLAUDE.md` rule: *a change to what the user sees or does updates the user
guide in the same branch, and Quick Answers if it affects a running show. If
neither needs a change, the progress entry says so.*

The settings tests find missing settings. They can't tell whether an explanation
is right. They miss labels built while the app runs, controls with no plain-text
label (some are hidden in helper views), a second control with the same label on
one page, and anything outside the Settings window, such as the inspector.

## How the writing is checked

- Each control name and behaviour is checked against the code or the running
  app, not only against `SPEC.md`, which also describes unfinished parts.
- British spelling, as in the app ("Colour").
- The reference app is never mentioned. No real show or person is named.
- The user reads the pages in a build before anything reaches `main`.

## Security checklist (security model §5)

1. **Reads something new?** No. The pages are built from our own files.
2. **Can a show switch it on?** No.
3. **Sends anything?** No.
4. **Listens or adds a way in?** No.
5. **Uses what was heard?** No.
6. **Shows show text or speech?** No, only fixed text.
7. **Can it stall on bad input?** No. Pages are built by tests, not in the app.
8. **New dependency, entitlement or Info.plist key?** No.
9. **Writes anything new?** No.

The page rules stay: all text is escaped and nothing loads or runs. The only
widening is links to the fixed list of guides, with tests that others fail.

## Left to the builder

- Wording, and the exact list of quick answers.
- The style of part headings in the contents list.

## Calls made without asking

- No screenshots; a ? on every Settings page; British spelling.
- The browser viewer is included, since it works on `main` now.
- The guide describes `main`. The 0.3.0 release doesn't have these pages.
