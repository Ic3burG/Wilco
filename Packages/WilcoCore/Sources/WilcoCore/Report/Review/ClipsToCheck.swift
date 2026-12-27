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

        let terms = ShowTerms(show)
        let names = Set(names.compactMap { nameKeys($0).first })
        var ofChannel: [UUID: TermIndex] = [:]
        var seen: Set<UUID> = []
        var found: [(clip: ClipToCheck, names: Set<String>)] = []
        for clip in clips.manifest.clips {
            guard seen.count < maximumRead else { break }
            guard let label = disputed[clip.id], seen.insert(clip.id).inserted else { continue }
            let own = ofChannel[clip.channel] ?? terms.only(on: clip.channel)
            ofChannel[clip.channel] = own
            var candidates: [ClipToCheck.Candidate] = []
            var shown: Set<[String]> = []
            var held: Set<String> = []
            for voter in voters(of: label) {
                guard let heard = Heard(label.candidates[voter] ?? "") else { continue }
                held.formUnion(heard.names(known: names, terms: [terms.shared, own]))
                if shown.insert(heard.words).inserted {
                    candidates.append(.init(voter: ClipVoterID.name(for: voter), text: heard.text))
                }
            }
            guard !held.isEmpty else { continue }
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
            .map(\.clip)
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
        let term = withPlainApostrophes(term)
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

        func names(known: Set<String>, terms: [TermIndex]) -> Set<String> {
            var result: Set<String> = []
            for found in NameCounts.found(in: withPlainApostrophes(text)) {
                // A sentence's first capital proves nothing by itself.
                if let name = nameKeys(found.term).first, !found.startsSentence || known.contains(name) { result.insert(name) }
            }
            for index in terms { result.formUnion(index.names(in: words)) }
            return result
        }
    }

    /// Terms by all their words, so a large vocabulary costs no more to look
    /// through than a small one.
    private struct TermIndex {
        /// A way of writing a term → the one that stands for it.
        private var names: [String: String] = [:]
        private var lengths: Set<Int> = []

        init(_ terms: [String]) {
            for term in terms {
                let keys = nameKeys(term)
                for key in keys where names[key] == nil {
                    names[key] = keys[0]
                    lengths.insert(key.split(separator: " ").count)
                }
            }
        }

        func names(in words: [String]) -> Set<String> {
            var result: Set<String> = []
            for length in lengths where length <= words.count {
                for start in 0...(words.count - length) {
                    // The last word may be a possessive: "marsh's".
                    let last = MisheardNames.withoutPossessive(words[start + length - 1])
                    let run = words[start..<(start + length - 1)] + [last]
                    if let name = names[run.joined(separator: " ")] { result.insert(name) }
                }
            }
            return result
        }
    }

    /// The show's names and what its speech models listen for.
    private struct ShowTerms {
        /// Channel and group names, and the vocabulary every channel has.
        let shared: TermIndex
        private let show: ShowDocument
        private let sharedVocabulary: Set<String>
        /// Channels that a rule or highlight names, so they may have more.
        private let named: Set<UUID>

        init(_ show: ShowDocument) {
            // No rule names a new channel, so this is what they all have.
            let vocabulary = show.vocabulary(for: UUID())
            shared = TermIndex(MisheardNames.showNames(in: show).map(\.term) + vocabulary)
            sharedVocabulary = Set(vocabulary)
            named = Set((show.rules.map(\.channelIDs) + show.highlights.map(\.channelIDs)).joined())
            self.show = show
        }

        /// The vocabulary that this channel has and not every other.
        func only(on channel: UUID) -> TermIndex {
            guard named.contains(channel) else { return TermIndex([]) }
            return TermIndex(show.vocabulary(for: channel).filter { !sharedVocabulary.contains($0) })
        }
    }
}
