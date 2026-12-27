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
        let nameWords: [String]
        let fixUp: FixUp
        let words: [String]
        let clips: Int
    }

    /// Most candidates looked at closely, so made-up clips can't hold up the
    /// review. More than a full list of fix-ups, whose mistakes keep counting.
    private static let maximumCandidates = FixUp.maximumCount + 100

    public static func suggest(misheard: MisheardNames, show: ShowDocument, segments: [TranscriptSegment]) -> [FixUpSuggestion] {
        let candidates = candidates(in: misheard, show: show)
        guard !candidates.isEmpty else { return [] }
        let claims = claims(in: misheard)
        let said = runs(candidates.map { spoken($0.fixUp.find) }, saidIn: misheard.answers)
        let showNames = show.globalVocabulary + show.channels.map(\.name) + show.groups.map(\.name)
        let listeners = show.listeners
        let lines = linesByFirstWord(of: candidates, in: segments)
        var offered: [FixUpSuggestion] = []
        for candidate in candidates where offered.count < ReviewThresholds.fixUpMaximumOffers {
            let fix = ShowFix.addFixUp(candidate.fixUp)
            guard show.canApply(fix), !show.isApplied(fix),
                  !said.contains(spoken(candidate.fixUp.find)),
                  !isClaimedByAnother(candidate, claims: claims[candidate.words] ?? [:])
            else { continue }
            let matcher = FixUpText.Matcher([candidate.fixUp])
            guard !showNames.contains(where: matcher.changes),
                  show.phrasesSilenced(by: candidate.fixUp).isEmpty,
                  let suggestion = suggestion(candidate, lines: lines[candidate.words.first ?? ""] ?? [], listeners: listeners)
            else { continue }
            offered.append(suggestion)
        }
        return offered
    }

    /// Every known name's wrong forms heard on enough clips, most clips first.
    private static func candidates(in misheard: MisheardNames, show: ShowDocument) -> [Candidate] {
        let known = VocabularySuggestions.known(to: show)
        // The show's own spelling is the one to write.
        let spelled = Dictionary(show.globalVocabulary.map { ($0.lowercased(), $0) }, uniquingKeysWith: { first, _ in first })

        var result: [Candidate] = []
        let terms = misheard.wrong.keys.filter { known.contains($0.lowercased()) }.sorted()
        for (name, terms) in Dictionary(grouping: terms, by: { $0.lowercased() }) {
            var forms: [String: Int] = [:]
            var written: [String: Int] = [:]
            for evidence in terms.compactMap({ misheard.wrong[$0] }) {
                forms.merge(evidence.despiteVocabulary, uniquingKeysWith: +)
                for (text, count) in evidence.heardAs { written[MisheardNames.withoutPossessive(text), default: 0] += count }
            }
            // As usually written: forms are lowercased, and the card isn't.
            var usual: [String: (text: String, count: Int)] = [:]
            for (text, count) in written {
                let best = usual[text.lowercased()] ?? (text, 0)
                if (count, best.text) > (best.count, text) { usual[text.lowercased()] = (text, count) }
            }
            guard let replacement = FixUp.cleaned(spelled[name] ?? terms[0]) else { continue }
            for (words, spellings) in Dictionary(grouping: forms.keys, by: { FixUpText.words(in: $0).map(\.key) }) {
                guard let (form, clips) = widest(spellings, counts: forms), clips >= ReviewThresholds.fixUpMinimumClips,
                      MisheardNames.cleaned(form) != nil, isDistinct(form),
                      let find = FixUp.cleaned(usual[form]?.text ?? form) else { continue }
                result.append(Candidate(name: name, nameWords: FixUpText.words(in: name).map(\.key),
                                        fixUp: FixUp(find: find, replacement: replacement), words: words, clips: clips))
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

    /// For each wrong form's words, the names heard that way and on how many
    /// clips. Names the vocabulary doesn't have count too.
    private static func claims(in misheard: MisheardNames) -> [[String]: [String: Int]] {
        var claims: [[String]: [String: Int]] = [:]
        for (term, evidence) in misheard.wrong {
            for (text, count) in evidence.heardAs {
                let words = FixUpText.words(in: MisheardNames.withoutPossessive(text)).map(\.key)
                claims[words, default: [:]][term.lowercased(), default: 0] += count
            }
        }
        return claims
    }

    /// Whether another name was heard this way too, so nobody can tell which
    /// was meant.
    private static func isClaimedByAnother(_ candidate: Candidate, claims: [String: Int]) -> Bool {
        let own = claims[candidate.name] ?? 0
        return claims.contains { name, count in
            guard name != candidate.name else { return false }
            let words = FixUpText.words(in: name).map(\.key)
            // "Kirby Marsh" is still Kirby.
            if words[...].containsRun(candidate.nameWords) { return false }
            // "Marsh" is wrong on the same clips as "Kirby Marsh". Only more
            // than those means it was said by itself.
            if candidate.nameWords[...].containsRun(words) { return count > own }
            return true
        }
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

    /// The final lines that have each candidate's first word, so looking at a
    /// candidate doesn't mean reading the whole session again.
    private static func linesByFirstWord(of candidates: [Candidate], in segments: [TranscriptSegment]) -> [String: [TranscriptSegment]] {
        let wanted = Set(candidates.compactMap(\.words.first))
        var lines: [String: [TranscriptSegment]] = [:]
        for segment in segments where segment.isFinal {
            // A one-word find also matches the word's possessive.
            let words = Set(FixUpText.words(in: segment.engineText).flatMap { [$0.key, MisheardNames.withoutPossessive($0.key)] })
            for word in words where wanted.contains(word) { lines[word, default: []].append(segment) }
        }
        return lines
    }

    /// What the candidate would change in `lines`, or nil when one of them
    /// would stop matching a rule or highlight it matched as heard ("standby T").
    private static func suggestion(_ candidate: Candidate, lines: [TranscriptSegment],
                                   listeners: [ShowDocument.Listener]) -> FixUpSuggestion? {
        let matcher = FixUpText.Matcher([candidate.fixUp])
        var result = FixUpSuggestion(fixUp: candidate.fixUp, clips: candidate.clips, lines: [], changedLines: 0, samples: [])
        for segment in lines {
            // As heard, so lines this fix-up already corrected still count.
            let before = segment.engineText
            let after = matcher.applying(to: before)
            guard after != before else { continue }
            guard !listeners.contains(where: { $0.loses(before, to: after, on: segment.channelID) }) else { return nil }
            result.changedLines += 1
            if result.lines.count < 3 { result.lines.append(segment.id) }
            if result.samples.count < 2 {
                let sample = excerpt(before, after)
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
    /// What a rule or a highlight that is on listens for.
    fileprivate struct Listener {
        let phrases: [String]
        let mode: KeywordMatchMode
        let channelIDs: Set<UUID>

        /// Whether it matches a line as heard and not once corrected. Always
        /// false for patterns: a slow one run over a whole session would be
        /// switched off for the live show as well.
        func loses(_ before: String, to after: String, on channel: UUID) -> Bool {
            mode != .regularExpression && AutomationEvaluator.listens(channelIDs, to: channel)
                && !KeywordMatcher.matches(phrases, in: before, mode: mode).isEmpty
                && KeywordMatcher.matches(phrases, in: after, mode: mode).isEmpty
        }
    }

    fileprivate var listeners: [Listener] {
        rules.filter(\.isEnabled).map { Listener(phrases: $0.phrases, mode: $0.matchMode, channelIDs: $0.channelIDs) }
            + highlights.filter(\.isEnabled).map { Listener(phrases: $0.phrases, mode: $0.matchMode, channelIDs: $0.channelIDs) }
    }

    /// Phrases of rules and highlights that are on and listen for what the
    /// fix-up replaces, so could stop matching: those it would rewrite, and
    /// those that match its `find` and not its `replacement`. Each phrase is
    /// judged by itself, as its rule matches. None when the fix-up is off.
    public func phrasesSilenced(by fixUp: FixUp) -> [String] {
        guard fixUp.isEnabled else { return [] }
        let matcher = FixUpText.Matcher([fixUp])
        var seen: Set<String> = []
        return listeners.flatMap { listener in
            listener.phrases.filter { phrase in
                func isHeard(in text: String) -> Bool {
                    !KeywordMatcher.matches([phrase], in: text, mode: listener.mode).isEmpty
                }
                return matcher.changes(phrase) || (isHeard(in: fixUp.find) && !isHeard(in: fixUp.replacement))
            }
        }
        .filter { seen.insert($0).inserted }
    }
}
