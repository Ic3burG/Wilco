/// Applies a show's fix-ups to a line of speech.
///
/// Matching is by whole words, ignoring case and apostrophe style. The words
/// of a `find` must follow each other in the line with spaces or hyphens
/// between them, or with the punctuation that same `find` has there (spaces
/// aside), so "D.J." matches "D.J." and "D J". Punctuation that ends a `find`
/// is replaced too when it follows the match. The last word may carry a
/// possessive, which is kept. The line is read
/// once, the longest match at each word wins and replaced text is not searched
/// again, so fix-ups can't feed each other.
public enum FixUpText {
    public static func applying(_ fixUps: [FixUp], to text: String) -> String {
        Matcher(fixUps).applying(to: text)
    }

    /// Fix-ups made ready once, for going through many lines.
    struct Matcher {
        private let tree: Tree

        init(_ fixUps: [FixUp]) { tree = Tree(fixUps) }

        func applying(to text: String) -> String {
            guard !tree.isEmpty else { return text }
            let words = FixUpText.words(in: text)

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

        func changes(_ text: String) -> Bool { applying(to: text) != text }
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

    private static func isPlainGap(_ text: Substring) -> Bool {
        text.allSatisfy { $0.isWhitespace || $0 == "-" || $0 == "\u{2010}" || $0 == "\u{2011}" }
    }

    private static func withoutSpaces(_ text: Substring) -> String {
        String(text.filter { !$0.isWhitespace })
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

        private struct Find {
            let replacement: String
            /// What the find has between each pair of its words, spaces aside.
            let gaps: [String]
            /// What the find has after its last word, spaces aside.
            let ending: String

            init(_ fixUp: FixUp, words: [Word]) {
                let text = fixUp.find
                replacement = fixUp.replacement
                gaps = zip(words, words.dropFirst()).map {
                    withoutSpaces(text[$0.range.upperBound..<$1.range.lowerBound])
                }
                ending = words.last.map { withoutSpaces(text[$0.range.upperBound...]) } ?? ""
            }

            /// Whether this find has each punctuated gap met in the line.
            func allows(_ punctuated: [(index: Int, gap: String)]) -> Bool {
                punctuated.allSatisfy { gaps[$0.index] == $0.gap }
            }
        }

        private struct Node {
            var next: [String: Int] = [:]
            /// The punctuation some find through here has before this word.
            var punctuation: Set<String> = []
            var find: Find?
        }

        private var nodes = [Node()]

        var isEmpty: Bool { nodes.count == 1 }

        init(_ fixUps: [FixUp]) {
            for fixUp in fixUps where fixUp.isEnabled {
                let words = FixUpText.words(in: fixUp.find)
                let find = Find(fixUp, words: words)
                var node = 0
                for (index, word) in words.enumerated() {
                    if let next = nodes[node].next[word.key] {
                        node = next
                    } else {
                        nodes.append(Node())
                        nodes[node].next[word.key] = nodes.count - 1
                        node = nodes.count - 1
                    }
                    if index > 0 { nodes[node].punctuation.insert(find.gaps[index - 1]) }
                }
                // The first of two identical finds wins.
                if node != 0, nodes[node].find == nil { nodes[node].find = find }
            }
        }

        func longestMatch(in words: [Word], from first: Int, of text: String) -> Match? {
            let start = words[first].range.lowerBound
            var best: Match?
            var node = 0
            /// The gaps so far that are more than spaces and hyphens.
            var punctuated: [(index: Int, gap: String)] = []
            for index in first..<words.count {
                let word = words[index]
                var gap: String?
                if index > first {
                    let between = text[words[index - 1].range.upperBound..<word.range.lowerBound]
                    if !isPlainGap(between) { gap = withoutSpaces(between) }
                }
                // The find at `child`, if it allows the line's gaps up to here.
                func find(at child: Int) -> Find? {
                    guard let find = nodes[child].find, find.allows(punctuated),
                          gap == nil || find.gaps[index - first - 1] == gap
                    else { return nil }
                    return find
                }
                // A possessive ends a match and stays in the line.
                if word.key.hasSuffix("'s"), let stem = nodes[node].next[String(word.key.dropLast(2))],
                   let found = find(at: stem) {
                    best = Match(start: start, end: text.index(word.range.upperBound, offsetBy: -2),
                                 last: index, replacement: found.replacement)
                }
                guard let next = nodes[node].next[word.key] else { break }
                if let found = find(at: next) {
                    var end = word.range.upperBound
                    if text[end...].hasPrefix(found.ending) {
                        end = text.index(end, offsetBy: found.ending.count)
                    }
                    best = Match(start: start, end: end, last: index, replacement: found.replacement)
                }
                if let gap {
                    guard nodes[next].punctuation.contains(gap) else { break }
                    punctuated.append((index - first - 1, gap))
                }
                node = next
            }
            return best
        }
    }
}
