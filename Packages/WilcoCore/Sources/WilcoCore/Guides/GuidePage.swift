import Foundation

/// Turns a user guide in `docs/` into the HTML page the app ships and opens
/// from Help and Settings.
///
/// Only the Markdown the guides use is understood: `#` headings, paragraphs,
/// `-` and `1.` lists (with indented content), tables, fenced code, and
/// inline code, bold, italic and links. Everything else is shown as text.
/// All text is escaped, links go only to `#anchors` or `https://`, and the
/// page's content security policy lets it load and run nothing.
public enum GuidePage {
    public static let contentSecurityPolicy =
        "default-src 'none'; style-src 'unsafe-inline'; base-uri 'none'; form-action 'none'"

    public static func html(markdown: String) -> String {
        let lines = markdown.replacingOccurrences(of: "\r\n", with: "\n").components(separatedBy: "\n")
        let title = lines.first { $0.hasPrefix("# ") }.map { String($0.dropFirst(2)) } ?? "Wilco"
        return """
        <!DOCTYPE html>
        <html lang="en"><head><meta charset="utf-8">
        <meta http-equiv="Content-Security-Policy" content="\(contentSecurityPolicy)">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <meta name="color-scheme" content="light dark">
        <title>\(escape(plain(title)))</title>
        <style>\(css)</style>
        </head><body><main>
        \(blocks(lines))
        </main></body></html>

        """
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
                var code: [String] = []
                index += 1
                while index < lines.count, !lines[index].trimmingCharacters(in: .whitespaces).hasPrefix("```") {
                    code.append(lines[index])
                    index += 1
                }
                index += 1
                out.append("<pre><code>\(escape(code.joined(separator: "\n")))</code></pre>")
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
        return "<table><thead><tr>\(head)</tr></thead><tbody>\(body)</tbody></table>"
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
                if href.hasPrefix("#") || href.hasPrefix("https://") {
                    out += "<a href=\"\(escape(href))\">\(label)</a>"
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
    :root{--fg:#1d1d1f;--muted:#6e6e73;--line:#d2d2d7;--code:#f2f2f5;--link:#0066cc}
    @media (prefers-color-scheme:dark){:root{--fg:#f5f5f7;--muted:#a1a1a6;--line:#424245;--code:#2c2c2e;--link:#4da3ff}body{background:#1c1c1e}}
    body{margin:0;color:var(--fg);font:15px/1.55 -apple-system,BlinkMacSystemFont,"Helvetica Neue",sans-serif}
    main{max-width:760px;margin:0 auto;padding:32px 24px 64px}
    h1{font-size:28px;margin:0 0 12px}h2{font-size:20px;margin:36px 0 8px;padding-top:12px;border-top:1px solid var(--line)}
    h3{font-size:16px;margin:24px 0 6px}a{color:var(--link);text-decoration:none}a:hover{text-decoration:underline}
    code{font:13px ui-monospace,SFMono-Regular,Menlo,monospace;background:var(--code);padding:1px 4px;border-radius:4px}
    pre{background:var(--code);padding:12px 14px;border-radius:8px;overflow-x:auto}pre code{padding:0;background:none}
    table{border-collapse:collapse;width:100%;margin:12px 0;font-size:14px}
    th,td{text-align:left;vertical-align:top;padding:6px 10px;border-bottom:1px solid var(--line)}th{color:var(--muted);font-weight:600}
    li{margin:4px 0}li>p{margin:4px 0}
    """
}
