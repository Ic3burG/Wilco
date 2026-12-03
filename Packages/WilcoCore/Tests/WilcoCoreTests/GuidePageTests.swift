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

    @Test func guideLinksBecomePages() {
        #expect(GuidePage.inline("[OSC](OSC.md)") == ##"<a href="OSC.html">OSC</a>"##)
        #expect(GuidePage.inline("[Rules](OSC.md#rules)") == ##"<a href="OSC.html#rules">Rules</a>"##)
    }

    @Test(arguments: ["../SPEC.md", "Other.md", "OSC.md.exe", "OSC.html", "x/OSC.md", ##"OSC.md#A"b"##, "OSC.md#", "osc.md"])
    func otherFilesStayText(_ target: String) {
        #expect(GuidePage.inline("[file](\(target))") == "file")
    }

    @Test func partsGroupTheContents() {
        let html = GuidePage.html(markdown: """
        # Guide

        Intro.

        # First part

        About it.

        ## A
        ## B

        # Second part

        ## C
        """)
        #expect(html.contains(##"<ol><li class="part">First part</li><li><a href="#a">A</a></li><li><a href="#b">B</a></li><li class="part">Second part</li><li><a href="#c">C</a></li></ol>"##))
        #expect(html.contains(##"<h2 class="part" id="first-part">First part</h2>"##))
        #expect(html.contains("<p>About it.</p>"))
        #expect(html.contains("<title>Guide</title>"))
    }

    @Test func hashInsideCodeIsNotAPart() {
        let html = GuidePage.html(markdown: "# Guide\n\n## A\n\n```\n# comment\n```\n")
        #expect(!html.contains("class=\"part\""))
        #expect(html.contains("<pre><code># comment</code></pre>"))
    }

    @Test func tables() {
        let html = GuidePage.blocks(["| A | B |", "|---|---|", "| `x` | y |"])
        #expect(html == #"<div class="table"><table><thead><tr><th>A</th><th>B</th></tr></thead><tbody><tr><td><code>x</code></td><td>y</td></tr></tbody></table></div>"#)
    }

    @Test func flowDrawsOneStationPerLine() {
        let html = GuidePage.blocks(["```flow", "Comms | SM <headset>", "Console", "```"])
        #expect(html == #"<ol class="flow"><li><span class="lamp" aria-hidden="true"></span><span class="station">Comms</span><span class="detail">SM &lt;headset&gt;</span></li><li><span class="lamp" aria-hidden="true"></span><span class="station">Console</span></li></ol>"#)
    }

    @Test func contentsComeFromSectionHeadings() {
        let html = GuidePage.html(markdown: """
        # Guide

        Intro.

        - [First part](#first-part)

        ## First part

        Text.
        """)
        #expect(html.contains(##"<nav aria-label="Contents"><p>On this page</p><ol><li><a href="#first-part">First part</a></li></ol></nav>"##))
        #expect(html.contains(##"<section id="first-part"><h2>First part</h2>"##))
        // The guide's own link list is left out of the header.
        #expect(!html.contains("<ul>"))
        #expect(html.contains("<p>Intro.</p>"))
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
    @Test(arguments: Guide.allCases)
    func shippedPageMatchesTheGuide(_ guide: Guide) throws {
        let name = guide.rawValue
        let source = Self.root.appending(path: "docs/\(name).md")
        let page = Self.root.appending(path: "Wilco/Guides/\(name).html")
        let expected = GuidePage.html(markdown: try String(contentsOf: source, encoding: .utf8))
        let shipped = try? String(contentsOf: page, encoding: .utf8)
        if shipped != expected {
            try expected.write(to: page, atomically: true, encoding: .utf8)
            Issue.record("Wilco/Guides/\(name).html was out of date with docs/\(name).md and has been rewritten. Commit it.")
        }
    }

    /// Pages are built from `docs/` here, so this can't race the test that
    /// rewrites `Wilco/Guides`.
    static func page(_ guide: Guide) throws -> String {
        let source = root.appending(path: "docs/\(guide.rawValue).md")
        return GuidePage.html(markdown: try String(contentsOf: source, encoding: .utf8))
    }

    static func matches(_ pattern: String, in html: String) throws -> [String] {
        try NSRegularExpression(pattern: pattern)
            .matches(in: html, range: NSRange(html.startIndex..., in: html))
            .compactMap { Range($0.range(at: 1), in: html).map { String(html[$0]) } }
    }

    @Test(arguments: Guide.allCases)
    func anchorsAreUnique(_ guide: Guide) throws {
        let ids = try Self.matches(##" id="([^"]+)""##, in: Self.page(guide))
        let repeated = Dictionary(grouping: ids) { $0 }.filter { $0.value.count > 1 }.keys.sorted()
        #expect(repeated.isEmpty, "Two headings share an anchor in \(guide.rawValue).md")
    }

    @Test(arguments: Guide.allCases)
    func everyLinkHasATarget(_ guide: Guide) throws {
        let html = try Self.page(guide)
        for link in try Self.matches(##"href="([^"]+)""##, in: html) where !link.hasPrefix("https://") {
            let parts = link.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false).map(String.init)
            var target = html
            if !parts[0].isEmpty {
                let name = parts[0].replacingOccurrences(of: ".html", with: "")
                target = try Self.page(#require(Guide(rawValue: name)))
            }
            if parts.count > 1 {
                #expect(target.contains("id=\"\(parts[1])\""), "\(guide.rawValue).md links to \(link), which isn't there")
            }
        }
    }

    /// A link the page turns into plain text looks fine in `docs/` and is
    /// dead in the app.
    @Test(arguments: Guide.allCases)
    func noLinkIsDropped(_ guide: Guide) throws {
        let source = Self.root.appending(path: "docs/\(guide.rawValue).md")
        let markdown = try String(contentsOf: source, encoding: .utf8)
        for target in try Self.matches(##"\]\(([^)]+)\)"##, in: markdown) {
            #expect(GuidePage.inline("[x](\(target))").contains("href"), "\(guide.rawValue).md: \(target) isn't allowed")
        }
    }
}
