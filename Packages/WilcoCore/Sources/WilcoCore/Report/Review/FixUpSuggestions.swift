import Foundation

/// A fix-up worth offering, and what it would have done to the session.
public struct FixUpSuggestion: Sendable {
    public var fixUp: FixUp
    /// Checked clips, across sessions, that had this mistake.
    public var clips: Int
    /// Up to three of this session's lines it would have changed.
    public var lines: [UUID]
    /// How many of this session's lines it would have changed.
    public var changedLines: Int
    /// Up to two different lines before and after, cut around the change.
    public var samples: [(before: String, after: String)]
}

/// Finds names that are in the vocabulary and still misheard the same way.
///
/// A fix-up changes every line that has the wrong form, and rules act on the
/// result, so one is offered only when nothing suggests the wrong form could
/// mean anything else.
public enum FixUpSuggestions {
    /// Clips that had a name wrong as a fix-up's `find`.
    private struct Candidate {
        /// The name, lowercased.
        let name: String
        let fixUp: FixUp
        let words: [String]
        let clips: Int
    }

    /// Most candidates looked at closely, so made-up clips can't hold up the
    /// review. More than a full list of fix-ups, whose mistakes keep counting.
    private static let maximumCandidates = FixUp.maximumCount + 100

    /// Most work one review spends on checking offers, in words read (roughly).
    /// A real show uses a small part of it. When a made-up one runs out, what
    /// was already checked is offered and nothing more.
    static let maximumWork = 20_000_000

    /// What a review came to, and the work it took.
    struct Outcome {
        var offered: [FixUpSuggestion] = []
        var work = 0
        var ranOut = false
    }

    private struct Budget {
        let limit: Int
        private(set) var spent = 0
        var isSpent: Bool { spent >= limit }
        mutating func spend(_ work: Int) { spent += min(work, max(limit - spent, 0)) }
    }

    public static func suggest(misheard: MisheardNames, show: ShowDocument, segments: [TranscriptSegment]) -> [FixUpSuggestion] {
        check(misheard: misheard, show: show, segments: segments).offered
    }

    static func check(misheard: MisheardNames, show: ShowDocument, segments: [TranscriptSegment],
                      maximumWork: Int = maximumWork, patternTimeLimit: Double = KeywordMatcher.regexTimeLimit) -> Outcome {
        let candidates = candidates(in: misheard, show: show)
        guard !candidates.isEmpty else { return Outcome() }
        let said = runs(candidates.map { spoken($0.fixUp.find) }, saidIn: misheard.answers)
        let listeners = show.listeners
        let firstWords = Set(candidates.compactMap(\.words.first))
        // Texts a fix-up must leave alone: the show's names, and what its rules listen for.
        let kept = withFirstWord(firstWords, in: show.textsInUse(listeners)) { $0 }
        let lines = withFirstWord(firstWords, in: segments.filter(\.isFinal), text: \.engineText)

        var offered: [FixUpSuggestion] = []
        var budget = Budget(limit: maximumWork)
        var patterns = KeywordMatcher.PatternCheck(timeLimit: patternTimeLimit)
        for candidate in candidates where offered.count < ReviewThresholds.fixUpMaximumOffers && !budget.isSpent {
            let fix = ShowFix.addFixUp(candidate.fixUp), first = candidate.words.first ?? ""
            guard show.canApply(fix), !show.isApplied(fix),
                  !said.contains(spoken(candidate.fixUp.find)),
                  // Another name was heard this way too, so nobody can tell which was meant.
                  (misheard.claims[candidate.words] ?? []).subtracting([candidate.name]).isEmpty,
                  !changesAny(of: kept[first] ?? [], candidate, budget: &budget),
                  !maySilenceAny(of: listeners, candidate, patterns: &patterns, budget: &budget),
                  let suggestion = suggestion(candidate, lines: lines[first] ?? [], listeners: listeners, budget: &budget),
                  // Ran out part way: not fully checked.
                  !budget.isSpent
            else { continue }
            offered.append(suggestion)
        }
        return Outcome(offered: offered, work: budget.spent, ranOut: budget.isSpent)
    }

    private static func changesAny(of texts: [String], _ candidate: Candidate, budget: inout Budget) -> Bool {
        let matcher = FixUpText.Matcher([candidate.fixUp])
        for text in texts where !budget.isSpent {
            budget.spend(text.utf8.count)
            if matcher.changes(text) { return true }
        }
        return false
    }

    /// Also true when a pattern can't say: a wrong offer is worse than none.
    private static func maySilenceAny(of listeners: [ShowDocument.Listener], _ candidate: Candidate,
                                      patterns: inout KeywordMatcher.PatternCheck, budget: inout Budget) -> Bool {
        let change = ShowDocument.Change(before: candidate.fixUp.find, after: candidate.fixUp.replacement)
        for listener in listeners {
            // Patterns are only run on these two short texts, but can be slow.
            let work = listener.matcher.mode == .regularExpression ? 10_000 : change.wordCount
            for index in listener.matcher.phrases.indices {
                guard !budget.isSpent else { return false }
                budget.spend(work)
                if listener.loses(phrase: index, to: change, patterns: &patterns) != false { return true }
            }
        }
        return false
    }

    /// Every known name's wrong forms heard on enough clips, most clips first.
    private static func candidates(in misheard: MisheardNames, show: ShowDocument) -> [Candidate] {
        let known = Set(show.vocabularyOfAllChannels.map { $0.lowercased() })
        // The show's own spelling is the one to write.
        let spelled = Dictionary(show.globalVocabulary.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.map { ($0.lowercased(), $0) },
                                 uniquingKeysWith: { first, _ in first })

        var result: [Candidate] = []
        let terms = misheard.wrong.keys.filter { known.contains($0.lowercased()) }.sorted()
        for (name, terms) in Dictionary(grouping: terms, by: { $0.lowercased() }) {
            var forms: [String: Int] = [:]
            for evidence in terms.compactMap({ misheard.wrong[$0] }) { forms.merge(evidence.despiteVocabulary, uniquingKeysWith: +) }
            guard let replacement = FixUp.cleaned(spelled[name] ?? terms[0]) else { continue }
            for (words, spellings) in Dictionary(grouping: forms.keys, by: { FixUpText.words(in: $0).map(\.key) }) {
                guard let (form, clips) = widest(spellings, counts: forms), clips >= ReviewThresholds.fixUpMinimumClips,
                      MisheardNames.cleaned(form) != nil, isDistinct(form) else { continue }
                // As usually written: forms are lowercased, and the card isn't.
                let usual = misheard.spellings[form]?.max { ($0.value, $1.key) < ($1.value, $0.key) }?.key
                guard let find = FixUp.cleaned(usual ?? form) else { continue }
                result.append(Candidate(name: name, fixUp: FixUp(find: find, replacement: replacement), words: words, clips: clips))
            }
        }
        return Array(result
            .sorted { ($0.clips, $1.name, $1.fixUp.find) > ($1.clips, $0.name, $0.fixUp.find) }
            .prefix(maximumCandidates))
    }

    /// Of spellings with the same words, the one that corrects most clips, and
    /// how many: "d.j" also corrects "d j", but not the other way round.
    private static func widest(_ spellings: [String], counts: [String: Int]) -> (form: String, clips: Int)? {
        let common = spellings.sorted { (counts[$0] ?? 0, $1) > (counts[$1] ?? 0, $0) }.prefix(5)
        return common.map { form in
            let matcher = FixUpText.Matcher([FixUp(find: form, replacement: "")])
            return (form, common.filter(matcher.changes).reduce(0) { $0 + (counts[$1] ?? 0) })
        }
        .max { ($0.1, $1.0) < ($1.1, $0.0) }
    }

    /// Whether at least one word is more than a letter, a filler or an
    /// everyday word: "and so" is on too many lines to rewrite.
    private static func isDistinct(_ form: String) -> Bool {
        FixUpText.words(in: form).contains { NameCounts.isNameWord($0.key) && !NameCounts.isIgnored($0.key) }
    }

    /// A text's comparable words with possessives split off, as a fix-up reads
    /// "T Time's" as "T Time" and an "’s".
    private static func spoken(_ text: String) -> [String] { splitApostrophes(TranscriptNormalizer.words(text)) }

    private static func splitApostrophes(_ words: [String]) -> [String] {
        words.flatMap { $0.split(separator: "'").map(String.init) }
    }

    /// Which of `wanted` some answer has as a run of words. Reads each answer
    /// once per length, however many are wanted.
    private static func runs(_ wanted: [[String]], saidIn answers: [[String]]) -> Set<[String]> {
        let wanted = Set(wanted)
        let lengths = Set(wanted.map(\.count)).subtracting([0])
        var found: Set<[String]> = []
        for answer in answers {
            let words = splitApostrophes(answer)
            for length in lengths where length <= words.count {
                for start in 0...(words.count - length) {
                    let run = Array(words[start..<(start + length)])
                    if wanted.contains(run) { found.insert(run) }
                }
            }
        }
        return found
    }

    /// The items whose text has each of these words, so checking a candidate
    /// doesn't mean reading everything again.
    private static func withFirstWord<Item>(_ wanted: Set<String>, in items: [Item], text: (Item) -> String) -> [String: [Item]] {
        var found: [String: [Item]] = [:]
        for item in items {
            // A one-word find also matches the word's possessive.
            let words = Set(FixUpText.words(in: text(item)).flatMap { [$0.key, MisheardNames.withoutPossessive($0.key)] })
            for word in words where wanted.contains(word) { found[word, default: []].append(item) }
        }
        return found
    }

    /// What the candidate would change in `lines`, or nil when one of them
    /// would stop matching a rule or highlight it matched as heard ("standby T").
    private static func suggestion(_ candidate: Candidate, lines: [TranscriptSegment], listeners: [ShowDocument.Listener],
                                   budget: inout Budget) -> FixUpSuggestion? {
        let matcher = FixUpText.Matcher([candidate.fixUp])
        // Each different text once, and once per channel against the rules.
        var changes: [String: ShowDocument.Change] = [:]
        var judged: [String: Set<UUID>] = [:]
        var result = FixUpSuggestion(fixUp: candidate.fixUp, clips: candidate.clips, lines: [], changedLines: 0, samples: [])
        for segment in lines {
            guard !budget.isSpent else { return nil }
            // As heard, so lines this fix-up already corrected still count.
            let before = segment.engineText
            let change: ShowDocument.Change
            if let known = changes[before] {
                change = known
            } else {
                budget.spend(before.utf8.count)
                change = ShowDocument.Change(before: before, after: matcher.applying(to: before))
                changes[before] = change
            }
            guard change.after != before else { continue }
            if judged[before, default: []].insert(segment.channelID).inserted {
                for listener in listeners {
                    guard !budget.isSpent else { return nil }
                    budget.spend(1 + listener.matcher.phrases.count * change.wordCount)
                    if listener.loses(change, on: segment.channelID) { return nil }
                }
            }
            result.changedLines += 1
            if result.lines.count < 3 { result.lines.append(segment.id) }
            if result.samples.count < 2 {
                let sample = excerpt(before, change.after)
                if !result.samples.contains(where: { $0.before == sample.before }) { result.samples.append(sample) }
            }
        }
        return result
    }

    /// Both texts on one line each, cut to the part around the first change.
    private static func excerpt(_ before: String, _ after: String) -> (before: String, after: String) {
        let lead = 40, length = 100
        let shared = zip(before, after).prefix { $0 == $1 }.count
        var start = max(0, shared - lead)
        // From the start of a word, when there is one.
        if start > 0, let space = before.dropFirst(start).prefix(shared - start).firstIndex(where: \.isWhitespace) {
            start = before.distance(from: before.startIndex, to: space) + 1
        }
        func cut(_ text: String) -> String {
            let rest = text.dropFirst(start)
            let part = rest.prefix(length)
            return (start > 0 ? "…" : "") + String(part.map { $0.isNewline ? " " : $0 }) + (part.endIndex < rest.endIndex ? "…" : "")
        }
        return (cut(before), cut(after))
    }
}

extension ShowDocument {
    /// A text and what a fix-up makes of it, split into words once for every
    /// rule that reads it.
    fileprivate struct Change {
        let before: String
        let after: String
        let wordsBefore: [String]
        let wordsAfter: [String]

        init(before: String, after: String) {
            self.before = before
            self.after = after
            wordsBefore = KeywordMatcher.tokens(before)
            wordsAfter = after == before ? wordsBefore : KeywordMatcher.tokens(after)
        }

        var wordCount: Int { wordsBefore.count + wordsAfter.count }
    }

    /// What a rule or a highlight that is on listens for.
    fileprivate struct Listener {
        let matcher: KeywordMatcher.Phrases
        let channelIDs: Set<UUID>

        /// Whether it matches a line as heard and not once corrected. Always
        /// false for patterns, which can be too slow for a whole session.
        func loses(_ change: Change, on channel: UUID) -> Bool {
            matcher.mode != .regularExpression && AutomationEvaluator.listens(channelIDs, to: channel)
                && !matcher.matches(in: change.before, words: change.wordsBefore).isEmpty
                && matcher.matches(in: change.after, words: change.wordsAfter).isEmpty
        }

        /// The same for one of its phrases by itself, patterns included.
        /// `nil` when a pattern can't say.
        func loses(phrase index: Int, to change: Change, patterns: inout KeywordMatcher.PatternCheck) -> Bool? {
            guard let before = matcher.hears(index, in: change.before, words: change.wordsBefore, check: &patterns) else { return nil }
            guard before else { return false }
            return matcher.hears(index, in: change.after, words: change.wordsAfter, check: &patterns).map { !$0 }
        }

        /// Whether a phrase has the wrong form in it. Not when only capitals
        /// change, or how words are split, which matching ignores anyway.
        func isRewritten(_ phrase: String, by fixUp: FixUpText.Matcher) -> Bool {
            let after = fixUp.applying(to: phrase)
            guard after != phrase else { return false }
            if matcher.mode == .regularExpression { return after.lowercased() != phrase.lowercased() }
            return KeywordMatcher.tokens(after).joined() != KeywordMatcher.tokens(phrase).joined()
        }
    }

    /// What a fix-up must leave alone: the vocabulary, the names of channels
    /// and groups, and what rules and highlights listen for.
    fileprivate func textsInUse(_ listeners: [Listener]) -> [String] {
        globalVocabulary + channels.map(\.name) + groups.map(\.name) + listeners.flatMap(\.matcher.phrases)
    }

    fileprivate var listeners: [Listener] {
        rules.filter(\.isEnabled).map { Listener(matcher: .init($0.phrases, mode: $0.matchMode), channelIDs: $0.channelIDs) }
            + highlights.filter(\.isEnabled).map { Listener(matcher: .init($0.phrases, mode: $0.matchMode), channelIDs: $0.channelIDs) }
    }

    /// Phrases of rules and highlights that are on and listen for what the
    /// fix-up replaces, so could stop matching: those it would rewrite, and
    /// those that match its `find` and not its `replacement`. Each phrase is
    /// judged by itself, as its rule matches. None when the fix-up is off, and
    /// a pattern that takes too long to check is left out.
    public func phrasesSilenced(by fixUp: FixUp) -> [String] {
        var patterns = KeywordMatcher.PatternCheck()
        return Self.phrasesSilenced(by: fixUp, among: listeners, patterns: &patterns)
    }

    /// The same for many fix-ups, by ID, leaving out those that silence
    /// nothing. Runs off the main thread, since a long list against many
    /// rules takes a while, and stops early when its task is cancelled.
    @concurrent public func phrasesSilenced(byEach fixUps: [FixUp]) async -> [FixUp.ID: [String]] {
        await phrasesSilenced(byEach: fixUps, patternTimeLimit: KeywordMatcher.regexTimeLimit)
    }

    @concurrent func phrasesSilenced(byEach fixUps: [FixUp], patternTimeLimit: Double) async -> [FixUp.ID: [String]] {
        let listeners = listeners
        var patterns = KeywordMatcher.PatternCheck(timeLimit: patternTimeLimit)
        var silenced: [FixUp.ID: [String]] = [:]
        for fixUp in fixUps {
            guard !Task.isCancelled else { break }
            let phrases = Self.phrasesSilenced(by: fixUp, among: listeners, patterns: &patterns)
            if !phrases.isEmpty { silenced[fixUp.id] = phrases }
        }
        return silenced
    }

    private static func phrasesSilenced(by fixUp: FixUp, among listeners: [Listener],
                                        patterns: inout KeywordMatcher.PatternCheck) -> [String] {
        guard fixUp.isEnabled else { return [] }
        let matcher = FixUpText.Matcher([fixUp])
        let change = Change(before: fixUp.find, after: fixUp.replacement)
        var seen: Set<String> = []
        return listeners.flatMap { listener in
            listener.matcher.phrases.enumerated()
                .filter { listener.isRewritten($0.element, by: matcher) || listener.loses(phrase: $0.offset, to: change, patterns: &patterns) == true }
                .map(\.element)
        }
        .filter { seen.insert($0).inserted }
    }
}

// MARK: The open show

/// Why a fix-up the Review offers shouldn't go into the open show with one
/// click. It can still be added by hand, where Settings warns.
public enum FixUpObstacle: Equatable, Sendable {
    case refused(FixUp.Refusal)
    /// A rule or highlight that is on listens for this phrase.
    case silences(String)
    /// A pattern took too long, so it may be silenced.
    case cannotCheck
    /// The vocabulary doesn't have the name.
    case nameNotKnown(String)
    /// The vocabulary, or a channel or group name, has the wrong form.
    case formIsUsed(String)

    public var message: String {
        switch self {
        case .refused(let refusal):
            (refusal.message ?? "This fix-up can’t be added.") + " See Settings › Speech."
        case .silences(let phrase):
            "A rule or highlight in the open show listens for \(FixUp.quoted(phrase)) and wouldn’t hear it any more." + Self.byHand
        case .cannotCheck:
            "A rule or highlight in the open show took too long to check, so this might stop it." + Self.byHand
        case .nameNotKnown(let name):
            "\(FixUp.quoted(name)) isn’t in the open show’s vocabulary." + Self.byHand
        case .formIsUsed(let form):
            "The open show uses \(FixUp.quoted(form)) in its vocabulary or names." + Self.byHand
        }
    }

    private static let byHand = " You can still add it in Settings › Speech."
}

/// The parts of a show that decide whether a fix-up can be offered.
public struct FixUpContext: Equatable, Sendable {
    private let rules: [AutomationRule]
    private let highlights: [HighlightRule]
    private let vocabulary: [String]
    private let fixUps: [FixUp]
    private let channels: [UUID]
    private let names: [String]

    public init(_ show: ShowDocument) {
        rules = show.rules
        highlights = show.highlights
        vocabulary = show.globalVocabulary
        fixUps = show.fixUps
        channels = show.channels.map(\.id)
        names = show.channels.map(\.name) + show.groups.map(\.name)
    }
}

/// Whether a show can take a fix-up, and which state of the show that is for.
public struct FixUpCheck: Sendable {
    let fixUp: FixUp
    let context: FixUpContext
    public let obstacle: FixUpObstacle?

    /// Whether this is about this fix-up and the show as it is now.
    public func isCurrent(for fixUp: FixUp, in show: ShowDocument) -> Bool {
        self.fixUp == fixUp && context == FixUpContext(show)
    }

    public func allows(_ fixUp: FixUp, in show: ShowDocument) -> Bool {
        obstacle == nil && isCurrent(for: fixUp, in: show)
    }
}

extension ShowDocument {
    /// ``obstacle(toAdding:patternTimeLimit:)`` off the main thread, since
    /// many rules take a while.
    @concurrent public func checkAdding(_ fixUp: FixUp) async -> FixUpCheck {
        FixUpCheck(fixUp: fixUp, context: FixUpContext(self), obstacle: obstacle(toAdding: fixUp))
    }

    /// Why this show shouldn't take a fix-up offered for a session, or `nil`
    /// when it can. An offer is judged by the show saved with the session, and
    /// this one may have changed since.
    func obstacle(toAdding fixUp: FixUp, patternTimeLimit: Double = KeywordMatcher.regexTimeLimit) -> FixUpObstacle? {
        guard canApply(.addFixUp(fixUp)) else {
            return .refused(FixUp.refusal(find: fixUp.find, replacement: fixUp.replacement, in: fixUps) ?? .full)
        }
        var fixUp = fixUp
        fixUp.isEnabled = true
        let listeners = listeners
        var patterns = KeywordMatcher.PatternCheck(timeLimit: patternTimeLimit)
        if let phrase = Self.phrasesSilenced(by: fixUp, among: listeners, patterns: &patterns).first { return .silences(phrase) }
        if patterns.hasUnknown { return .cannotCheck }
        // Tidied as the offer's own text was.
        func tidy(_ term: String) -> String { (FixUp.cleaned(term) ?? term).lowercased() }
        let name = tidy(fixUp.replacement)
        guard vocabularyOfAllChannels.contains(where: { tidy($0) == name }) else { return .nameNotKnown(fixUp.replacement) }
        let matcher = FixUpText.Matcher([fixUp])
        return textsInUse(listeners).contains(where: matcher.changes) ? .formIsUsed(fixUp.find) : nil
    }
}
