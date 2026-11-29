import Foundation
import Testing
@testable import WilcoCore

@Suite struct GuidePageTests {
    @Test func headingsGetGitHubAnchors() {
        let html = GuidePage.blocks(["## Set it up in five steps"])
        #expect(html == ##"<h2 id="set-it-up-in-five-steps">Set it up in five steps</h2>"##)
    }

    @Test func inlineMarkup() {
        #expect(GuidePage.inline("**Test Rule** and *off* with `{text}`")
            == "<strong>Test Rule</strong> and <em>off</em> with <code>{text}</code>")
    }

    @Test func codeKeepsItsStars() {
        #expect(GuidePage.inline("`/ * ? [ ]`") == "<code>/ * ? [ ]</code>")
    }

    @Test func textIsEscaped() {
        #expect(GuidePage.inline("<script>alert('x')</script> & \"q\"")
            == "&lt;script&gt;alert(&#39;x&#39;)&lt;/script&gt; &amp; &quot;q&quot;")
        #expect(GuidePage.blocks(["```", "<b>", "```"]) == "<pre><code>&lt;b&gt;</code></pre>")
    }

    @Test func onlyAnchorsAndHTTPSBecomeLinks() {
        #expect(GuidePage.inline("[Safety](#safety)") == ##"<a href="#safety">Safety</a>"##)
        #expect(GuidePage.inline("[site](https://example.com)") == ##"<a href="https://example.com">site</a>"##)
        #expect(GuidePage.inline("[bad](javascript:alert(1))").contains("href") == false)
        #expect(GuidePage.inline("[file](file:///etc/passwd)") == "file")
    }

    @Test func tables() {
        let html = GuidePage.blocks(["| A | B |", "|---|---|", "| `x` | y |"])
        #expect(html == "<table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td><code>x</code></td><td>y</td></tr></tbody></table>")
    }

    @Test func listItemsCarryIndentedContent() {
        let html = GuidePage.blocks([
            "1. First", "   line two.", "2. Run this:", "", "   ```sh", "   nc -ul 8000", "   ```", "", "3. Last", "",
            "After.",
        ])
        #expect(html.hasPrefix("<ol><li>First line two.</li><li><p>Run this:</p>\n<pre><code>nc -ul 8000</code></pre></li><li>Last</li></ol>"))
        #expect(html.hasSuffix("<p>After.</p>"))
    }

    @Test func unorderedListsAndParagraphs() {
        let html = GuidePage.blocks(["Intro", "continues.", "", "- one", "- two", "  more"])
        #expect(html == "<p>Intro continues.</p>\n<ul><li>one</li><li>two more</li></ul>")
    }

    @Test func pageLoadsAndRunsNothing() {
        let html = GuidePage.html(markdown: "# Title\n\nBody")
        #expect(html.contains("default-src 'none'"))
        #expect(!html.contains("<script"))
        #expect(html.contains("<title>Title</title>"))
    }

    // MARK: Shipped guides

    static let root: URL = {
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<5 { url.deleteLastPathComponent() }  // file, WilcoCoreTests, Tests, WilcoCore, Packages
        return url
    }()

    /// The app ships `Wilco/Guides/<name>.html`, made from `docs/<name>.md`.
    /// When the guide changes, this test writes the new page and fails once,
    /// so the page is committed with the guide.
    @Test(arguments: ["OSC"])
    func shippedPageMatchesTheGuide(_ name: String) throws {
        let source = Self.root.appending(path: "docs/\(name).md")
        let page = Self.root.appending(path: "Wilco/Guides/\(name).html")
        let expected = GuidePage.html(markdown: try String(contentsOf: source, encoding: .utf8))
        let shipped = try? String(contentsOf: page, encoding: .utf8)
        if shipped != expected {
            try expected.write(to: page, atomically: true, encoding: .utf8)
            Issue.record("Wilco/Guides/\(name).html was out of date with docs/\(name).md and has been rewritten. Commit it.")
        }
    }

    @Test func everyAnchorInTheOSCGuideHasAHeading() throws {
        let html = try String(contentsOf: Self.root.appending(path: "Wilco/Guides/OSC.html"), encoding: .utf8)
        let links = try NSRegularExpression(pattern: ##"href="#([^"]+)""##)
            .matches(in: html, range: NSRange(html.startIndex..., in: html))
            .compactMap { Range($0.range(at: 1), in: html).map { String(html[$0]) } }
        #expect(!links.isEmpty)
        for link in links {
            #expect(html.contains("id=\"\(link)\""), "No heading for #\(link)")
        }
    }
}
