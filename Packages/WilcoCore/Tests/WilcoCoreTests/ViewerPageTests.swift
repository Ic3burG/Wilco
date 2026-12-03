import CryptoKit
import Foundation
import Testing
@testable import WilcoCore

@Suite("Viewer page") struct ViewerPageTests {
    private func hash(_ text: String) -> String {
        Data(SHA256.hash(data: Data(text.utf8))).base64EncodedString()
    }

    private func count(_ needle: String, in text: String) -> Int {
        text.components(separatedBy: needle).count - 1
    }

    private func matches(_ pattern: String, in text: String) throws -> Bool {
        let expression = try NSRegularExpression(pattern: pattern, options: [.caseInsensitive])
        return expression.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil
    }

    /// The page with the script and style bodies cut out, so only markup is left.
    private var markup: String {
        ViewerPage.html
            .replacingOccurrences(of: ViewerPage.script, with: "")
            .replacingOccurrences(of: ViewerPage.style, with: "")
    }

    @Test func cspHashesMatchInlineCode() {
        let expected = "default-src 'none'; script-src 'sha256-\(hash(ViewerPage.script))'; "
            + "style-src 'sha256-\(hash(ViewerPage.style))'; connect-src 'self'; img-src data:; "
            + "form-action 'none'; frame-ancestors 'none'; base-uri 'none'"
        #expect(ViewerPage.contentSecurityPolicy == expected)
    }

    @Test func htmlEmbedsExactlyOneScriptAndStyle() {
        let html = ViewerPage.html
        #expect(count("<script", in: html) == 1)
        #expect(count("<style", in: html) == 1)
        #expect(html.contains("<script>\(ViewerPage.script)</script>"))
        #expect(html.contains("<style>\(ViewerPage.style)</style>"))
        #expect(!ViewerPage.script.lowercased().contains("</script"))
        #expect(!ViewerPage.style.lowercased().contains("</style"))
        #expect(html.hasPrefix("<!DOCTYPE html>"))
        #expect(html.contains("<meta charset=\"utf-8\">"))
    }

    @Test func noExternalReferences() throws {
        let html = ViewerPage.html.lowercased()
        #expect(!html.contains("http://"))
        #expect(!html.contains("https://"))
        #expect(!html.contains("@import"))
        #expect(!html.contains("<link"))
        #expect(!html.contains("<img"))
        #expect(!html.contains("<iframe"))
        #expect(!(try matches(#"(src|href|action)\s*=\s*["']?\s*//"#, in: html)))
        for piece in html.components(separatedBy: "url(").dropFirst() {
            let rest = piece.drop { $0 == " " || $0 == "\"" || $0 == "'" }
            #expect(rest.hasPrefix("data:"), "url( must only point at data:")
        }
    }

    @Test func noUnsafeDOMSinks() throws {
        let script = ViewerPage.script
        for sink in ["innerHTML", "outerHTML", "insertAdjacentHTML", "document.write", "eval(", "new Function",
                     "setTimeout(\"", "setInterval(\"", "javascript:", "setAttribute(\"on", "setAttribute(\"style\""] {
            #expect(!script.contains(sink), "\(sink) is not allowed in the viewer script")
        }
        #expect(!(try matches(#"<[^>]*\son[a-z]+\s*="#, in: markup)), "inline event handlers are blocked by the CSP")
        #expect(!(try matches(#"<[^>]*\sstyle\s*="#, in: markup)), "inline style attributes are blocked by the CSP")
    }

    @Test func everyTintHasAColour() {
        for tint in ChannelTint.allCases {
            #expect(ViewerPage.script.contains("\"\(tint.rawValue)\""), "script maps \(tint.rawValue)")
            #expect(ViewerPage.style.contains(".t-\(tint.rawValue)"), "style colours \(tint.rawValue)")
        }
    }

    @Test func pageUsesTheAgreedRoutesAndLimits() {
        let script = ViewerPage.script
        for route in ["\"/me\"", "\"/pair\"", "\"/stream\"", "\"/unpair\""] {
            #expect(script.contains(route), "script uses \(route)")
        }
        #expect(script.contains("credentials: \"same-origin\""))
        #expect(script.contains("\"Content-Type\": \"application/json\""))
        #expect(script.contains("\"removed\""))
        #expect(script.contains("\"wilco.channels\""))
        #expect(script.contains("1000"))
        #expect(script.contains("prefers-reduced-motion"))
        #expect(markup.contains("role=\"log\""))
        #expect(markup.contains("aria-live=\"polite\""))
        #expect(markup.contains("maxlength=\"9\""))
        #expect(markup.contains("autocapitalize=\"characters\""))
        #expect(!markup.contains("inputmode"))
        #expect(markup.contains("<title>Wilco · live</title>"))
        #expect(!markup.replacingOccurrences(of: "<!DOCTYPE html>", with: "").contains("!"), "no exclamation marks in copy")
    }

    @Test func responseServesThePageWithItsPolicy() {
        let text = String(decoding: ViewerPage.response(), as: UTF8.self)
        #expect(text.hasPrefix("HTTP/1.1 200 OK\r\n"))
        #expect(text.contains("Content-Type: text/html; charset=utf-8\r\n"))
        #expect(text.contains("Content-Security-Policy: \(ViewerPage.contentSecurityPolicy)\r\n"))
        #expect(text.contains("Cache-Control: no-store\r\n"))
        #expect(text.contains("Content-Length: \(Data(ViewerPage.html.utf8).count)\r\n"))
        #expect(text.hasSuffix("\r\n\r\n" + ViewerPage.html))
    }

    @Test func removedEventIsExact() {
        #expect(ViewerHTTP.removedEvent() == Data("event: removed\ndata: {}\n\n".utf8))
    }

    // MARK: Script behaviour (read from the source; there is no DOM here)

    /// The text of `function name(...) { ... }` in the script, up to its closing brace.
    private func function(_ name: String) -> String {
        let script = ViewerPage.script
        guard let start = script.range(of: "function \(name)("),
              let end = script.range(of: "\n  }", range: start.upperBound..<script.endIndex)
        else { return "" }
        return String(script[start.lowerBound..<end.upperBound])
    }

    @Test func returningToThePairFormResetsScrolling() {
        let body = function("showPair")
        #expect(body.contains("setPaused(false)"), "the button says Pause again")
        #expect(body.contains("following = true"))
        #expect(body.contains("jumping = false"))
    }

    /// A jump that is already at the bottom fires no scroll event, so the
    /// flag is cleared on the next frame, and by the reader's next gesture.
    @Test func jumpingNeverSticks() {
        let body = function("jump")
        #expect(body.contains("requestAnimationFrame"))
        #expect(body.contains("nearBottom()"))
        #expect(ViewerPage.script.contains("addEventListener(\"wheel\""))
        #expect(ViewerPage.script.contains("addEventListener(\"touchstart\""))
    }

    @Test func startupExplainsAWrongAddressOrABusyMac() {
        let script = ViewerPage.script
        #expect(script.contains("status === 421"))
        #expect(script.contains("Open this page at the address shown on the show Mac."))
        #expect(script.contains("The show Mac is busy — reload in a moment."))
    }

    // MARK: Reconnecting after the show Mac drops off the network

    /// A request to an unreachable show Mac can hang on a phone; `/me` gives
    /// up after five seconds and counts as unreachable.
    @Test func pairingCheckTimesOut() {
        let script = ViewerPage.script
        let body = function("me")
        #expect(script.contains("const ME_TIMEOUT_MS = 5000;"))
        #expect(body.contains("new AbortController()"))
        #expect(body.contains("setTimeout(() => abort.abort(), ME_TIMEOUT_MS)"))
        #expect(body.contains("signal: abort.signal"))
        #expect(body.contains("return 0;"))
        #expect(body.contains("clearTimeout(timer)"))
    }

    /// The page reopens the stream itself after every error, with a pause that
    /// grows 2, 4, 8 s and stops at 10 s, and never waits on the browser's retry.
    @Test func streamRetriesWithCappedBackoff() {
        let script = ViewerPage.script
        #expect(script.contains("const RETRY_MIN_MS = 2000;"))
        #expect(script.contains("const RETRY_MAX_MS = 10000;"))
        let recheck = function("recheck")
        #expect(recheck.contains("Math.min(RETRY_MIN_MS * 2 ** backoff, RETRY_MAX_MS)"))
        #expect(recheck.contains("es.close()"))
        #expect(recheck.contains("openStream()"))
        #expect(recheck.contains("status === 401"))
        #expect(!script.contains("readyState"), "retrying must not depend on the browser's stream state")
        #expect(function("goLive").contains("backoff = 0"))
        let open = function("openStream")
        #expect(open.contains("backoff = 0"), "a stream that opens resets the pause")
        #expect(open.contains("OPEN_TIMEOUT_MS"), "a stream that never opens counts as lost")
    }

    /// An error during a check is kept, not dropped.
    @Test func errorDuringACheckIsKept() {
        let lost = function("lost")
        #expect(lost.contains("if (checking) { pending = true; return; }"))
        let recheck = function("recheck")
        #expect(recheck.contains("const again = pending;"))
        #expect(recheck.contains("if (again && !connected) recheck();"))
    }

    /// A phone that was locked, or whose network came back, reconnects at once.
    @Test func reconnectsWhenVisibleOrOnline() {
        let script = ViewerPage.script
        #expect(script.contains("document.addEventListener(\"visibilitychange\""))
        #expect(script.contains("document.visibilityState === \"visible\""))
        #expect(script.contains("window.addEventListener(\"online\", reconnectNow)"))
        #expect(function("reconnectNow").contains("if (source && !connected) openStream();"))
    }

    /// A fresh stream replays the backlog without Last-Event-ID, so lines are
    /// de-duplicated by id.
    @Test func replayedLinesAreDeduplicated() {
        #expect(function("addLine").contains("seen.has(id)"))
    }
}
