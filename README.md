# Wilco

[![CI](https://github.com/Ic3burG/Wilco/actions/workflows/ci.yml/badge.svg)](https://github.com/Ic3burG/Wilco/actions/workflows/ci.yml)

Live comms transcription for show control on macOS. Wilco captures every
channel of a multichannel audio interface (Dante, MADI, USB), transcribes each
one on-device, and fires OSC, MIDI, webhook and notification actions when
phrases like "Standby" or "Go" are heard on comms. After the show it builds a
post-show report of every call. To fire cues from what's heard, see
[Using OSC with Wilco](docs/OSC.md). To set up and run Wilco, see the
[Wilco User Guide](docs/UserGuide.md).

## Status

The core app works and is in testing. Test builds, signed and notarized
for macOS 26 or later, are on the
[Releases](https://github.com/Ic3burG/Wilco/releases) page as pre-releases;
[`docs/RELEASING.md`](docs/RELEASING.md) says how they're made. See
[`docs/PROGRESS.md`](docs/PROGRESS.md) for the session-by-session log.

| Working | Next |
|---|---|
| Show editor; import and export of `.wilco` shows | |
| Multichannel, multi-device capture with meters and auto-recovery | |
| On-device transcription (Apple speech, Whisper, Parakeet with vocabulary and live preview) | |
| Automation: OSC, MIDI, webhooks, notifications, cue markers | |
| Post-show report with HTML, SRT and VTT export | |
| Appearance, including Light / Dark / Match System | |
| Guides in the app, under Help and a ? button on every Settings page: User Guide, Show-Day Quick Answers and Using OSC (new; tested, not yet tried in the app) | |
| Settings in one sidebar window: This Show (in setup order) and This Mac, with search and back/forward like System Settings (new; tested, not yet tried in the app) | |
| Show-day safety in Settings › General: the Mac stays awake while capturing, a check before quitting mid-capture, open at login and start capture on open (off by default), old sessions moved to the Trash after a chosen period (new; tested, not yet tried in the app) | |
| Configurations: saved show setups, load in one click, import/export (new) | |
| Multichannel transcription benchmark, `wilco-bench` (see `docs/BENCHMARK.md`) | |
| Browser viewer: share the live transcript over TLS with paired browsers, in Settings › Sharing, with channel pills and a matrix view (verified on iPhone and iPad) | |
| Voice letters: who's speaking within an exchange, in the transcript and reports (new) | |
| Report markers editable per show, with presets (built-in Concert, Corporate, Theatre) and a Talkback category (new) | |
| Post-show Review: findings, one-click fixes, vocabulary suggestions and trends across shows; per-minute session diagnostics (levels, dropouts, music/singing) behind its quiet, music, level and lost-audio checks (new) | |
| Learning from shows (opt-in): keeps unclear lines and exchanges as clips, labels them on the Mac after the show by model agreement, and scores the hardest lines in the Review and `wilco-bench --real-show`, and offers names misheard on 2 or more clips for the vocabulary (new; tested, not yet tried in the app) | |
| Fix-ups: names still misheard though they are in the vocabulary are corrected before rules, the screen and the transcript; added in Settings › Speech or offered in the Review (new; tested, not yet tried in the app) | |
| Check Clips: in the Review, listen to the few clips the models disagreed on that hold a name, and say what was said (new; tested, not yet tried in the app) | |
| Security model (`docs/SECURITY-MODEL.md`) with guardrail and hostile-file tests in CI: imported shows can't send or share on their own, damaged files can't crash the app (new; tested, not yet tried in the app) | |
| Automatic updates: asks once, checks daily, never during a show; signed feed and downloads (new; tested with trial copies, not yet from a real release) | |

Maybe later, if someone needs them: an MCP server, MOS and a Vor preset. The
reference app had all three.

## Files

- Shows are `.wilco` files (JSON, `formatVersion` 1) and transcripts are
  `.jsonl`, one line per finalised segment, with a `.wilco` copy of the
  show each session was recorded with beside it. Both live in
  `~/Library/Application Support/Wilco` along with downloaded Whisper models.
- New show fields always get defaults, so older files keep opening.

## Building

Requires macOS 26 or later and Xcode 26 or later.

- **App:** open `Wilco.xcodeproj` and run the **Wilco** scheme. Set your own
  team under *Signing & Capabilities* if you are not building as the
  maintainer.
- **Tests:** `cd Packages/WilcoCore && swift test`. Tests that need a real
  show or real transcripts skip themselves when that data isn't present;
  `WILCO_ASR_TESTS=1 swift test` also runs real speech recognition.

## Layout

| Path | Contents |
|---|---|
| `Wilco/` | The SwiftUI app |
| `Packages/WilcoCore` | Model, audio capture, transcription and control, each its own target with tests |
| `Config/` | Info.plist and entitlements |
| `docs/SPEC.md` | Data formats, protocols, UI and known bugs |
| `docs/PROGRESS.md` | Work log, updated at the end of every session |
| `docs/UserGuide.md`, `docs/QuickAnswers.md`, `docs/OSC.md` | The user guides; shipped in the app under Help and the ? buttons in Settings |

## License

Copyright © 2026 Omar Davis.

Wilco is free software: you can redistribute it and/or modify it under the
terms of the GNU General Public License as published by the Free Software
Foundation, either version 3 of the License, or (at your option) any later
version. It is distributed in the hope that it will be useful, but WITHOUT
ANY WARRANTY; see [`LICENSE`](LICENSE) for the full terms.

Anyone who distributes Wilco, or a changed version of it, must release the
source under the same license. Its dependencies (WhisperKit, FluidAudio,
Sparkle, Swift Argument Parser) are under MIT or Apache-2.0 licenses, which
are compatible with GPL-3.0.
