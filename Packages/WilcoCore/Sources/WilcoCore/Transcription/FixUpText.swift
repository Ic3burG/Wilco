/// Applies a show's fix-ups to a line of speech.
///
/// Matching is by whole words, ignoring case and apostrophe style. The words
/// of a `find` must follow each other with only spaces or hyphens between
/// them, and the last may carry a possessive, which is kept. The line is read
/// once, the longest match at each word wins and replaced text is not searched
/// again, so fix-ups can't feed each other.
public enum FixUpText {
    public static func applying(_ fixUps: [FixUp], to text: String) -> String {
        let tree = Tree(fixUps)
        guard !tree.isEmpty else { return text }
        let words = words(in: text)

        var result = ""
        var copied = text.startIndex
        var first = 0
        while first < words.count {
            guard let match = tree.longestMatch(in: words, from: first, of: text) else {
                first += 1
                continue
            }
            result += text[copied..<match.start]
            result += match.replacement
            copied = match.end
            first = match.last + 1
        }
        guard copied > text.startIndex else { return text }
        result += text[copied...]
        return result
    }

    struct Word {
        /// Where the word is in its text.
        let range: Range<String.Index>
        /// The word as compared: lowercased, with a plain apostrophe.
        let key: String
    }

    /// The runs of letters, digits and apostrophes in `text`.
    static func words(in text: String) -> [Word] {
        text.split { !($0.isLetter || $0.isNumber || $0 == "'" || $0 == "’") }
            .map { run in
                Word(range: run.startIndex..<run.endIndex,
                     key: String(run.lowercased().map { $0 == "’" ? "'" : $0 }))
            }
    }

    private static func isGap(_ text: Substring) -> Bool {
        text.allSatisfy { $0.isWhitespace || $0 == "-" || $0 == "\u{2010}" || $0 == "\u{2011}" }
    }

    /// The enabled finds as a tree of words, so looking up a match costs no
    /// more than the longest find, however many there are.
    private struct Tree {
        struct Match {
            /// The part of the line to replace.
            let start: String.Index
            let end: String.Index
            /// The last word matched.
            let last: Int
            let replacement: String
        }

        private struct Node {
            var next: [String: Int] = [:]
            var replacement: String?
        }

        private var nodes = [Node()]

        var isEmpty: Bool { nodes.count == 1 }

        init(_ fixUps: [FixUp]) {
            for fixUp in fixUps where fixUp.isEnabled {
                var node = 0
                for word in fixUp.words {
                    if let next = nodes[node].next[word] {
                        node = next
                    } else {
                        nodes.append(Node())
                        nodes[node].next[word] = nodes.count - 1
                        node = nodes.count - 1
                    }
                }
                // The first of two identical finds wins.
                if node != 0, nodes[node].replacement == nil { nodes[node].replacement = fixUp.replacement }
            }
        }

        func longestMatch(in words: [Word], from first: Int, of text: String) -> Match? {
            let start = words[first].range.lowerBound
            var best: Match?
            var node = 0
            for index in first..<words.count {
                let word = words[index]
                if index > first, !isGap(text[words[index - 1].range.upperBound..<word.range.lowerBound]) { break }
                // A possessive ends a match and stays in the line.
                if word.key.hasSuffix("'s"), let stem = nodes[node].next[String(word.key.dropLast(2))],
                   let replacement = nodes[stem].replacement {
                    best = Match(start: start, end: text.index(word.range.upperBound, offsetBy: -2),
                                 last: index, replacement: replacement)
                }
                guard let next = nodes[node].next[word.key] else { break }
                node = next
                if let replacement = nodes[node].replacement {
                    best = Match(start: start, end: word.range.upperBound, last: index, replacement: replacement)
                }
            }
            return best
        }
    }
}
