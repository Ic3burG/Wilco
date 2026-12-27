# Wilco User Guide

Wilco listens to your comms channels, writes down what is said, and can fire
cues when it hears the right words. New to Wilco? Follow **Your first show**.
Looking something up? Press ⌘F and search this page. In the middle of a show?
Open [Show-Day Quick Answers](QuickAnswers.md).

```flow
Comms channel | SM headset
Wilco transcribes | "Lights 12 go"
A rule matches | "go" on channel SM
An action fires | OSC, MIDI, webhook
Report | every call, after the show
```

# Your first show

Allow about half an hour, plus time for downloads. You need a Mac with macOS
26 or later and an audio interface that carries your comms. To practise, the
Mac's own microphone is enough.

## Install Wilco

1. Download the latest `.dmg` from the
   [Releases page](https://github.com/Ic3burG/Wilco/releases) and open it.
   (Releases up to 0.4.1 were `.zip` files: open the zip and drag the Wilco
   inside it instead.)
2. In the window that opens, drag **Wilco** onto the **Applications**
   folder beside it. Eject the disk image, then open Wilco from
   Applications.

If you open Wilco straight from the disk image, or from Downloads without
moving it, Wilco says so and offers **Quit and Show Applications**. Move it
into Applications and open it from there: run from the disk image it closes
when the image is ejected, and in either place it can't update itself.
Choose **Keep Using** to carry on for now, or tick **Don't show this
again**. Wilco never moves itself.
3. The first time you start capture, macOS asks to use the microphone. Click
   **Allow**. macOS calls every audio input a microphone, including your
   interface.

When Wilco opens, a short map shows where everything is and which downloads
you need. Tick **Don't show this again on launch** to stop it. Open it again
with **Help › Welcome to Wilco**, and untick the box there to have it back
each time Wilco opens.

macOS may also ask to let Wilco find devices on your local network. Click
**Allow**, or messages to consoles may not get through.

If you said no to the microphone by mistake, turn Wilco on in System Settings › Privacy &
Security › Microphone, then start capture again. For the network, use Privacy &
Security › Local Network.

## Choose the show device

1. Connect your audio interface.
2. In the main window, choose it in the menu at the top of the sidebar.

Every channel uses this device unless you give the channel its own. If the
device isn't listed, see [Settings: Audio](#settings-audio).

## Add channels and groups

1. Press ⌘N, or click **+** under the sidebar, once for each comms channel.
2. Click a channel. Its settings open in the inspector on the right.
3. Type a **Name**. Short names without spaces work best in OSC addresses.
4. Check **Hardware Channel**. Wilco picks the next unused input. Change it if
   that's wrong. A channel marked **Not patched** or **not on this device**
   hears nothing.
5. For a tidier sidebar, press ⇧⌘N to make a group and drag channels onto it.

Groups only change what you see. Every channel is still captured.

## Set up transcription

1. Click a channel and find **Recognition** in the inspector.
2. Choose an **Engine** and a **Language**. The next section compares engines.
3. Open Settings › **Speech** and click **Edit…** under **Global Vocabulary**.
   Add names and words the engine may not know, such as performers,
   departments and song titles.

You don't need to add your rules' phrases. Wilco includes them by itself.

## Install a speech model

A speech model turns sound into text. Everything runs on this Mac, so no audio
leaves it. Download models before show day, while you have a good connection.

| Engine | Good for | Download |
|---|---|---|
| **Long-form** | A busy channel where people talk over each other | One model per language |
| **Dictation** | Short calls such as "standby" and "go" | Uses the model macOS already has |
| **Parakeet** | 25 European languages. Vocabulary works on English channels | About 600 MB |
| **Whisper** | Many languages, and translating into English. | 75 MB to about 3 GB |

1. Open Settings with ⌘, and click **Speech Models**.
2. Click **Install** beside the model you want. The ones your
   channels need are listed under **For This Show's Channels**.
3. Wait for **Installed** with a green tick.

Not sure? Keep the engine Wilco picks for you, which is Long-form.

## Make and test a rule

A rule says what to do when a phrase is heard. Start with one that can't
affect the show.

1. Open Settings › **Rules & Highlights**, click **+** and choose **New Rule**.
2. Type a name, then add `standby` under **Listen For**.
3. Open **Channels** and tick only the caller's channel.
4. Choose **Add Action** › **Mark Cue Point**.
5. Click **Test Rule**, then click **Activity** in the main window's sidebar.
   You should see "Test fired".

**Test Rule** runs the rule's real actions. Once a rule sends to a console,
put the console in a safe state before you test it.

To send cues to a console, read [Using OSC with Wilco](OSC.md).

## Save a configuration

A configuration is a saved copy of your setup: channels, rules, vocabulary and
markers.

1. Press ⇧⌘S and type a name.
2. After later changes, press ⌘S. The title says **Edited** when there are
   changes you haven't saved.

## Start capture

1. Press ⌘R, or click **Start**.
2. Check the status bar at the bottom. A green dot means the device is working.
3. Speak on each channel. Its meter should move, and its words should appear
   in **Combined**.
4. Press ⌘. to stop. A line being spoken is still finished, and can still fire
   a rule.

Start and stop have different keys, so pressing one twice can't end the show.

## Read the report

1. Press ⇧⌘R to open the Show Report.
2. Choose the session on the left.
3. Look at **Run of show** for the calls Wilco recognised, and **Review** for what went wrong
   and how to fix it.

# Every screen

## Main window

The sidebar has the show device at the top, then these views:

| View | Shows |
|---|---|
| **Combined** | Every channel in one list, in time order |
| **Matrix** | One column for each channel or group |
| **Activity** | What your rules did |
| A channel or group | Only that channel or group |

Press ⌘1 for **Combined**, ⌘2 for **Matrix** or ⌘3 for **Activity**, or choose
them from the View menu. They also bring the main window to the front.

Beside a channel you may see:

| Mark | Meaning |
|---|---|
| Moving bar | The channel's level |
| Spinner | The speech model is loading or downloading |
| Orange triangle | Transcription failed. Point at it to read why |
| Cable with a slash | Not patched to an input |
| Speaker with a slash | Muted. Audio is captured but not transcribed |

Drag channels to put them in order or into a group. Right-click a channel for
**Rename**, **Move to Group**, **Mute Transcription**, **Clear Transcript** and
**Delete Channel…**. Right-click a group for **Rename**, **Change Icon** and
**Delete Group**. Deleting a group keeps its channels.

The toolbar has **Start** or **Stop**, **Show Report**, **Configurations** and
**Inspector**.

## Transcript and channel matrix

Words in italics are still being heard and may change. The finished line
replaces them. Rules use finished lines only. A faded line is one the engine
wasn't sure about.

Above the transcript are the session's totals and a button for each channel.

- Click a channel's button to show only that channel. Click more to add them.
- Option-click a button to hide that channel.
- Click **All channels** to show everything again.

If a channel has **Mark voice changes** on, a letter shows who is speaking
within one exchange: A, B, C and so on. The letters start again after a
silence. They don't say who a person is. A line with less than a second of
speech often has no letter, because one word is too little to tell a voice by.

**Matrix** has these controls:

| Control | What it does |
|---|---|
| **Channels** / **Groups** | One column for each channel, or for each group |
| **Fit Columns to Window** | Shares the width between the open columns |
| **Reset Column Widths** | Puts every column back to the standard width |
| **Reset Column Text Sizes** | Makes columns follow the main text size again |
| **Expand All Columns** | Opens every collapsed column |

Drag a column's right edge to resize it. Click its icon to collapse it. The ⋯
button in its header changes that column's text size.

## Inspector

With **Combined**, **Matrix** or **Activity** selected, the inspector shows the
show's **Name** and vocabulary. With a group selected, it shows the group's
name, symbol and channels. Click a channel to see its settings:

| Setting | What it does |
|---|---|
| **Name**, **Colour**, **Symbol**, **Group** | How the channel looks and where it sits in the sidebar |
| **Device** | Uses another interface for this channel |
| **Hardware Channel** | Which input feeds the channel |
| **Mute transcription** | Keeps metering, but stops writing down words |
| **Status** | What the engine is doing, such as **Listening** |
| **Engine** and **Language** | How speech becomes text. Whisper and Parakeet can also detect the language |
| **Translate to English** | Whisper only. Writes English whatever language is spoken |
| **Latency** | **Fast, then corrected** shows words as they are spoken, then the finished line, and uses more of the Mac's processor. **Single pass** shows finished lines only. Whisper has no choice here |
| **Mark voice changes** | Puts a letter on each line for each voice. Needs the voice model |
| **Clear This Channel's Transcript** | Clears the screen. The saved file keeps its lines |
| **Delete Channel…** | Removes the channel after asking. The saved file keeps its lines |

**Changes during capture.** Some changes restart a channel, which can cut the
line being spoken:

| Change | What restarts |
|---|---|
| Engine, language, latency, **Translate to English** or **Mark voice changes** | That channel |
| Vocabulary or **Whisper Model** | Every channel |
| Rules or highlights: phrases, channels, on or off | The channels they listen to |
| Adding, deleting or repatching a channel | Can drop a moment of sound on that whole device |
| Destinations, cooldowns, actions | Nothing |

## Status bar and Activity

The status bar names each device and its state:

| State | Meaning |
|---|---|
| Green dot | Capturing |
| Orange, **Reconnecting** | The device dropped out, or Wilco can't use it. Wilco keeps trying. Point at it to read why |
| Two arrows and a number | How many times a device was reconnected |
| Triangle and a number | Audio was lost because transcription fell behind |
| **Sharing** | The browser viewer is on. Click to open its settings |

**Activity** lists what rules did, newest first: green for sent, orange for a
problem, grey for information. It keeps the last 1,000 entries. **Clear
Activity** empties the list.

## Configurations

Open the list with ⇧⌘O or the toolbar button. Double-click one to load it, or
select it and click **Load**. You can't load another configuration while
capturing. Loading one clears the transcript and Activity on screen, but not
the saved files.

| Button | What it does |
|---|---|
| **+** | Makes a blank configuration |
| **Duplicate**, **Rename…**, **Delete…** | Work on the selected one. The loaded one can't be deleted, and deleting can't be undone |
| **Import…** and **Export…** | Bring in or save a `.wilco` file |
| **Save Changes** | Saves your changes into the loaded configuration |

Wilco also keeps the show on screen by itself and opens it again next time. A
configuration changes only when you save. **Revert to Saved** in the File menu
throws away your changes since then.

# Settings

Open Settings with ⌘, and use the search box to find anything. Pages under
**This Show** are saved in the show. Pages under **This Mac** are not.

## Settings: Audio

| Setting | What it does |
|---|---|
| **Show Device** | The interface this show's channels use. Choose **System Default Input** to follow macOS |
| **Refresh Devices** | Looks again for connected interfaces. Use it when one isn't listed |
| **Capture health** | The **Capture** section: each device's state, how often it reconnected, and its last error |

If an interface is unplugged, Wilco keeps trying to reconnect. Plug the same
interface back in and your channels return to the same inputs.

## Settings: Speech

| Setting | What it does |
|---|---|
| **Engine for New Channels** | The **Engine** menu under **New Channels**. Existing channels keep theirs |
| **Language for New Channels** | The **Language** menu under **New Channels** |
| **Whisper Model** | The **Model** menu: Tiny, Base, Small or Large v3. Bigger is more accurate and slower. Every Whisper channel shares it |
| **Vocabulary** | Words to listen harder for, on every channel. Click **Edit…** to add, search, sort or paste a list |
| **Fix-ups** | Names to put right when Wilco keeps mishearing them. More below |
| **Voice changes** | Settings for channels with **Mark voice changes** on. **Restore Defaults** resets them |
| **Telling voices apart** | Move towards **Stricter** or **Looser** if the letters aren't right |
| **New exchange gap** | Seconds of silence (**New exchange after**) before the letters start again at A |

On Parakeet, vocabulary works on English channels only, and words shorter than
3 letters are ignored.

Set these before the show. Changing vocabulary or the Whisper model during
capture restarts every channel. See [Inspector](#inspector). Fix-ups don't
restart anything: a change starts with the next line.

**Fix-ups** are for names that are in the vocabulary and still come out wrong.
Each one swaps the words Wilco heard for the words you want.

- To add one, type the wrong words under **Heard** and the right ones under
  **Write**, then click **Add**. For example, heard "T Time", write "Tea Time".
- The switch turns one off without losing it. **Remove** deletes it. To change
  one, remove it and add it again.
- Capitals don't matter in **Heard**, and only whole words are swapped:
  "at timer" is left alone. "T Time's" becomes "Tea Time's".
- The preview of a line still being spoken isn't corrected, so the wrong words
  can show for a moment.
- Each side can have up to 80 characters, and a show can have 200 fix-ups.

Fix-ups change what rules and highlights hear, so a corrected line can fire a
cue. Check your rules after adding one. An orange warning appears when a rule
or highlight listens for the words being swapped. It can't spot every case.

Wilco 0.5.2 and older don't know about fix-ups. An older copy on this Mac opens
the same show, and any change made there saves it without them. If you need the
older one, first keep a copy it won't touch:

1. Press ⌘S to save the show.
2. In [Configurations](#configurations), select it and click **Duplicate**.
3. Use the older version, but don't load the copy there.
4. Back in the newer version, load the copy.

Don't have both open.

## Settings: Destinations

**OSC destinations** are the consoles and machines that rules send to. Click
**Add Destination**, then fill in **Name**, **Host**, **Port** and
**Transport**. Turn off **Enabled** to stop sending to one machine without
deleting it. This takes effect at once and doesn't interrupt transcription.

For each field in full, see
[Destinations in the OSC guide](OSC.md#destinations).

## Settings: Rules & Highlights

**Rules** do something when a phrase is heard. **Highlights** only colour words
in the transcript. Click **+** to add either one.

| Rule setting | What it does |
|---|---|
| **Name** | What the rule or highlight is called |
| **Enabled** | Turns the rule on or off |
| **Listen For** | Phrases to match. Whole words, ignoring capitals and punctuation. "Stand by" also matches "standby" |
| **Match** | Any phrase, all phrases, the start of the line, or a regular expression (a text pattern, for experts) |
| **Channels** | Which channels to listen to. None ticked means all of them. Tick only the caller's for cues |
| **Cooldown** | Seconds before the rule can fire again. Keep at least 3 for cues |
| **Actions** | What happens, in the table below |
| **Test Rule** | Runs the actions now, for real, with a sample line |

A highlight has the same **Name**, **Enabled**, **Listen For**, **Match** and
**Channels**, plus a **Colour**.

Changing the phrases or channels of a rule or highlight, or turning it on or
off, during capture restarts the channels it listens to. That can cut the line
being spoken.

| Action | What it does |
|---|---|
| **OSC message action** | Choose **OSC Message**, then set its **Destination**, its **Address**, and a **Type** and **Value** for each argument. A Bool argument has a **True** switch. See [the OSC guide](OSC.md) |
| **MIDI message action** | Choose **MIDI Message**, then a **Destination** and a **Message** |
| **Webhook action** | Calls a web address. Choose **Webhook** |
| **Notification action** | Shows a Mac notification. Choose **Show Notification**, then set its **Title** and **Body**. It can appear on the lock screen |
| **Mark Cue Point** | Puts a marker with your **Label** in the transcript on screen. It isn't saved, and it isn't in the Show Report |

**MIDI.** Pick a connected MIDI destination, then a message:

| Message | Settings |
|---|---|
| **Note On** | **Channel** 1 to 16, **Note** and **Velocity** 0 to 127 |
| **Note Off** | **Channel** and **Note** |
| **Control Change** | **Channel**, **Controller** and **Value** |
| **Program Change** | **Channel** and **Program** |
| **MSC GO** | A MIDI Show Control go: **Device ID** (127 reaches every device), **Cue Number** and, if you need it, **Cue List** |

If the MIDI device is unplugged, the menu says **MIDI destination is not
connected**.

**Webhooks.** Set the **URL**, the **Method** (**POST**, **PUT** or **GET**)
and the **Body**. The address must start with `http://` or `https://`. Wilco
doesn't follow redirects, so use the final address. Any answer from 200 to 299
counts as success. Activity shows the result.

**Placeholders** put what was heard into an action: `{text}`, `{channel}`,
`{keyword}`, `{time}`, `{offset}` and `{rule}`. See
[Placeholders in the OSC guide](OSC.md#placeholders).

## Settings: Markers

**Report markers** are the phrases the Show Report looks for, such as "house to
half". They never fire anything.

| Setting | What it does |
|---|---|
| **+** | Adds a label to a category. Give it a **Name** and phrases. Turn off **Enabled** to stop looking for it |
| **Marker presets** | The **Presets** menu. Save your markers, or load a set. **Concert**, **Corporate** and **Theatre** are built in |
| **Department gos** | Marks "LX go" and "go LX" for each department you list |
| **Countdown** and **Song start** | Built-in patterns you can turn on or off |
| **Restore Defaults…** | Goes back to Wilco's own lists |

Labels are checked from top to bottom, and the first match in a category wins.
A report uses the markers the show had when it was recorded, so changes don't
affect old reports.

## Settings: General

| Setting | What it does |
|---|---|
| **Keep the display awake while capturing** | Stops the screen sleeping. The Mac itself never falls asleep on its own while capturing |
| **Open Wilco at login** (Open at Login) | Opens Wilco when you log in |
| **Start capture when Wilco opens** | Starts listening straight away, so rules can fire with nobody at the Mac |
| **Ask before quitting while capturing** | Checks first, because quitting ends the session |
| **Ask to save configuration changes when quitting** (Ask to Save on Quit) | Offers to save when the title says **Edited** or **Not Saved** |
| **Check for updates automatically** | Looks for a new version once a day. See [Updates](#updates) |
| **Keep sessions** | Forever, or a set time. Older ones go to the Trash when Wilco opens |
| **Transcripts folder** | How much is saved. **Show in Finder** opens the folder |
| **Dismissed suggestions** | **Show All Again** brings back what you dismissed in Review |

Closing the lid, pressing the power button or choosing Sleep still puts the Mac
to sleep during a show.

## Settings: Appearance

| Setting | What it does |
|---|---|
| **Theme** | The **Appearance** choice: Match System, Light or Dark |
| **Text Size** | 10 to 28 points |
| **Show timecode** | Shows the clock time and the time since the start on each line |
| **Auto-scroll to newest** | Follows new lines, in the matrix too |
| **Newest line first** | Puts the latest line at the top |

## Settings: Speech Models

Every download in one place. Click **Install** or **Download** to get one, and
**Remove** to free the space.

| Setting | What it does |
|---|---|
| **For This Show's Channels** | What your channels need, and whether it is installed |
| **Whisper download** | Under **Open (Whisper) Model**: the size you chose in Speech |
| **Parakeet model** | About 600 MB with its vocabulary model. **Install Vocabulary Model** gets that part alone |
| **Voice model** | Needed for voice letters. About 21 MB |
| **Apple speech models** | One per language for Long-form. Dictation reuses what macOS has |
| **Learning downloads** | Under **For Learning**: models used after a show, if you turn Learning on |

## Settings: Learning

Learning is off unless you turn it on. It saves short clips
of unclear lines, and of some whole exchanges, clear or not.
After the show, when nothing is capturing, other speech models listen to the
clips and compare their answers. Review then shows how accurate the hardest
lines were, and which names were often misheard, so you can add them to your
vocabulary.

| Setting | What it does |
|---|---|
| **Keep audio clips to learn from shows** (Keep Audio Clips) | Saves about 30 to 50 MB a show. Clips stay on this Mac |
| **Delete All Clips** | Removes every clip and what was learned from it, including your answers in [Check Clips](#review). Stop capture first |
| **Learning Progress** | How many clips and sessions are checked, and roughly how long is left. When it isn't running, it says why. Keep Wilco open and the Mac awake; a whole show can take hours |
| **Voters** | The models that compare answers. At least two must be installed. A channel's own engine doesn't vote on its clips, so you may need a third |

## Settings: Sharing

Lets people on one network read the live transcript in a browser. It is off
each time Wilco opens. To set it up, see
[Watch in a browser](#watch-in-a-browser).

| Setting | What it does |
|---|---|
| **Share the live transcript** | Turns the viewer on or off |
| **Sharing network** | The **Network** menu. Only devices on this network can connect |
| **Sharing port** | The **Port** box. 8443 unless you change it |
| **Pair a Viewer…** | Shows a code for a new device. It stops working after 5 minutes, once you allow a device, or if the Mac's clock is set back (show a new code) |
| **Viewers** | Paired devices. **Remove** stops one at once, and **Remove All…** stops them all |
| **Certificate fingerprint** | Beside **Certificate**. Compare it with the browser's warning to be sure you reached this Mac |
| **Make New Certificate…** | Only if the old one may have leaked. Browsers then show a warning again |

Turn sharing off to change the network or port.

# After and around the show

## Watch in a browser

An iPad, phone or laptop can follow the transcript. Nothing needs installing.

1. Open Settings › **Sharing**, choose the **Network** and turn on **Share the
   live transcript**.
2. On the other device, open the address shown, or scan the QR code.
3. The browser warns about the certificate, because this Mac made it. To be
   sure, compare the fingerprint. Then accept the warning.
4. On the Mac, click **Pair a Viewer…**. Type the code into the browser with a
   name for the device, and tap **Pair**.
5. On the Mac, check the name and address, then click **Allow**.

The page shows finished lines, with a button for each channel. On a wide screen
you can switch between **List** and **Matrix**. Viewers can read every channel,
but they never get audio and can't control Wilco.

If the network drops, sharing stops and the status bar says so. Wilco won't
restart it alone, because another network can look the same. Check you are on
the right network, then click **Resume Sharing** in Settings › Sharing.

Some Windows and Android devices can't open the `.local` address. Use the
address beside **Also** instead.

## Show Report

Open it with ⇧⌘R and choose a session. The list on the left groups sessions by
day and gives each one's show name, start time and file size. A session whose
show can't be found is listed as **Unknown show**. Use the search box and the
filter buttons to narrow a report down.

| Tab | Shows |
|---|---|
| **Channels** | How much was said on each channel, and when |
| **Chat log** | Every line |
| **Run of show** | Moments that match the show's [Markers](#settings-markers). Double-click one to see it in the chat log |
| **Review** | What went wrong, and how to fix it |

The **More** menu saves the report as a web page (HTML) or as subtitles (SRT or
WebVTT). It can also show the session file in Finder. An exported report holds
everything that was said, so share it with care.

## Review

Review lists what it found as a **Problem**, **Warning** or **Note**: unclear
channels, phrases heard too often, quiet channels, delays, and names to add to
your vocabulary.

- **Show lines** opens the lines behind a finding.
- A fix button changes the open show for you. Stop capture first, and open the
  show the session came from.
- **Dismiss** hides a finding.

**Words to add to the vocabulary** lists names to tick and add. Names known to
have been misheard start ticked. With Learning on, that includes names wrong in
at least two checked clips, counting earlier sessions of the same show. These
can take some hours to appear, because the clips are checked after the show.
Until then, Review says how many of the session's clips are checked, and it
updates by itself when they are done.

With Learning on, Review can also offer a [fix-up](#settings-speech): a name
that is in your vocabulary and was still misheard the same way in at least three
checked clips. The card shows lines from this session before and after. Click
**Write "…" instead** to add it. Nothing is added unless you click. If the button
is off, point at it to see why: for example, a rule in the open show listens for
the wrong words. Check your rules afterwards, because they hear the corrected line.

**Check Clips** is there when the models disagreed about clips with a name in
them. It is optional: you listen, and say what was said. The card says how many
clips there are, 15 at most, and about how long they take. It appears once all
of the session's clips are checked. Learning must have been on during the show,
so that there are clips.

1. Click **Check Clips**, then **Play**. Nothing plays by itself.
2. Pick what a model heard, or type what was said. Keep capitals on names.
3. Click **Save** to go to the next clip.

- **Not Speech** is for a clip where nobody is talking.
- **Skip** leaves a clip for another time.
- **Back** returns to the clip before, so you can change its answer. A
  clip you marked Not Speech says so. Once you close the window, a clip you
  answered isn't offered again.
- **Done** closes the window. What you saved is kept.

| Keys | Action |
|---|---|
| Space | Play or stop, unless you are typing or have moved to a button or the list |
| ⌘P | Play or stop at any time |
| Return | Save |
| Escape | Done. While you are in the box with typing you haven't saved, the first press only leaves the box |

Your answer beats the models', and Review's names, fix-ups and accuracy count it
straight away. It changes nothing in your show. Answers stay on this Mac with the
clips, and go when the clips do.

Clips never play during capture, because the Mac's sound may reach comms, so
**Check Clips** and **Play** are off. Starting capture stops one that is playing.

**This show over time** compares the session with up to four earlier ones.

# Good to know

## Files

Wilco keeps its files in `~/Library/Application Support/Wilco`. In Finder,
choose Go › Go to Folder and paste that in.

| Item | What it is |
|---|---|
| `Current.wilco` | The show on screen, saved by itself. An older Wilco that opens it can remove its [fix-ups](#settings-speech) |
| `Configurations` | Your saved configurations |
| `Presets` | Your marker presets |
| `Transcripts` | One set of files for each session, saved line by line as they are heard |
| `WhisperModels`, `ParakeetModels` | Downloaded speech models |

Clearing the transcript on screen doesn't delete the saved file.

## Privacy

Audio stays on this Mac, and speech is turned into text on this Mac. Wilco
sends no usage data or crash reports. Text leaves this Mac only when you set
it up to:

| What | When | Where it goes |
|---|---|---|
| OSC, MIDI and webhooks | A rule fires, or you click **Test Rule** | Where you set the rule to send |
| The live transcript | Sharing is on | Devices you allowed, on the network you chose. A new device also gets up to 50 lines from the last 5 minutes |
| Exported reports | You export one | Wherever you save or send the file |

OSC, and webhooks to `http://` addresses, aren't encrypted. Others on the
network could read them.

Wilco also goes online to download a speech model. This can happen by itself
when capture starts and a channel needs one. If you allow it, Wilco also checks
for [updates](#updates). Neither sends audio or text.

Transcripts and clips on this Mac can be read by anyone who can use your
account. To move old ones to the Trash by
themselves, set **Keep sessions** in
[Settings: General](#settings-general).

## Shows from other people

Someone else's `.wilco` file can contain rules that send what is heard.
When you import one:

- Rules with a webhook, or with OSC to a machine outside your local network,
  arrive turned off. Wilco names them and where they send.
- Rules that send OSC inside your local network, MIDI or notifications stay on.
  They can fire real cues.
- Fix-ups arrive turned off, because they change what rules hear. Wilco says how
  many. Turn on the ones you trust in [Settings: Speech](#settings-speech).
- Sharing never turns itself on.

Before using an imported show, read every rule. Turn off any you don't trust.
Check that **Cooldown** isn't 0, and that **Channels** isn't set to all
channels by accident.

## Updates

The second time you open Wilco, it asks whether it may check for updates. If
you say yes, it checks once a day and tells you when there is a new version.
You choose when to install it. Change your answer with **Check for updates
automatically** in [Settings: General](#settings-general).

To check now, stop capture and choose **Wilco › Check for Updates…**

Updates stay out of your show:

- Wilco never checks or shows an update while capturing. After you stop, it
  waits 10 minutes before checking by itself.
- An update window that was already open when you pressed Start stays open. Finish
  the update or close the window before the show.
- Starting capture stops an update that is still downloading. Check again after
  the show.
- If capture is running when you click **Install and Relaunch**, Wilco keeps
  running and installs the update when you quit. It may then open again by
  itself.
- If **Start capture when Wilco opens** is on, Wilco doesn't ask about
  updates. Turn them on in Settings if you want them.

Don't update just before a show. Install it earlier and do a short capture.

A check goes to GitHub, which sees this Mac's internet address and which
version of Wilco it runs. Nothing about your show is sent. Wilco installs only
updates signed by its maintainer.

Version 0.4.5 and older can't update themselves. Get the next one from the
[Releases page](https://github.com/Ic3burG/Wilco/releases).

## Keyboard shortcuts

| Keys | Action |
|---|---|
| ⌘R | Start capture |
| ⌘. | Stop capture |
| ⌘1, ⌘2 and ⌘3 | Combined, Matrix and Activity |
| ⇧⌘R | Show Report |
| ⌘N | Add a channel |
| ⇧⌘N | New group |
| ⌘S | Save the configuration |
| ⇧⌘S | Save as a new configuration |
| ⇧⌘O | Manage configurations |
| ⌘+ and ⌘- | Larger or smaller text |
| ⌘0 | Default text size |
| ⌘, | Settings |
| ⌘[ and ⌘] | Back and forward in Settings |
| ⌥⌘Q | Quit. ⌘Q does nothing, so a slip can't end a show |

## Not in Wilco yet

- **Receiving OSC or MIDI.** Wilco only sends.
- **Reading cue numbers from speech.** "Lights 12 go" and "Lights 13 go" fire
  the same rule.
