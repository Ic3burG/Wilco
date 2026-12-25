# Automatic updates — design

Date: 2026-12-24. Size: a small project. Status: approved ("ask once then
check daily"). The two points marked *changed* were settled after approval,
from reading Sparkle's source, and are stricter than what was approved.

## Intent

Fixes should reach everyone who runs Wilco. Today **Check for Updates…** is
greyed out and nothing tells anyone that a new version exists.

- **Goals:** Wilco asks once whether it may check daily, says when there is a
  new version, and installs it when the operator chooses to.
- **Non-goals:** silent downloads or installs, beta channels, delta updates,
  building releases in CI.
- **Anti-goals:** a window, a check or a restart during a show; an update that
  isn't signed with our key; anything going online without a yes.

## Behaviour

- **Asking.** On the second open, Sparkle asks. Never while capturing, and
  never on a Mac set to start capture when Wilco opens: that Mac is
  unattended, and the switch in Settings is there instead.
- **Settings › General › Updates:** "Check for updates automatically".
- **Checking.** Once a day. Not while capturing, nor for 10 minutes after
  Stop, which covers a quick restart. *Changed:* Sparkle counts a refused
  check as that day's check, so Wilco runs it again itself once it is quiet.
  A check that began before Start shows nothing if capture is running when
  the answer arrives.
- **Offering.** Sparkle shows a found update the next time Wilco comes to
  the front, which could be mid-show. Wilco holds the offer until capture is
  off and the 10 minutes have passed.
- **Starting.** The updater starts once the main window is on screen. Asked
  any earlier, Sparkle's question stops SwiftUI opening the main window.
- **Check for Updates…** works whenever capture is off.
- **Installing.** Only by the operator's click. *Changed:* if capture is
  running when they click Install and Relaunch, Wilco keeps running and the
  update goes in when they quit. The approved design said "when you stop",
  but Stop can be an intermission.
- **Development builds** (Debug) never check, so they can't replace
  themselves with a release.

## Constraints

- Sparkle 2.11.1 or later (GHSA-gp69-q8j4-86h7, GHSA-gcjm-h3jh-p2vc).
- The feed is `https://ic3burg.github.io/Wilco/appcast.xml`; that address is
  already in released builds.
- The private key stays in the maintainer's login keychain (account
  `wilco`) with a backup in their password manager. Never in the repository or CI.

## Approaches

| Approach | Trade-off |
|---|---|
| **Ask once, then check daily (picked)** | Fixes reach people; nothing goes online without a yes |
| Manual only | Most private, but people miss fixes |
| Download and install silently | Least effort; the app could change just before a show |

For the feed: **a `gh-pages` branch holding only the feed (picked)**. Pages
from `main` would also publish the docs folder. A feed file attached to a
release has no fixed address, because GitHub's "latest" skips pre-releases.

## Parts

- `UpdateRules` (package, tested): when to ask, check and restart.
- `Updater` (app): Sparkle's delegate, applying those rules.
- `Info.plist`: public key, signed feed required, archive checked before it
  is opened, feed tied to the bundle ID, automatic installs off.
- `scripts/make-appcast.sh`: makes and signs a feed with only the newest
  release, no deltas, notes included, and checks the signature.
- `docs/RELEASING.md`: the new release step and key backup.

## Security checklist (model §5)

1. **Reads something new:** the feed and the update. Sparkle parses both, and
   requires our signature on both before using them.
2. **Show files:** can't switch it on or change the address.
3. **Sends:** an HTTPS request to GitHub, which sees the IP address and the
   app's name and version. No system profile.
4. **Listens:** no.
5. **Uses what was heard:** no.
6. **Shows text from a show or speech:** no.
7. **Main thread:** Sparkle's work is asynchronous.
8. **Info.plist keys:** six for Sparkle, pinned by a guardrail test.
9. **Writes to disk:** Sparkle's preferences and its download cache.

**What's left** (corrected 2026-12-25 after review): someone who can change
the feed and has *either* the private key *or* the Developer ID certificate
(after 20 days) could ship an update. Losing the key is recoverable: Sparkle
accepts a new one in an update signed with the same Developer ID, after its
20-day wait for a signed feed.
