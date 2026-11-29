# Web Viewer Implementation Plan

> **For agentic workers:** REQUIRED SUB-SKILL: Use superpowers:subagent-driven-development (recommended) or superpowers:executing-plans to implement this plan task-by-task. Steps use checkbox (`- [ ]`) syntax for tracking.

**Goal:** Let people on the show network read the live transcript in a browser, served over HTTPS by the show Mac, after pairing with a code and the operator's Allow.

**Architecture:** Pure logic (line encoding, HTTP parsing and routing, pairing, backlog, subnet checks, the page and its CSP, the paired-viewers file) lives in `WilcoCore` under `Viewer/` and is unit-tested and fuzzed. Sockets, TLS, the certificate and the keychain live in `WilcoControl` (`ViewerServer`, `SelfSignedCertificate`, `ViewerIdentityStore`, `NetworkInterfaces`). The app adds a main-actor `SharingController`, a Settings › Sharing page under This Mac, a status-bar item, and one hand-off call where stored lines are written today.

**Tech Stack:** Swift 6, Network.framework (`NWListener` with TLS), Security.framework (keychain, `SecCertificate`, `SecKey`), CryptoKit (SHA-256, P-256 in tests), Core Image (QR), Swift Testing.

**Spec:** `docs/superpowers/specs/2026-11-29-web-viewer-design.md` (read it first; this plan argues from it).

## Global Constraints

- Deployment target macOS 15 unless the separate macOS 26 plan (`docs/superpowers/plans/2026-11-29-macos-26-minimum.md`) has landed first; use only APIs available on the current target. CI builds with Xcode 26.6.
- No new dependencies. No new entitlements (`entitlementsAreOnlyTheMicrophone` must stay green).
- Swift 6 strict concurrency; fix warnings, don't silence them. No `try!`, `as!`, `fatalError`, `uniqueKeysWithValues` (guardrails).
- No logging of any kind (guardrail *Logging*). No regex on network input (guardrail *Regular expressions*).
- Decode JSON only through `WilcoJSON.decoder()` (guardrail *Decoding files*).
- `NWListener` appears only in `ViewerServer.swift`; `NWConnection` stays allowed only in `OSCSender.swift` plus `ViewerServer.swift` (the server's accepted connections). Widen each guardrail in the same commit as the tests that justify it, and say why in the commit message.
- No CORS header anywhere. No `Strict-Transport-Security`.
- Sharing switch: never persisted as on; off at every launch. Lives under **This Mac**.
- Fixed values: port default `8443` (1024–65535); pairing code 8 characters (Crockford base32), window 300 s; wrong codes ≤ 10/s per sender, excess `429`; ≤ 3 pending requests, each held ≤ 120 s; token 32 random bytes, base64url, stored as SHA-256 hex; cookie `wilco_viewer=<token>; Secure; HttpOnly; SameSite=Strict; Path=/; Max-Age=31536000`; headers ≤ 8 KB; body ≤ 512 B, `POST` only, `Content-Length` required, no chunked bodies; request deadline 10 s; ≤ 32 connections, ≤ 20 streams; outgoing budget 256 KB per stream; keepalive comment every 15 s; `retry: 3000`; backlog 50 lines or 300 s; page keeps ≤ 1,000 lines; paired viewers ≤ 50, names ≤ 64 characters; certificate P-256, ECDSA-SHA256, 825 days, SAN = `<LocalHostName>.local` only, TLS 1.2 minimum.
- Page CSP exactly: `default-src 'none'; script-src 'sha256-<script>'; style-src 'sha256-<style>'; connect-src 'self'; img-src data:; form-action 'none'; frame-ancestors 'none'; base-uri 'none'`.
- Every response: `Cache-Control: no-store`, `X-Content-Type-Options: nosniff`, `Referrer-Policy: no-referrer`, `Connection: close` (except an open stream).
- Don't name the reference app anywhere (code, comments, docs, commits). Run `swift test` locally before pushing (the forbidden-words check only runs here).
- Commits carry no attribution lines.

## Review Focus

1. **The chosen network goes away mid-show** (Wi-Fi switched, cable pulled). Expect the listener to stop, every stream to close, and Settings to say "The network <name> is no longer available"; it never moves to another interface. → Task 10 test `stopsWhenInterfaceDisappears`.
2. **A channel is renamed or deleted while viewers watch.** Expect lines to carry the name at the time of the line; a line whose channel no longer exists shows "Unknown channel" in grey. → Task 1 test `missingChannelIsUnknownAndGray`.
3. **A very long line** (a two-minute monologue, ~20 KB of text). Expect it delivered whole and the viewer not disconnected for it. → Task 1 test `longLineEncodesAsOneEvent`, Task 10 test `longLineIsDelivered`.
4. **Port 8443 already taken** (another app, or a second Wilco). Expect start to fail with a message naming the port and the switch to turn back off, never a crash or a silent half-start. → Task 10 test `portInUseFailsCleanly`.
5. **Viewer's laptop sleeps and wakes, or Wi-Fi blips.** Expect the browser to reconnect with `Last-Event-ID` and get only the lines it missed that are still in the backlog, with no duplicates. → Task 5 test `reconnectGetsOnlyNewerLines`, Task 10 test `reconnectWithLastEventID`.

---

### Task 0: Spike — certificate, keychain and browsers (throwaway)

Proves the main risk before anything is built on it. Code here is thrown away; only the findings are kept.

**Files:**
- Create (not committed): `/Users/ojdavis/.claude/jobs/<job>/tmp/viewer-spike/` — a small Swift command-line package.
- Create (committed): `docs/superpowers/specs/2026-11-29-web-viewer-spike.md` — findings.

- [ ] **Step 1:** In the scratch package, make a P-256 key with `SecKeyCreateRandomKey` (`kSecAttrIsPermanent: true`, `kSecAttrLabel: "Wilco viewer spike"`, login keychain), build a self-signed DER certificate (any quick encoder is fine here), `SecItemAdd` it, fetch the `SecIdentity` with `SecItemCopyMatching(kSecClassIdentity)`, and serve `GET /` plus an SSE `/stream` that emits a line every second from an `NWListener` with TLS (`sec_protocol_options_set_local_identity`, min TLS 1.2), bound with `requiredInterface` to the Mac's Wi-Fi or Ethernet.
- [ ] **Step 2:** Run it and check from another device on the same network. For each of Safari (macOS), Safari (iOS/iPadOS), Chrome, Firefox and Edge, record: warning shown and accepted? stream works? exception still there after the browser restarts? after the device sleeps? Visiting by IP address: what warning? The owner does the device checks; ask them.
- [ ] **Step 3:** Record also: does `SecItemCopyMatching` prompt for keychain access on a second run of the same binary, and after a rebuild? Can a test make an identity without the login keychain (e.g. `SecPKCS12Import` of an in-memory PKCS#12)?
- [ ] **Step 4:** Write the findings file and delete the spike's keychain items (`SecItemDelete` by label).
- [ ] **Step 5: Gate.** If every browser keeps the exception, continue. If any doesn't, stop and bring the owner the options from the design (repeat warnings for that browser, or a trusted certificate download) before Task 7.
- [ ] **Step 6: Commit** the findings file: `git commit -m "Viewer spike: certificate and browser findings"`.

---

### Task 1: `ViewerLine` and the SSE event

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Viewer/ViewerLine.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ViewerLineTests.swift`

**Interfaces:**
- Produces:
  - `public struct ViewerLine: Codable, Equatable, Sendable { public var id: UUID; public var channel: String; public var tint: String; public var text: String; public var time: String; public var voice: String? }`
  - `public init(segment: TranscriptSegment, channel: ChannelConfig?)` — `channel` nil → name `"Unknown channel"`, tint `"gray"`. `time` is ISO 8601 with numeric offset (`2026-11-29T21:04:12-07:00`) in the segment's `timeZone`, or the Mac's current zone when nil.
  - `public static func event(_ line: ViewerLine) -> Data` — exactly `"id: <UUID>\ndata: <json>\n\n"` UTF-8, JSON from `WilcoJSON.encoder()` (no pretty printing).

- [ ] **Step 1: Write the failing tests**

```swift
@Suite("Viewer lines") struct ViewerLineTests {
    @Test func encodesNameTintAndZonedTime() throws { /* segment in "America/Phoenix" at 2026-11-30T04:04:12Z → time == "2026-11-29T21:04:12-07:00", channel == "SM", tint == "blue" */ }
    @Test func missingChannelIsUnknownAndGray() { /* channel: nil → "Unknown channel", "gray" */ }
    @Test func sendsNoKeywordsHighlightsOrConfidence() throws { /* decoded JSON object keys == ["id","channel","tint","text","time","voice"] minus voice when nil */ }
    @Test(arguments: ["a\nb", "a\r\nb", "\ndata: fake\n\n", "event: x\nid: y", "\u{2028}\u{2029}"])
    func speechCannotForgeEvents(_ text: String) {
        let event = String(decoding: ViewerLine.event(line(text: text)), as: UTF8.self)
        #expect(event.components(separatedBy: "\n").count == 4)   // id, data, "", ""
        #expect(event.hasPrefix("id: ") && event.hasSuffix("\n\n"))
    }
    @Test func longLineEncodesAsOneEvent() { /* 20_000-character text → one event, 4 newline-separated parts, decodes back to same text */ }
}
```

- [ ] **Step 2:** Run `cd Packages/WilcoCore && swift test --filter ViewerLineTests`. Expected: FAIL, `ViewerLine` not found.
- [ ] **Step 3:** Implement `ViewerLine.swift`. Format `time` with `ISO8601DateFormatter` (`.withInternetDateTime`, `timeZone` set). SSE splits lines only on CR and LF, which `JSONEncoder` always escapes; U+2028/U+2029 may pass through raw and that is harmless, so the test counts only `\n`-separated parts and also asserts no raw `\r` in the event.
- [ ] **Step 4:** Run the tests. Expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "Viewer: line format and SSE event"`.

---

### Task 2: Subnets and allowed hosts

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Viewer/IPv4Subnet.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/IPv4SubnetTests.swift`

**Interfaces:**
- Produces:
  - `public struct IPv4Subnet: Equatable, Sendable { public init?(address: String, netmask: String); public let address: String; public func contains(_ address: String) -> Bool }` — parse with `inet_pton(AF_INET)` (dotted quad only; reject `134744072`, `010.8.8.8`-style via `inet_pton`, which refuses them).
  - `public static func allowedHosts(localHostName: String, address: String, port: UInt16) -> Set<String>` on `IPv4Subnet` — `["<name>.local:<port>", "<address>:<port>"]`, lowercased.
  - `public static func isLinkLocalIPv6(_ address: String) -> Bool` on `IPv4Subnet` — `fe80::/10` via `inet_pton(AF_INET6)`, after stripping any `%scope` suffix. (Spike finding: browsers reach `<name>.local` over the interface's IPv6 link-local address.) Test `linkLocalIPv6` (`"fe80::1%en0"`, `"FE80::abcd"` true; `"fe00::1"`, `"2001:db8::1"`, `"::1"`, `"10.0.0.1"` false).

- [ ] **Step 1: Write the failing tests**: `containsSameSubnet` (`10.0.1.20/255.255.255.0` contains `10.0.1.99`, not `10.0.2.1`); `rejectsOddForms` (`init?` nil for `"134744072"`, `"010.0.1.20"`, `"::1"`, `""`; `contains("10.0.1.256") == false`); `allowedHostsAreNameAndAddressWithPort` (`allowedHosts("Show-Mac", "10.0.1.20", 8443) == ["show-mac.local:8443", "10.0.1.20:8443"]`).
- [ ] **Step 2:** Run `swift test --filter IPv4SubnetTests`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "Viewer: IPv4 subnet check and allowed hosts"`.

---

### Task 3: `ViewerHTTP` — parse, route, respond

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Viewer/ViewerHTTP.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ViewerHTTPTests.swift`

**Interfaces:**
- Consumes: nothing.
- Produces:
  - `public struct ViewerRequest: Equatable, Sendable { public var method: String; public var path: String; public var headers: [String: String] /* lowercased names; repeated header → reject */; public var body: Data }`
  - `public enum ViewerParse: Equatable, Sendable { case needMore; case request(ViewerRequest, consumed: Int); case reject(status: Int) }`
  - `public enum ViewerHTTP { public static let headerLimit = 8192; public static let bodyLimit = 512; public static let headerCountLimit = 64; public static func parse(_ buffer: Data) -> ViewerParse }`
  - `public enum ViewerRoute: Equatable, Sendable { case page, me, pair, stream, unpair }` (`GET /me` → `204` with a valid cookie, else `401`; no body). Add this route to the spec's route table in Task 13.
  - `public static func route(_ request: ViewerRequest, allowedHosts: Set<String>, origins: Set<String>) -> Result<ViewerRoute, ViewerRejection>` where `public struct ViewerRejection: Error, Equatable { public var status: Int }`. Order: unknown path → 404; wrong method for a known path → 405; `Host` not in `allowedHosts` (case-insensitive) → 421; `POST` without `Origin` in `origins` (`https://` + each allowed host) → 403.
  - `public static func token(from request: ViewerRequest) -> String?` — value of `wilco_viewer` in `Cookie`.
  - `public static func response(status: Int, contentType: String? = nil, extraHeaders: [(String, String)] = [], body: Data = Data()) -> Data` — adds the four common headers and `Content-Length`.
  - `public static func streamHead() -> Data` — `200`, `Content-Type: text/event-stream`, `Cache-Control: no-store`, the other common headers, no `Content-Length`, no `Connection: close`, then `retry: 3000\n\n`.

- [ ] **Step 1: Write the failing tests**

```swift
@Suite("Viewer HTTP") struct ViewerHTTPTests {
    @Test func parsesGetWithHeaders()            // "GET / HTTP/1.1\r\nHost: a:1\r\n\r\n" → .request(path "/", headers["host"] == "a:1", consumed == byte count)
    @Test func waitsForMore()                    // partial headers → .needMore; POST with Content-Length 10 and 4 body bytes → .needMore
    @Test func rejectsOversizedHeaders()         // 8193 bytes without "\r\n\r\n" → .reject(431)
    @Test func rejectsBodyOverLimit()            // Content-Length: 513 → .reject(413)
    @Test func rejectsBodyOnGetAndChunked()      // GET with Content-Length 1 → 400; Transfer-Encoding: chunked → 400; POST without Content-Length → 411
    @Test func rejectsRepeatedHeaderAndTooMany() // two Host headers → 400; 65 headers → 431
    @Test func rejectsBadRequestLine()           // "GET /\r\n\r\n", "GET / HTTP/2\r\n\r\n", NUL in path, non-UTF-8 → 400
    @Test func routes()                          // GET / → .page; GET /me → .me; POST /pair → .pair; GET /stream → .stream; POST /unpair → .unpair
    @Test func routeRejections()                 // GET /x → 404; PUT / → 405; Host evil.example:8443 → 421; POST /pair Origin https://evil.example → 403; POST without Origin → 403
    @Test func readsTokenFromCookie()            // "Cookie: a=b; wilco_viewer=XYZ" → "XYZ"
    @Test func responsesCarrySafetyHeadersAndNoCORS() // response(204) contains the four headers, no "Access-Control", no "Strict-Transport"
    @Test func survivesRandomBytes()             // 2,000 random buffers (seeded generator, 0–9,000 bytes) never trap and never return .request with headers > limit
}
```

- [ ] **Step 2:** Run `swift test --filter ViewerHTTPTests`. Expected: FAIL.
- [ ] **Step 3:** Implement. Byte-level scan for `\r\n\r\n` within `headerLimit`; split lines by `\r\n`; header name/value split at the first `:`; trim spaces; `Content-Length` parsed as `Int` with digits only, no sign. No regex.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "Viewer: bounded HTTP parser, router and responses"`.

---

### Task 4: Pairing, tokens and the paired-viewers file

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Viewer/ViewerPairing.swift`, `Packages/WilcoCore/Sources/WilcoCore/Viewer/PairedViewers.swift`
- Modify: `Packages/WilcoCore/Sources/WilcoCore/Persistence/DataLocations.swift` (add `public static var viewers: URL { root.appending(path: "Viewers.json") }`), `Packages/WilcoCore/Sources/WilcoCore/Persistence/FileRepair.swift` (add `extension PairedViewers { mutating func repair() }`)
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ViewerPairingTests.swift`, `Packages/WilcoCore/Tests/WilcoCoreTests/HostileInputTests.swift` (add a case)

**Interfaces:**
- Produces:
  - `public struct PairedViewer: Codable, Equatable, Identifiable, Sendable { public var id: UUID; public var name: String; public var tokenHash: String; public var paired: Date; public var lastSeen: Date? }`
  - `public struct PairedViewers: Codable, Equatable, Sendable { public var viewers: [PairedViewer]; public static let limit = 50; public static let nameLimit = 64; public func viewer(forToken token: String) -> PairedViewer? /* hash then constant-time compare against each */; public static func load(from: URL) -> PairedViewers /* missing or bad → empty, repaired */; public func save(to: URL) throws /* atomic, 0600 */ }`
  - `public enum ViewerToken { public static func make() -> String /* 32 bytes SecRandomCopyBytes → base64url, no padding */; public static func hash(_ token: String) -> String /* SHA-256 lowercase hex */ }`
  - `public struct PendingPairing: Equatable, Identifiable, Sendable { public var id: UUID; public var name: String; public var address: String; public var asked: Date }`
  - `public enum PairSubmit: Equatable, Sendable { case noWindow, wrongCode, throttled, tooManyPending, pending(PendingPairing) }`
  - `public struct ViewerPairing: Sendable` with `public init()`; `public private(set) var code: String?`; `public private(set) var pending: [PendingPairing]`; `public mutating func open(code: String, now: Date)`; `public mutating func close()`; `public mutating func submit(code: String, name: String, address: String, now: Date) -> PairSubmit`; `public mutating func decide(_ id: UUID, allow: Bool, token: String, now: Date) -> PairedViewer?` (allow → returns viewer with hashed token, closes window, clears other pending; deny → removes that one, window stays); `public mutating func expire(now: Date) -> [UUID] /* pending older than 120 s, and closes window after 300 s */`; `public static func newCode() -> String /* 8 characters, Crockford base32, SecRandomCopyBytes, uniform (low 5 bits of each byte) */`.
  - Constants: `windowSeconds = 300`, `pendingSeconds = 120`, `pendingLimit = 3`, `wrongPerSecond = 10`.
  - Name cleaning: trim, drop control characters, cut to 64; empty → `"Browser"`.

- [ ] **Step 1: Write the failing tests**: `noCodeWithoutWindow`; `wrongCodeNeverClosesWindow` (100 wrong codes spread over 20 s → code still set, then right code → `.pending`); `wrongCodesAreThrottled` (11th wrong code within the same second → `.throttled`; a right code in that second is also `.throttled`); `atMostThreePending` (4th right-code submit → `.tooManyPending`); `allowMakesViewerAndClosesWindow` (returned viewer's `tokenHash == ViewerToken.hash(token)`, `code == nil`, `pending.isEmpty`); `denyKeepsWindowOpen`; `pendingExpiresAfter120Seconds`; `windowClosesAfter300Seconds`; `codesAreEightCrockfordSymbols` (1,000 codes all 8 Crockford base32 characters, more than 900 distinct); `tokensAreUniqueAndHashed` (two `make()` differ, 43 characters, `hash` is 64 lowercase hex); `viewerLookupByToken`; `namesAreCleaned` (`"  iPad\u{0}\n"` → `"iPad"`, 100 × "a" → 64, `""` → `"Browser"`); `savesAndLoadsRoundTrip` (temp dir, file mode 0600).
- [ ] **Step 2: Add hostile-file case** in `HostileInputTests`: `pairedViewersFileIsRepaired` — 80 entries with repeated IDs, a 10,000-character name, a `tokenHash` of `"zz"`, a far-future `lastSeen` → after `load`: ≤ 50 entries, unique IDs, names ≤ 64, entries with a non-64-hex hash dropped; garbage bytes → empty.
- [ ] **Step 3:** Run `swift test --filter "ViewerPairingTests|HostileInputTests"`. Expected: FAIL.
- [ ] **Step 4:** Implement. Hex check by characters, not regex.
- [ ] **Step 5:** Run. Expected: PASS.
- [ ] **Step 6: Commit** `git commit -m "Viewer: pairing with approval, tokens and the paired-viewers file"`.

---

### Task 5: Backlog ring

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Viewer/ViewerBacklog.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ViewerBacklogTests.swift`

**Interfaces:**
- Consumes: `ViewerLine` (Task 1).
- Produces: `public struct ViewerBacklog: Sendable { public static let lineLimit = 50; public static let seconds: TimeInterval = 300; public init(); public mutating func append(_ line: ViewerLine, at: Date); public func lines(after lastID: UUID?, now: Date) -> [ViewerLine]; public mutating func clear() }`. `lastID` nil → all lines younger than 300 s (≤ 50); known id → only younger lines after it; unknown id → `[]`.

- [ ] **Step 1: Write the failing tests**: `freshOpenGetsLastFifty` (60 appended → 50, oldest dropped); `oldLinesAgeOut` (line at t, asked at t+301 → excluded); `reconnectGetsOnlyNewerLines` (10 lines, after id #7 → #8–#10); `unknownIDGetsNothing`; `clearEmpties`.
- [ ] **Step 2:** Run `swift test --filter ViewerBacklogTests`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "Viewer: in-memory backlog for new and reconnecting viewers"`.

---

### Task 6: The page and its CSP

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoCore/Viewer/ViewerPage.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/ViewerPageTests.swift`

**Interfaces:**
- Produces: `public enum ViewerPage { public static let style: String; public static let script: String; public static let html: String /* contains <style>style</style> and <script>script</script> verbatim */; public static let contentSecurityPolicy: String; public static func response() -> Data /* ViewerHTTP.response(200, "text/html; charset=utf-8", [("Content-Security-Policy", csp)], html) */ }`.
- Page behaviour (from the design's "The page"): pair state (code + name fields, name defaulted from `navigator.userAgentData?.platform ?? navigator.platform`; `fetch("/pair", {method:"POST", body: JSON})`, shows "Waiting for the show Mac to allow this device…" until the reply; `204` → live state; `403` → "Not allowed"; `429` → "Too many requests, try again in a moment"); on load the page calls `GET /me` (`204` paired, `401` not) to choose its state, since `EventSource` can't read status codes; live state (`EventSource("/stream")`; on an `error` the page calls `/me` again and shows the pair form on `401`; a removed viewer first receives `event: removed`, and the page shows "Removed by the operator" and the pair form); newest at bottom; auto-scroll unless scrolled up or paused; "New lines ↓" button; channel filter in `localStorage` key `wilco.channels`; ≤ 1,000 rows; dedupe by `id`; tint table for the 11 `ChannelTint` cases, unknown → gray; light/dark via `prefers-color-scheme`; "Forget this device" → `POST /unpair` then pair form. Time shown as the `HH:mm:ss` part of `time` (the show Mac's local time), no conversion.
- Add to `ViewerHTTP` the event `public static func removedEvent() -> Data` = `"event: removed\ndata: {}\n\n"`.

- [ ] **Step 1: Write the failing tests**: `cspHashesMatchInlineCode` (compute SHA-256 base64 of `script` and `style`, assert CSP equals the exact Global Constraints string); `htmlEmbedsExactlyOneScriptAndStyle`; `noExternalReferences` (`html` contains no `http://`, `https://`, `//` in `src`/`href`, `@import`, `url(` other than `data:`); `noUnsafeDOMSinks` (`script` contains none of `innerHTML`, `outerHTML`, `insertAdjacentHTML`, `document.write`, `eval(`, `new Function`, `on` + letters `=` in `html` attributes); `everyTintHasAColour` (each `ChannelTint.allCases.rawValue` appears in `script`).
- [ ] **Step 2:** Run `swift test --filter ViewerPageTests`. Expected: FAIL.
- [ ] **Step 3:** Implement the page. Keep the script small (≈ 200 lines). Build rows with `document.createElement` + `textContent`.
- [ ] **Step 4:** Run. Expected: PASS. Then write the HTML to the job's tmp dir, open it in Safari with a stub stream if needed, and screenshot both states for the owner.
- [ ] **Step 5: Commit** `git commit -m "Viewer: self-contained page with hash-based CSP"`.

---

### Task 7: DER encoder and self-signed certificate

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoControl/DER.swift`, `Packages/WilcoCore/Sources/WilcoControl/SelfSignedCertificate.swift`
- Test: `Packages/WilcoCore/Tests/WilcoControlTests/SelfSignedCertificateTests.swift`

**Interfaces:**
- Produces:
  - `enum DER` (internal): `sequence`, `set`, `integer(Data)`, `oid([UInt])`, `utf8String`, `printableString`, `utcTime(Date)`, `generalizedTime(Date)`, `bitString(Data)`, `octetString`, `boolean`, `contextSpecific(tag:constructed:_:)`, all returning `Data` with correct long-form lengths.
  - `public protocol CertificateSigner: Sendable { var publicKeyX963: Data { get }; func sign(_ message: Data) throws -> Data /* DER ECDSA signature over SHA-256 of message */ }`
  - `public struct SelfSignedCertificate { public static func make(commonName: String, dnsName: String, notBefore: Date, days: Int = 825, serial: Data, signer: CertificateSigner) throws -> Data /* DER */; public static func fingerprint(_ der: Data) -> String /* SHA-256, uppercase hex pairs joined by ":" */ }`
  - Certificate contents: v3, serial (16 random bytes, top bit cleared), `ecdsa-with-SHA256` (1.2.840.10045.4.3.2), subject = issuer = `CN=<commonName>`, validity notBefore − 1 day … +`days`, SPKI `id-ecPublicKey` + `prime256v1`, extensions: basicConstraints CA:false (critical), keyUsage digitalSignature (critical), extKeyUsage serverAuth, subjectAltName dNSName.

- [ ] **Step 1: Write the failing tests** (with a test-only `CryptoKitSigner` wrapping `P256.Signing.PrivateKey`): `systemParsesCertificate` (`SecCertificateCreateWithData` non-nil; `SecCertificateCopySubjectSummary == "Wilco on Show-Mac"`); `publicKeyMatches` (`SecCertificateCopyKey` external representation == signer's x963); `signatureVerifies` (split TBS and signature from the DER, `SecKeyVerifySignature(.ecdsaSignatureMessageX962SHA256)` true); `sanAndValidity` (`SecCertificateCopyValues` or manual DER walk: SAN contains `show-mac.local`, not-after − not-before == 826 days); `derLengths` (`DER.octetString` of 0, 127, 128, 255, 256, 65,536 bytes has the correct length prefix); `fingerprintFormat` (95 characters, 32 pairs).
- [ ] **Step 2:** Run `swift test --filter SelfSignedCertificateTests`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "Viewer: hand-built self-signed certificate"`.

---

### Task 8: Keychain identity store

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoControl/ViewerIdentityStore.swift`
- Test: `Packages/WilcoCore/Tests/WilcoControlTests/ViewerIdentityStoreTests.swift`

**Interfaces:**
- Consumes: `SelfSignedCertificate`, `CertificateSigner` (Task 7).
- Produces: `public struct ViewerIdentity: @unchecked Sendable { public let identity: SecIdentity; public let fingerprint: String; public let dnsName: String }`; `public struct ViewerIdentityStore: Sendable { public init(label: String = "Wilco viewer"); public func loadOrCreate(localHostName: String) throws -> ViewerIdentity /* remakes when the stored certificate's SAN differs from "<name>.local" */; public func remake(localHostName: String) throws -> ViewerIdentity; public func delete() }`. A `SecKey`-backed `CertificateSigner` (key `kSecAttrIsPermanent`, label, `kSecAttrKeyTypeECSECPrimeRandom`, 256 bits, `.ecdsaSignatureMessageX962SHA256`).

- [ ] **Step 1: Write the failing tests**, gated `@Suite(.enabled(if: ProcessInfo.processInfo.environment["WILCO_KEYCHAIN_TESTS"] == "1"))`, with a unique label per test and `delete()` in cleanup: `createsThenLoadsSameIdentity` (same fingerprint twice); `remakesWhenNameChanges` (different fingerprint, SAN `other.local`); `remakeReplaces`; `deleteRemovesEverything` (no `kSecClassKey`/`kSecClassCertificate` left with the label).
- [ ] **Step 2:** Run `WILCO_KEYCHAIN_TESTS=1 swift test --filter ViewerIdentityStoreTests`. Expected: FAIL.
- [ ] **Step 3:** Implement, following `docs/superpowers/specs/2026-11-29-web-viewer-spike.md` "Identity lookup" and its gotchas exactly: never look up an identity by label (it can return an unrelated identity and trigger a password prompt); find the private key by `kSecAttrApplicationLabel`, then the certificate, then `SecIdentityCreateWithCertificate`. Expect one keychain prompt on the first signature after any rebuild of an ad-hoc-signed binary (developer builds only).
- [ ] **Step 4:** Run with the variable. Expected: PASS. Run without: suite skipped.
- [ ] **Step 5:** Add a line to `CLAUDE.md` Build and test: "`WILCO_KEYCHAIN_TESTS=1 swift test` runs the viewer's keychain tests (they add and delete items in the login keychain)."
- [ ] **Step 6: Commit** `git commit -m "Viewer: certificate identity in the login keychain"`.

---

### Task 9: Network interfaces

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoControl/NetworkInterfaces.swift`
- Test: `Packages/WilcoCore/Tests/WilcoControlTests/NetworkInterfacesTests.swift`

**Interfaces:**
- Consumes: `IPv4Subnet` (Task 2).
- Produces: `public struct LocalInterface: Equatable, Hashable, Sendable, Identifiable { public var id: String /* BSD name, "en0" */; public var displayName: String /* "Ethernet", "Wi-Fi", else the BSD name */; public var subnet: IPv4Subnet }`; `public enum NetworkInterfaces { public static func current() -> [LocalInterface] /* getifaddrs; IPv4, IFF_UP & IFF_RUNNING, not loopback, not utun*/awdl*/llw*/bridge* */; public static func localHostName() -> String /* SCDynamicStoreCopyLocalHostName, fallback "Mac" */ }`. Display names from `NWPathMonitor` interface types are optional; BSD name is enough if simpler.

- [ ] **Step 1: Write the failing tests**: `listsOnlyUsableIPv4` (every result has a non-empty id not starting with `lo`, `utun`, `awdl`, `llw`; `subnet.contains(subnet.address)`); `localHostNameIsNotEmpty`.
- [ ] **Step 2:** Run `swift test --filter NetworkInterfacesTests`. Expected: FAIL.
- [ ] **Step 3:** Implement.
- [ ] **Step 4:** Run. Expected: PASS.
- [ ] **Step 5: Commit** `git commit -m "Viewer: list this Mac's usable networks"`.

---

### Task 10: `ViewerServer`

**Files:**
- Create: `Packages/WilcoCore/Sources/WilcoControl/ViewerServer.swift`
- Modify: `Packages/WilcoCore/Tests/WilcoCoreTests/SecurityGuardrailTests.swift` (allow `ViewerServer.swift` in *Listening on the network* and *Outbound sockets*; update the two `why` texts to name the viewer rules)
- Test: `Packages/WilcoCore/Tests/WilcoControlTests/ViewerServerTests.swift`

**Interfaces:**
- Consumes: Tasks 1–5, 6 (`ViewerPage.response()`, `ViewerHTTP.removedEvent()`), 8 (`ViewerIdentity`), 9 (`LocalInterface`).
- Produces:
  - `public struct ViewerServerConfiguration: Sendable { public var port: UInt16 = 8443; public var interface: LocalInterface; public var localHostName: String }`
  - `public struct ViewerStatus: Equatable, Sendable, Identifiable { public var id: UUID; public var name: String; public var connected: Bool; public var lastSeen: Date? }`
  - `public enum ViewerServerEvent: Sendable { case started(port: UInt16); case stopped(reason: String?); case pairingRequest(PendingPairing); case pairingChanged(code: String?, pending: [PendingPairing]); case viewers([ViewerStatus]); case notice(String) /* "Pairing request from 10.0.1.40 expired", never comms text */ }`
  - `public final class ViewerServer: @unchecked Sendable` — every mutable property touched only on its private serial `DispatchQueue` (document this at the top). `public init(configuration:identity:viewersFile: URL, now: @escaping @Sendable () -> Date = Date.init, events: @escaping @Sendable (ViewerServerEvent) -> Void)`; `public func start()` (failure → `.stopped(reason:)` naming the port, e.g. "Port 8443 is in use"); `public func stop()`; `public func publish(_ line: ViewerLine)` (async onto the queue, returns at once); `public func clearBacklog()`; `public func openPairing() -> Void` (code arrives in `.pairingChanged`); `public func closePairing()`; `public func decide(_ id: UUID, allow: Bool)`; `public func remove(_ viewerID: UUID)` (send `removedEvent`, close its streams, save file); `public func removeAll()`; `public func interfacesChanged(_ available: [LocalInterface])` (chosen one missing → stop with reason "The network <displayName> is no longer available").
  - Behaviour: `NWParameters(tls:)` with the identity, TLS 1.2 min; `requiredInterface` from an `NWPathMonitor` lookup by BSD name; `acceptLocalOnly` stays false (we check ourselves); on new connection: check the connection's path uses the chosen interface AND the remote host is either in `interface.subnet` or `IPv4Subnet.isLinkLocalIPv6` (with scope = the chosen interface), else cancel before reading; connection cap 32 / stream cap 20 (close at once beyond); 10 s deadline per request; read in chunks into a buffer capped at `headerLimit + bodyLimit`; parse with `ViewerHTTP.parse`; route; `/pair` decodes `{"code","name"}` via `WilcoJSON.decoder()`, calls `ViewerPairing.submit`, holds the connection until `decide` or expiry, then `204` + `Set-Cookie` / `403` / `429`; `/stream` requires a token matching `PairedViewers`, else `401`; writes `streamHead()`, then `ViewerBacklog.lines(after: Last-Event-ID)`, then live events; bytes queued but not yet acknowledged by `send` completion tracked per stream, over 256 KB → cancel; keepalive `": keepalive\n\n"` every 15 s; any bytes received on an open stream beyond 8 KB → cancel; `/unpair` removes the token's viewer → `204`; `lastSeen` updated on stream open and close; viewers file saved on change. A 1 s timer drives `ViewerPairing.expire`.
  - Activity notices never include comms text.

- [ ] **Step 1: Write the failing tests.** Run the server on `127.0.0.1` via a loopback `LocalInterface` built in the test (`id: "lo0"`, subnet `127.0.0.1/255.0.0.0`) and an ephemeral port (`port: 0`, read back from `.started`); identity from a test-only fixture `Packages/WilcoCore/Tests/WilcoControlTests/Fixtures/viewer-test-identity.p12` (made once with `openssl req` + `openssl pkcs12 -export`, password `wilco-test`, with a README line saying it is a throwaway test key), loaded with `SecPKCS12Import(…, kSecImportToMemoryOnly: true)` — the spike proved this works without the keychain, so these tests are not gated. Add the fixture as a test resource in `Package.swift`. Client: `NWConnection` with TLS that trusts the test certificate via `sec_protocol_options_set_verify_block` checking the fingerprint. Bound every wait at 30 s.
  - `meReportsPairing` (`GET /me` → `401` without cookie, `204` with)
  - `pairsAfterAllowAndStreamsLines` (POST /pair right code → `.pairingRequest` → `decide(allow: true)` → `204` + cookie; GET /stream with cookie → `publish` two lines → both events read in order)
  - `wrongCodeIs403AndWindowStaysOpen`; `denyIs403`
  - `streamWithoutTokenIs401`
  - `removeSendsRemovedAndCloses`
  - `reconnectWithLastEventID` (publish 5, reconnect with `Last-Event-ID` of #3 → #4, #5 only)
  - `longLineIsDelivered` (20 KB text arrives intact, stream still open)
  - `slowViewerIsDropped` (client never reads; publish 400 KB of lines → its connection ends; a second, reading client still receives)
  - `slowlorisIsClosed` (send "GET / HTT" and stop → closed within 10 s + slack; use an injected deadline of 1 s via an internal init parameter so the test is quick)
  - `tooManyConnectionsAreClosed` (open 33 → the 33rd closes at once)
  - `wrongHostIs421`
  - `portInUseFailsCleanly` (two servers on the same fixed free port → second emits `.stopped(reason:)` containing the port number)
  - `stopsWhenInterfaceDisappears` (`interfacesChanged([])` → `.stopped(reason:)` mentioning the name; open stream closed)
  - `publishNeverBlocks` (with 20 non-reading streams, 1,000 `publish` calls return in < 1 s total)
- [ ] **Step 2:** Run `swift test --filter ViewerServerTests`. Expected: FAIL (and guardrail test failing once the file exists, until Step 4).
- [ ] **Step 3:** Implement `ViewerServer.swift`.
- [ ] **Step 4:** Widen the two guardrails to `["OSCSender.swift", "ViewerServer.swift"]` and `["ViewerServer.swift"]`.
- [ ] **Step 5:** Run `swift test`. Expected: all PASS, including `SecurityGuardrailTests`.
- [ ] **Step 6: Commit** `git commit -m "Viewer: HTTPS server with pairing, streams and limits" -m "Listening guardrail now allows ViewerServer.swift: it is off by default, bound to one chosen interface, pairs with code plus approval, and caps sizes, connections and time (security model 4.4; tests in ViewerServerTests)."`

---

### Task 11: App wiring — `SharingController`, line hand-off, status bar

**Files:**
- Create: `Wilco/Sharing/SharingController.swift`
- Modify: `Wilco/AppModel.swift` (own a `SharingController`; in `write(_:)` after appending, call `sharing.publish(segment, show: document)`; when capture stops, `sharing.clearBacklog()`), `Wilco/Capture/CaptureStatusBar.swift` (item "Sharing · N viewers", shown only while on; click opens Settings › Sharing)
- Create: `Packages/WilcoCore/Sources/WilcoCore/Settings/SharingPreferences.swift`
- Test: `Packages/WilcoCore/Tests/WilcoCoreTests/SharingPreferencesTests.swift` (import already forces `networkEnabled` off — `HostileInputTests`; the switch itself is never stored, tested here)

**Interfaces:**
- Consumes: `ViewerServer`, `ViewerIdentityStore`, `NetworkInterfaces`, `ViewerLine(segment:channel:)`.
- Produces (main actor, `@Observable`): `var isOn: Bool` (set → start/stop; never stored), `var port: UInt16` and `var interfaceID: String?` (stored in `UserDefaults` keys `sharing.port`, `sharing.interface`), `var interfaces: [LocalInterface]` (kept current with `NWPathMonitor` → `server.interfacesChanged`), `var code: String?`, `var pending: [PendingPairing]`, `var viewers: [ViewerStatus]`, `var fingerprint: String?`, `var message: String?`, `var address: String?` / `var ipAddress: String?`, `func publish(_ segment: TranscriptSegment, show: ShowDocument)`, `func clearBacklog()`, `func pair()`, `func allow(_ id: UUID)`, `func deny(_ id: UUID)`, `func remove(_ id: UUID)`, `func removeAll()`, `func makeNewCertificate()`. Identity load happens off the main actor.
- Put `SharingPreferences` (port and interface `UserDefaults` read/write, clamped 1024–65535) in WilcoCore `Settings/` with a small test, like `GeneralPreferences`.

- [ ] **Step 1: Write the failing test** for `SharingPreferences` (`portDefaultsTo8443`, `portIsClamped` 80 → 1024, 70000 → 65535, `neverStoresOn` — no key containing "enabled"/"on").
- [ ] **Step 2:** Run `swift test --filter SharingPreferences`. Expected: FAIL.
- [ ] **Step 3:** Implement `SharingPreferences`, `SharingController`, the `AppModel` hook and the status-bar item.
- [ ] **Step 4:** Run `swift test` and the app build command from CLAUDE.md. Expected: PASS, `** BUILD SUCCEEDED **`, no warnings in new files.
- [ ] **Step 5: Commit** `git commit -m "Sharing: controller, line hand-off and status-bar item"`.

---

### Task 12: Settings › Sharing

**Files:**
- Modify: `Packages/WilcoCore/Sources/WilcoCore/Settings/SettingsPage.swift` (add `case sharing`, group `.mac`, title "Sharing", after `.learning`), `Packages/WilcoCore/Sources/WilcoCore/Settings/SettingsIndex.swift` (entries: "Share the live transcript", "Pair a viewer", "Viewers", "Sharing port", "Sharing network", "Certificate fingerprint", keywords "browser", "web", "network", "peer", "iPad"), `Wilco/Settings/SettingsSidebar.swift` (icon `dot.radiowaves.left.and.right`, colour `.blue`), `Wilco/Settings/SettingsPageHeader.swift` (caption "Let people on this network read the transcript in a browser."), `Wilco/Settings/SettingsView.swift` (route)
- Create: `Wilco/Settings/SharingSettingsView.swift`
- Test: existing `SettingsIndex`/`SettingsPage` tests (add `sharingIsOnThisMac`, `searchFindsSharing` for "browser" and "pair")

**Interfaces:**
- Consumes: `SharingController` (Task 11).
- Layout from the design sketch: switch + caption; Network picker (disabled while on); address with Copy, IP address line, QR (`CIQRCodeGenerator`, `.local` address only); fingerprint with ⓘ and Make New Certificate; Pair a Viewer… with code and countdown; pending requests each showing name, IP and "Check this is the device's address", with Deny / Allow; viewer list with Remove and Remove All; port field. Everything visible, no hover-only controls (standing preference). Messages from `SharingController.message` shown inline.

- [ ] **Step 1: Write the failing tests** `sharingIsOnThisMac`, `searchFindsSharing`.
- [ ] **Step 2:** Run `swift test --filter Settings`. Expected: FAIL.
- [ ] **Step 3:** Implement the page enum case, index, sidebar, header and view.
- [ ] **Step 4:** Run `swift test` and the app build. Expected: PASS / BUILD SUCCEEDED. Launch the app, open Settings › Sharing, `screencapture` it, and check it against the sketch (off, on with no viewers, pairing with a pending request).
- [ ] **Step 5: Commit** `git commit -m "Settings: Sharing page under This Mac"`.

---

### Task 13: Info.plist, spec and security model

**Files:**
- Modify: `Config/Info.plist` (remove `NSBonjourServices`; `NSLocalNetworkUsageDescription` → "Wilco sends OSC and HTTP show-control messages to consoles on your local network, and can share the live transcript with browsers on a network you choose."), `Packages/WilcoCore/Tests/WilcoCoreTests/SecurityGuardrailTests.swift` (`infoPlistOpensNoNewDoors`: expect `NSBonjourServices == nil`)
- Modify docs: `docs/SPEC.md` §5 Settings list (Sharing in This Mac; remove "Network (peers)" from "would join This Show"), §10.4 (keep the reference app's protocol as evidence; add "Wilco replaces it with a browser viewer" and the SSE / `ViewerLine` format, routes and limits), §12.1 (rewrite the peer bullet for the viewer), §13 (remove the self-filtering question); `docs/SECURITY-MODEL.md` §4.4 (replace the peer bullet with the viewer rules; update "Wilco has no listener…" to name the viewer), §7 (add the design's known limits), §8 (rows for any real findings from the security review); `README.md` status table (viewer "tested"); `CLAUDE.md` Security bullet "Network listeners (MCP server, peer sharing)" → "(MCP server, browser viewer)".

- [ ] **Step 1:** Change the guardrail expectation first; run `swift test --filter SecurityGuardrailTests`. Expected: FAIL on `infoPlistOpensNoNewDoors`.
- [ ] **Step 2:** Edit `Info.plist`. Run again. Expected: PASS.
- [ ] **Step 3:** Edit the docs.
- [ ] **Step 4:** Run `swift test` (full, includes forbidden words) and the app build. Expected: PASS / BUILD SUCCEEDED.
- [ ] **Step 5: Commit** `git commit -m "Docs and Info.plist: browser viewer replaces peer sharing"`.

---

### Task 14: Security review and manual check

- [ ] **Step 1:** Run `/security-review`. If it fails for lack of `origin/HEAD` or ignores the worktree (known), walk the §5 checklist by hand against the diff `git diff main...HEAD` and say so. Fix findings with regression tests; add §8 rows.
- [ ] **Step 2:** Manual, with the owner (this is what makes it "verified", not "tested"): pair Safari on macOS and iOS, Chrome, Firefox, Edge; allow and deny; remove a viewer mid-stream; sleep a viewer and wake it; switch the chosen Wi-Fi off; 20 browser tabs while 32 channels run (`wilco-bench` CPU within noise of without).
- [ ] **Step 3:** Record results in `docs/PROGRESS.md` at session end (via `/endsession`).
