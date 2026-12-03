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

    // MARK: Channel pills and the matrix

    /// The show's channel list arrives as its own event and is parsed in a try.
    @Test func handlesChannelsEvent() {
        let script = ViewerPage.script
        #expect(script.contains("addEventListener(\"channels\""))
        let body = function("setChannels")
        #expect(body.contains("try { list = JSON.parse(raw).channels; } catch (e) { return; }"))
        #expect(body.contains("slice(0, MAX_CHANNELS)"), "the list is bounded")
        #expect(body.contains("bounded(item.name, 64)"), "names are bounded")
        #expect(body.contains("tintOf(item.tint)"), "unknown tints are grey")
        #expect(body.contains("regroup()"), "lines move to their columns without being cleared")
        #expect(script.contains("const MAX_CHANNELS = 256;"))
        // Lines find their channel by id, and until a list arrives, channels
        // are built from lines as they come.
        let addLine = function("addLine")
        #expect(addLine.contains("isUUID(line.channelID)"))
        #expect(addLine.contains("if (!listed && !channels.has(cid)"))
    }

    @Test func pillsAreButtonsWithAriaPressed() {
        let body = function("makeChannel")
        #expect(body.contains("document.createElement(\"button\")"))
        #expect(body.contains("pill.type = \"button\""))
        #expect(function("paint").contains("setAttribute(\"aria-pressed\""))
        #expect(markup.contains("id=\"pills\""))
        // All and None sit outside the sideways-scrolling pills, so they are
        // always on screen.
        #expect(markup.contains("<div class=\"pills\" id=\"pills\" role=\"group\" aria-label=\"Channels\"></div>"))
        #expect(markup.contains("<div class=\"bulk\"><button type=\"button\" class=\"link\" id=\"all\">All</button>"
            + "<button type=\"button\" class=\"link\" id=\"none\">None</button></div>"))
        #expect(!ViewerPage.script.contains("$(\"all\"))"), "nothing is placed relative to All")
        #expect(!markup.contains("<details"), "the old Channels dropdown is gone")
        // The List | Matrix switch is two buttons with aria-pressed.
        #expect(markup.contains("<button type=\"button\" id=\"view-list\" aria-pressed="))
        #expect(markup.contains("<button type=\"button\" id=\"view-matrix\" aria-pressed="))
        // Pills look like the app's: 22% tint fill when on, 7% when off.
        #expect(ViewerPage.style.contains("var(--tint) 22%"))
        #expect(ViewerPage.style.contains("var(--tint) 7%"))
    }

    @Test func matrixOnlyAtWideWidths() {
        let script = ViewerPage.script
        #expect(script.contains("window.matchMedia(\"(min-width: 900px)\")"))
        #expect(script.contains("wide.addEventListener(\"change\", applyView)"))
        #expect(script.contains("\"wilco.view\""))
        #expect(function("applyView").contains("matrix = wide.matches && view !== \"list\""))
        #expect(ViewerPage.style.contains("flex:1 0 180px;min-width:180px"), "columns are at least 180 px wide")
        // Older Safari has only addListener; the page must not throw there.
        #expect(script.contains("else wide.addListener(applyView);"))
        #expect(ViewerPage.style.contains("overflow-x:auto"), "a wide matrix scrolls sideways")
    }

    /// Hidden channels are stored by id; old name-based values are ignored.
    @Test func storesHiddenIDsNotNames() {
        #expect(function("loadHidden").contains("value.filter(isUUID).slice(-MAX_CHANNELS)"), "the newest ids are kept")
        #expect(function("saveHidden").contains("filter(isUUID).slice(-MAX_CHANNELS)"))
        let check = function("isUUID")
        #expect(check.contains("value.length !== 36"))
        #expect(check.contains("\"0123456789abcdef\""))
    }

    /// Every column is its own log, named after its channel; lines of a
    /// channel that left the list gather in Other.
    @Test func otherColumnExists() {
        #expect(ViewerPage.script.contains("makeChannel(\"other\", \"Other\", \"gray\")"))
        #expect(function("home").contains("|| other"))
        #expect(function("makeChannel").contains("setAttribute(\"role\", \"log\")"))
        #expect(function("paint").contains("setAttribute(\"aria-label\", ch.name)"))
    }

    /// In the matrix each column follows on its own, with its own ↓ button.
    @Test func columnsFollowOnTheirOwn() {
        let make = function("makeChannel")
        #expect(make.contains("ch.following = near(body)"))
        #expect(make.contains("\"↓\""))
        #expect(function("addLine").contains("ch.following && !paused"))
    }

    /// The show Mac re-sends the list on every reconnect: an unchanged list
    /// does nothing, and a changed one keeps the reader's place.
    @Test func channelsEventKeepsTheReadersPlace() {
        let set = function("setChannels")
        #expect(set.contains("if (unchanged) return;"))
        #expect(set.contains("if (!ch.following || paused) ch.body.scrollTop = top;"))
        #expect(set.contains("if (ch.col.nextElementSibling !== col) $(\"matrix\").insertBefore(ch.col, col);"),
                "only columns out of place move")
        let regroup = function("regroup")
        #expect(regroup.contains("if (entry.home !== ch)"), "only lines whose column changed move")
        #expect(regroup.contains("insertBefore(entry.cell, after.get(ch) || null)"))
        #expect(!regroup.contains("replaceChildren"))
    }

    /// iPadOS hides scrollbars, so columns off to the right are announced.
    @Test func matrixShowsColumnsOffToTheRight() {
        #expect(markup.contains("<button type=\"button\" class=\"more\" id=\"more\" hidden>"))
        let more = function("updateMore")
        #expect(more.contains("m.scrollWidth > m.clientWidth + 1"))
        #expect(more.contains("\"+\" + count + \" more →\""))
        let script = ViewerPage.script
        #expect(script.contains("$(\"matrix\").addEventListener(\"scroll\", updateMore"))
        #expect(script.contains("window.addEventListener(\"resize\", updateMore)"))
        #expect(function("applyFilter").contains("updateMore()"))
    }

    @Test func sayWhenEveryChannelIsHidden() {
        #expect(markup.contains("All channels are hidden. Tap a channel above to show it."))
        #expect(function("applyFilter").contains("$(\"all-hidden\").hidden = !none;"))
    }

    /// Pairing again starts from the next stream's channel list.
    @Test func returningToThePairFormForgetsChannels() {
        let body = function("showPair")
        #expect(body.contains("channels.clear()"))
        #expect(body.contains("listed = false"))
    }

    /// The 1,000-row cap counts every line on the page, list and matrix alike.
    @Test func lineCapIsPageWide() {
        let body = function("addLine")
        #expect(body.contains("while (order.length > MAX_LINES)"))
        #expect(body.contains("old.cell.remove()"))
    }
}
