# Using OSC with Wilco

Wilco listens to your comms and, when it hears a phrase like "standby" or
"go", can send an **OSC message** to a console, playback machine or
show-control system. This guide covers how that works, how to set it up, and
how to check it before the show. For MIDI, webhooks and highlights, see
[Rules & Highlights in the User Guide](UserGuide.md#settings-rules--highlights).

```flow
Comms channel | SM headset
Wilco transcribes | "Lights 12 go"
A rule matches | "go" on channel SM
OSC message | /wilco/SM/go
Console | fires the cue
```

- [What OSC is](#what-osc-is)
- [How Wilco uses it](#how-wilco-uses-it)
- [Set it up in five steps](#set-it-up-in-five-steps)
- [Destinations](#destinations)
- [Rules](#rules)
- [Addresses and arguments](#addresses-and-arguments)
- [Placeholders](#placeholders)
- [Testing before the show](#testing-before-the-show)
- [Examples](#examples)
- [Safety](#safety)
- [Troubleshooting](#troubleshooting)
- [Technical reference](#technical-reference)

## What OSC is

Open Sound Control (OSC) is a simple network message format that a lot of
show gear understands: lighting and sound consoles, QLab, media servers,
TouchDesigner, Companion and others. A message has:

- an **address**, which looks like a file path, such as `/wilco/SM/go`
- zero or more **arguments**: numbers, text or true/false, such as `"Go"`
  or `1`

The message goes over the network to the receiving machine's **IP address**
and **port**, the "phone number" the receiving app listens on.

## How Wilco uses it

Wilco **sends** OSC and does not receive it. You can't control Wilco with
OSC. The chain at the top of this guide shows the whole path, from a call
on a headset to a cue on the console.

Two things in Settings make this happen:

1. A **destination** (Settings › Destinations): where messages go, meaning
   host, port and transport.
2. A **rule** (Settings › Rules & Highlights): which phrases to listen for,
   on which channels, and which actions to perform. An **OSC Message** action
   names a destination, an address and arguments.

A rule fires on **finished lines** only, not on the words that appear
while someone is still talking. Expect a short delay after the caller stops
speaking.

## Set it up in five steps

1. **Find out what the receiver expects.** In the console's or app's OSC
   settings, note its IP address, its OSC input port, whether it uses UDP or
   TCP, and the address it wants for the action you're after (its manual
   lists these). If it's on the same Mac as Wilco, the host is `127.0.0.1`.
2. **Add a destination.** Open Settings › Destinations, click **Add
   Destination**, and fill in **Name**, **Host**, **Port** and
   **Transport**. Leave **Enabled** on.
3. **Add a rule.** In Settings › Rules & Highlights, click **+** › **New
   Rule**. Name it, add phrases under **Listen For** (for example `standby`),
   and choose the channels it listens to.
4. **Add an OSC action.** Under **Actions**, choose **Add Action** › **OSC
   Message**. Pick the destination, then set the **Address** and arguments
   (see below).
5. **Test it.** Click **Test Rule**. The message goes out straight away with
   a sample line, and the result shows in **Activity** in the sidebar.

## Destinations

| Field | What to put |
|---|---|
| Name | Anything you like, such as "Lighting desk". It shows in Activity. |
| Host | The receiver's IP address (`192.168.1.20`), a name (`lx-desk.local`), or `127.0.0.1` for the same Mac. |
| Port | The receiver's OSC input port. New destinations start at 8000. |
| Transport | **UDP** suits most gear. Use **TCP (length-prefixed)** for receivers that want OSC 1.0 over TCP, or **TCP (SLIP)** for OSC 1.1 over TCP. Match whatever the receiver is set to. |
| Enabled | Off stops sending to this destination without deleting it. |

Add a destination for each machine you send to. One rule can send to
several destinations by adding one OSC action for each.

If you remove a destination, rules that pointed at it report an error in
Activity until you pick another destination.

## Rules

| Setting | What it does |
|---|---|
| Listen For | The phrases to match. Matching is on whole words and ignores case and punctuation, so "Stand by" and "standby" match each other. |
| Match | **Contains any phrase** (the usual choice), **Contains all phrases**, **Starts with**, or **Matches regular expression**. |
| Channels | Which comms channels the rule listens to. With none ticked, it listens to every channel. Listen only to the caller (for example the Stage Manager) so other channels can't fire cues by accident. |
| Cooldown | Seconds before the rule can fire again. Rules made with **New Rule** start at 3 s, but a rule from an imported or older show can be at 0 s. It stops "go… go" across two lines from firing the cue twice. It counts time actually passed, so changing the Mac's clock mid-show doesn't cut it short or stretch it. |
| Actions | What to do when it matches. A rule can have several actions: OSC, MIDI, webhook, notification or a cue marker. |

Wilco also passes each rule's phrases to the speech engine as vocabulary, so
it listens harder for them.

## Addresses and arguments

**Address.** Type the address the receiver expects, such as `/cue/5/start`
or `/wilco/{channel}/go`. If you leave out the leading `/`, Wilco adds it.
The address can include [placeholders](#placeholders).

**Arguments.** Click **Add Argument** for each value. Each one has a type:

| Type | OSC tag | Example |
|---|---|---|
| String | `s` | `{text}` sends the line that was heard |
| Int | `i` | `1` |
| Float | `f` | `0.5` |
| Bool | `T` / `F` | true or false |

Placeholders work in **string** arguments only. Number and true/false
arguments are sent as you typed them.

Many receivers want no arguments at all for a "go". In that case remove the
default `{text}` argument.

## Placeholders

| Placeholder | Becomes | Example |
|---|---|---|
| `{text}` | The whole line that was heard, after any [fix-ups](UserGuide.md#settings-speech) | `Lights 12 go` |
| `{channel}` | The channel's name | `SM` |
| `{keyword}` | The first phrase that matched | `go` |
| `{rule}` | The rule's name | `LX Go` |
| `{time}` | Time of day, `HH:mm:ss` | `19:42:07` |
| `{offset}` | Time since capture started, `H:MM:SS` | `0:12:48` |

**In addresses, Wilco makes spoken text safe.** OSC treats
`/ * ? [ ] { } ,` as separators and wildcards, so a spoken word in an
address could otherwise reach many commands at once. In placeholder values
those characters, plus `#`, spaces and control characters, become `_`. A
channel called `Stage Manager` therefore becomes `/wilco/Stage_Manager/go`.
Short channel names without spaces are easiest to work with on the
receiving end.

Wilco doesn't pick numbers out of speech. "Lights 12 go" fires the same
address as "Lights go". To fire a particular cue, put its number in the
address (`/cue/12/start`) or use the receiver's own "go" command, which fires
whatever is standing by.

## Testing before the show

1. **Test Rule** in the rule's settings sends the message now, with a
   sample line such as `standby (test from Wilco)`. It doesn't need anyone
   to speak or capture to be running.
   While you're there, check the rule's **Cooldown** isn't 0 s.
2. **Activity** in the main window sidebar lists every message sent, for
   example `OSC /wilco/SM/go → Lighting desk`, and every failure with its
   reason.
3. **See what arrives.** Most consoles have an OSC log or diagnostics
   window. On a Mac, a free OSC monitor app shows each incoming address and
   argument. In a pinch, run this in Terminal on the receiving Mac to see raw
   UDP packets arrive on port 8000 (Ctrl-C to stop):

   ```sh
   nc -ul 8000
   ```

4. **Do a spoken test** on the real channel with capture running: say the
   phrase into the headset and watch for the line in the transcript, then
   the entry in Activity.

Do the test with the receiver in a safe state (blind/preview mode, or a
test cue list) so a test "go" doesn't run a real cue.

## Examples

These show the pattern. Check your receiver's manual for its exact
addresses, port and transport, because they differ between products and
versions.

### Watch calls on another screen

Send every standby and go, with the caller's words, to a display app such as
TouchDesigner, Companion or a custom dashboard.

- Destination: the display machine, UDP, its OSC input port
- Rule *Standby*: phrases `standby`, `stand by`; address
  `/wilco/{channel}/standby`; argument (string) `{text}`
- Rule *Go*: phrase `go`; address `/wilco/{channel}/go`; argument (string)
  `{text}`

The receiver gets `/wilco/SM/go "Sound cue 4 go"` and can show or log it.

### Fire the next cue in a playback app

- Destination: `127.0.0.1` if it's on the same Mac, or its IP; the app's OSC
  port (QLab, for example, listens on UDP 53000)
- Rule *Sound Go*: phrase `sound go`; channel: the Stage Manager only;
  cooldown 3 s
- Address: the app's "go" command (in QLab, `/go`); no arguments

### Fire a specific cue

- Rule *Preshow*: phrase `house to half`
- Address: the command for that one cue, for example `/cue/1/start` in QLab;
  no arguments

### Drop a marker on a lighting console

Use a console command that records or tags a moment rather than firing a
cue, if it has one. It's a lower-risk way to try Wilco on a real show.

## Safety

Wilco hears private comms and can fire real cues, so it's cautious by
default:

- **Imported shows arrive with remote OSC turned off.** When you import a
  `.wilco` show or configuration from someone else, any rule that sends OSC
  to a host *outside your local network* is switched off, and Wilco tells
  you which ones. Turn them back on in Settings › Rules & Highlights once
  you've checked them. Local addresses (`127.0.0.1`, `10.x`, `172.16–31.x`,
  `192.168.x`, `169.254.x`, `.local` names and single-word host names) stay
  on.
- **Spoken text can't change an address's meaning.** Wildcards and
  separators in placeholder values are replaced, as described above.
- **Wilco doesn't receive OSC.** Nothing on the network can drive it this
  way.
- **Scope and cooldown are your safety net.** Listen only to the caller's
  channel, use distinctive phrases ("sound go" rather than "go"), and keep a
  cooldown of a few seconds on every cue rule. Check this on shows you import,
  since their rules can have none. Speech recognition makes mistakes, so a human should stay ready
  to take over on the console.

## Troubleshooting

| Symptom | Check |
|---|---|
| Nothing in Activity when someone speaks | Is capture running, and does the line show in the transcript? Is the rule **Enabled**? Does it listen to that channel? Does the phrase match what was transcribed? A cooldown may still be running. |
| Activity says the message was sent, but the receiver does nothing | Host, port and transport must match the receiver. Check that its OSC input is turned on and the address is exactly what it expects (case matters). Check the receiving Mac's firewall. UDP doesn't report delivery, so "sent" only means it left Wilco. |
| "No response from host:port" | A TCP destination couldn't connect within 2 seconds. Is the receiver on and listening on TCP at that port? |
| "OSC destination no longer exists" | The destination was removed. Pick another in the rule's OSC action. |
| A rule fires twice for one call | Raise the cooldown. |
| Rules from an imported show don't fire | They may have arrived switched off (see [Safety](#safety)). |
| The channel name looks wrong in the address | Spaces and symbols become `_`. Rename the channel, or type the name directly in the address. |

## Technical reference

For people writing their own receiver:

- **Format:** OSC 1.0. Address and type tags padded to 4 bytes; type tags
  `i` (int32), `f` (float32), `s` (string), `T`/`F` (bool, no data); numbers
  big-endian; strings NUL-terminated and padded to 4 bytes. One message per
  packet; no bundles.
- **UDP:** one datagram per message.
- **TCP (length-prefixed):** each packet is preceded by its length as a
  4-byte big-endian integer (OSC 1.0 streams).
- **TCP (SLIP):** double-END SLIP framing (OSC 1.1): `0xC0`, the packet with
  `0xC0` escaped as `0xDB 0xDC` and `0xDB` as `0xDB 0xDD`, then `0xC0`.
- **Connections:** Wilco keeps one connection per destination open between
  messages and reconnects after a failure. A TCP send not done within
  2 seconds counts as failed and shows in Activity.
- **Address escaping:** in expanded placeholder values,
  `/ * ? [ ] { } , #`, whitespace and control characters become `_`. String
  arguments are sent as expanded, with NUL characters removed.
