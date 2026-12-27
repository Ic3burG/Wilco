import Foundation

/// Names the live transcript got wrong on a session's labelled clips, going
/// by the answers the stronger models agreed on (or a person checked). Adds
/// up across sessions of a show.
public struct MisheardNames: Sendable, Equatable {
    public struct Evidence: Sendable, Equatable {
        /// Clips whose live text got the name wrong.
        public var clips = 0
        /// What the live text had instead, and on how many clips. A name
        /// that was left out altogether isn't in here.
        public var heardAs: [String: Int] = [:]
        /// Like `heardAs`, lowercased and without a possessive, counting only
        /// clips where the speech model was given the name on that channel
        /// and a fix-up for that wrong form would have corrected a line.
        public var despiteVocabulary: [String: Int] = [:]
        /// Up to three transcript lines that show it.
        public var lines: [UUID] = []

        public init(clips: Int = 0, heardAs: [String: Int] = [:], despiteVocabulary: [String: Int] = [:], lines: [UUID] = []) {
            self.clips = clips
            self.heardAs = heardAs
            self.despiteVocabulary = despiteVocabulary
            self.lines = lines
        }
    }

    public var wrong: [String: Evidence] = [:]
    /// Terms known to be names: capitalised somewhere other than the start of
    /// a sentence, or one of the show's own names. "Enzo, stand by" alone
    /// doesn't tell a name from any other first word.
    public var names: Set<String> = []
    /// The comparable words of each answer: what was really said, name or not.
    public var answers: [[String]] = []
    /// For the words of each wrong form, the names (lowercased) that were said
    /// where it was heard. Part of a longer wrong name isn't one of them.
    var claims: [[String]: Set<String>] = [:]
    /// How each lowercased wrong form was written, and how often.
    var spellings: [String: [String: Int]] = [:]

    /// A kept clip is at most 20 s, so more words than this is a damaged or
    /// made-up file, and lining it up would be slow.
    static let maximumWords = 200
    static let maximumTermLength = 40

    public init() {}

    /// `showIsSessionCopy` is false when `show` is only the best guess. It may have
    /// learned a name since, so nothing counts as wrong despite the vocabulary.
    public static func make(segments: [TranscriptSegment], clips: SessionClips, show: ShowDocument,
                            showIsSessionCopy: Bool = true) -> MisheardNames {
        var result = MisheardNames()
        let showNames = showNames(in: show)
        result.names.formUnion(showNames.map(\.term))
        var known: [UUID: KnownTerms] = [:]
        let answers = Dictionary(clips.labels.clips.compactMap { label in label.answer.map { (label.clip, $0) } },
                                 uniquingKeysWith: { first, _ in first })
        var seen: Set<UUID> = []
        for clip in clips.manifest.clips where seen.insert(clip.id).inserted {
            guard let answer = answers[clip.id] else { continue }
            let live = ClipAccuracy.liveLines(for: clip, in: segments)
            let channelKnown = known[clip.channel] ?? KnownTerms(show, channel: clip.channel)
            known[clip.channel] = channelKnown
            result.count(answer: answer, live: live, showNames: showNames, known: channelKnown,
                         countsKnown: showIsSessionCopy)
        }
        return result
    }

    public mutating func add(_ other: MisheardNames) {
        names.formUnion(other.names)
        answers += other.answers
        claims.merge(other.claims) { $0.union($1) }
        spellings.merge(other.spellings) { $0.merging($1, uniquingKeysWith: +) }
        for (term, evidence) in other.wrong {
            wrong[term, default: Evidence()].clips += evidence.clips
            wrong[term]!.heardAs.merge(evidence.heardAs, uniquingKeysWith: +)
            wrong[term]!.despiteVocabulary.merge(evidence.despiteVocabulary, uniquingKeysWith: +)
            wrong[term]!.lines = Array((wrong[term]!.lines + evidence.lines).prefix(3))
        }
    }

    private mutating func count(answer: String, live lines: [TranscriptSegment],
                                showNames: [(term: String, words: [String])], known: KnownTerms, countsKnown: Bool) {
        // Bytes first: splitting a huge text into words is itself slow.
        guard answer.utf8.count <= Self.maximumWords * 20 else { return }
        let said = SpokenWords(answer)
        guard !said.words.isEmpty, said.words.count <= Self.maximumWords else { return }
        answers.append(said.words)
        let live = lines.map(\.engineText).joined(separator: " ")
        guard live.utf8.count <= Self.maximumWords * 20 else { return }
        let heard = SpokenWords(live)
        // With no live line at all there is nothing to say about names.
        guard !heard.words.isEmpty, heard.words.count <= Self.maximumWords else { return }

        // Where each term is in the answer, as ranges of its comparable words.
        // `isName` is false when only a sentence's first capital says so.
        var places: [String: [(range: Range<Int>, isName: Bool)]] = [:]
        for found in NameCounts.found(in: answer) {
            guard let term = Self.cleaned(found.term) else { continue }
            let range = said.ranges[found.tokens.lowerBound].lowerBound..<said.ranges[found.tokens.upperBound - 1].upperBound
            guard !range.isEmpty else { continue }
            if !found.startsSentence { names.insert(term) }
            places[term, default: []].append((range, !found.startsSentence))
        }
        for name in showNames {
            places[name.term] = said.places(of: name.words).map { ($0, true) }
        }

        let alignment = WordAlignment(reference: said.words, hypothesis: heard.words)
        func miss(at range: Range<Int>, isName: Bool, cameThrough: (ArraySlice<String>) -> Bool) -> Miss? {
            guard !alignment.matches(range) else { return nil }
            let instead = alignment.heard(for: range)
            // "Marlon is" for "Marlon's": the name itself came through.
            return cameThrough(heard.words[instead]) ? nil
                : Miss(said: range, isName: isName, heardAs: heard.text(for: instead))
        }
        var missed: [(term: String, misses: [Miss])] = []
        for (term, places) in places.sorted(by: { $0.key < $1.key }) {
            let termWords = TranscriptNormalizer.words(term)
            let misses = places.compactMap { place in
                miss(at: place.range, isName: place.isName) { $0.containsRun(termWords) }
            }
            guard let text = misses.first?.heardAs else { continue }
            missed.append((term, misses))
            wrong[term, default: Evidence()].clips += 1
            if !text.isEmpty, text.count <= Self.maximumTermLength { wrong[term]!.heardAs[text, default: 0] += 1 }
            if let line = lines.first?.id, wrong[term]!.lines.count < 3 { wrong[term]!.lines.append(line) }
        }
        // Known terms needn't be written like names ("front of house"). They
        // count for fix-ups only: the vocabulary has them already.
        var phrases: [Miss] = []
        for (term, range) in known.places(in: said.words) {
            guard let miss = miss(at: range, isName: term.isListed, cameThrough: term.isSaid) else { continue }
            if term.isListed, Self.cleaned(term.text) != nil { missed.append((term.text, [miss])) } else { phrases.append(miss) }
        }
        countForms(missed, phrases: phrases, said: said.words, alignment: alignment, lines: lines, known: countsKnown ? known.names : [])
    }

    /// What the speech model was given on one channel, ready to find in answers.
    private struct KnownTerms {
        struct Term {
            let text: String
            let words: [String]
            /// In the show's vocabulary, not only a phrase of a rule or highlight.
            let isListed: Bool

            /// Where the term ends when it starts at `start`, with a possessive
            /// if it has one: "marsh's", or "marsh", "s" from a curly apostrophe.
            func end(in said: ArraySlice<String>, from start: Int) -> Int? {
                let end = start + words.count
                guard let last = words.last, end <= said.endIndex, said[start..<(end - 1)].elementsEqual(words.dropLast()) else { return nil }
                if said[end - 1] == last + "'s" { return end }
                guard said[end - 1] == last else { return nil }
                return end < said.endIndex && said[end] == "s" ? end + 1 : end
            }

            func isSaid(in said: ArraySlice<String>) -> Bool { said.indices.contains { end(in: said, from: $0) != nil } }
        }

        /// Every term, lowercased.
        let names: Set<String>
        /// By first word, so a large vocabulary isn't read for every clip.
        private var byFirstWord: [String: [Term]] = [:]

        init(_ show: ShowDocument, channel: UUID) {
            let terms = show.vocabulary(for: channel)
            names = Set(terms.map { $0.lowercased() })
            let listed = Set(show.globalVocabulary.map { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() })
            for text in terms where text.utf8.count <= maximumWords * 20 {
                let isListed = listed.contains(text.lowercased())
                // "Tea & Cake" is said, and may be written, "Tea and Cake".
                for text in text.contains("&") ? [text, text.replacingOccurrences(of: "&", with: " and ")] : [text] {
                    let words = TranscriptNormalizer.words(text)
                    guard let first = words.first else { continue }
                    byFirstWord[first, default: []].append(Term(text: text, words: words, isListed: isListed))
                }
            }
        }

        func places(in words: [String]) -> [(term: Term, range: Range<Int>)] {
            words.indices.flatMap { start in
                // A term of one word can be a possessive itself.
                Set([words[start], withoutPossessive(words[start])]).sorted().flatMap { byFirstWord[$0] ?? [] }
                    .compactMap { term in term.end(in: words[...], from: start).map { (term, start..<$0) } }
            }
        }
    }

    /// A place where an answer has a name and the live text something else.
    private struct Miss {
        /// Which of the answer's words.
        let said: Range<Int>
        let isName: Bool
        let heardAs: String
    }

    /// Counts what each name was heard as, for fix-ups. When a longer name was
    /// wrong its parts are left out: "Kirby Marsh" heard as "Curby" doesn't
    /// say that "Marsh" is.
    /// `phrases` can only be such a longer term.
    private mutating func countForms(_ missed: [(term: String, misses: [Miss])], phrases: [Miss], said: [String], alignment: WordAlignment,
                                     lines: [TranscriptSegment], known: Set<String>) {
        /// The missed names of several words that each answer word is in.
        var longer: [Int: [Miss]] = [:]
        for miss in missed.flatMap(\.misses) + phrases where miss.said.count > 1 {
            for word in miss.said { longer[word, default: []].append(miss) }
        }
        // Without the "s" of a curly possessive, which only some ranges have.
        func name(_ range: Range<Int>) -> Range<Int> {
            range.count > 1 && said[range.upperBound - 1] == "s" ? range.dropLast() : range
        }
        func isPart(_ miss: Miss) -> Bool {
            let part = name(miss.said)
            return (longer[part.lowerBound] ?? []).contains { longer in
                let whole = name(longer.said)
                return whole.count > part.count && whole.upperBound >= part.upperBound
                    // "Ask Kirby" may be no name, and a rule's "Kirby go" isn't
                    // one, so there "Kirby" is a part only when the rest was wrong too.
                    && (longer.isName || whole.contains { !part.contains($0) && !alignment.matches($0..<($0 + 1)) })
            }
        }
        // "Enzo" and "ENZO" in one answer are one clip against one name.
        var counted: Set<String> = []
        for (term, misses) in missed {
            let name = term.lowercased()
            for miss in misses where !miss.heardAs.isEmpty && miss.heardAs.count <= Self.maximumTermLength && !isPart(miss) {
                let form = Self.withoutPossessive(miss.heardAs)
                spellings[form.lowercased(), default: [:]][form, default: 0] += 1
                claims[FixUpText.words(in: form).map(\.key), default: []].insert(name)
                if known.contains(name), !counted.contains(name), Self.isCorrected(form, to: term, in: lines) {
                    counted.insert(name)
                    wrong[term, default: Evidence()].despiteVocabulary[form.lowercased(), default: 0] += 1
                }
            }
        }
    }

    /// Whether writing `term` for `form` would change any of these lines. Each
    /// is read by itself, as fix-ups are, and with their idea of a word, which
    /// is stricter than the one names are compared by ("T. Time" isn't "T Time").
    private static func isCorrected(_ form: String, to term: String, in lines: [TranscriptSegment]) -> Bool {
        let fixUp = FixUp(find: form, replacement: term)
        // The same words with another apostrophe or hyphen were heard right.
        guard !fixUp.words.isEmpty, fixUp.words != FixUpText.words(in: term).map(\.key) else { return false }
        let matcher = FixUpText.Matcher([fixUp])
        return lines.contains { matcher.changes($0.engineText) }
    }

    /// The show's own channel and group names. Short ones match ordinary
    /// words too easily. Rule names aren't used: they say what a rule does
    /// ("Holds"), not who is on comms.
    static func showNames(in show: ShowDocument) -> [(term: String, words: [String])] {
        Set((show.channels.map(\.name) + show.groups.map(\.name)).map { $0.trimmingCharacters(in: .whitespaces) })
            .filter { $0.count <= maximumTermLength
                && VocabularySuggestions.letters($0).count >= VocabularySuggestions.minimumNearMissLetters }
            .sorted()
            .map { ($0, TranscriptNormalizer.words($0)) }
            .filter { !$0.1.isEmpty }
    }

    /// The term without a possessive, or nil when it isn't worth offering:
    /// a cue call or number ("Cue Five"), too long, or odd characters.
    static func cleaned(_ term: String) -> String? {
        let term = withoutPossessive(term)
        guard !term.isEmpty, term.count <= maximumTermLength,
              term.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              !term.split(separator: " ").contains(where: { word in
                  TranscriptNormalizer.words(String(word)).allSatisfy { callWords.contains($0) || TranscriptNormalizer.isNumber($0) }
              })
        else { return nil }
        return term
    }

    static func withoutPossessive(_ term: String) -> String {
        var term = term
        for ending in ["'s", "’s", "'S", "’S"] where term.hasSuffix(ending) { term.removeLast(2) }
        return term
    }

    private static let allowed = CharacterSet.letters.union(.decimalDigits).union(CharacterSet(charactersIn: " '’-.&/"))
    /// Words of the calls themselves, which models capitalise now and then.
    private static let callWords: Set<String> = [
        "cue", "standby", "stand", "by", "go", "warning", "hold", "stop", "ready", "roger", "copy", "clear", "complete",
    ]
}

/// A text's comparable words, and which of them each written word became.
struct SpokenWords {
    let tokens: [String]
    /// Per token. Empty when the token adds nothing ("—", or the "by" that
    /// joins "stand by").
    let ranges: [Range<Int>]
    let words: [String]

    init(_ text: String) {
        tokens = text.split(whereSeparator: \.isWhitespace).map(String.init)
        var ranges: [Range<Int>] = []
        var end = 0
        for index in tokens.indices {
            // "Stand by" becomes one word, so each token is read with the one before it.
            let before = index == 0 ? 0 : TranscriptNormalizer.words(tokens[index - 1]).count
            let pair = TranscriptNormalizer.words(tokens[max(0, index - 1)...index].joined(separator: " ")).count
            let next = max(end, end + pair - before)
            ranges.append(end..<next)
            end = next
        }
        let all = TranscriptNormalizer.words(text)
        // A clash of rules could leave the two counts apart; never index past the words.
        self.ranges = ranges.map { $0.clamped(to: 0..<all.count) }
        words = all
    }

    /// As written, for the tokens that became any of these words.
    func text(for range: Range<Int>) -> String {
        guard !range.isEmpty else { return "" }
        return zip(tokens, ranges).filter { $1.overlaps(range) }
            .map { $0.0.trimmingCharacters(in: .punctuationCharacters) }
            .joined(separator: " ")
    }

    func places(of run: [String]) -> [Range<Int>] {
        guard !run.isEmpty, words.count >= run.count else { return [] }
        return (0...(words.count - run.count)).map { $0..<($0 + run.count) }.filter { words[$0].elementsEqual(run) }
    }
}

extension ArraySlice where Element == String {
    func containsRun(_ run: [String]) -> Bool {
        guard !run.isEmpty, count >= run.count else { return false }
        return (startIndex...(endIndex - run.count)).contains { self[$0..<($0 + run.count)].elementsEqual(run) }
    }
}

/// The cheapest way to line up what was heard with what was said, word by word.
struct WordAlignment {
    private let matched: [Bool]
    /// How many heard words are used up before each said word, counting those
    /// that were added in front of it; one more entry than there are said words.
    private let before: [Int]
    private let after: [Int]

    init(reference: [String], hypothesis: [String]) {
        let n = reference.count, m = hypothesis.count
        var cost = [[Int]](repeating: [Int](repeating: 0, count: m + 1), count: n + 1)
        for j in 0...m { cost[0][j] = j }
        for i in 0..<n {
            cost[i + 1][0] = i + 1
            for j in 0..<m {
                cost[i + 1][j + 1] = min(cost[i][j] + (reference[i] == hypothesis[j] ? 0 : 1), cost[i][j + 1] + 1, cost[i + 1][j] + 1)
            }
        }
        var matched = [Bool](repeating: false, count: n)
        var pairs = [Range<Int>](repeating: 0..<0, count: n)
        var i = n, j = m
        while i > 0 {
            let same = j > 0 && reference[i - 1] == hypothesis[j - 1]
            if j > 0, cost[i][j] == cost[i - 1][j - 1] + (same ? 0 : 1) {
                matched[i - 1] = same
                pairs[i - 1] = (j - 1)..<j
                i -= 1; j -= 1
            } else if cost[i][j] == cost[i - 1][j] + 1 {
                pairs[i - 1] = j..<j
                i -= 1
            } else {
                j -= 1
            }
        }
        self.matched = matched
        before = (0..<n).map { $0 == 0 ? 0 : pairs[$0 - 1].upperBound }
        after = (0..<n).map { $0 == n - 1 ? m : pairs[$0 + 1].lowerBound }
        own = pairs
    }

    private let own: [Range<Int>]

    func matches(_ range: Range<Int>) -> Bool { range.allSatisfy { matched[$0] } }

    /// The heard words standing where these said words should be. Extra words
    /// beside a wrong one belong to it ("end so" for "Enzo"); beside a right
    /// one they don't.
    func heard(for range: Range<Int>) -> Range<Int> {
        guard let first = range.first, let last = range.last else { return 0..<0 }
        let from = matched[first] ? own[first].lowerBound : before[first]
        let to = matched[last] ? own[last].upperBound : after[last]
        return from..<max(from, to)
    }
}
