# Finding the bugs nobody wrote a test for

Ordinary tests check what someone thought of. These techniques look for
what nobody thought of. Each one found real bugs in Wilco on 2026-12-06
(see `PROGRESS.md`).

## Sanitizers

    cd Packages/WilcoCore
    swift test --sanitize=thread --skip feedsEveryChannelInRealTimeAndScoresIt
    swift test --sanitize=address --skip feedsEveryChannelInRealTimeAndScoresIt

Thread Sanitizer finds data races that Swift 6's compile-time checks can't
see: atomics, raw pointers, the audio ring. Address Sanitizer finds reads
and writes outside memory. The `Sanitizers` workflow runs both weekly. The
skipped test measures real-time latency, which a sanitizer slows about
tenfold. `everySessionOnThisMacBuildsAReport` has a time budget too and may
miss it locally under a sanitizer.

Run them after touching anything in `WilcoAudio`, `AudioRingBuffer`,
`PeakSlots` or other code that shares state between threads.

## Hostile values, followed downstream

`HostileInputTests` mutates real show and transcript files.
`HostileAudioTests` and `HostileNumberTests` go further: they feed NaN,
±infinity, 0 Hz, `Int.min`/`Int.max` and absurd rates to each audio helper,
and follow a value that survives repair to where it is used (`channel + 1`,
"times an hour", whole decibels).

The usual crash is a `Double` converted to `Int`. Use `Int(safely:)`. Two
traps to remember:

- `min(max(x, low), high)` keeps NaN. Use `repaired(in:)`.
- `a - b` on `UInt64` stamps from two threads traps if the other thread
  wins. Read in order and compare first.

## Stateful random testing

`ShowEditingModelTests` runs hundreds of seeded random edit sequences
(add, delete, rename, group, drag to absurd indexes, save and reopen) and
checks the show's invariants after every step. A failure prints the seed
and the steps. New show edits belong in its `step` function, and new
promises about the show belong in `violations`.

## Clocks

The wall clock can step back or forward mid-show. `ClockJumpTests`
replays steps of half a second to a year. Anything that decides whether a
cue fires uses `ContinuousClock`. Anything that guards access must fail
closed when the clock goes backwards.

## Locale and time zone

    TZ=Australia/Lord_Howe LANG=ar_SA.UTF-8 LC_ALL=ar_SA.UTF-8 swift test

This runs the suite with a half-hour daylight-saving shift and
Arabic-Indic digits. It catches formats and file names that assume one
locale.

## Proving a test works

A new regression test should fail on the old code. Restore the old file
(`git checkout HEAD -- <file>`), run the test, and confirm it fails or
crashes. Then put the fix back.
