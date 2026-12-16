# Parakeet: drop words invented at the end of the audio

Status: built 2026-12-16 on a branch. The user picked the approach and
checked the clips. Their first try in the app found one gap, since fixed.

## Why

On a real show, short talkback calls came out with extra words: someone
says one word and three or four appear ("And" shown as "And then we'll
be there"; made-up example). The user wants Wilco to make fewer mistakes,
and this one puts words on screen that nobody said, where a rule could
match them.

The cause: at the end of an utterance, Parakeet v3 sometimes finishes the
sentence by itself and stamps the invented words on the last 80 ms step of
the audio. Several words on one instant can't be speech.

## Evidence

- The user listened to 22 low-confidence clips. All 6 where a short call
  grew a sentence show the pile-up; none of the 5 marked correct does.
- Over all 348 clips from that day the rule fires on 10 (3%). The user
  checked the other 4 by ear too: none of those endings was said.
- The finished code over all 1,110 saved clips from 13 sessions changes 11:
  those 10, and one run of repeats that neither checking model supports.
- Clips lean towards unclear lines, so the rate on all lines is lower.

## Approaches

- **A. Drop the pile-up (chosen by the user).** Rule-based, no extra
  processing, applies to every Parakeet channel.
- **B. Add a second of quiet noise after the speech.** Fixed 5 of the 6
  but made correct lines worse, and results changed between runs.
- **C. Hide low-confidence words, with Learning setting the cut-off.**
  Correct lines scored as low as 0.48 and parts of invented words 1.00, so
  no cut-off separates them.

## Design

- After Parakeet returns, look at the words that start at the latest
  timestamp. If there are **two or more**, and that timestamp is within the
  **last 0.25 s** of the audio, remove them and everything after.
- A word starting **one step (0.08 s) before** the pile-up goes with it
  (added after the user's first try in the app, where one slipped through).
- **One** word on the last step stays: a short real word can end there.
- If **every** word is in the pile-up, the line stays as it is. There's no
  evidence for that case yet, and dropping a whole line is the worse
  mistake.
- The text is rebuilt from the kept word pieces, and the line's confidence
  becomes the average of those, so it describes what is shown.
- It runs before the vocabulary step, so boosting can't turn an invented
  word into a name.
- It applies to finished lines and live previews, and to Parakeet Ultra
  when it checks clips for Learning.
- The rule is a small function of word pieces, times and audio length, in
  the package, tested without a model.

## Security checklist

No to 1-4, 8 and 9. 5: rules see the shortened line, which can only have
fewer words than today, so nothing new can be triggered, though an exact
match could now succeed where extra words blocked it. That is the line as
spoken. 6: shown through the same path as today. 7: one pass over the
word pieces.

## Testing

- Unit tests with made-up word pieces: the pile-up is dropped; one word on
  the last step stays; a pile-up away from the end stays; an all-pile-up
  line stays; empty input; confidence recalculated; punctuation tidy.
- By hand: re-run the day's clips through the finished code and compare
  with this table's counts. No show audio or text is committed.

## Not doing

- Names misheard by the model (next piece: names to add, from Learning).
- Apple and Whisper engines: not checked for this fault.
- A setting to turn it off.

## My calls (check these)

The 0.25 s window, two words as the minimum, leaving all-pile-up lines
alone, applying it to previews, and no setting.
