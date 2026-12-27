import Foundation

/// A clip to ask a person about, with what each model heard.
public struct ClipToCheck: Identifiable, Equatable, Sendable {
    public struct Candidate: Equatable, Sendable {
        /// The model's name, for showing.
        public var voter: String
        /// One tidy line, short enough to save as a ``ClipAnswer``.
        public var text: String

        public init(voter: String, text: String) {
            self.voter = voter
            self.text = text
        }
    }

    /// The clip's ID.
    public var id: UUID
    public var channel: UUID
    public var sessionOffset: Double
    public var duration: Double
    /// At least one, each with different words.
    public var candidates: [Candidate]

    public init(id: UUID, channel: UUID, sessionOffset: Double, duration: Double, candidates: [Candidate]) {
        self.id = id
        self.channel = channel
        self.sessionOffset = sessionOffset
        self.duration = duration
        self.candidates = candidates
    }
}

/// Picks the clips worth a person's time: ones the models disagreed on that
/// hold a name, since names are what they get wrong and what a show can fix.
public enum ClipsToCheck {
    /// Most clips one session asks about, answered ones included.
    public static let maximum = 15
    /// Most disputed clips looked at, several times what a session keeps, so
    /// a made-up file can't hold up the review.
    static let maximumRead = 1_000
    /// Most models read per clip.
    static let maximumCandidates = 8
    /// Longest term looked for, in words.
    static let maximumTermWords = 10

    /// `names` are terms known to be names. They count only where a model
    /// wrote them with a capital; the show's own names and vocabulary count
    /// in any case.
    public static func list(clips: SessionClips, show: ShowDocument, names: Set<String>) -> [ClipToCheck] {
        guard clips.labels.finished else { return [] }
        // An answered clip was disputed when it was offered. It keeps its
        // place, or each answer would let another clip in.
        let disputed = Dictionary(
            clips.labels.clips.map { ($0.clip, $0) }, uniquingKeysWith: { first, _ in first }
        ).filter { $1.words == .disputed || clips.answered.contains($0) }
        guard !disputed.isEmpty else { return [] }

        // Not the phrases of rules and highlights: those are often ordinary words.
        let terms = TermIndex(MisheardNames.showNames(in: show).map(\.term) + show.globalVocabulary)
        let names = Set(names.compactMap { nameKeys($0).first })
        var seen: Set<UUID> = []
        var found: [(clip: ClipToCheck, names: Set<String>)] = []
        for clip in clips.manifest.clips {
            guard seen.count < maximumRead else { break }
            guard let label = disputed[clip.id], seen.insert(clip.id).inserted else { continue }
            var candidates: [ClipToCheck.Candidate] = []
            var held: Set<String> = []
            /// Which candidate to show for the same words: the first spelling
            /// with a name in it, else the first.
            var shown: [[String]: (index: Int, hasName: Bool)] = [:]
            for voter in voters(of: label) {
                guard let heard = Heard(label.candidates[voter] ?? "") else { continue }
                let names = heard.names(known: names, terms: terms)
                held.formUnion(names)
                if shown[heard.words].map({ !$0.hasName && !names.isEmpty }) ?? true {
                    shown[heard.words] = (candidates.count, !names.isEmpty)
                }
                candidates.append(.init(voter: ClipVoterID.name(for: voter), text: heard.text))
            }
            guard !held.isEmpty else { continue }
            candidates = shown.values.map(\.index).sorted().map { candidates[$0] }
            found.append((ClipToCheck(id: clip.id, channel: clip.channel, sessionOffset: clip.sessionOffset,
                                      duration: clip.duration, candidates: candidates), held))
        }

        var clipsWith: [String: Int] = [:]
        for name in found.flatMap(\.names) { clipsWith[name, default: 0] += 1 }
        return found
            .map { clip, names in
                (clip: clip, common: names.compactMap { clipsWith[$0] }.max() ?? 0,
                 // Not a number can't be put in order.
                 at: clip.sessionOffset.isNaN ? .infinity : clip.sessionOffset)
            }
            .sorted { (-$0.common, $0.at, $0.clip.id.uuidString) < (-$1.common, $1.at, $1.clip.id.uuidString) }
            .prefix(maximum)
            .map(\.clip.repaired)
            .filter { !clips.answered.contains($0.id) }
    }

    /// The models that heard a clip, always in the same order.
    private static func voters(of label: ClipLabel) -> ArraySlice<String> {
        let known = ClipVoterID.all.filter { label.candidates[$0] != nil }
        return (known + label.candidates.keys.filter { !ClipVoterID.all.contains($0) }.sorted()).prefix(maximumCandidates)
    }

    /// A term's comparable words, joined, in each way it may be written; the
    /// first stands for the term. None when it isn't a name ("Cue Five").
    private static func nameKeys(_ term: String) -> [String] {
        // Bytes first: counting a huge text's characters is itself slow.
        guard term.utf8.count <= MisheardNames.maximumWords * 20 else { return [] }
        let term = MisheardNames.withoutPossessive(withPlainApostrophes(term).trimmingCharacters(in: .whitespacesAndNewlines))
        // "A" or "&" would be found in any line.
        guard term.filter({ $0.isLetter || $0.isNumber }).count >= 2 else { return [] }
        // "Tea & Cake" is said, and may be written, "Tea and Cake".
        let written = term.contains("&") ? [" and ", " "].map { term.replacingOccurrences(of: "&", with: $0) } : [term]
        return written.compactMap { MisheardNames.cleaned($0) }
            .map { TranscriptNormalizer.words($0).joined(separator: " ") }
            .filter { !$0.isEmpty }
    }

    private static func withPlainApostrophes(_ text: String) -> String { text.replacingOccurrences(of: "’", with: "'") }

    /// One model's text, ready to look for names in.
    private struct Heard {
        let text: String
        let words: [String]

        /// Nil when it is blank or longer than a clip can hold.
        init?(_ raw: String) {
            guard raw.utf8.count <= MisheardNames.maximumWords * 20, let text = ClipAnswer.cleaned(raw) else { return nil }
            let words = TranscriptNormalizer.words(withPlainApostrophes(text))
            guard !words.isEmpty, words.count <= MisheardNames.maximumWords else { return nil }
            self.text = text
            self.words = words
        }

        func names(known: Set<String>, terms: TermIndex) -> Set<String> {
            var result: Set<String> = []
            for found in NameCounts.found(in: withPlainApostrophes(text)) {
                // A sentence's first capital proves nothing by itself.
                if let name = nameKeys(found.term).first, !found.startsSentence || known.contains(name) { result.insert(name) }
            }
            return result.union(terms.names(in: words))
        }
    }

    /// Terms as a tree of words, so terms that begin alike are read together:
    /// looking at one place in a text takes at most ``maximumTermWords``
    /// steps, however many terms there are.
    private struct TermIndex {
        private struct Node {
            /// Where each possible next word leads, in `nodes`.
            var next: [String: Int] = [:]
            /// The term that ends here.
            var name: String?
        }

        private var nodes = [Node()]

        init(_ terms: [String]) {
            for term in terms {
                let keys = nameKeys(term)
                for key in keys { add(key.split(separator: " ").map(String.init), name: keys[0]) }
            }
        }

        private mutating func add(_ words: [String], name: String) {
            guard words.count <= maximumTermWords else { return }
            var at = 0
            for word in words {
                if let next = nodes[at].next[word] {
                    at = next
                } else {
                    nodes.append(Node())
                    nodes[at].next[word] = nodes.count - 1
                    at = nodes.count - 1
                }
            }
            if nodes[at].name == nil { nodes[at].name = name }
        }

        func names(in words: [String]) -> Set<String> {
            var result: Set<String> = []
            // A term's last word may be a possessive: "marsh's".
            let plain = words.map(MisheardNames.withoutPossessive)
            for start in words.indices {
                var at = 0
                for index in start..<words.count {
                    if plain[index] != words[index], let end = nodes[at].next[plain[index]], let name = nodes[end].name {
                        result.insert(name)
                    }
                    guard let next = nodes[at].next[words[index]] else { break }
                    at = next
                    if let name = nodes[at].name { result.insert(name) }
                }
            }
            return result
        }
    }
}
