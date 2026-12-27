import Foundation
import Testing
@testable import WilcoCore

@Suite("Misheard names")
struct MisheardNamesTests {
    let sm = ChannelConfig(name: "SM")
    var show: ShowDocument { ShowDocument(name: "Show", channels: [sm]) }

    /// One labelled clip per pair of what was said and what the live line had.
    func session(_ pairs: [(said: String, live: String)], words: WordsVerdict = .agreed)
        -> (segments: [TranscriptSegment], clips: SessionClips) {
        var segments: [TranscriptSegment] = []
        var manifest = ClipManifest()
        var labels = ClipLabels()
        for (i, pair) in pairs.enumerated() {
            let at = Double(i) * 20
            if !pair.live.isEmpty { segments.append(reviewLine(pair.live, channel: sm.id, at: at)) }
            let clip = ClipRecord(channel: sm.id, kind: .unclear, sessionOffset: at, duration: 3, engine: "parakeet")
            manifest.clips.append(clip)
            labels.clips.append(ClipLabel(clip: clip.id, words: words, text: words == .agreed ? pair.said : nil,
                                          candidates: ["parakeet-ultra": pair.said]))
        }
        return (segments, SessionClips(manifest: manifest, labels: labels))
    }

    func found(_ pairs: [(said: String, live: String)], show: ShowDocument? = nil) -> MisheardNames {
        let s = session(pairs)
        return MisheardNames.make(segments: s.segments, clips: s.clips, show: show ?? self.show)
    }

    func suggested(_ pairs: [(said: String, live: String)], show: ShowDocument? = nil) -> [VocabularySuggestion] {
        VocabularySuggestions.suggest(misheard: found(pairs, show: show), show: show ?? self.show)
    }

    func three(_ said: String, _ live: String) -> [(said: String, live: String)] { Array(repeating: (said, live), count: 3) }

    @Test func nameWrongOnTwoClipsIsSuggested() {
        let pairs = three("Thanks, Enzo.", "Thanks, end so.")
        #expect(suggested(pairs) == [VocabularySuggestion(term: "Enzo", heardAs: "end so", count: 3, fromClips: true)])
        #expect(suggested(Array(pairs.prefix(2))).map(\.count) == [2])
        #expect(suggested(Array(pairs.prefix(1))).isEmpty)
    }

    /// A fix-up corrects the line, but the model still got the name wrong.
    @Test func nameFixedInTheLineStillCounts() {
        var s = session(three("Thanks, Enzo.", "Thanks, end so."))
        for index in s.segments.indices {
            s.segments[index].heard = s.segments[index].text
            s.segments[index].text = "Thanks, Enzo."
        }
        let names = MisheardNames.make(segments: s.segments, clips: s.clips, show: show)
        #expect(names.wrong["Enzo"]?.heardAs == ["end so": 3])
    }

    @Test func nameHeardRightIsNotSuggested() {
        #expect(suggested(three("Thanks, Enzo.", "thanks enzo")).isEmpty)
        #expect(suggested(three("Is that Marlon's mic?", "Is that Marlon is Mike?")).isEmpty)
    }

    /// The same call written another way is not a mistake.
    @Test func spellingOfCallsIsNotAMistake() {
        let pairs = three("Enzo, stand by cue 10.", "Enzo standby queue ten")
            + three("Go to Enzo, Q 5.", "Go to Enzo, cue five.")
        #expect(found(pairs).wrong.isEmpty)
    }

    @Test func cueCallsAreNotNames() {
        let names = suggested(three("That is LX Standby Cue Five, Go.", "That is a sandbag few hive, no."))
        #expect(!names.contains { $0.term.contains("Cue") || $0.term.contains("Standby") || $0.term.contains("Go") })
    }

    /// Calls often open with a name. It counts once it has been seen as a name elsewhere.
    @Test func nameAtTheStartCountsOnceKnownAsAName() {
        let opening = three("Marlon, stand by.", "Merlin, stand by.")
        #expect(suggested(opening).isEmpty)
        let seen = suggested(opening + [("Thank you, Marlon.", "Thank you, Marlon.")])
        #expect(seen == [VocabularySuggestion(term: "Marlon", heardAs: "Merlin", count: 3, fromClips: true)])
    }

    @Test func channelNameCountsWithoutCapitals() {
        let withTea = ShowDocument(channels: [sm, ChannelConfig(name: "Tea Time")])
        #expect(suggested(three("tea time stand by", "T Time stand by"), show: withTea)
            == [VocabularySuggestion(term: "Tea Time", heardAs: "T Time", count: 3, fromClips: true)])
    }

    @Test func wordWrongOnlyInsideAPairIsNotOfferedAlone() {
        #expect(suggested(three("Ask Kirby Marsh now.", "Ask Curvy Marsh now.")).map(\.term) == ["Kirby Marsh"])
        // Wrong on its own too, so it stands by itself as well.
        let both = three("Ask Kirby Marsh now.", "Ask Curvy Marsh now.") + three("Ask Kirby now.", "Ask Curvy now.")
        #expect(Set(suggested(both).map(\.term)) == ["Kirby", "Kirby Marsh"])
    }

    @Test func possessiveCountsTowardsTheName() {
        let pairs = [("Where is Kirby?", "Where is curvy?"), ("Use Kirby's mic.", "Use curvy's mic."), ("Use Kirby’s mic.", "Use curvy mic.")]
        #expect(suggested(pairs).map(\.term) == ["Kirby"])
    }

    @Test func knownWordsAreNotSuggested() {
        var known = show
        known.globalVocabulary = ["enzo"]
        #expect(suggested(three("Thanks, Enzo.", "Thanks, end so."), show: known).isEmpty)
    }

    @Test func leftOutNameHasNothingItWasHeardAs() {
        #expect(suggested(three("Thanks, Enzo.", "Thanks."))
            == [VocabularySuggestion(term: "Enzo", heardAs: nil, count: 3, fromClips: true)])
    }

    @Test func disputedClipsAndMissingLinesDoNotCount() {
        let s = session(three("Thanks, Enzo.", "Thanks, end so."), words: .disputed)
        #expect(MisheardNames.make(segments: s.segments, clips: s.clips, show: show).wrong.isEmpty)
        #expect(found(three("Thanks, Enzo.", "")).wrong.isEmpty)
    }

    @Test func earlierSessionsAddUp() {
        var before = SessionSummary(id: URL(filePath: "/a"), started: .now, showName: "Show", lines: 2,
                                    fillerShare: 0, unclearShare: 0, delayP90: nil)
        before.misheard = found([("Thanks, Enzo.", "Thanks, end so."), ("Thanks, Enzo.", "Thanks, end so.")])
        let s = session([("Thanks, Enzo.", "Thanks, handsome.")])
        #expect(ShowReview.make(segments: s.segments, show: show, clips: s.clips).suggestions.isEmpty)
        let review = ShowReview.make(segments: s.segments, show: show, history: [before], clips: s.clips)
        #expect(review.suggestions == [VocabularySuggestion(term: "Enzo", heardAs: "end so", count: 3, fromClips: true)])
        // Show lines can only open this session's lines.
        #expect(review.findings.first { $0.id == "vocabulary" }?.evidence == [s.segments[0].id])
    }

    @Test func findingOffersTheNamesAsAFix() throws {
        let s = session(three("Thanks, Enzo.", "Thanks, end so."))
        let finding = try #require(ShowReview.make(segments: s.segments, show: show, clips: s.clips)
            .findings.first { $0.id == "vocabulary" })
        #expect(finding.fixes.map(\.fix) == [.addVocabulary(["Enzo"])])
        #expect(finding.detail.contains("“Enzo” was wrong in 3 checked clips, for example as “end so”."))
        #expect(finding.evidence == s.segments.map(\.id))
    }

    /// The wrong form is often capitalised and heard a lot; offering both would undo the fix.
    @Test func wrongFormIsNotOfferedAsAName() {
        let misheard = found(three("Thanks, Marlon.", "Thanks, Marlin."))
        let all = VocabularySuggestions.suggest(counts: NameCounts(counts: ["Marlin": 9, "Dana": 4]), misheard: misheard, show: show)
        #expect(all.map(\.term) == ["Marlon", "Dana"])
    }

    // MARK: Damaged or made-up files

    @Test func oversizedAnswersAreSkippedQuickly() {
        let huge = Array(repeating: "Enzo Marsh", count: 200_000).joined(separator: " ")
        let start = ContinuousClock.now
        #expect(found(three(huge, huge) + three("Thanks, Enzo.", huge) + three(huge, "Thanks.")).wrong.isEmpty)
        #expect(ContinuousClock.now - start < .seconds(60))
    }

    @Test func oddCharactersAreNotOffered() {
        for odd in ["A\u{202E}bcd", "Ab\u{0000}cd", "<Script>", "Ab{text}", String(repeating: "Ab", count: 60)] {
            #expect(suggested(three("Thanks, \(odd)", "Thanks, nobody.")).isEmpty)
        }
    }

    @Test func randomTextNeverCrashes() {
        let parts = ["Stand", "by", "Q", "5", "Q5", "queue", "Enzo", "Kirby's", "Tea", "Time", "—", "'", "’", "-9223372036854775808",
                     "9223372036854775807", "É", "👩‍🚀", "stand-by", "OK", "1,000", "..."]
        var generator = SystemRandomNumberGenerator()
        let withTea = ShowDocument(channels: [sm, ChannelConfig(name: "Tea Time"), ChannelConfig(name: "—'")])
        // Few enough not to hold up the tests beside it under a sanitizer.
        for _ in 0..<200 {
            func text() -> String {
                (0..<Int.random(in: 0...8, using: &generator)).map { _ in parts.randomElement(using: &generator)! }.joined(separator: " ")
            }
            let said = text()
            _ = suggested(three(said, text()), show: withTea)
            #expect(found([(said, said)], show: withTea).wrong.isEmpty, "\(said)")
        }
    }
}
