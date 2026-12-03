# Live transcript in a browser: the show Mac as a web page

Date: 2026-11-29

## Intent

On a show, people other than the operator want to read comms as they happen:
a stage manager on a laptop, a producer at the production desk, someone on an
iPad in the wings. Today only the show Mac can see the transcript.

The owner wants a **one-way live feed**: the show Mac runs the channels as it
does now, and other people read along **in a web browser, without installing
anything**. The page is served by the show Mac itself on the local network.
**Live is enough**: a viewer that joins late or drops off simply misses what
was said while it was away.

This replaces the app-to-app peer sharing of spec §10.4 (`_wilco._tcp`,
`PeerLine`), which is not rebuilt. A Mac that wants to watch uses Safari.

## Goals

- The operator switches sharing on in Settings and sees an address, a QR code
  for the address, and a pairing code.
- A viewer opens the address in any modern browser (Safari, Chrome, Firefox,
  Edge; macOS, iOS, iPadOS, Windows, Android), types the code once, and sees
  every channel's finished lines as they arrive, with channel names and
  colours.
- The browser stays paired: reloading, sleeping or losing Wi-Fi reconnects on
  its own without a new code.
- The operator sees who is paired and connected, and can remove any viewer at
  once.
- Comms text is encrypted on the network (HTTPS).
- Nothing a viewer does can fire a cue, change the show or slow transcription.

## Non-goals

- No history. The viewer keeps nothing, and nothing older than a short
  in-memory backlog (50 lines or 5 minutes) is ever sent; a viewer away for
  longer misses what was said. See Streaming.
- No audio, ever. Text only.
- No viewer-to-show-Mac traffic beyond pairing and the stream request: no
  chat, no remote control, no marking lines.
- No sharing of Post-Show reports, session files or settings.
- No app-to-app protocol (`_wilco._tcp`) and no compatibility with the
  reference app's peers. The reference app trusts anyone on the network;
  pairing makes the two incompatible by design.
- No per-channel choice of what is shared (standing preference for show-wide
  options). Every channel's lines are shared.
- No access from outside the local network (no relay, no cloud, no port
  forwarding help).

## Anti-goals (a failure even if it works)

- Transcription, capture or cue firing gets slower or less reliable because of
  viewers, including a slow or malicious one.
- A show file, a page or anything on the network can switch sharing on.
- Someone on the same Wi-Fi reads comms without having been given the code.
- Comms text reaches the system log, a file on disk, or anywhere other than a
  paired browser.
- The browser page loads anything from the internet (fonts, scripts,
  analytics).

## Constraints

- macOS 15 deployment target; CI builds with Xcode 26.6. Network.framework
  (`NWListener`, `NWConnection`, TLS options) and CryptoKit are available
  there.
- **No dependencies** (guardrail). The HTTP server, the certificate and the
  page are written in this repo.
- The app is not sandboxed; the only entitlement is audio input and that must
  stay true (guardrail `entitlementsAreOnlyTheMicrophone`). Listening on TCP
  and using the login keychain need no entitlement outside the sandbox.
- Swift 6 strict concurrency. Networking runs off the main actor; the main
  actor only hands finished lines to the server.
- Browsers only allow WebCrypto on secure origins, and plain `http://host.local`
  is not one. So the page must be HTTPS; encrypting inside the page over plain
  HTTP is not possible.
- Self-signed certificate: each viewer device clicks through a browser warning
  once. There is no public certificate for a `.local` name.
- Guardrails to widen in the same commit as the tests that justify them:
  *Listening on the network* (`NWListener`) for the new server file only.
  *Wildcard CORS* stays empty: the server sends no CORS header.

## Approaches

Considered three ways to get new lines to the browser. All share the HTTPS
page, pairing and limits.

1. **HTTPS page + Server-Sent Events (chosen).** The browser opens one
   long-lived `GET /stream`; the show Mac writes each new line down it as an
   SSE event. Traffic flows one way, as the feature does; browsers'
   `EventSource` reconnects by itself. Cost: a small hand-written HTTP/1.1
   server with three or four routes and strict limits.
2. **HTTPS page + WebSocket.** Network.framework frames WebSocket for us, but
   its WebSocket listener cannot also serve the page, so we'd need a second
   port or the same HTTP code anyway, plus a two-way channel we never use.
   More surface, no gain.
3. **HTTPS page that polls every second.** Simplest server, but up to a
   second of extra delay and a constant stream of requests from every viewer.
   Comms are live; rejected.

The owner chose approach 1.

## What the owner decided

- One-way feed from the show Mac to readers. Live only.
- Viewers use a browser; nothing to install.
- The show Mac serves the page itself on the local network (not a separate
  venue server).
- HTTPS with a self-signed certificate Wilco makes for itself (not plain
  HTTP).
- Server-Sent Events.
- Pairing with a code shown on the show Mac and typed in the browser, then
  **Allow/Deny on the show Mac**, once per browser.
- Serve on **one network the operator picks**, not every interface.
- Sharing is **off at every launch**.

## Design

### Pieces

| Piece | Where | Does |
|---|---|---|
| `ViewerLine` | WilcoCore | What a viewer receives for one line (below). Built from a `TranscriptSegment` and the show's channel. |
| `ViewerHTTP` | WilcoCore | Pure request parser and response writer: request line, headers, limits, routing decision. No sockets; fully unit-tested and fuzzed. |
| `ViewerPairing` | WilcoCore | Pairing codes, attempt limits, tokens, paired-viewer list. Pure logic with an injected clock and random source. |
| `ViewerPage` | WilcoCore | The page's HTML, CSS and script as strings, and the content security policy built from their hashes (as `ShowReportHTML` does). |
| `SelfSignedCertificate` | WilcoControl (or a new small target) | Makes a P-256 key and a DER X.509 certificate; stores and loads the identity in the login keychain. |
| `ViewerServer` | WilcoControl | `NWListener` with TLS, connections, per-connection buffers, the SSE fan-out. The only file allowed by the *Listening on the network* guardrail. |
| Settings › Sharing | app | The switch, address, QR code, pairing code, viewer list. |
| `AppModel` hook | app | Hands each stored line to the server (where `write(segment)` is called today). |

### What is sent

Only **stored lines**: the `.complete` and `.annotated` lines that are also
written to the session file. In-progress (`.recognized`) text is not sent; it
is replaced by its annotated pieces moments later and would show twice.
(Builder may revisit if the delay feels long in testing; see Left to the
builder.)

```
ViewerLine {
  id: UUID            // the segment id
  channel: String     // channel name at the time
  tint: String        // ChannelTint raw value; the page maps it to a colour
  text: String
  time: Date          // ISO 8601 with offset, from the segment's zone
  voice: String?      // "A", "B", … when voice changes are on
}
```

Not sent: confidence, matched keywords, highlights, rules, OSC, device or file
names, the show name. Highlights could come later; they reveal rule phrases,
so they are left out for now.

Encoded as JSON (`JSONEncoder`, never string-built) in one SSE `data:` line
per event. JSON escaping guarantees no raw newline reaches the SSE framing,
so a spoken line can't inject a fake event. A test proves it with text
containing `\n`, `\r`, `data:` and `event:`.

### Settings › Sharing (This Mac)

A new page in the **This Mac** group, called **Sharing**. Sketch:

```
 Sharing
 ─────────────────────────────────────────────
 Share the live transcript               [ On ]
 Viewers on this network can read every channel
 in a browser. Off when Wilco starts.        ⓘ

 Network   [ Ethernet – 10.0.1.20      ▾ ]
 Address   https://show-mac.local:8443   [Copy]
           also https://10.0.1.20:8443
           ▓▓ QR ▓▓
 Certificate  SHA-256 4F:A2:…:9C              ⓘ

 [ Pair a Viewer… ]      code K7RM-2QXD   4:59 left
 ┌ "Stage manager iPad" wants to view  [Deny] [Allow] ┐

 Viewers
  ● Stage manager iPad   connected     [Remove]
  ○ Chrome on Windows    last seen 21:04 [Remove]
                                     [Remove All]
```

- **Off when Wilco starts** (owner's decision). The switch is never
  remembered as on across launches. A crash-and-relaunch during a show means
  switching it on again; paired viewers then reconnect by themselves.
- **One network, chosen by the operator** (owner's decision). A picker lists
  this Mac's active interfaces with their name and IPv4 address (from
  `NWPathMonitor`; loopback, VPN `utun` and AWDL left out). The listener is
  bound to that interface only (`NWParameters.requiredInterface`), and the
  server also refuses any connection whose path is not on that interface or
  whose remote address is not in that interface's subnet. Nothing is served
  on guest Wi-Fi, the audio network or a VPN unless that is the one picked.
  The choice is remembered on this Mac by interface name (`en0`); if it is
  missing when the switch is turned on, the switch stays off and the page
  says "Pick a network". If the chosen interface goes away while sharing,
  sharing stops and the status bar says so; Settings offers one click to
  resume on that same interface once it is back. It never restarts or moves
  to another network on its own.
- **This Mac, not This Show.** The listener, certificate and paired viewers
  belong to this Mac. Opening another show doesn't drop viewers, and a show
  file can't switch sharing on. The existing `networkEnabled` / `peerName`
  show fields stay decodable for old files, are still forced off on import,
  and are otherwise unused. Spec §5 Settings list is updated (Network moves
  out of "would join This Show").
- **Port** 8443 by default, editable next to the address (1024–65535). If the
  port is taken, the page says so and the switch turns back off.
- **Address**: `https://<LocalHostName>.local:<port>`, from
  `SCDynamicStoreCopyLocalHostName`. The chosen interface's IPv4 address is
  shown as a second address, as some Windows and Android setups don't
  resolve `.local`. Browsers keep cookies per host, so a device pairs on
  whichever address it uses; the page suggests the `.local` one.
- **QR code** encodes the `.local` address only, never the pairing code
  (`CIQRCodeGenerator`). Someone photographing the screen gets the address,
  not access.
- **Certificate fingerprint** shown so a careful viewer can compare it with
  what their browser shows.
- **Pair a Viewer…** shows a fresh 8-character code (Crockford base32, shown `K7RM-2QXD`) for 5 minutes or until one
  browser is allowed, whichever is first. Without an open pairing window no
  code works. A browser that sends the right code appears as a request
  ("Stage manager iPad wants to view", with its IP address) with **Allow**
  and **Deny** (owner's decision: code and approval).
- **Viewer list**: name, connected or last-seen time, Remove. Removing closes
  that viewer's stream at once and its token stops working. Remove All
  forgets every viewer but keeps the certificate. A separate **Make New
  Certificate** button, under the fingerprint, is for the rare case where
  the key may have leaked; every device then accepts a warning again.
- When sharing is on, the capture status bar shows a small "Sharing · 2
  viewers" item, so the operator can't forget it is on.

### Pairing and tokens

1. Viewer opens the address. Without a valid cookie the server serves the page
   in its "pair" state: a code field and a name field ("Stage manager iPad",
   prefilled from the browser's platform).
2. Viewer submits; the page sends `POST /pair` with
   `{"code":"K7RM2QXD","name":"…"}` (JSON, at most 512 bytes).
3. The server checks, in `ViewerPairing`:
   - a pairing window is open;
   - the code matches (constant-time compare). A wrong code gets `403` and
     **never closes the window**, so nobody on the network can stop the
     operator pairing. Wrong codes are throttled to 10 per second per
     sender (excess get `429`), never globally, so nobody can block pairing.
     An attacker with many addresses gets more guesses; the 8-character code
     (about 10^12 values) makes that impractical, and a correct guess still
     only reaches the operator's Allow/Deny.
4. Right code: the request shows on the show Mac with the name and IP
   address. The `POST /pair` is held open (up to 2 minutes) until the
   operator answers. At most 3 requests wait at once; more get `429`. A
   request not answered in 2 minutes is denied. The page shows "Waiting for
   the show Mac to allow this device…".
5. **Allow:** 32 random bytes from `SecRandomCopyBytes` become the token,
   base64url. The server stores only its SHA-256 with the viewer's name,
   id and dates. Reply `204` with
   `Set-Cookie: wilco_viewer=<token>; Secure; HttpOnly; SameSite=Strict; Path=/; Max-Age=31536000`.
   The window closes (one code, one browser) and other waiting requests are
   denied. **Deny:** `403`; the window stays open.
6. Every later request with a cookie is checked by hashing and comparing
   against the stored list. Unknown token: `401`, and the page shows the pair
   form again.

Paired viewers are stored on this Mac in Application Support
(`DataLocations`), as a small JSON file decoded through `WilcoJSON`, repaired
in `FileRepair` (cap at 50 viewers, names at 64 characters, drop entries with
bad hashes) and added to `HostileInputTests`. It holds only hashes, names and
dates, no comms text.

### HTTP server rules

Routes (anything else `404`, any other method `405`):

| Route | Auth | Returns |
|---|---|---|
| `GET /` | none | The page. Same bytes paired or not; the script decides which state to show. |
| `GET /me` | cookie | `204` if paired, else `401`; the page asks first to choose its state. |
| `POST /pair` | none | Held open until Allow/Deny: `204` + cookie, `403`, or `429`. |
| `GET /stream` | cookie | `text/event-stream`, kept open. |
| `POST /unpair` | cookie | `204`; forgets this browser (a "Forget this device" link on the page). |

Limits, all in `ViewerHTTP` / `ViewerServer` with tests:

- Request line + headers at most 8 KB; body at most 512 bytes, only on
  `POST`; `Content-Length` required for a body, no chunked request bodies.
- A connection must send a complete request within 10 s (slowloris), or it
  is closed. One request per connection apart from `/stream` and a waiting
  `/pair` (`Connection: close`).
- Connections not on the chosen interface, or from outside its subnet, are
  closed before any request is read (the listener is bound to the chosen interface).
- At most 32 open connections in all, and at most 20 streams. Beyond that,
  new connections are closed at once.
- `Host` must be the Mac's `.local` name or the chosen interface's IPv4
  address, each with the port. Anything else: `421` (DNS rebinding).
- `POST` requests must carry an `Origin` equal to the page's own origin
  (CSRF), or `403`.
- Every response: `Cache-Control: no-store`, `X-Content-Type-Options:
  nosniff`, `Referrer-Policy: no-referrer`,
  `Strict-Transport-Security` is **not** sent (self-signed; would lock the
  name). No CORS headers.
- The page's `Content-Security-Policy` header: `default-src 'none';
  script-src 'sha256-…'; style-src 'sha256-…'; connect-src 'self';
  img-src data:; form-action 'none'; frame-ancestors 'none'; base-uri 'none'`.

### Streaming

- Every event carries `id: <segment id>`. On a fresh `/stream` (no
  `Last-Event-ID`) the server first sends up to the last **50 lines or 5
  minutes**, whichever is fewer, from an in-memory ring, so a new viewer
  isn't staring at a blank page. On a browser's automatic reconnect
  (`Last-Event-ID` present) it sends only ring lines after that id, so a
  short Wi-Fi blip loses nothing and repeats nothing; if the id is no
  longer in the ring, it sends nothing old and carries on live. The page
  also drops any line whose id it already shows. (My call: the ring is
  small and in memory only, so this keeps "live only" without visible gaps
  after blips.) The ring is cleared when sharing turns off or capture stops.
- A comment line (`: keepalive`) every 15 s keeps proxies and sleeping
  Wi-Fi from closing the stream.
- `retry: 3000` tells the browser to reconnect after 3 s.
- **Slow viewers can't hold anything up.** The main actor hands each line to
  the server's own queue and returns. Each stream has an outgoing budget of
  256 KB queued; a viewer over budget is disconnected (it reconnects and
  carries on from live). Nothing ever waits on a viewer.
- When a viewer is removed, or sharing switches off, every stream closes and
  the listener stops.

### The page

Self-contained HTML with inline CSS and script, built into the app as strings
(no files, no external URLs). Light and dark follow the device.

```
 ┌──────────────────────────────────────────────┐
 │ Wilco · live          ● connected   [Pause]  │
 │ Channels: [All ▾]                            │
 ├──────────────────────────────────────────────┤
 │ 21:04:12  ▌SM        Standby lighting 42     │
 │ 21:04:15  ▌LX        Standing by             │
 │ 21:04:19  ▌SM        Lighting 42 go          │
 └──────────────────────────────────────────────┘
```

- Newest at the bottom, auto-scroll unless the reader scrolls up or presses
  Pause; a "new lines ↓" button returns to live.
- A channel filter kept in the browser's `localStorage`. It is the viewer's
  own choice and never reaches the show Mac.
- The page keeps at most 1,000 lines in the DOM, dropping the oldest.
- Every value is set with `textContent`, never `innerHTML`. Tint is looked up
  in a fixed table; an unknown tint is grey.
- Status: connected, reconnecting, "removed by the operator" (after `401`).
- A "Forget this device" link calls `/unpair`.

### Certificate

- At first switch-on, make a P-256 key (`SecKeyCreateRandomKey`, stored in the
  login keychain, not extractable), and a self-signed X.509 v3 certificate:
  subject `CN=Wilco on <name>`, SAN = `<LocalHostName>.local`,
  valid 825 days in total (Apple's limit for TLS certs), key usage digital
  signature, extended key usage server auth. Signed with ECDSA-SHA256.
- DER is built by a small hand-written encoder (only the few ASN.1 types
  needed), with tests against known-good bytes (`openssl x509 -text` output
  recorded once by hand into the test as expected fields).
- `SecIdentity` from the keychain feeds `sec_protocol_options_set_local_identity`
  in the listener's TLS options. TLS 1.2 minimum.
- **IP addresses are not in the certificate** (my call). Show networks
  often hand out addresses by DHCP; putting the IP in would remake the
  certificate, and make every device accept a warning again, whenever it
  changes. Visiting by IP shows the browser's name-mismatch warning once per
  device instead; the `.local` address is the recommended one.
- The certificate is remade only when the Mac's local host name changes or
  the operator presses Make New Certificate.
- **Keychain** (my call): the login keychain, since the modern keychain needs
  an entitlement we don't add. Release builds are signed the same way each
  time, so the key's access rule matches across updates and relaunches with
  no prompt mid-show. Debug and worktree builds may ask once ("Wilco wants to
  use a key"); that is a developer annoyance only. Package tests make an
  in-memory identity and never touch the keychain.
- **Spike first:** before the rest is built, prove that Safari (macOS, iOS),
  Chrome, Firefox and Edge accept this certificate after the warning, that
  the exception survives a browser restart and a day, and that an
  `NWListener` serves it bound to one interface. This is the main technical
  risk. If a browser won't keep the exception, the results come back to the
  owner before building on, with the options (accept repeat warnings for
  that browser, or offer a certificate download the viewer trusts, which
  changes the security story) rather than the builder choosing.

### Changes during build

What was built differs from the text above in these ways; the text above has
been updated to match.

- The pairing code is 8 characters of Crockford base32, not 6 digits. Typed
  case-insensitively; `-` and spaces ignored; O reads as 0, I and L as 1.
- Wrong codes are throttled per sender (10 per second each), never globally.
  IPv4 by address (IPv4-mapped unmapped), global-unicast IPv6 by /64,
  link-local, ULA and loopback by full address. A full table of 256 active
  senders fails closed for new senders. Settings warns "Many wrong codes from
  N addresses" at 50 or more in a window.
- Allow needs a click; there is no keyboard default.
- The stream also carries the show's channel list, and the page has channel
  pills and a matrix view. See
  `2026-12-03-viewer-matrix-and-pills-design.md`.
- `GET /me` was added (204 or 401) so the page can pick its state.
  `/stream` sends an `id:` per line and `event: removed`.
- Peers are accepted only on the chosen interface and in its IPv4 subnet or
  IPv6 link-local range. Backlog replay is capped at 128 KB, newest lines.
- The certificate is valid 825 days in total. The key is non-extractable
  (`kSecAttrIsExtractable` at the top level of the request), the identity is
  found by public-key hash, and only verified items are deleted, by reference.
- Viewer list edits are never written while a server may still save
  (`ViewerEditQueue`). At quit, servers are stopped and waited for (2 s in
  all at most) and edits still waiting are written to the file.
- A network drop stops sharing and never restarts it automatically (ruling
  R24, replacing R22's 15 s auto-restart: matching by subnet can't tell the
  venue Wi-Fi from a guest network on the same range, and the SSID needs
  Location permission). A "Sharing stopped — click to resume" status-bar
  item stays up; Settings › Sharing says which network was lost and, while
  that same BSD interface is available, offers "Resume Sharing on <name>
  (<address>)" with the stored port and the same identity. No other
  interface is offered there.
- Every viewers-file write (operator edits and a server's save) takes one
  process-wide lock around load→apply→save (`ViewersFileLock`, ruling R25).
  At quit the file is closed to later saves under that lock before the
  waiting edits are written.
- A held `/pair` whose browser disconnects is withdrawn from the pending
  list, so Allow can't be clicked on a request nobody is waiting for.
- Device names drop Unicode format characters (bidi overrides, zero-width),
  checked explicitly by general category.
- The page explains a startup `421` ("Open this page at the address shown
  on the show Mac.") and other unexpected answers ("The show Mac is busy").

### Spec and doc changes

- Spec §10.4 rewritten: the reference app's peer protocol is described as
  evidence, followed by "Wilco replaces it with a browser viewer" and this
  design's wire format (SSE, `ViewerLine`).
- Spec §12.1 "Peer sharing" bullet rewritten for the browser viewer.
- Spec §13 open question about peer self-filtering removed.
- Security model §4.4: "Peer sharing" bullet replaced with the viewer rules;
  "Wilco has no listener …" sentence updated.
- `Info.plist`: `NSBonjourServices` (`_wilco._tcp`) removed, as nothing
  browses or advertises; `NSLocalNetworkUsageDescription` reworded to
  mention browsers. Update the Info.plist guardrail test if it lists keys.

## Security checklist (security model §5)

1. **Reads anything new?** Yes: HTTP requests from the network, and the
   paired-viewers file. Requests go through `ViewerHTTP` with size and time
   limits and are fuzzed with random and hostile bytes (oversized headers,
   NULs, bad UTF-8, huge `Content-Length`, many headers, pipelined requests).
   The `POST /pair` body is decoded through `WilcoJSON`. The viewers file is
   decoded through `WilcoJSON`, repaired in `FileRepair`, added to
   `HostileInputTests`.
2. **Can a show file switch it on?** No. The switch lives on this Mac and
   starts off at every launch. The show's `networkEnabled` stays forced off
   on import and is not read. Add a test that opening a show with
   `networkEnabled: true` leaves the server stopped. `OutboundRules` gets a
   note rather than a rule, since nothing in a show reaches it.
3. **Sends anything?** Yes: comms text to paired browsers, over TLS. Encoded
   by `JSONEncoder` into SSE; set with `textContent` on the page. The
   operator sees the viewer list and a status-bar item while on.
4. **Listens?** Yes. §4.4 in full: off by default, switched on by the
   operator on this Mac; bound to one interface the operator picks, other
   interfaces and subnets refused; pairing code entered in the browser and
   then allowed on the show Mac before any text; wrong codes throttled and
   unable to close pairing; every stream request with a token; limits on message, buffer and connection
   count; misbehaving connections dropped; never fires automation (nothing a
   viewer sends reaches `AutomationEvaluator`); `Host` and `Origin` checks;
   no CORS. The *Listening on the network* guardrail allows `ViewerServer.swift`
   only, widened in the same commit as its tests.
5. **Uses what was heard to decide something?** No. Speech is only
   forwarded. The worst spoken sentence is text that looks like markup or an
   SSE frame; JSON encoding and `textContent` make it inert. Tested.
6. **Shows text from a show or speech?** Yes, in the browser. §4.8: escaped
   by construction (`textContent`), CSP by hash with no inline handlers, no
   external loads. Channel names come from the show, also untrusted and
   handled the same way.
7. **Can it stall the main thread?** No. All socket work runs on the
   server's own queue; the main actor's only call is a non-blocking hand-off
   of a finished line. Parser limits are fixed sizes; no regex on network
   input.
8. **Dependency, entitlement, Info.plist key?** No dependency, no
   entitlement. Info.plist: `NSBonjourServices` removed and the local network
   text reworded.
9. **Writes anything new?** The paired-viewers file (hashes, names, dates)
   and a keychain key and certificate. No comms text on disk. No logging.

### Known limits (to add to security model §7)

- **First visit trusts on sight.** Someone already sitting on the network
  with an active attack could show a viewer their own certificate on the
  very first visit, before the viewer has accepted Wilco's. The fingerprint
  in Settings lets a careful viewer check it. After that, the browser warns
  if the certificate changes. A fake show Mac on that first visit could also
  catch the code the viewer types and pass it to the real one. Approval
  limits the damage: the request reaches the operator showing the
  **attacker's** IP address, not the viewer's device, so an operator who
  checks the IP against the device in front of them catches it. The
  defence is a locked-down show network plus that check; the Allow/Deny
  prompt says "Check this is the device's address" next to the IP.
- **A paired device is trusted until removed.** A lost iPad keeps access
  while on the network until the operator removes it.
- **Someone who sees the pairing code can ask to join**, but only reaches
  the operator's Allow/Deny, which shows the name they typed and their IP.
  An operator who allows without looking lets them in.
- **Anyone on the chosen network can put up to 3 requests on the show
  Mac's screen** while a pairing window is open, if they have the code.
- **The IP address doesn't match the certificate**, so a viewer using it
  sees a second kind of warning once.

## Left to the builder

- Exact Swift types and file split within the pieces above.
- Whether `SelfSignedCertificate` lives in WilcoControl or a new small
  target.
- The page's styling, within the sketch and the no-external-loads rule.
- Whether to send in-progress (`.recognized`) text after all, if testing
  shows the delay before stored lines feels too long. If so, send it as a
  separate event type the page replaces, and say so in the spec.
- How viewer names default (from `navigator.platform` / user agent).
- Activity-log entries for pairing, removal and too-many-wrong-codes (no
  comms text in them).

## Testing

- Package tests for `ViewerHTTP`, `ViewerPairing`, `ViewerPage` (CSP hashes
  match the inline script and style), `ViewerLine` encoding and SSE
  injection, the certificate encoder, the viewers file repair.
- A loopback integration test: start `ViewerServer` on an ephemeral port,
  pair over TLS with `URLSession` trusting the test certificate, read two
  streamed lines, remove the viewer and see the stream close. Bounded with a
  loose timeout (CI runners are slow).
- Guardrail tests updated with reasons in the commit message.
- Manual: Safari on macOS and iOS, Chrome, Firefox; a viewer on Wi-Fi
  sleeping and waking; 20 viewers at once while 32 channels transcribe
  (`wilco-bench` CPU unchanged within noise).
