import Foundation

/// Turns a user guide in `docs/` into the HTML page the app ships and opens
/// from Help and Settings.
///
/// Only the Markdown the guides use is understood: `#` headings, paragraphs,
/// `-` and `1.` lists (with indented content), tables, fenced code, and
/// inline code, bold, italic and links. Everything else is shown as text.
/// A fenced block marked `flow` holds `Station | detail` lines and draws
/// the signal chain at the top of a guide.
///
/// The page has a header (the title and everything before the first `##`),
/// a contents list made from the `##` headings, and one section per
/// heading. A `#` heading after the title starts a part, which groups the
/// sections after it. A list of `#anchor` links before the first `##` is
/// left out, since the contents list replaces it.
/// All text is escaped, and the page's content security policy lets it load
/// and run nothing. Links go only to `#anchors`, `https://` or another
/// guide: `OSC.md#rules` works on GitHub and becomes `OSC.html#rules` here.
public enum GuidePage {
    public static let contentSecurityPolicy =
        "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"

    public static func html(markdown: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let title = lines.first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? "Wilco"

        // Split at each `# ` (a part, after the title) and `## ` (a section),
        // outside fenced code. The first piece is the header.
        var pieces: [Piece] = [Piece(isPart: false, heading: "")]
        var inCode = false
        var sawTitle = false
        for line in lines {
            if line.trimmingCharacters(in: .whitespaces).hasPrefix("```") { inCode.toggle() }
            if !inCode, line.hasPrefix("## ") {
                pieces.append(Piece(isPart: false, heading: String(line.dropFirst(3))))
            } else if !inCode, line.hasPrefix("# ") {
                if sawTitle { pieces.append(Piece(isPart: true, heading: String(line.dropFirst(2)))) }
                sawTitle = true
            } else {
                pieces[pieces.count - 1].lines.append(line)
            }
        }
        let intro = pieces.removeFirst().lines.filter { !isContentsLink($0) }

        let contents = pieces.map { piece in
            piece.isPart
                ? "<li class=\"part\">\(inline(piece.heading))</li>"
                : "<li><a href=\"#\(escape(slug(piece.heading)))\">\(inline(piece.heading))</a></li>"
        }.joined()
        let body = pieces.map { piece -> String in
            let id = escape(slug(piece.heading))
            return piece.isPart
                ? "<h2 class=\"part\" id=\"\(id)\">\(inline(piece.heading))</h2>\n\(blocks(piece.lines))"
                : "<section id=\"\(id)\"><h2>\(inline(piece.heading))</h2>\n\(blocks(piece.lines))</section>"
        }.joined(separator: "\n")

        return """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <title>\(escape(plain(title)))</title>
        <style>\(css)</style>
        </head><body>
        <header class="hero"><div class="hero-inner">
        <p class="app">Wilco guide</p>
        <h1>\(inline(title))</h1>
        \(blocks(intro))
        </div></header>
        <div class="page">
        <nav aria-label="Contents"><p>On this page</p><ol>\(contents)</ol></nav>
        <main>
        \(body)
        </main>
        </div>
        </body></html>

        """
    }

    private struct Piece {
        var isPart: Bool
        var heading: String
        var lines: [String] = []
    }

    /// A `- [Heading](#heading)` line from a guide's own contents list.
    private static func isContentsLink(_ line: String) -> Bool {
        line.hasPrefix("- [") && line.hasSuffix(")") && line.contains("](#")
    }

    // MARK: Blocks

    static func blocks(_ lines: [String]) -> String {
        var out: [String] = []
        var index = 0
        while index < lines.count {
            let line = lines[index]
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.isEmpty {
                index += 1
            } else if trimmed.hasPrefix("```") {
                let info = trimmed.dropFirst(3).trimmingCharacters(in: .whitespaces)
                var code: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                index += 1
                out.append(info == "flow" ? flow(code) : "<pre><code>\(escape(code.joined(separator: "\n")))</code></pre>")
            } else if let level = headingLevel(trimmed) {
                let text = String(trimmed.dropFirst(level + 1))
                out.append("<h\(level) id=\"\(escape(slug(text)))\">\(inline(text))</h\(level)>")
                index += 1
            } else if trimmed.hasPrefix("|"), index + 1 < lines.count, isTableSeparator(lines[index + 1]) {
                var rows: [String] = [line]
                index += 2
                while index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("|") {
                    rows.append(lines[index])
                    index += 1
                }
                out.append(table(rows))
            } else if let kind = listMarker(line) {
                var items: [[String]] = []
                while index < lines.count, let marker = listMarker(lines[index]), marker.ordered == kind.ordered {
                    var item = [String(lines[index].dropFirst(marker.width))]
                    index += 1
                    // An item goes on while lines are indented, across blank lines.
                    while index < lines.count {
                        let next = lines[index]
                        if next.trimmingCharacters(in: .whitespaces).isEmpty {
                            let more = lines[(index + 1)...].first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
                            guard let more, indent(more) >= 2 else { break }
                            item.append("")
                        } else if indent(next) >= 2 {
                            item.append(String(next.dropFirst(min(indent(next), marker.width))))
                        } else {
                            break
                        }
                        index += 1
                    }
                    items.append(item)
                    // A blank line between items keeps the list going.
                    if index < lines.count, lines[index].trimmingCharacters(in: .whitespaces).isEmpty,
                       index + 1 < lines.count, let following = listMarker(lines[index + 1]), following.ordered == kind.ordered {
                        index += 1
                    }
                }
                let tag = kind.ordered ? "ol" : "ul"
                let body = items.map { item -> String in
                    let isSimple = !item.contains("") && !item.contains { $0.trimmingCharacters(in: .whitespaces).hasPrefix("```") }
                    return "<li>\(isSimple ? inline(item.joined(separator: " ")) : blocks(item))</li>"
                }
                out.append("<\(tag)>\(body.joined())</\(tag)>")
            } else {
                var paragraph: [String] = []
                while index < lines.count {
                    let next = lines[index].trimmingCharacters(in: .whitespaces)
                    if next.isEmpty || next.hasPrefix("```") || headingLevel(next) != nil || listMarker(lines[index]) != nil
                        || (next.hasPrefix("|") && index + 1 < lines.count && isTableSeparator(lines[index + 1])) {
                        break
                    }
                    paragraph.append(next)
                    index += 1
                }
                out.append("<p>\(inline(paragraph.joined(separator: " ")))</p>")
            }
        }
        return out.joined(separator: "\n")
    }

    private static func headingLevel(_ line: String) -> Int? {
        let hashes = line.prefix { $0 == "#" }.count
        guard (1...4).contains(hashes), line.dropFirst(hashes).hasPrefix(" ") else { return nil }
        return hashes
    }

    private static func listMarker(_ line: String) -> (ordered: Bool, width: Int)? {
        if line.hasPrefix("- ") { return (false, 2) }
        let digits = line.prefix { $0.isASCII && $0.isNumber }.count
        if digits > 0, line.dropFirst(digits).hasPrefix(". ") { return (true, digits + 2) }
        return nil
    }

    private static func indent(_ line: String) -> Int {
        line.prefix { $0 == " " }.count
    }

    private static func isTableSeparator(_ line: String) -> Bool {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        return trimmed.hasPrefix("|") && trimmed.contains("-") && trimmed.allSatisfy { "|-: ".contains($0) }
    }

    private static func cells(_ row: String) -> [String] {
        var trimmed = row.trimmingCharacters(in: .whitespaces)
        if trimmed.hasPrefix("|") { trimmed.removeFirst() }
        if trimmed.hasSuffix("|") { trimmed.removeLast() }
        return trimmed.components(separatedBy: "|").map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func table(_ rows: [String]) -> String {
        let head = cells(rows[0]).map { "<th>\(inline($0))</th>" }.joined()
        let body = rows.dropFirst().map { row in
            "<tr>" + cells(row).map { "<td>\(inline($0))</td>" }.joined() + "</tr>"
        }.joined()
        return "<div class=\"table\"><table><thead><tr>\(head)</tr></thead><tbody>\(body)</tbody></table></div>"
    }

    /// The signal chain: one station per `Station | detail` line, each with a
    /// lamp. The last station is where the cue fires.
    static func flow(_ lines: [String]) -> String {
        let stations = lines.filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }.map { line -> String in
            let parts = line.split(separator: "|", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
            let detail = parts.count > 1 ? "<span class=\"detail\">\(escape(parts[1]))</span>" : ""
            return "<li><span class=\"lamp\" aria-hidden=\"true\"></span><span class=\"station\">\(escape(parts[0]))</span>\(detail)</li>"
        }
        return "<ol class=\"flow\">\(stations.joined())</ol>"
    }

    /// GitHub's heading anchors: lower case, punctuation dropped, spaces as hyphens.
    static func slug(_ heading: String) -> String {
        String(plain(heading).lowercased().unicodeScalars.compactMap { scalar -> Character? in
            if scalar == " " { return "-" }
            if scalar == "-" || CharacterSet.alphanumerics.contains(scalar) { return Character(scalar) }
            return nil
        })
    }

    /// The heading's text without Markdown punctuation.
    private static func plain(_ text: String) -> String {
        text.replacingOccurrences(of: "`", with: "").replacingOccurrences(of: "**", with: "")
    }

    // MARK: Inline

    static func inline(_ text: String) -> String {
        let chars = Array(text)
        var out = ""
        var index = 0
        func find(_ target: String, from start: Int) -> Int? {
            let t = Array(target)
            var i = start
            while i + t.count <= chars.count {
                if Array(chars[i..<i + t.count]) == t { return i }
                i += 1
            }
            return nil
        }
        while index < chars.count {
            let char = chars[index]
            if char == "`", let end = find("`", from: index + 1) {
                out += "<code>\(escape(String(chars[index + 1..<end])))</code>"
                index = end + 1
            } else if char == "*", index + 1 < chars.count, chars[index + 1] == "*",
                      let end = find("**", from: index + 2), end > index + 2 {
                out += "<strong>\(inline(String(chars[index + 2..<end])))</strong>"
                index = end + 2
            } else if char == "*", index + 1 < chars.count, chars[index + 1] != " ",
                      let end = find("*", from: index + 1), end > index + 1, chars[end - 1] != " " {
                out += "<em>\(inline(String(chars[index + 1..<end])))</em>"
                index = end + 1
            } else if char == "[", let close = find("](", from: index + 1),
                      let end = find(")", from: close + 2) {
                let label = inline(String(chars[index + 1..<close]))
                let href = String(chars[close + 2..<end])
                if let target = linkTarget(href) {
                    out += "<a href=\"\(escape(target))\">\(label)</a>"
                } else {
                    out += label
                }
                index = end + 1
            } else {
                out += escape(String(char))
                index += 1
            }
        }
        return out
    }

    /// Where a link may go, or nil when it must stay text.
    private static func linkTarget(_ href: String) -> String? {
        if href.hasPrefix("#") || href.hasPrefix("https://") { return href }
        let parts = href.split(separator: "#", maxSplits: 1, omittingEmptySubsequences: false)
        guard let guide = Guide.allCases.first(where: { parts[0] == "\($0.rawValue).md" }) else { return nil }
        guard parts.count > 1 else { return "\(guide.rawValue).html" }
        let isAnchor = !parts[1].isEmpty && parts[1].allSatisfy { char in
            char == "-" || (char.isASCII && (char.isNumber || char.isLowercase))
        }
        return isAnchor ? "\(guide.rawValue).html#\(parts[1])" : nil
    }

    static func escape(_ text: String) -> String {
        var out = ""
        for char in text {
            switch char {
            case "&": out += "&amp;"
            case "<": out += "&lt;"
            case ">": out += "&gt;"
            case "\"": out += "&quot;"
            case "'": out += "&#39;"
            default: out.append(char)
            }
        }
        return out
    }

    private static let css = """
    :root{
      --paper:#F5F7FA;--surface:#FFFFFF;--ink:#1B2029;--muted:#5D6675;--rule:#DCE1E8;
      --code:#EBEEF3;--link:#2D5BD0;--standby:#E39B12;--go:#1E9E5A;--off:#C9CFD8;
      --hero:#1B2029;--hero-ink:#F5F7FA;--hero-muted:#AEB6C3;
      --sans:"Avenir Next","Avenir",-apple-system,BlinkMacSystemFont,sans-serif;
      --mono:ui-monospace,"SF Mono",Menlo,monospace;
    }
    @media (prefers-color-scheme:dark){:root{
      --paper:#15191F;--surface:#1D222B;--ink:#E6E9EE;--muted:#9AA3B2;--rule:#2C333E;
      --code:#232A35;--link:#86A8FF;--standby:#F0B33A;--go:#3CC47C;--off:#3A424F;
      --hero:#0F1217;--hero-ink:#E6E9EE;--hero-muted:#8C95A4;
    }}
    *{box-sizing:border-box}
    html{scroll-behavior:smooth;scroll-padding-top:24px}
    body{margin:0;background:var(--paper);color:var(--ink);font:16px/1.6 var(--sans);-webkit-font-smoothing:antialiased}
    a{color:var(--link);text-decoration:none;border-radius:3px}
    a:hover{text-decoration:underline;text-underline-offset:3px}
    a:focus-visible{outline:2px solid var(--link);outline-offset:2px}
    strong{font-weight:600}

    .hero{background:var(--hero);color:var(--hero-ink);border-bottom:1px solid var(--rule)}
    .hero-inner{max-width:1100px;margin:0 auto;padding:56px 32px 48px}
    .hero .app{margin:0 0 8px;color:var(--hero-muted);font-weight:500;font-size:15px;letter-spacing:.01em}
    .hero h1{margin:0 0 16px;font-size:40px;line-height:1.15;font-weight:700;letter-spacing:-.01em}
    .hero p{max-width:62ch;font-size:18px;line-height:1.55;color:var(--hero-muted)}
    .hero strong{color:var(--hero-ink)}
    .hero a{color:#86A8FF}

    .flow{list-style:none;margin:40px 0 0;padding:0;display:grid;grid-template-columns:repeat(5,1fr);gap:16px;position:relative}
    .flow::before{content:"";position:absolute;left:10%;right:10%;top:9px;height:2px;background:linear-gradient(90deg,var(--standby),var(--go));opacity:.45}
    .flow li{position:relative;display:flex;flex-direction:column;align-items:center;text-align:center;gap:4px}
    .lamp{width:20px;height:20px;border-radius:50%;background:var(--standby);box-shadow:0 0 0 4px var(--hero),0 0 16px 2px rgba(227,155,18,.55);margin-bottom:10px;animation:lamp .6s ease-in-out .2s}
    .flow li:last-child .lamp{background:var(--go);box-shadow:0 0 0 4px var(--hero),0 0 20px 4px rgba(30,158,90,.65)}
    .flow li:nth-child(2) .lamp{animation-delay:.5s}.flow li:nth-child(3) .lamp{animation-delay:.8s}
    .flow li:nth-child(4) .lamp{animation-delay:1.1s}.flow li:nth-child(5) .lamp{animation-delay:1.5s;animation-duration:.9s}
    @keyframes lamp{40%{transform:scale(1.3);filter:brightness(1.35)}}
    .station{font-weight:600;font-size:15px;color:var(--hero-ink)}
    .detail{font:13px/1.4 var(--mono);color:var(--hero-muted)}

    .page{max-width:1100px;margin:0 auto;padding:40px 32px 96px;display:grid;grid-template-columns:200px minmax(0,1fr);gap:56px}
    nav{position:sticky;top:24px;align-self:start;font-size:14px;max-height:calc(100vh - 48px);overflow-y:auto}
    nav p{margin:0 0 10px;color:var(--muted);font-weight:600}
    nav ol{list-style:none;margin:0;padding:0;border-left:2px solid var(--rule)}
    nav li a{display:block;padding:5px 0 5px 14px;margin-left:-2px;border-left:2px solid transparent;color:var(--muted)}
    nav li a:hover{color:var(--ink);text-decoration:none;border-left-color:var(--off)}
    nav li{margin:0}
    nav li.part{padding:14px 0 4px 14px;color:var(--ink);font-weight:600}
    nav li.part:first-child{padding-top:0}
    main{max-width:68ch}

    section{padding:8px 0 24px}
    section+section{border-top:1px solid var(--rule);padding-top:32px}
    h2{font-size:25px;line-height:1.25;font-weight:700;margin:0 0 14px;letter-spacing:-.005em}
    section:target h2{color:var(--link)}
    h2.part{font-size:32px;margin:56px 0 16px;padding-top:40px;border-top:3px solid var(--go)}
    h2.part:first-child{margin-top:0;padding-top:0;border-top:0}
    main .flow{background:var(--surface);border:1px solid var(--rule);border-radius:10px;padding:24px 16px}
    main .flow li{padding:0;margin:0}
    main .flow li::before{content:none}
    main .flow::before{top:33px}
    main .flow .station{color:var(--ink)}
    main .flow .detail{color:var(--muted)}
    main .flow .lamp{box-shadow:0 0 0 4px var(--surface)}
    h3{font-size:19px;line-height:1.3;font-weight:600;margin:28px 0 8px}
    p{margin:0 0 14px}
    ul,ol{margin:0 0 16px;padding-left:22px}
    li{margin:6px 0}
    li>p{margin:0 0 8px}
    ul li::marker{color:var(--muted)}

    main ol{list-style:none;padding-left:0;counter-reset:step}
    main ol>li{counter-increment:step;position:relative;padding-left:44px;margin:14px 0}
    main ol>li::before{content:counter(step);position:absolute;left:0;top:0;width:28px;height:28px;border-radius:50%;
      background:var(--surface);border:2px solid var(--go);color:var(--ink);font-weight:700;font-size:14px;
      display:flex;align-items:center;justify-content:center}

    code{font:.86em var(--mono);background:var(--code);padding:2px 5px;border-radius:5px;overflow-wrap:anywhere}
    pre{background:var(--hero);color:var(--hero-ink);padding:14px 16px;border-radius:10px;overflow-x:auto;margin:12px 0 16px}
    pre code{background:none;padding:0;color:inherit;font-size:14px}

    .table{overflow-x:auto;margin:8px 0 20px;background:var(--surface);border:1px solid var(--rule);border-radius:10px}
    table{border-collapse:collapse;width:100%;font-size:15px}
    th,td{text-align:left;vertical-align:top;padding:10px 14px}
    th{font-weight:600;color:var(--muted);font-size:14px;border-bottom:1px solid var(--rule)}
    tbody tr+tr td{border-top:1px solid var(--rule)}
    td:first-child{font-weight:600;min-width:6em}

    @media (max-width:860px){
      .page{grid-template-columns:1fr;gap:24px;padding:28px 20px 72px}
      nav{position:static;max-height:none;overflow:visible}
      nav li.part{flex-basis:100%;padding:8px 0 0}
      nav ol{display:flex;flex-wrap:wrap;gap:4px 16px;border:0}
      nav li a{padding:2px 0;border:0;margin:0}
      .hero-inner{padding:40px 20px 36px}
      .hero h1{font-size:32px}
      .flow{grid-template-columns:1fr;gap:14px}
      .flow::before{left:9px;right:auto;top:10px;bottom:10px;width:2px;height:auto;background:linear-gradient(180deg,var(--standby),var(--go))}
      .flow li{flex-direction:row;align-items:baseline;text-align:left;gap:12px}
      .lamp{flex:none;margin:0;align-self:center}
    }
    @media (prefers-reduced-motion:reduce){html{scroll-behavior:auto}.lamp{animation:none}}
    """
}
