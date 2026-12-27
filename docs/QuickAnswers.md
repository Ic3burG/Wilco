# Show-Day Quick Answers

Fast fixes for a running show. Find what you see in the list, then work down
the steps. Nothing here ends capture unless it says so, but changing a device or
input can drop a moment of sound. For everything else, open the
[Wilco User Guide](UserGuide.md).

# Before doors

## Checklist

1. The right configuration is loaded, and the title doesn't say **Edited**
   or **Not Saved**.
2. The show device in the sidebar is the right one.
3. Capture is running, with a green dot in the status bar.
4. Every channel's meter moves when someone speaks on it.
5. Words from every channel appear in **Combined**.
6. Each cue rule listens only to the caller, with a **Cooldown** of 3 s or more.
7. **Test Rule** reaches each console, with the console in a safe state.
8. The Mac is plugged in, and its lid stays open.

# Right now

## No meter moving

1. Look at the status bar. If there is no green dot, press ⌘R to start, or see
   [The device vanished](#the-device-vanished).
2. Click the channel. **Hardware Channel** must be the right input, not **Not
   patched**.
3. Check **Device** there too. Then check that the interface is being sent
   audio.

More: [Add channels and groups](UserGuide.md#add-channels-and-groups)

## No text appearing

1. Is the meter moving? If not, see [No meter moving](#no-meter-moving).
2. In the sidebar, unmute a muted channel. On an orange triangle, hold the
   pointer still to read the problem.
3. If a model is missing, install it in Settings › **Speech Models**. Then mute
   and unmute the channel to restart it.

More: [Main window](UserGuide.md#main-window)

## Text is late

1. Look for a triangle and a rising number in the status bar: sound is being
   lost. Even without one, text can be late.
2. Mute channels you don't need. Right-click each one and choose **Mute
   Transcription**.
3. Close other heavy apps. After the show, try a smaller **Whisper** model.

More: [Settings: Speech](UserGuide.md#settings-speech)

## Wrong words

1. Fix a very low or distorted level at the source. Then check the channel's
   **Language**. Changing it can cut the line being spoken.
2. Between calls, add names to **Vocabulary** in Settings › **Speech**. This
   can cut the line being spoken.
3. Is a fix-up changing the wrong thing? Turn it off in Settings › **Speech**.
   This doesn't interrupt transcription, but rules stop hearing the corrected
   name.

More: [Review](UserGuide.md#review)

## A cue didn't fire

1. Fire it by hand first.
2. Open **Activity**. Not listed? Check the rule's **Enabled**, channels, phrases
   and **Cooldown**. "Skipped" means its destination is off.
3. Sent, or an error? Check the console, then System Settings › Privacy &
   Security › Local Network.

More: [Troubleshooting OSC](OSC.md#troubleshooting)

## A cue fired twice

1. Stop it sending: see [Turn off a rule fast](#turn-off-a-rule-fast).
2. Open Settings › **Rules & Highlights** and raise **Cooldown** to 3 s or more.
3. Look for another rule with the same phrase.

More: [Rules in the OSC guide](OSC.md#rules)

## The device vanished

1. Check its power and cable. Wilco keeps trying to reconnect by itself.
2. Point at **Reconnecting** in the status bar to read why.
3. If it stays gone, choose a spare device at the top of the sidebar, then
   check each **Hardware Channel**.

More: [Settings: Audio](UserGuide.md#settings-audio)

## A viewer can't join

1. No **Sharing** in the status bar? Turn it on in Settings › **Sharing**. If
   it stopped, click it to see why.
2. Check that the device is on the same network. Try the address beside
   **Also**.
3. Click **Pair a Viewer…** for a new code, then click **Allow** on the Mac.

More: [Watch in a browser](UserGuide.md#watch-in-a-browser)

# Handy

## Turn off a rule fast

- **All OSC to one machine:** turn off **Enabled** for it in Settings ›
  **Destinations**. Transcription isn't interrupted.
- **One rule:** turn off **Enabled** in Settings › **Rules & Highlights**. This
  can cut the line being spoken.
- **Everything:** turn off destinations first, then press ⌘. to stop capture.
  A line being spoken can still fire after ⌘. MIDI and webhooks have no
  master switch, so turn off those rules too. Stopping also ends the session.

## Shortcuts

| Keys | Action |
|---|---|
| ⌘R | Start capture |
| ⌘. | Stop capture |
| ⌘1, ⌘2 and ⌘3 | Combined, Matrix and Activity |
| ⌘+ and ⌘- | Larger or smaller text |
| ⌘, | Settings |
| ⇧⌘R | Show Report |
