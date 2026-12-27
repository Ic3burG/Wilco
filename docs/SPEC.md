# Wilco — reconstruction spec

Derived from a shipped **reference app** (arm64,
SHA-256 `6e92bf9e…0824f9`) to guide a clean rebuild. Nothing here is copied
source: it is behaviour, data shapes and user-facing text recovered from the
binary's Swift metadata, symbols, string literals and targeted decompilation,
plus the user's own save/transcript files.

Names, paths and identifiers below are given as Wilco uses them.

Evidence key used below:

- **[meta]** — Swift reflection metadata (`__swift5_fieldmd`): exact stored
  property names/types and enum cases. See `reference/swift-fields.txt`.
- **[sym]** — unstripped symbol names (types, methods). `reference/swift-members.txt`.
- **[str]** — string literals (`reference/strings.txt`, line numbers given) or
  inline small strings (`reference/swift-small-strings.txt`).
- **[file]** — observed in the user's real data files.
- **[dis]** — disassembly / Ghidra decompilation.
- **[inferred]** — reasoned from the above, not directly observed. Treat as a
  design choice we are free to change.

---

## 1. What Wilco is

A macOS menu-less, single-window app for live-event **comms transcription**.
It captures many channels of a multichannel audio interface (e.g. Dante
Virtual Soundcard — the user's show uses device UID `AUDINATE-DVS-UID`),
transcribes each channel on-device, shows them as a combined log or a
per-channel matrix, and fires **automation** (OSC / MIDI / webhook /
notification / cue marker / MOS) when phrases are heard. Machines on the same
LAN can share transcripts; a local MCP server exposes read-only status.

Minimum OS in the reference app: **macOS 15.0** (`LSMinimumSystemVersion`). Apple's new
`SpeechAnalyzer` engines need macOS 26, and **Wilco requires macOS 26**, so their
APIs are always present. A model or language can still be unavailable on a Mac.
[str 18265–18270]

## 2. Third-party components

| Component | Purpose | Rebuild |
|---|---|---|
| **WhisperKit** + ArgmaxCore (Argmax, MIT) | On-device Whisper | SPM package `argmaxinc/WhisperKit` |
| **Sparkle 2.11** | Updates | SPM `sparkle-project/Sparkle`; real feed + EdDSA key needed (the reference app shipped placeholders `updates.example.com`, `REPLACE_WITH_SPARKLE_PUBLIC_ED_KEY`) |
| **TurboActivate** | Licensing | **Drop.** The reference app never bundled `libTurboActivate.dylib`; the app itself reports *"Licensing is not active in this build… Capture is not gated until then."* [str 18300–18330] |

Apple frameworks used: SwiftUI/AppKit, CoreAudio (HAL, direct IOProc),
AVFoundation, Speech (`SpeechAnalyzer`/`SpeechTranscriber`/`DictationTranscriber`),
CoreMIDI, Network (`NWListener`/`NWBrowser`/`NWConnection`), Observation,
NaturalLanguage, CryptoKit, OSLog.

## 3. Files on disk

All under `~/Library/Application Support/Wilco/` [file]:

| Path | Format |
|---|---|
| `Current.wilco` | The open show: JSON-encoded `ShowDocument` (§4). Autosaved (`ShowStore.scheduleSave` debounced, `saveNow`). If unreadable on launch it is renamed `Current-unreadable-<…>` and the user is told *"Could not open the previous show file. It has been kept at …"* [str, sym] |
| `Configurations/‹UUID›.wilco` | **New in the rebuild, not in the reference app.** Saved show setups, one plain `ShowDocument` each (same format as `Current.wilco`). `Current.wilco` stays the autosaved working copy; a configuration changes only on Save. On quit (⌥⌘Q; ⌘Q is not used), with Settings › General › Ask to save configuration changes when quitting on (`UserDefaults` `quit.asksToSaveConfiguration`, default true) and the title showing Edited or Not Saved, Wilco asks Save (Save As New… when Not Saved, which opens the name sheet and cancels the quit) / Don't Save / Cancel. The loaded one's UUID is in `UserDefaults` `configurations.loaded`. The Configurations window lists name, channel count, created and saved dates, and sorts by any column (name order by default). Created is the file's creation date, which each save carries over; a one-time launch step (`configurations.createdDatesBackfilled`) moved dates that older saves had reset back to the first session recorded under the same show name. See `docs/superpowers/specs/2026-11-12-configurations-design.md`. |
| `Presets/Markers/‹UUID›.json` | **New in the rebuild.** Marker presets (`MarkerPresetStore`): `{ name, markers }`, `markers` being a `MarkerSettings`. The UUID is the identity, and names are unique ignoring case. Unreadable files are skipped and left alone. See `docs/superpowers/specs/2026-11-22-marker-presets-design.md`. |
| `Transcripts/Session yyyy-MM-dd HHmm-ss.jsonl` | One `TranscriptSegment` JSON object per line, appended as each line is finalised (`TranscriptWriter`). *"Every finalised line is written to disk as it happens, so clearing the on-screen log does not discard the record."* The name is the start in the Mac's time zone at capture. **Capture time zone (new in the rebuild):** each line Wilco writes carries `timeZone`, the Mac's zone identifier when capture started (`"America/Phoenix"`), fixed for the session. The report, its HTML export, the session list and Review trends show times in that zone, with its abbreviation ("5:23:06 PM MST") and a header note ("Times are Phoenix time (MST), when it was recorded: 2 h behind this Mac.") only when its offset on the night differs from this Mac's. Older lines have no zone: `CaptureTimeZone` takes the offset from the gap between the file name and the earliest `timestamp − sessionOffset`, rounded to a quarter hour and dropped if more than 2 min off one. Labels are letters: the system's where it has them ("MST"), else from `TimeZone.abbreviationDictionary`, a zone with the same offset at that moment, preferring the same region, then common North American and European zones, then matching daylight saving (`ZoneAbbreviation`). So an older UTC−7 session reads "MST" and Berlin reads "CET"; with no match (Sydney) it stays "GMT+11". With neither, times use this Mac's zone, unlabelled, as before. Subtitles are timed from the session start and don't change. |
| `Transcripts/Session yyyy-MM-dd HHmm-ss.wilco` | Wilco addition. A copy of the show (`ShowDocument`) the session was recorded with, written with the first line and updated when capture stops. The post-show report takes its title, channel names and colours from it. Older sessions have no copy: the report uses whichever saved show or open show shares the most channel IDs with the lines (the open show wins a tie), else the open show. |
| `Transcripts/Session yyyy-MM-dd HHmm-ss.diagnostics` | Wilco addition. Per-minute level and speech figures for each channel, one JSON object per line. See "Session diagnostics file" below. |
| `Transcripts/Session yyyy-MM-dd HHmm-ss.clips/` | Wilco addition. A folder of short audio clips kept from the session, with `clips.json`, `labels.json` and, once a person has answered any, `answers.json`. Only written when **Keep audio clips to learn from shows** is on. See "Session clips folder" below. |
| `WhisperModels/models/argmaxinc/whisperkit-coreml/openai_whisper-<variant>/` | WhisperKit's standard download layout. **Reuse this path** so existing downloads (3 GB here) carry over. |
| `ParakeetModels/‹model repository›/` | Parakeet speech and vocabulary models, one folder per repository (~600 MB). New in the rebuild. |

### Session diagnostics file

Wilco addition (design: `docs/superpowers/specs/2026-11-22-session-diagnostics-design.md`).
`Transcripts/Session yyyy-MM-dd HHmm-ss.diagnostics` sits beside the
transcript and holds one row per channel per minute of the session: how loud
the input was, how much of it was sound, how much audio the engine actually
read, and what kind of sound it was. The post-show Review reads it to tell
"nobody talked" from "the level was low", and to find music, clipping and
lost audio.

The name must not end in `.jsonl`: every `.jsonl` in `Transcripts/` is
treated as a session. The transcript format, shows and preferences are
unchanged, and a session without the file gets the Review it had before.

The file is created on the first row and appended as each minute closes
(a row waits up to 30 s past the end of its minute for its sound
classification), so a crash keeps everything up to the last minute. A
session where nothing was captured leaves no file. Muted or unpatched
channels are not transcribed, so they have no rows. No audio is written to
disk.

Every row carries `"v":1`. Decoding is lenient: unknown fields are ignored,
missing optional fields are nil, and a line that doesn't parse (such as a
last line cut off by a crash) is skipped without losing the rows before it.
Later versions add fields and raise `v`.

```json
{"v":1,"channel":"<uuid>","minute":12,"audio":59.9,"sound":21.4,
 "rms":-27.1,"peak":-6.2,"floor":-58.3,"clipped":0,"dropped":0,
 "utterances":7,"speech":18.9,"cuts":0,"recognize":3.1,
 "classified":{"speech":0.91,"music":0.04,"singing":0.02}}
```

| Field | Meaning |
|---|---|
| `v` | Row format version, 1 |
| `channel` | The channel's UUID, as in the transcript |
| `minute` | Minute of the session: `floor(offset / 60)`, offset from the session start |
| `audio` | Seconds of audio the engine read this minute. Well under 60 means capture stalled or the engine wasn't reading |
| `sound` | Seconds of 20 ms frames above -46 dBFS (the segmenter's speech floor) |
| `rms` | RMS level of the sound frames in dBFS; key omitted if `sound` is 0 |
| `peak` | Highest sample in dBFS (key omitted when the input is digital silence) |
| `floor` | 10th-percentile frame level in dBFS: the hiss of an open ring; key omitted for digital silence |
| `clipped` | Samples at or above 0.999 |
| `dropped` | Frames the ring dropped this minute because the engine fell behind |
| `droppedSeconds` | The same in seconds, at the rate the frames were captured |
| `utterances`, `speech`, `cuts`, `recognize` | Utterance engines only (nil for Apple): utterances sent to the model, their seconds, how many were cut at the 20 s limit, seconds the model spent on them |
| `partial` | True when the channel's transcriber started, stopped or restarted this minute; absent otherwise |
| `classified` | The classifier's confidence for speech, music and singing on one 3 s clip from this minute; nil if the minute had no clip or the classifier was busy |

A clip is taken once a minute per channel, only from minutes with at least
3 s of sound, and classified one at a time at low priority. A clip that
finds 64 others waiting is dropped.

### Session clips folder

Wilco addition (design: `docs/superpowers/specs/2026-11-23-real-show-clips-design.md`).
With **Settings › Learning › Keep audio clips to learn from shows** on
(`UserDefaults` `learning.keepClips`, Bool, default false), Wilco saves short clips of the lines that matter for testing
speech engines, and labels them by itself after the show. Everything stays on
this Mac. The show, the transcript and the diagnostics file are unchanged.

The setting can change during a capture. Turned on, it keeps lines that start
from that moment (a line already under way may be missing audio from before
it); turned off, nothing more is offered and clips already saved stay. Both
reach channels that are already transcribing (each asks a per-session
`ClipSwitch` line by line). One `.clips` folder and manifest per session,
however often it is switched.

```
Session 2026-11-21 1720-04.jsonl
Session 2026-11-21 1720-04.clips/
    clips.json          what was kept and why
    labels.json         written by labelling
    answers.json        a person's answers, once there are any
    <clip-id>.wav       one per kept line
```

The folder name does not end in `.jsonl`, so it is never listed as a session.
A `.clips` folder with no `.jsonl` beside it is ignored by labelling and the
Review. The JSON files are written atomically with sorted keys.
Decoding ignores unknown fields.

**Audio.** `<clip-id>.wav` (the clip's UUID, upper case) is mono 16-bit PCM at
16 kHz, the audio the engine heard for one final line. It comes from the
engine's hand-over of each final line, off the real-time thread; nothing is
added to the capture callback.

**What is kept.**

- *Unclear lines* (`kind` `unclear`): confidence below the channel's running
  25th percentile once it has 20 lines, below 0.75 before that. A line with no
  confidence is unclear. Each channel is judged on its own scale.
- *Exchanges* (`kind` `exchange`): a run of 3 to 12 back-to-back final lines
  on one channel, each starting within 10 s of the previous line's end. Every
  line of the run is kept, sharing one `exchange` number.
- A line that is both counts once. Lines under 0.5 s, and lines of 19.5 s or
  more (cut at the 20 s limit), are skipped.
- At most 100 unclear lines and 20 exchanges a session. Each kind keeps a
  uniform sample of the whole session (reservoir sampling); a clip that loses
  its slot is deleted at once, and an exchange is kept or dropped whole.
- Clips wait in a queue of at most 32 for the writer. A clip that finds it
  full is dropped and counted in `dropped`; transcription never waits.

**`clips.json`**, rewritten at most every 5 s and when capture stops:

```json
{"version":1,
 "clips":[{"id":"<uuid>","channel":"<uuid>","kind":"unclear",
           "sessionOffset":812.4,"duration":3.1,"confidence":0.58,
           "engine":"parakeet"}],
 "dropped":0}
```

| Field | Meaning |
|---|---|
| `version` | 1 |
| `clips[].id` | Clip UUID; names the WAV file |
| `clips[].channel` | The channel's UUID, as in the transcript |
| `clips[].kind` | `unclear` or `exchange` |
| `clips[].sessionOffset`, `duration` | Start (seconds from the session start) and length, in seconds |
| `clips[].confidence` | The line's confidence; omitted when the engine gave none |
| `clips[].engine` | `SpeechEngine` raw value of the channel's engine |
| `clips[].whisperModel` | `WhisperModel` raw value; Whisper channels only |
| `clips[].exchange` | Exchange number, from 1 per session; omitted for `unclear` |
| `dropped` | Lines dropped because the keeper's queue was full (lines turned away by the caps aren't counted) |

A clip has no link to a transcript line. The transcript's `id` is not the
engine's, and one utterance can become two lines when voices are told apart. The live text for a
clip is the final lines on its channel with `sessionOffset` in
[`start` − 0.5 s, `start` + `duration` − 0.1 s), in order, joined with spaces.
The 0.1 s keeps the next line of an exchange out.

**`labels.json`**, written by labelling:

```json
{"version":1,
 "voters":{"parakeet-ultra":"…","apple-longform":"…"},
 "clips":[{"clip":"<uuid>","words":"agreed","text":"…",
           "candidates":{"parakeet-ultra":"…","apple-longform":"…"},
           "voice":"agreed","speaker":2}],
 "finished":true}
```

| Field | Meaning |
|---|---|
| `version` | 1 |
| `voters` | Voter ID to the model's version string. IDs: `parakeet-ultra`, `apple-longform`, `whisper-large-v3` |
| `clips[].clip` | Clip UUID |
| `clips[].words` | `agreed`, `disputed`, `checked` or `notEnoughVoters` |
| `clips[].text` | The agreed text (the first matching voter's, casing kept); omitted unless `agreed` |
| `clips[].candidates` | Voter ID to what that voter heard |
| `clips[].voice` | `agreed` or `disputed`; omitted when voices weren't grouped |
| `clips[].speaker` | Speaker number within the channel, from 0; set only when `voice` is `agreed` |
| `clips[].checked` | A person's answer; it overrides `text`. The app never writes it here: answers are in `answers.json` and fill this field in memory. One found in the file still counts |
| `finished` | True when every clip has been labelled with the current voters |
| `voiceError` | Optional. Why voices couldn't be grouped on some channel; those clips have no `voice` |

A clip's **answer** is `checked`, else `text` when `words` is `agreed`.
Disputed and `notEnoughVoters` clips have none and are left out of every score.

**`answers.json`**, what a person said in Check Clips (§8 "Review tab"):

```json
{"version":1,
 "answers":[{"clip":"<uuid>","text":"…"},
            {"clip":"<uuid>"}]}
```

| Field | Meaning |
|---|---|
| `version` | 1. A higher one is read but never written over |
| `answers[].clip` | Clip UUID; one entry per clip |
| `answers[].text` | What was said. Omitted for **Not Speech** |

It is separate from `labels.json` because labelling holds that file in memory
and rewrites it after every clip, so an answer saved meanwhile would be lost.

- *Laid over the labels* as they are read (`SessionClips.load`), for the
  Review, its history and `wilco-bench`. An answer with text becomes `checked`
  and beats the models. Not Speech takes the clip's answer away, even if the
  models agree on it later. Answers for clips not in `clips.json` are ignored.
  Labelling doesn't read the file, so relabelling can't change an answer.
- *Limits.* Text is tidied to one line and holds up to 500 characters, with at
  least one letter or digit. Only the first 1,000 entries are used.
- *Damage.* An entry that can't be read or used is skipped, and the rest still
  count; it is never taken for Not Speech. While the file holds such an entry,
  or more than 1,000, or has a `version` above 1, or can't be read at all, nothing more can be saved for
  that session: writing it back would lose what a person said. The file is left
  as it is.
- *Saving.* One answer at a time across the app (`ClipAnswerWriter`), each
  reading the file and writing it back. It never creates the `.clips` folder,
  so clips deleted meanwhile don't come back. **Delete All Clips** takes its
  turn in the same queue.

**Voters.** The live engine is never a voter. Three are possible: Parakeet
Ultra (`parakeet-ultra`, a download in Settings › Speech Models), Apple long-form
(`apple-longform`, with its English assets installed) and
Whisper large-v3 (`whisper-large-v3`, optional, about 3 GB, installed as
other Whisper models are). At least two must be installed. A voter that is
also a channel's live engine sits out that channel's clips.

**Words.** Each voter transcribes each clip whole, given the show's
vocabulary. Texts are compared after normalising (`TranscriptNormalizer`):
lower case, no punctuation, numbers and spelled numbers made the same, "queue"
and a "Q5" prefix read as "cue", and a lone "Q" directly before a number
read as "cue". With two voters both must match; with three, any two. Otherwise the clip is
`disputed`. Nothing is guessed.

**Voices.** Per channel, the clips are joined in session order with 1 s of
silence between, and two offline diarizers run over the result: the offline
pipeline (WeSpeaker and VBx) and offline Sortformer (a different model family;
about 240 MB, a download in Settings › Speech Models). A clip's voice is `agreed`
only for groupings both diarizers share, found by matching their speakers
one-to-one; anything else is `disputed`. Live voice letters are not used. This
is weaker than the words, since both can make the same mistake. If either
diarizer fails, `voiceError` is set and that channel's clips have no `voice`.

**When labelling runs.** In the background at low priority: at launch for
every session with clips and no labels finished with the current voters, and
every minute after that, but only 120 s or more after capture stops. Never
during capture. When capture starts it stops between model calls; the work done is saved per
clip, so it picks up where it left off. A change of installed voters
relabels clips that are not `checked`; answers in `answers.json` still win
afterwards. A macOS update doesn't count as one,
though Apple long-form's version string is the system's.
Sessions are labelled newest first.

**Progress.** Settings › Learning always shows how many clips and sessions are
done, the session being labelled, a rough time left (from the pace of the last
20 clips, once 4 are done, on a clock that stops while the Mac sleeps), or why
nothing is running: no clips, fewer than two voters, capturing, the 120 s wait,
failed sessions, or all done. Labels that will be redone don't count. A
session's Review says how many of its clips are done until it is finished, then
reads the labels again. No badge and no notification.

**Deleting.** Clips go with their session. **Delete All Clips** (Settings ›
Learning, with the size used) removes every `.clips` folder, labels and answers included,
and leaves transcripts and diagnostics. A folder that can't be deleted doesn't
stop the rest; an alert says some couldn't be. Labelling can't start until it is
done, and an open Review reads its clips again. It is refused while capturing,
even if capture started after the question was asked. Wilco has no in-app session delete; one
would have to remove the `.clips` folder too.

`.wilco` is also a document type (`ShowFile: FileDocument`) for
import/export of shows, and `SubtitleFile: FileDocument` exports **SRT / VTT**.
A private UTI is used for channel drag-and-drop
(`ChannelDragToken`).

## 4. Data model (exact, from [meta]; JSON keys = property names)

All types are `Codable`; JSON key order in files is unordered (Swift
`JSONEncoder` default). Unknown keys must be tolerated; missing optional keys
default sensibly (the reference app has explicit `CodingKeys` + `init(from:)` for these).

```swift
struct ShowDocument {            // formatVersion == 1
  var formatVersion: Int
  var name: String               // default "New Show"
  var deviceUID: String?         // CoreAudio device UID; channels patch by UID
  var channels: [ChannelConfig]
  var groups: [ChannelGroup]
  var rules: [AutomationRule]
  var highlights: [HighlightRule]
  var destinations: [OSCDestination]
  var globalVocabulary: [String]
  var fixUps: [FixUp]            // new in the rebuild; default []; "heard this, write that" (§6 "Fix-ups")
  var whisperModel: String       // WhisperModel raw value
  var defaultEngine: SpeechEngine? // new in the rebuild; engine for added channels (Settings › Speech › New Channels); absent/unknown = platform default
  var defaultLocaleIdentifier: String? // new in the rebuild; language for added channels; absent = "en_US"; "" (detect) becomes "en_US" on Apple engines
  var mcpEnabled: Bool;  var mcpPort: UInt16      // default 8787
  var networkEnabled: Bool; var peerName: String // kept so old files open; forced off on import and unused (sharing is a setting of this Mac, §10.4)
  var mosEnabled: Bool;  var mosHost: String; var mosPort: UInt16 // default 10540
  var mosID: String /* default "wilco" */;  var mosNCSID: String /* default "NCS" */
  var voiceChanges: VoiceChangeSettings  // default .standard; tuning shared by channels with detectsVoiceChanges; changes reach running channels from their next line, without a restart
}
struct FixUp {                   // new in the rebuild
  var id: UUID                   // missing = a new one
  var find: String               // what is heard; 80 characters at most
  var replacement: String        // what is written; 80 characters at most
  var isEnabled: Bool            // missing = true; off after an import (§12.2)
}
struct VoiceChangeSettings {     // new in the rebuild
  var threshold: Double          // default 0.5; cosine distance above which two voices differ (placeholder until tuned)
  var exchangeGap: Double        // default 20; seconds of silence that start a new exchange
  var shortLine: Double          // default 1.0; lines with less speech than this (s) are too short to judge a voice by; Parakeet and Whisper count speech only, not the lead-in and closing silence
}

struct ChannelConfig {
  var id: UUID; var name: String
  var symbol: String             // SF Symbol, default "person.wave.2"
  var tint: ChannelTint
  var deviceChannel: Int?        // 0-based input on the device; nil = unpatched
  var groupID: UUID?
  var localeIdentifier: String   // e.g. "en_US"
  var engine: SpeechEngine
  var latencyProfile: SpeechLatencyProfile
  var isMuted: Bool              // still captured + metered, not transcribed
  // vocabulary: [String] — per-channel terms in the reference app. The rebuild
  // has show vocabulary only; on open, a channel's terms join globalVocabulary
  // (trimmed, case-insensitive duplicates skipped) and are no longer saved.
  var detectsVoiceChanges: Bool  // new in the rebuild: mark lines with a voice letter; decodes false for existing shows, new channels default false (letters not yet reliable)
}
struct ChannelGroup { var id: UUID; var name: String; var symbol: String }

enum ChannelTint: String { red, orange, yellow, green, teal, cyan, blue, indigo, purple, pink, gray }
enum SpeechEngine: String { longForm, dictation, whisper, parakeet }  // parakeet is new in the rebuild
enum SpeechLatencyProfile: String { leadAndCorrect, single }
enum WhisperModel: String { tiny, base, small, large }
  // → openai_whisper-tiny / -base / -small / -large-v3  (~75 MB / ~145 MB / ~470 MB / ~1.5 GB)
enum KeywordMatchMode: String { containsAny, containsAll, startsWith, regularExpression }

struct AutomationRule {
  var id: UUID; var name: String; var isEnabled: Bool
  var phrases: [String]; var matchMode: KeywordMatchMode
  var channelIDs: Set<UUID>      // empty = all channels [inferred]
  var cooldown: Double           // seconds
  var actions: [AutomationAction]
}
enum AutomationAction {          // Codable with nested per-case CodingKeys
  case osc(destinationID: UUID, address: String, arguments: [OSCMessage.Argument])
  case midi(endpointID: Int32, message: MIDIMessageSpec)   // CoreMIDI unique ID
  case webhook(urlTemplate: String, method: String, bodyTemplate: String)
  case notify(title: String, bodyTemplate: String)
  case markCuePoint(label: String)
}
enum MIDIMessageSpec {
  case noteOn(channel: UInt8, note: UInt8, velocity: UInt8)
  case noteOff(channel: UInt8, note: UInt8)
  case controlChange(channel: UInt8, controller: UInt8, value: UInt8)
  case programChange(channel: UInt8, program: UInt8)
  case mscGo(deviceID: UInt8, cueNumber: String, cueList: String)  // MIDI Show Control
}
enum OSCMessage.Argument { case int(Int32), float(Float), string(String), bool(Bool) }

struct HighlightRule {
  var id: UUID; var name: String; var isEnabled: Bool
  var phrases: [String]; var matchMode: KeywordMatchMode
  var channelIDs: Set<UUID>; var tint: ChannelTint
}
struct OSCDestination {
  var id: UUID; var name: String; var host: String; var port: UInt16
  var transport: OSCTransport; var isEnabled: Bool
}
enum OSCTransport: String { udp, tcpLengthPrefixed, tcpSLIP }

struct TranscriptSegment {       // one line of Transcripts/*.jsonl
  var id: UUID; var channelID: UUID; var text: String
  var timestamp: Date            // ISO-8601, e.g. "2026-11-08T02:25:25Z"
  var sessionOffset: Double      // seconds since session start
  var isFinal: Bool; var confidence: Double?
  var matchedKeywords: [String]; var highlights: [SegmentHighlight]
  var voice: String?             // new in the rebuild: speaker letter ("A", "B"...); omitted when nil
  var exchange: Int?             // new in the rebuild: per-channel exchange counter; omitted when nil
  var heard: String?             // new in the rebuild: the line before fix-ups; omitted when they changed nothing
  var timeZone: String?          // new in the rebuild: capture zone identifier, "America/Phoenix"; omitted when nil
}
struct SegmentHighlight { var phrase: String; var tint: ChannelTint }
```

Enums with associated values use Swift's **synthesized** `Codable` format —
the binary contains the compiler-generated per-case key enums
(`OscCodingKeys`, `MidiCodingKeys`, `MscGoCodingKeys { deviceID, cueNumber,
cueList }`, `IntCodingKeys`…) [meta]:

```json
{"osc":{"destinationID":"…","address":"/wilco/{channel}/go","arguments":[{"string":{"_0":"{text}"}}]}}
{"midi":{"endpointID":123,"message":{"mscGo":{"deviceID":1,"cueNumber":"5","cueList":"1"}}}}
```

Still worth confirming against a real show with rules before relying on it;
the user's current show has none.

## 5. Audio capture

`AudioCaptureEngine` drives one CoreAudio input device **directly via an
IOProc** (not AVAudioEngine) [meta: `procID`, `RTContext`, `AudioRingBuffer`]:

- The device is chosen by **UID** (`requestedUID`), so *"unplugging and
  replugging an interface restores the same patch."*
- Each channel = a `CaptureTap` routed (`RTRoute`: buffer index, channel in
  buffer, interleave count) into its own lock-free `AudioRingBuffer`; a level
  slot feeds the meters.
- **Self-healing:** a watchdog checks `secondsSinceLastCallback`; HAL property
  observers watch device list, sample rate and stream configuration
  (*"sample rate changed"*, *"stream configuration changed"*). On a stall or
  unplug the engine `rebuild(reason:)`s and increments `recoveryCount`
  (*"Reconnecting (attempt N)"*).
- `CaptureHealth` is shown in the status bar and via MCP: state, device name/UID,
  sample rate, channel count, recovery count, generation, dropped frames
  (*"Audio frames discarded because transcription fell behind"*), last error.

## 6. Transcription

Per channel, one `ChannelTranscribing` implementation:

| Engine | Implementation | Notes [str 18260–18270] |
|---|---|---|
| `longForm` | `SpeechTranscriber` | *"Continuous speech model. Best for an open ring where people talk over each other. Downloads a model per language."* |
| `dictation` | `DictationTranscriber` | *"Uses the dictation model macOS already has — no download, more languages. Tuned for short calls like 'standby' and 'go'."* |
| `whisper` | WhisperKit | One multilingual model shared by every Whisper channel (`WhisperModelManager` caches one `WhisperKit` per model). |
| `parakeet` | FluidAudio (NVIDIA Parakeet TDT 0.6B v3) | **New in the rebuild, not in the reference app.** One multilingual model on the Neural Engine, shared by every Parakeet channel; detects 25 European languages. Vocabulary boosting (a CTC model) applies to English channels only. No translate to English. Live preview with *Fast, then corrected*. |

`leadAndCorrect` latency profile (Apple engines): two analyzer "lanes" — a
fast **lead** pass shows italic volatile words, an accurate **anchor** pass
replaces them (*"Roughly twice the CPU per channel"*). `single` = one `sole`
lane. [meta: `TranscriberRole { lead, anchor, sole }`]

On Parakeet channels (new in the rebuild), `leadAndCorrect` previews instead:
while someone talks, the same shared model transcribes the utterance so far
about every 0.5 s and shows it as volatile words, once there is 0.5 s of
speech and not during a pause of 0.3 s or more. The final line at the pause
replaces it as before. Final lines take priority: a preview is skipped,
never queued, while any channel's final line is being transcribed, and
previews never get vocabulary boosting. Previews reach the screen only, not
rules or outputs. `single` sends final lines only. Whisper has no preview.

Whisper and Parakeet channels cut the audio into utterances at pauses of
0.7 s (`UtteranceSegmenter`). Someone who talks for 20 s without one is cut
anyway, to bound the delay: the cut goes in the latest 100 ms stretch of the
last 3 s that is within 25% of the quietest, so it falls between words, and
the audio after it carries into the next utterance.

Vocabulary biasing = global (show) vocabulary + every enabled rule /
highlight phrase that listens to the channel (*"Rule phrases are biased in automatically"*).
`SpeechAssetManager` installs per-locale assets with progress
(`LocaleStatus: unknown | unsupported | needsDownload | downloading(Double) | ready`).

### Fix-ups

**New in the rebuild.** A fix-up is a pair saved in the show: when `find` is
heard, write `replacement`. It is for names the speech model keeps getting
wrong though the vocabulary has them. (`FixUp`, `FixUpText`)

**When.** Each final line is corrected once, before anything reads it, so
rules, highlights, the screen, the transcript, paired browsers and `{text}`
all get the corrected line. Previews are not corrected and can show the
wrong form for a moment. When voice changes split a line, rules hear the
whole corrected line, and each stored piece is then corrected by itself, so a
name cut in two by a split stays as heard on screen and in the file.

**Matching.**
- Whole words, in any case; `'` and `’` are the same.
- Words of `find` may have spaces or hyphens between them in the line. Other
  punctuation is allowed only where `find` itself has it: "D.J." matches
  "D.J." and "D J", but "T Time" doesn't match "T. Time". Punctuation that
  ends `find` is replaced too.
- A possessive on the last word is kept: "T Time's" becomes "Tea Time's".
- The longest match at each word wins. The line is read once and replaced text
  isn't searched again, so fix-ups can't feed each other.
- No regular expressions.

**Limits.** 80 characters a side and 200 fix-ups a show. Two finds with the
same words are the same find, and a show has one of each. As a show is read,
texts are tidied to one line, and an entry that is damaged, blank, too long,
repeated or past the limit is skipped; the show still opens. Only the first
1,000 entries in a file are looked at.

**Older versions.** A Wilco from before fix-ups opens a show that has them, but
saving the show there removes them.

**What was heard is kept.** A line that was changed carries the original in
`heard`. Clip accuracy and the misheard-name checks read it, so they go on
measuring the speech model and don't improve when a fix-up is added. The
"heard often" name counts read the corrected line, so a wrong form that is
already put right isn't suggested as a name.

**Settings › Speech › Fix-ups.** Each has a switch and **Remove**; the texts
aren't edited in place. **Add** is off when a side is blank or too long, both
sides are exactly the same, the find is taken or the list is full, and a
caption says why unless it is plain to see. A pair that changes only capitals
or punctuation is allowed. Changes work during capture from the next line and
restart nothing. A fix-up that is on is marked when a rule or highlight that is
on listens for the wrong form: the phrase has it in it, or matches `find` and
not `replacement`. Not marked: a change to capitals only, which every rule
ignores; for rules that aren't regular expressions, a change to how words are
split only; and a pattern that can't be checked in time. The same warning shows
while typing a new one, after a short pause.

These checks, here and in the Review, search with the same 50 ms limit as
rules but on their own (`KeywordMatcher.PatternCheck`): running out of time
never switches a live rule off.

## 7. Automation

`AutomationEngine.evaluate(segment:channelName:)` runs on each **final** segment,
after fix-ups (§6):

1. For each enabled rule whose `channelIDs` is empty or contains the segment's
   channel, test phrases with `matchMode`.
2. Skip if fired within `cooldown` seconds (*"Cooldown suppresses repeat
   fires… a rule with no cooldown will fire a cue several times for one
   spoken standby."*).
3. `perform` each action with a `TemplateContext` and append an
   `ActivityEntry` (`fired` / `error` / `info`) to the Activity log.
4. Matched rule-lines are pushed to MOS if enabled (§10.3).

Highlights (`highlights(in:channelID:)`) only tint matching text.

**Templates** — `TemplateContext.expand` replaces `{text}`, `{channel}`,
`{keyword}`, `{time}`, `{offset}` [str/small-strings], `{rule}` (the rule's name; new in the rebuild) and `{voice}` (new in the rebuild; reserved and always empty for now: rules fire on the recognised line before voice analysis, so no letter is known yet. Expanded and escaped like the others). Defaults: webhook body
`{"channel":"{channel}","text":"{text}"}`, notification body `Heard on {channel}`. A notification added in the rebuild has the title `{rule}`, so it follows a renamed rule (it used to copy the rule's name when added, so a renamed rule kept alerting as "New Rule"); a title that expands to nothing shows the rule's name.

**Built-in integration: Vor** (`IntegrationDescriptor`, getvor.app). Adds an
OSC destination (default host `127.0.0.1`) and starter rules
*Vor — Standby* (`/wilco/{channel}/standby`, phrases "standby", "stand by")
and *Vor — Go* (`/wilco/{channel}/go`), each with argument `{text}`.
Toggling it off removes the rules and destination. [str 18086, 27490–27497]

## 8. Run-of-show markers & post-show report

`MarkerDetector` classifies final lines into `ShowReport.MarkerCategory`
{ `phase`, `houseLights`, `song`, `cue`, `department`, `talkback` } using the show's
`MarkerSettings` (`ShowDocument.markers`). `nil`, the default, means the
built-in `MarkerSettings.standard`, so an unedited show's file has no
`markers` key. The lists are edited per show in **Settings › Markers**;
**Restore Defaults** sets `markers` back to `nil`. **Presets** (same tab) saves the
show's markers as a named preset or loads one. Loading replaces the show's
markers with a copy, and confirms first if the show has its own edited
markers. Saving under an existing name (ignoring case) replaces that preset
after confirming. Under a **Built-in** heading the menu also offers
read-only **Concert**, **Corporate** and **Theatre** presets
(`MarkerPreset.builtIn`, fixed IDs, defined in code, never written to the
presets folder or shown in Manage Presets). Each is `.standard` with labels
added or removed and extra departments; Concert adds the talkback labels
*Monitor request, Soundcheck, Run it again, Problem*; Corporate turns song
start off. See `docs/superpowers/specs/2026-11-22-built-in-marker-presets-design.md`.

- **Labels** (`MarkerLabel`: category, name, on/off, phrases) for phases,
  house lights, songs, cue calls and talkback. **Talkback** (purple) is for
  band talkback mics: monitor requests, soundcheck, "from the top". It has no
  labels in `.standard`, so it only fills when a show adds some (e.g. by
  loading the Concert preset). Report chips only appear for categories with
  markers, so older reports are unchanged. Phrases match as whole words, any case,
  like automation rules. Within a category, labels are tried in list order and
  the first match wins (at most one marker per category per line). Built-in
  phase labels: *Doors, Walk-in, Top of show, Downbeat, Blackout, Curtain,
  Intermission, Encore, Show clear, Load out*; house lights *out / at half /
  up / discussed*; *Playback*; *Standby, Hold*.
- **Departments**: a list of names, each matched as "X go" or "go X"
  (consecutive words, punctuation ignored), with or without a cue
  number ("LX 47 go", "go sound 12"), plus "cue N go" / "go cue N", which
  needs no list entry. The call said first in the line wins, then the longest name.
  The label is the name as listed: "LX go", "Go pyro". One on/off switch
  covers all department gos, cue gos included. The report highlights the call
  across punctuation ("Content, go"), as `PhraseLocator` skips punctuation
  between words.
- **Built-in patterns**, each with an on/off switch only: countdown
  (`\d{1,3} minutes? to…`, a phase, tried after the phase labels) and song
  start (*"top of the next song"*, *"playback rolling"*…, tried before the song
  labels).

A label from a newer file with an unknown category is dropped on decode.
A report uses the markers of the show the session was recorded with
(`SessionShow`), so editing later doesn't change past reports. The original
lists: `reference/strings.txt` 18055–18080 and 27440–27490.

`ShowReportWindow` opens any past session (`ReportModel`, sessions =
`Transcripts/*.jsonl`) with tabs **Channels / Chat log / Run of show / Review** (in that order;
the window and the HTML export open on Channels; the export has the first three),
search (`ShowReportSearch`) with channel and category filters, timeline bars
(`ShowReport.Bucket`), per-channel message/word stats, and **export to a
self-contained HTML page** (template with light/dark CSS, `<nav class="tabs">`)
and SRT/VTT subtitles. The session list is grouped by day; each row has the show
name (`SessionHistory.showNames`: the copy beside the session, else the best
match, else "Unknown show") above the start time and file size.

**Voice letters in exports.** A line recorded with a voice letter (`voice` in
the `.jsonl`; channels with voice changes on) shows it in the HTML chat log
as `<span class="voice">B</span>` after the channel name (the letter is
HTML-escaped like any text, and is not part of the searched line text). In SRT and VTT the
cue text is `Channel: B: text`. Lines with no letter, whether the voice was
unknown or the line was never analysed, render exactly as before: the app's
"·" for an unknown voice is not used in reports or subtitles. The voice CSS
is added to the page only when some line has a letter, so reports of older
sessions are byte-identical to before.

**Review tab** (new in the rebuild; `ShowReview` in `Report/Review/`). A
fourth report tab lists what went wrong in the session, worked out from
its `.jsonl` lines and show copy alone, so it works on older sessions too.
A line's delay is `timestamp − (session start + sessionOffset)`, the
session start being the minimum of `timestamp − sessionOffset`. Checks
(`ReviewThresholds`; all but show setup need ≥50 lines):

| Check | Fires when | Fix |
|---|---|---|
| Show setup (problem) | a notify title is empty or "New Rule" | title `{rule}` |
| Unclear (warning) | ≥30 lines, median confidence < 0.8 and ≥0.08 below the session median | — |
| Common phrase (warning) | a highlight or rule phrase with ≥20 hits and ≥10 an hour | remove it (highlights) |
| Busy (info) | ≥300 lines, ≥25% of the session, ≥4 other channels with ≥30 lines | keep highlights with ≥10 hits off it; mute |
| Cut long talk (info) | ≥10 lines that settled ≥19 s after starting | — |
| Falling behind (info) | delay p90 of the last third ≥5 s above the first (≥50 lines each) | — |
| Quiet (info, one finding) | session ≥2 h at ≥200 lines/hour; unmuted channels under 4 lines/hour | — |
| Vocabulary (info) | see below | add the ticked words |
| Fix-ups (info, one finding each) | see below; also under 50 lines, if the session has clips | add the fix-up, or turn it back on |
| Accuracy on the hardest lines (info, one finding) | per channel with at least 10 clips that have an answer (see "Session clips folder"): the share of words the live text got wrong against the answers, with last show's figure when an earlier session of the show has one. Skipped for sessions with no `labels.json` | — |

The accuracy figure is word error rate over the kept clips only, which lean
towards unclear lines, so it reads as "on its hardest lines", not overall
accuracy. Both sides go through `TranscriptNormalizer`. Per-channel figures
and clip counts are stored in each `SessionSummary` for the comparison.
The trend table also has a **Hard-line errors** column: the word error rate
pooled over every clip with an answer in that session, all channels together.
No minimum applies to it (unlike the finding's 10 clips per channel). It reads
"—" when the session has no scored clips.

Vocabulary suggestions count capitalised words and pairs that don't start
a sentence (not fillers, stop words, "I" or exclamations) across this
session and earlier sessions of the same show (same show name). A channel
name of 5+ letters heard as a phrase within edit distance ≤ a third of its
length, ≥3 times and more often than right, comes first, ticked ("Tea
Time" heard as "T Time"); then names seen ≥3 times; at most 8.

Names that kept clips show were wrong come before both, also ticked
(`MisheardNames`). Each clip with an answer (see "Session clips folder") is
lined up word by word with its live text, after `TranscriptNormalizer`, so
"ten"/"10", "stand by"/"standby" and "queue"/"cue" aren't mistakes. A name is
a capitalised word or pair in the answer, or a channel or group name of 5+
letters in any case. A capital at the start of a sentence counts only if the
word is also capitalised mid-sentence in some answer of the show. Cue words
and numbers aren't names. A name is offered when the live text got it wrong
on ≥2 clips across this session and earlier ones of the show, whatever it was
heard as, and the vocabulary, rules and highlights don't have it. What it was
heard as is not offered as a name too. Clips with no live line, and answers
too long to be a clip (over 200 words), are skipped. These names are offered
even in sessions under 50 lines, if the session has clips. **Show lines**
opens this session's lines.

**Fix-up offers** (`FixUpSuggestions`) are for names the vocabulary alone
doesn't put right. One is offered when:

- the same wrong form was heard for the name on ≥3 clips, across this session
  and earlier ones of the show, and the fix-up would have corrected them;
- on each of those clips the channel's vocabulary (show vocabulary plus the
  rule and highlight phrases it listens for) had the name. Only sessions
  with their own saved show count, since a guessed show may have changed since;
- the name is still in a channel's vocabulary now.

It is never offered when the wrong form:

- is in any clip's answer, so was really said;
- was also heard for another name;
- has a cue word ("go", "standby") or a number anywhere in it;
- is made only of everyday words and single letters;
- is over 40 characters, or has any but letters, digits, spaces and `' ’ - . & /`;
- is in the show vocabulary or in a channel or group name;
- is what a rule or highlight that is on listens for, or when a line of this
  session would stop matching one;
- can't be checked against a regular expression, because the search ran out of
  time or the live show has switched that pattern off;
- already has a fix-up that is on or writes something else, or the list is full.

The offer is judged by the show saved with the session, and the open show may
have changed since. So the button also checks the open show, away from the main
thread and again whenever its rules, highlights, vocabulary, names or fix-ups
change (`ShowDocument.checkAdding`). It is disabled until that is known, and
its tooltip gives the reason when, in the open show:

- a rule or highlight that is on has a phrase the fix-up would silence, or a
  regular expression that can't be checked;
- no channel's vocabulary has the name;
- the vocabulary, or a channel or group name, has the wrong form;
- the find has a fix-up that writes something else, or the list is full.

It can still be added by hand in Settings, which warns about silenced phrases.
A pair the show has and that is on shows Done.

At most 5 are offered, most clips first. The card says how many of this
session's lines it would have changed, with up to two before and after. Nothing
is added without a click. The wrong form isn't then suggested as a word for the
vocabulary.

Known limits: looking for silenced rules is best effort. A regular expression
that needs words around the wrong form can't be spotted, nor can a rule whose
surrounding words don't come up in that session. The open show is checked
without the session's lines, so a rule added since that needs words around the
wrong form ("standby T") isn't caught either. While the wrong form is itself
in the vocabulary, nothing is offered; remove it there first. The session's show
copy is saved again when capture stops, so a name added during the show can
count clips from before it was added as wrong despite the vocabulary.

**Check Clips** (`ClipsToCheck`, `ClipCheck`) asks a person about clips the
models couldn't settle. Its card comes after the findings, only when there are
clips to ask about. It isn't a finding, can't be dismissed, and has no badge or
prompt. It gives the number of clips and the minutes they take: their length
plus 10 s each, rounded up.

*Choosing.* Nothing is offered until the session's labels are `finished`. A clip
is offered when it is `disputed`, has no answer in `answers.json`, and at least
one model's text has a name in it. A name is:

- a capitalised word or pair that doesn't start a sentence, by the rules for
  vocabulary suggestions above;
- a capitalised word or pair anywhere that is known as a name from mid-sentence
  capitals in other answers, in this session or earlier ones of the show;
- a channel or group name of 5+ letters, or a word in the show vocabulary, in
  any case. The phrases of rules and highlights don't count, since those are
  often ordinary words.

Cue words and numbers aren't names, nor is a term with fewer than 2 letters or
digits. Names learned only from this session's Check Clips answers don't count,
so answering never brings in more clips.

At most 15 a session. The clips whose name is on the most of these clips come
first, then the earliest. Answered clips keep their place in the 15, so
answering doesn't let others in. At most 1,000 disputed clips and 8 models a
clip are read. A model's text that is over 500 characters or 200 words is left
out, since it couldn't be saved.

*What is shown.* The channel, the time as in the chat log, and what each model
heard: Parakeet Ultra, Apple Long-form, then Whisper large-v3. Texts that are
the same after `TranscriptNormalizer` show once, as the first of them with a
name in it, else the first. What Wilco wrote on the night isn't shown, because
it would lean the answer towards the engine being scored. The field starts
empty; picking a text fills it, and it can be edited.

*Answering.* **Save** and **Not Speech** move on once the answer is on disk.
**Skip** saves nothing. **Back** returns to the clip before with its answer, to
be replaced; an answer can't be withdrawn. One answered Not Speech shows
"Answered: Not Speech". After the last clip the sheet says "All done." It keeps
the list it opened with, and closes when another session is chosen or the window
closes. The Review counts each answer as it is saved, and the history is read
again once the sheet closes. Nothing in the show changes.

*Keys.* Space plays or stops unless the field, a button or the list of texts has
the focus; ⌘P does at any time; Return saves; Escape is **Done**, except that
while the field has the focus and holds typing that isn't saved, the first
Escape only leaves the field. A model's text picked and not edited doesn't count
as typing. The sheet opens with the focus outside the field.

*Playing.* Only on a click or key press, through `ClipPlayer`. The file must be
a whole mono 16-bit WAV at 16 kHz, no bigger than 2 MB; the player is given a
new copy of its samples. Never during capture, since the Mac's output may feed
comms: the card's button and **Play** are off, and starting capture stops the
sound at once, or a clip still being read. A sheet that is open stays open, and
answers can still be saved. Moving to another clip or closing also stops it.

*Failures.* "This clip can't be played." shows beside **Play**. "Couldn't save:"
and the reason shows above the buttons, and the sheet stays on that clip. The
reasons are that the clips were deleted, that earlier answers can't be read,
that a newer Wilco saved them, or the system's own. Unsaved typing gets the focus
back, so the next Escape can't lose it. **Done** is off while saving. If the window closes or the
session changes during a save that then fails, the main window's alert says
"Check Clips couldn't save your last answer:" and why.

Known limits: a channel name that is an ordinary word can fill the list. A
channel name with a number or a lone dash in it isn't matched in lowercase.
Quitting during a save loses its error message. The capture check covers one copy
of Wilco only, so a second copy could play clips while the first captures.

A fix (`ShowFix`) names the channels, highlights or rules it changes and
applies to the open show only when it has all of them; otherwise its
button is disabled. A fix already true shows Done. Fixes are disabled while capturing: changing
the show then restarts the transcriber of every channel whose settings
change (mute stops it; vocabulary, highlight and rule phrases feed each
channel's vocabulary), cutting the line in progress. Keeping a highlight off
its only channel turns the highlight off, since an empty list means every
channel. When a session has no show copy and no saved show shares its channels,
the open show only stands in: the show setup and quiet checks are
skipped, its show name is "Unknown show", and fixes stay disabled unless
the open show has one of the session's channels. Dismissals are kept in
`UserDefaults` (`review.dismissed`) under
the show name and finding ID (vocabulary also by its words). Under the
cards, a table puts this session beside up to four earlier sessions of the
same show: lines, filler share, unclear share, delay p90.

## 9. User interface

Single main window (`MainWindowView`) — `NavigationSplitView`:

- **Sidebar** (`SidebarView`, `SidebarItem`: `combined | matrix | activity | channel(UUID)`,
  persisted in `sidebar.selection`): channel list with tint, symbol, state
  glyph, live meter, mute; groups; drag to reorder; *"Add a comms channel"*.
  **New in the rebuild:** View menu items Combined ⌘1, Matrix ⌘2 and Activity
  ⌘3 select those views and bring the main window forward.
- **Detail**: `CombinedTranscriptView` (all channels interleaved),
  `ChannelMatrixView` (one resizable/collapsible column per channel; widths,
  font sizes and collapsed state persisted in `matrix.*` defaults),
  `ChannelTranscriptView`, `ActivityLogView`.
- **Inspector** (`inspector.visible`): `ChannelInspector` (name, tint, symbol,
  hardware channel, group, engine, locale, latency profile, model status,
  mute, meter, *Clear This Channel's Transcript*,
  *Delete Channel*) or `SessionInspector`.
- **Status bar** (`CaptureStatusBar`): capture state, device, rate, reconnects,
  dropped frames; Start/Stop capture.
- **Look & feel** defaults: `transcript.fontSize`, `.followLive`,
  `.showTimecode`, `.newestFirst`. Animation is one fixed eased style (no
  setting) and switches off when Reduce Motion is on.

**Settings** (`SettingsPage`, persisted `UserDefaults` `settings.selectedPage`;
missing or unknown → Audio). One window with a sidebar and a search field
(`SettingsIndex`, a fixed list of setting names; never show text).
*This Show*, in setup order: Audio (show device, capture health), Speech
(global vocabulary, fix-ups, new-channel engine and language, Whisper model choice,
voice-change tuning), Destinations (OSC), Rules & Highlights (editors,
test button), Markers. Every page has an icon; there are no step numbers
or set-up ticks. *This Mac*: General, Appearance, Sharing (the browser
viewer, §10.4), Speech Models
(every download: the show's channel models, and the learning voters
including Apple long-form en-US), Learning (keep-clips switch, voter count,
Delete All Clips; see "Session clips folder"). Not built yet, and
would join This Show: Integrations (Vor), MOS, MCP.

**Guides** (new in the rebuild). User guides are written in `docs/<name>.md`
and shipped in the app as `Wilco/Guides/<name>.html`, made by `GuidePage`
(a small Markdown subset; all text escaped; links only to `#anchors` and
`https://` or another guide, `OSC.md#rules` becoming `OSC.html#rules`; a
content security policy that loads and runs nothing). A `#` heading after the
title starts a part, which groups the contents list.
`GuidePageTests` rewrites a page that has fallen behind its guide and fails
once, so the two are committed together. A guide opens in the default
browser, never in a Wilco window, from **Help** in the menu bar and from a
? button at the top right of every Settings page. There are three (`Guide`):
*Wilco User Guide* (`docs/UserGuide.md`), *Show-Day Quick Answers*
(`docs/QuickAnswers.md`) and *Using OSC with Wilco* (`docs/OSC.md`). ? opens
the OSC guide on Destinations and Rules & Highlights, the user guide elsewhere,
always at the top: browsers drop a `#section` when an app opens a file.
`GuideCoverageTests` fails when a `SettingsIndex` entry is missing from its
page's section of the user guide, or a quick answer is too long.
License (→ remove). See
`docs/superpowers/specs/2026-11-25-settings-redesign-design.md`.

**Settings › General** (new in the rebuild; all `UserDefaults` on this Mac,
none in a show, `GeneralPreferences`):

- *Capture*: while capturing, the Mac is always kept from idle sleep and
  App Nap (`ProcessInfo.beginActivity`, `.userInitiated` +
  `.idleSystemSleepDisabled`, held from Start to Stop). **Keep the display
  awake while capturing** (`capture.keepsDisplayAwake`, default false) adds
  the display; changing it during a capture takes effect at once.
- *Opening*: **Open Wilco at login** is `SMAppService.mainApp`; the system
  holds it, Wilco only reads it back (and offers Login Items when macOS
  wants approval). **Start capture when Wilco opens**
  (`launch.startsCapture`, default false) presses Start once at launch and
  notes it in the Activity log.
- *Quitting*: **Ask before quitting while capturing**
  (`quit.asksWhileCapturing`, default true): *"Capture is running. Quit
  Wilco?"*, Quit / Cancel, Cancel the default. Asked before the save
  question. Plus the save-on-quit switch (§3).
- *Transcripts*: **Keep sessions** Forever (default) / 30 Days / 90 Days /
  1 Year (`transcripts.keepFor`, `SessionRetention`). At launch, before
  labelling or capture, sessions that started longer ago move to the Trash.
  A session is every name in `Transcripts/` that is exactly
  `Session yyyy-MM-dd HHmm-ss` (read as UTC; re-formatted and compared, so
  near-misses don't count) plus `.jsonl`, `.wilco`, `.diagnostics` or
  `.clips`; the paths are rebuilt from that name, and nothing else in the
  folder is touched. Results go to the Activity log. The folder's session
  count and size, and Show in Finder.
- *Review*: **Dismissed suggestions** count and **Show All Again**, which
  clears `review.dismissed`; an open Review window reloads.

All user-facing copy is in `reference/strings.txt`; reuse it where it reads well.

## 10. Network protocols

### 10.1 OSC out (`OSCSender`, actor)
One `NWConnection` per enabled destination. `OSCMessage.encoded()` is
standard **OSC 1.0**: padded address string, `,` + type tags `i` (Int32),
`f` (Float32), `s` (string), `T`/`F` (bool, no payload); numbers big-endian;
strings NUL-terminated and padded to 4 bytes. [dis 0x100113df0]

`OSCSender.frame(_:for:)` [dis 0x100118e5c]:
- `udp` — raw packet.
- `tcpLengthPrefixed` — 4-byte **big-endian** length, then packet (OSC 1.0 stream).
- `tcpSLIP` — **double-END SLIP** (OSC 1.1): `C0`, packet with `C0→DB DC` and
  `DB→DB DD`, `C0`.

Send failures are counted in `droppedMessages` and surfaced as `lastError`.

### 10.2 MIDI out (`MIDISender`)
CoreMIDI client and output port both named "Wilco" ("Wilco Out"); sends to a
destination by CoreMIDI unique ID (`Int32`). Note On (`0x9n`), Note Off
(`0x8n`), CC, Program Change. **MSC GO** via SysEx
(`mscGoPayload` [dis 0x1000ed9f8]):

```
F0 7F <deviceID & 0x7F> 02 01 01 <cue number, ASCII> 00 <cue list, ASCII> F7
        sub-ID MSC ─┘  │  └ command 01 = GO
                       └ command format 01 = Lighting (General)
```

### 10.3 MOS (`MOSDevice`)
TCP client to the NCS at `mosHost:mosPort` (default 10540, the MOS "lower" port).
Messages are `<mos><mosID>…</mosID><ncsID>…</ncsID><messageID>n</messageID>…</mos>`;
on connect sends `<reqMachInfo/>`; periodic `<heartbeat><time>yyyy-MM-dd'T'HH:mm:ss.SSS</time></heartbeat>`;
`push(slug:abstract:)` sends a `<mosObj>` with `objID`, `objSlug`,
`mosAbstract`, `objType DATA`, `objTB 0`, `objDur 0`, `status NEW`. Only
rule-matched lines are pushed.

⚠️ The reference app encodes MOS text as **UTF-8** [dis: `String.data(using: .utf8)`]. The
MOS protocol specifies **UCS-2 / UTF-16 big-endian**, so strict NCS systems
may reject it. Likely a latent bug; make the encoding selectable in the rebuild.

### 10.4 Peer sharing (`PeerNetwork`) and the browser viewer

The reference app's protocol, kept as evidence. Wilco does not rebuild it.

- Bonjour **`_wilco._tcp`**, `NWListener` on any port with
  `Service(name: peerName, type: "_wilco._tcp", domain: nil, txtRecord: nil)` —
  **no TXT record**. [dis 0x10011c610]
- `instanceID = UUID().uuidString` per launch; `NWBrowser` discovers peers,
  one outbound `NWConnection` per discovered service; inbound connections are
  accepted by the listener and read.
- **Wire format: newline-delimited JSON.** `PeerCodec.encode` = `JSONEncoder`
  (`dateEncodingStrategy = .iso8601`) + one `0x0A`; `PeerCodec.drain` splits
  a per-connection buffer on newlines and decodes each `PeerLine`.
  [dis 0x10012cd40, 0x10012d25c]
- `PeerLine { peerID, peerName, channelID, channelName, tint, text,
  sessionOffset, timestamp, confidence? }`.
- Remote channels appear for reference only and **never fire local
  automation**. Text only, never audio.

**Wilco replaces it with a browser viewer.** Any browser on the chosen
network can read the live transcript. Nothing is installed, and there is no
Bonjour advertising or browsing. Design:
`docs/superpowers/specs/2026-11-29-web-viewer-design.md`.

- **Switch and address.** Settings > Sharing, under This Mac. Off at every
  launch; a show file can't switch it on (`networkEnabled` and `peerName`
  stay in old files, are forced off on import and are otherwise unused). The
  operator picks one network interface; the server listens on it only and
  accepts peers in that interface's IPv4 subnet or IPv6 link-local range.
  Port 8443 by default (1024-65535). The address is
  `https://<LocalHostName>.local:<port>`, with the IPv4 address shown as
  well. The QR code holds the address, never the pairing code.
- **TLS.** A self-signed P-256 certificate made on first switch-on, valid 825
  days (Apple's limit), covering `<LocalHostName>.local` only. The key is
  non-extractable and lives in the login keychain; the identity is found by
  public-key hash. TLS 1.2 minimum. The fingerprint is shown in Settings.
  The first visit shows the browser's certificate warning once.
- **Pairing.** *Pair a Viewer...* opens a window of 5 minutes with an
  8-character code, Crockford base32 (0-9 and A-Z without I, L, O, U), shown
  as `K7RM-2QXD`. It is typed case-insensitively; `-` and spaces are ignored,
  O reads as 0 and I or L as 1. A right code puts a request on the show Mac
  with the typed name and the sender's IP address; the operator must click
  **Allow** (no keyboard shortcut) or **Deny**. Allow issues a 32-byte
  token, stored only as a SHA-256 hash, and sets cookie
  `wilco_viewer=<token>; Secure; HttpOnly; SameSite=Strict; Path=/;
  Max-Age=31536000`. Wrong codes never close the window.
- **Routes.** Anything else is 404, other methods 405.

  | Route | Auth | Returns |
  |---|---|---|
  | `GET /` | none | The page, the same bytes paired or not |
  | `GET /me` | cookie | `204` if paired, else `401` |
  | `POST /pair` | none | `{"code","name"}` (at most 512 bytes), held until Allow or Deny (120 s at most): `204` + cookie, `403` or `429` |
  | `GET /stream` | cookie | `text/event-stream`, one `id:` per line; `event: removed` when the operator removes the viewer |
  | `POST /unpair` | cookie | `204`; forgets this browser |

- **Stream.** One SSE `data:` line per `ViewerLine`, encoded with
  `JSONEncoder`: `{ id (UUID), channelID, channel, tint, text, time (ISO
  8601 with offset), voice? }`. Never sent: audio, confidence, rules, highlights,
  device or file names, the show name. A reconnecting browser sends
  `Last-Event-ID` and gets up to 50 lines or 5 minutes of backlog, capped at
  128 KB (newest lines kept). The page keeps at most 1,000 lines and sets
  text with `textContent` only.
- **Channel list.** The first event on every stream, before any backlog, is
  `event: channels` with `{"channels":[{"id","name","tint"}]}`: the show's
  channels in show order, at most 256, names cut to 64 characters. It is sent
  again, to open streams only, when the list changes (a rename, colour,
  order, add or remove, or another show opened). It goes only to paired
  viewers, on the same cookie-checked `/stream`; there is no new route. Lines
  carry `channelID` so the page can match them to the list.
- **Page.** A row of channel pills at all widths (colour from the tint
  table, each a `<button>` with `aria-pressed`) with All and None; hidden
  channel ids are kept in `localStorage` key `wilco.channels`. From 900 px
  wide a List | Matrix switch appears (`wilco.view`). Matrix has one column
  per channel, at least 180 px wide, scrolling sideways when wider than the
  screen, with a "+N more →" button when columns sit off to the right.
  Each column scrolls and follows on its own, with a ↓ button when the
  reader has scrolled up. Lines from a channel no longer listed go in an
  "Other" column, and "All channels are hidden" shows when every pill is
  off. A changed channel list updates the pills and columns in place and
  keeps the reader's scroll position. All text is set with `textContent`.
- **Limits.** Headers 8 KB, body 512 bytes, `Content-Length` required, no
  chunked bodies, a complete request within 10 s, one request per connection,
  32 connections and 20 streams, 256 KB outgoing per stream, at most 3
  waiting pair requests, 50 paired viewers, names 64 characters. Wrong codes
  are throttled at 10 per second per sender (§12.1).
- Viewers are stored in `Viewers.json` (hashes only), decoded through
  `WilcoJSON` and repaired in `FileRepair`. Removing a viewer closes its
  stream at once and its token stops working.
- **Network drops.** If the chosen interface disappears, changes address or
  the listener can't use it (`.waiting`, except "port in use"), sharing
  stops. It never restarts by itself: a subnet can't tell the venue network
  from a guest network on the same addresses, and the Wi-Fi name needs
  Location permission. A "Sharing stopped — click to resume" item stays in
  the status bar (it opens Settings › Sharing) until sharing is switched on
  again or the notice is dismissed. Settings › Sharing shows "Sharing
  stopped: <network> was lost." and, while that same interface (BSD name) is
  available, a "Resume Sharing on <network> (<address>)" button that switches
  on with the stored network and port and the same certificate; otherwise
  "Waiting for <network> to come back." No other interface is offered there.
  Paired viewers stay in the file and browsers reconnect by themselves.
- **Quit.** Running and stopping servers are stopped and waited for (2 s in
  all at most). Then, under the one lock every viewers-file write takes, the
  file is closed to later saves and any Remove still waiting is written, so
  a server that stops late can't save over it.
- Viewer lines **never fire local automation**. Text only, never audio.

### 10.5 MCP server (`MCPServer`)
Plain HTTP/1.1 on `NWListener` bound to **127.0.0.1:`mcpPort`** (default 8787),
MCP Streamable-HTTP style JSON-RPC 2.0 over `POST` (other methods → `405`).
Responses: `Content-Type: application/json`, `Connection: close`,
`Access-Control-Allow-Origin: *`. Handles `initialize`, `ping`,
`tools/list`, `tools/call`, `resources/list` and `prompts/list` (empty), and
notifications (→ `202 Accepted`). Errors: parse error, invalid request,
`Method not found: …`, `Missing tool name.`, `No channel named …`.

| Tool | Returns |
|---|---|
| `wilco_status` | `MCPStatus { capturing, device?, sampleRate?, reconnects, droppedFrames, channelCount, showName }` |
| `wilco_channels` | `[MCPChannel { id, name, patched, muted, transcribing, engine, language }]` |
| `wilco_transcript` | `[MCPLine { channel, sessionOffsetSeconds, time, text, confidence? }]`, oldest first; args `channel` (string, optional filter) and `limit` (integer, default 50, max 500) |

## 11. Known bugs in the reference app

### 11.1 Crash when deleting a channel (2026-11-07 22:25:48)
- Crash report: `EXC_BREAKPOINT / SIGTRAP` on the main thread in
  `ChannelInspector.body.getter + 664` (`main binary +0xc0410`) while an `NSAlert`
  sheet was closing. [file: `reference/crash-2026-11-07-222548.ips`]
- `ChannelInspector` stores **`let index: Int`** into `document.channels` [meta].
- At `0x1000c0300…0x1000c030c` the body checks `index >= 0` and
  `index < channels.count`; the failing branch jumps to `brk #1` at
  **`0x1000c0410` — the exact faulting address**. [dis]
- Sequence: *Delete Channel* confirmation removes the channel; SwiftUI
  re-renders the still-mounted inspector with the stale index → array index
  out of range → trap.
- **Rebuild rule:** inspectors and rows identify channels by `UUID`, resolve
  with `firstIndex(where:)`/a binding lookup, and render *Nothing Selected*
  when the ID no longer exists. Clear the selection before deleting.

## 12. Rebuild decisions (not observed — ours to make)

- Bundle ID `io.github.ic3burg.wilco`; data in
  `~/Library/Application Support/Wilco/`.
- Keep `formatVersion` 1 compatibility for `.wilco` files and `.jsonl` transcripts.
- Sparkle with a real appcast + EdDSA key; no TurboActivate.
- **Updates.** Wilco asks on the second open, then checks daily if allowed;
  **Settings › General › Updates** changes it. Nothing is checked or shown
  while capturing or for 10 minutes after Stop (a check by hand only needs
  capture off), and a check refused for that reason runs once it is quiet.
  Install and Relaunch during capture installs at quit instead. Never asks on
  a Mac that starts capture when Wilco opens. Debug builds never update. The
  feed and the download must both be signed; `.pkg` updates are refused.
  Rules: `UpdateRules`, and `ShowSafeUserDriver` for Sparkle's windows. Design:
  `docs/superpowers/specs/2026-12-24-automatic-updates-design.md`.
- Ship a universal (arm64 + x86_64) build only if needed; the reference app was arm64-only.
- Ship updates as a signed `.zip` or `.dmg`, not a `.pkg` installer. Sparkle
  does not check `.pkg` updates for downgrades (GHSA-gcjm-h3jh-p2vc, fixed in
  Sparkle 2.11, which Wilco now uses).
- **Install by dragging.** From 0.4.2 the download is a signed, notarized,
  stapled `.dmg` holding `Wilco.app` and a shortcut to `/Applications`
  (`scripts/make-dmg.sh`). Its window has a background picture with an arrow
  from one to the other (`scripts/dmg/`). Wilco needs nothing outside its bundle (no driver,
  helper or root step; the login item is `SMAppService`), so there is no
  installer.
- **Install-location notice.** At launch, `InstallLocation` classifies the
  bundle path: under `/Applications` or `~/Applications` is installed; a
  path with an `AppTranslocation` component is a translocated download; a
  read-only volume under `/Volumes` is the disk image; anything else
  (external drive, build folder) is left alone. For the disk image and
  translocation, a sheet on the main window explains how to move Wilco,
  with **Quit and Show Applications**, **Keep Using** and **Don't show this
  again** (`InstallLocationNotice.dontShow` in user defaults). Wilco never
  copies or moves itself: that would mean writing into `/Applications` and
  clearing the download's quarantine, which stays the user's decision in
  Finder. Capture never starts at launch, so the sheet can't interrupt a
  show.

### 12.1 Security for the network features

The reference app's MCP server and peer sharing (§10.4, §10.5) trust anyone
who can reach them. Wilco does not copy that. Its peer sharing is replaced
by the browser viewer:

- **MCP server.** Bind to `127.0.0.1` only. Send **no**
  `Access-Control-Allow-Origin` header: with `*`, any web page open on the
  show Mac could read live comms. Reject requests whose `Host` isn't
  `127.0.0.1:<port>` or `localhost:<port>` (DNS rebinding) and any request
  carrying a browser `Origin`. Require a bearer token generated per install
  and shown in Settings. Off by default.
- **Browser viewer.** Off by default and at every launch. Bound to one
  interface the operator picks; peers outside its subnet are closed before
  any request is read (the listener is bound to the chosen interface). TLS
  only. A browser pairs with an 8-character code and then needs the
  operator's click on Allow before it gets a token; no text flows
  before that. No CORS header. Wrong codes are throttled per sender, never
  globally (a global cap would let anyone on the network block pairing):
  10 per second each; IPv4 by address (IPv4-mapped IPv6 unmapped), global
  unicast IPv6 by /64, link-local, ULA and loopback by full address. A full
  table of 256 active senders fails closed for new senders. Settings warns
  "Many wrong codes from N addresses" at 50 or more in a window. Wrong codes
  never close pairing.
- **Bounded input.** Limits on header, body, time to complete a request,
  connections, streams, waiting requests and backlog (§10.4). Drop a
  connection that breaks them. Viewer names are untrusted: capped and
  cleaned before they reach the screen.
- Viewer traffic still **never fires local automation** (§10.4).

### 12.2 Show files from other people

A `.wilco` file can come from anyone, and its rules run on every line heard.

- **Import turns off rules that send elsewhere.** An imported configuration
  keeps its rules, but any rule with a webhook (to any host), or OSC to a
  destination outside the local network (not loopback, 10/8, 172.16/12,
  192.168/16, 169.254/16, fe80::/10, fc00::/7, `.local` or a single-label
  name), arrives turned off. A message names the rules and hosts; the person
  turns on the ones they trust in Settings › Rules & Highlights. (`OutboundRules`)
- **Import turns off every fix-up.** They change what rules hear, so someone
  else's could make ordinary speech fire a cue. A message says how many; the
  person turns on the ones they trust in Settings › Speech. (`OutboundRules`)
- **Regular expressions are bounded.** Patterns over 500 characters, or with
  a repeated group that itself repeats (`(a+)+`, `(a*)*`, `(x{2,})+`), never
  match, and the rule editor says so. Only the first 2,000 characters of a
  line are searched. Patterns are compiled once, not per line.
  A search still running after 50 ms is stopped, and that pattern is
  switched off until restart and reported in the Activity log.
- **Import also turns off sharing.** `mcpEnabled`, `networkEnabled` and
  `mosEnabled` are set to off (the viewer ignores `networkEnabled` anyway), and files over 20 MB are refused.
- **Files are repaired as they are read** (`FileRepair`): time offsets,
  minutes, counts and cooldowns are held within limits and repeated IDs
  are dropped, so no file can crash a report, an export or the sidebar.

### 12.3 Sending and exported pages

- Webhooks: `http`/`https` only; `GET`, `POST`, `PUT`, `PATCH` or `DELETE`;
  no cookies, cache or stored credentials; redirects are not followed and
  are reported as errors; the reply's body is not downloaded.
- The HTML report carries a content security policy allowing only its own
  script (by hash) and no loading or sending.
- At launch the app clears the environment variables its speech libraries
  would use to change the download host or attach a token.

`docs/SECURITY-MODEL.md` holds the full set of rules and the checklist for
new features.

### 12.4 Settings › General (checklist, model §5)

1. Reads nothing new: retention looks at file *names* only, never contents.
2. A show can't switch any of it on: every setting is this Mac's
   `UserDefaults`; Start capture when Wilco opens defaults off.
3, 4. Sends nothing and listens for nothing.
5. Auto-start acts on nothing heard; it is the same as pressing Start, so
   rules can fire with nobody at the Mac. That is the point of it, so it is
   off by default and said so in its footer and the Activity log.
6. Shows no text from a show or speech.
7. Can't stall the main thread on bad input: names are parsed with a fixed
   formatter; the folder size is measured off the main thread.
8. Adds `ServiceManagement` (a system framework): no dependency,
   entitlement or Info.plist key.
9. Writes nothing new. It *removes*: only Wilco-named session files in
   `Transcripts/`, to the Trash (so it can be undone), never a path read
   from a file; a symlink is moved, not what it points to
   (`SessionRetentionTests`). The *Deleting files* guardrail lists
   `SessionRetention.swift` for this reason.

## 13. Open questions / not yet verified

- Confirm the `AutomationAction` JSON shape with a saved show that has rules.
- `{time}` / `{offset}` formatting in templates (cosmetic; choose our own).
- Whisper chunking/VAD parameters and Apple analyzer options (tuning; can be
  re-derived empirically).
- Exact SwiftUI layouts (screenshots of the reference app running are the best reference).
