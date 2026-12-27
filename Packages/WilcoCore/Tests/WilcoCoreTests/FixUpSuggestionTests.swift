import Foundation
import Testing
@testable import WilcoCore

@Suite("Fix-up suggestions")
struct FixUpSuggestionTests {
    typealias Pairs = [(said: String, live: String)]

    let base = MisheardNamesTests()
    let wrong = (said: "Go to Tea Time now.", live: "Go to T Time now.")

    /// Knows "Tea Time" already.
    var show: ShowDocument { ShowDocument(name: "Show", channels: [base.sm], globalVocabulary: ["Tea Time"]) }

    func times(_ count: Int, _ pair: (said: String, live: String)) -> Pairs { Array(repeating: pair, count: count) }

    /// What a review of one session with these clips offers. `earlier` was
    /// recorded with `earlierShow`.
    func offers(_ pairs: Pairs, show: ShowDocument? = nil, earlier: Pairs = [], earlierShow: ShowDocument? = nil) -> [FixUpSuggestion] {
        let show = show ?? self.show
        let session = base.session(pairs)
        var misheard = MisheardNames.make(segments: session.segments, clips: session.clips, show: show)
        misheard.add(base.found(earlier, show: earlierShow ?? show))
        return FixUpSuggestions.suggest(misheard: misheard, show: show, segments: session.segments)
    }

    func written(_ offers: [FixUpSuggestion]) -> [String] { offers.map { "\($0.fixUp.find) → \($0.fixUp.replacement)" } }

    // MARK: When one is offered

    @Test func offeredAtThreeClipsAcrossSessions() throws {
        let offer = try #require(offers(times(2, wrong), earlier: [wrong]).first)
        #expect(offer.fixUp.find == "T Time")
        #expect(offer.fixUp.replacement == "Tea Time")
        #expect(offer.fixUp.isEnabled)
        #expect(offer.clips == 3)
        #expect(offer.changedLines == 2)
    }

    @Test func notOfferedAtTwo() {
        #expect(offers([wrong], earlier: [wrong]).isEmpty)
        #expect(offers(times(3, wrong)).count == 1)
    }

    @Test func clipsFromBeforeTheNameWasAddedDoNotCount() {
        let before = ShowDocument(name: "Show", channels: [base.sm])
        #expect(offers(times(2, wrong), earlier: times(5, wrong), earlierShow: before).isEmpty)
        #expect(offers(times(2, wrong), earlier: times(5, wrong)).map(\.clips) == [7])
    }

    @Test func notOfferedForANameTheShowNoLongerKnows() {
        var forgotten = show
        forgotten.globalVocabulary = []
        #expect(offers([], show: forgotten, earlier: times(3, wrong), earlierShow: show).isEmpty)
        #expect(offers([], earlier: times(3, wrong)).count == 1)
    }

    @Test func notOfferedWhenAnAnswerContainsIt() {
        for said in ["Meet at t time.", "It is T Time's turn.", "It is T Time’s turn."] {
            #expect(offers(times(3, wrong) + [(said, said)]).isEmpty, "\(said)")
            // Said on a clip with no live line, or in an earlier session.
            #expect(offers(times(3, wrong) + [(said, "")]).isEmpty, "\(said)")
            #expect(offers(times(3, wrong), earlier: [(said, said)]).isEmpty, "\(said)")
        }
        // Parts of words are something else.
        #expect(offers(times(3, wrong) + [("Set the t timer.", "Set the t timer.")]).count == 1)
    }

    @Test func notOfferedForCallWords() {
        for live in ["Go to standby now.", "Go to cue five now.", "Go to ten now."] {
            #expect(offers(times(3, (wrong.said, live))).isEmpty, "\(live)")
        }
    }

    /// Replacing these everywhere would wreck lines about something else.
    @Test func notOfferedForSmallWordsOrALetter() {
        var enzo = show
        enzo.globalVocabulary = ["Enzo"]
        for live in ["Ask and so now.", "Ask Q now."] {
            #expect(offers(times(3, ("Ask Enzo now.", live)), show: enzo).isEmpty, "\(live)")
        }
        #expect(written(offers(times(3, ("Ask Enzo now.", "Ask end so now.")), show: enzo)) == ["end so → Enzo"])
    }

    @Test func notOfferedWhenTwoNamesClaimIt() {
        var both = show
        both.globalVocabulary.append("Tee Time")
        let other = (said: "Go to Tee Time now.", live: "Go to T Time now.")
        #expect(offers(times(4, wrong) + [other], show: both).isEmpty)
        // It needn't be in the vocabulary to be who was meant.
        #expect(offers(times(4, wrong) + [other]).isEmpty)
        #expect(offers(times(4, wrong), show: both).count == 1)
    }

    /// The parts of a longer name are wrong on the same clips as the whole.
    @Test func partsOfTheNameAreNotAnotherName() {
        let joined = (said: "Go to Tea Time now.", live: "Go to Teatime now.")
        #expect(written(offers(times(3, joined))) == ["Teatime → Tea Time"])
        // Here the part was said by itself.
        #expect(offers(times(3, joined) + [("Ask for Time now.", "Ask for Teatime now.")]).isEmpty)
    }

    /// Which of the two names "Curby" stands for is only known where the whole
    /// name was said.
    @Test func overlappingNamesAreToldApart() {
        func offered(_ vocabulary: [String], _ pairs: Pairs) -> [String] {
            var names = show
            names.globalVocabulary = vocabulary
            return written(offers(pairs, show: names))
        }
        let whole = times(3, (said: "Ask Kirby Marsh now.", live: "Ask Curby now."))
        let alone = times(3, (said: "Ask Kirby now.", live: "Ask Curby now."))
        #expect(offered(["Kirby Marsh", "Marsh"], whole) == ["Curby → Kirby Marsh"])
        #expect(offered(["Kirby Marsh", "Marsh", "Kirby"], whole) == ["Curby → Kirby Marsh"])
        #expect(offered(["Kirby", "Marsh"], whole).isEmpty)
        #expect(offered(["Kirby Marsh", "Kirby"], whole + alone).isEmpty)
        #expect(offered(["Kirby"], whole + alone).isEmpty)
        #expect(offered(["Kirby"], alone) == ["Curby → Kirby"])
        // The same at the start of a sentence, where a capital proves nothing.
        #expect(offered(["Kirby", "Marsh"], times(3, (said: "Kirby Marsh now.", live: "Curby now."))).isEmpty)

        let joined = times(3, (said: "Go to Tea Time now.", live: "Go to Teatime now."))
        #expect(offered(["Tea Time"], joined) == ["Teatime → Tea Time"])
        for part in ["Tea", "Time"] {
            #expect(offered(["Tea Time"], joined + [("Go to \(part) now.", "Go to Teatime now.")]).isEmpty, "\(part)")
        }
    }

    /// Terms that aren't written like names still say where their parts were said.
    @Test func longerTermsShieldTheirParts() {
        func offered(_ vocabulary: [String], rule: String? = nil, _ said: String, _ live: String) -> [String] {
            var terms = show
            terms.globalVocabulary = vocabulary
            if let rule { terms.rules = [AutomationRule(name: "A", phrases: [rule])] }
            return written(offers(times(3, (said, live)), show: terms))
        }
        #expect(offered(["Royal Opera House", "Opera House"], "Go to Royal Opera House now.", "Go to Opry now.") == ["Opry → Royal Opera House"])
        #expect(offered(["Anna Kirby Marsh", "Kirby Marsh"], "Go to Anna Kirby Marsh now.", "Go to Curby now.") == ["Curby → Anna Kirby Marsh"])
        #expect(offered(["Tea and Cake", "Cake"], "Go to Tea and Cake now.", "Go to Teacake now.") == ["Teacake → Tea and Cake"])
        #expect(offered(["front of house", "House"], "Go to Front of House now.", "Go to Frontus now.") == ["Frontus → front of house"])
        // Said as a possessive, with either apostrophe.
        for mark in ["'", "’"] {
            #expect(offered(["Anna Kirby Marsh", "Kirby Marsh"], "Check Anna Kirby Marsh\(mark)s mic.", "Check Curby\(mark)s mic.")
                == ["Curby → Anna Kirby Marsh"], "\(mark)")
            #expect(offered(["Royal Opera House", "Opera House"], "Go to Royal Opera House\(mark)s door now.", "Go to Opry door now.")
                == ["Opry → Royal Opera House"], "\(mark)")
            #expect(offered(["front of house", "House"], "Go to Front of House\(mark)s desk now.", "Go to Frontus desk now.")
                == ["Frontus → front of house"], "\(mark)")
            #expect(offered(["Kirby Marsh"], rule: "Anna Kirby Marsh", "Check Anna Kirby Marsh\(mark)s mic.", "Check Curby\(mark)s mic.").isEmpty, "\(mark)")
            // The rest of the phrase was right, so this is about the name.
            #expect(offered(["Tea Time"], rule: "lasers Tea Time", "Now lasers Tea Time\(mark)s cue.", "Now lasers T Time\(mark)s cue.")
                == ["T Time → Tea Time"], "\(mark)")
        }
        #expect(offered(["Tea & Cake", "Cake"], "Go to Tea and Cake now.", "Go to Teacake now.").isEmpty)
        // A phrase isn't a name, so a part of it still counts when the rest was right.
        #expect(offered(["Tea Time"], rule: "Tea Time lasers", "Now Tea Time lasers.", "Now T Time lasers.") == ["T Time → Tea Time"])
        #expect(offered(["Tea Time"], rule: "Tea Time lasers", "Now Tea Time lasers.", "Now Teasers.").isEmpty)
    }

    @Test func termsPlacedForFixUpsAreNotNamesToAdd() {
        var terms = show
        terms.globalVocabulary = ["Royal Opera House", "front of house"]
        let pairs = times(3, (said: "Go to Royal Opera House now.", live: "Go to Opry now."))
            + times(3, (said: "Go to front of house now.", live: "Go to frontus now."))
        let with = base.found(pairs, show: terms), without = base.found(pairs)
        func counted(_ names: MisheardNames) -> [String: [String: Int]] { names.wrong.filter { $0.value.clips > 0 }.mapValues(\.heardAs) }
        #expect(with.wrong["Royal Opera House"]?.despiteVocabulary == ["opry": 3])
        #expect(counted(with) == counted(without))
        #expect(VocabularySuggestions.suggest(misheard: with, show: base.show) == VocabularySuggestions.suggest(misheard: without, show: base.show))
    }

    @Test func noTwoOffersShareAFind() {
        let said = ["Ask Kirby Marsh now.", "Ask Kirby now.", "Ask Marsh now.", "Kirby Marsh, go.", "Go to Kirby, Marsh."]
        let live = ["Ask Curby now.", "Ask Curby Marsh now.", "Curby now.", "Ask Kirby Curby now."]
        var names = show
        names.globalVocabulary = ["Kirby Marsh", "Kirby", "Marsh"]
        for first in said { for second in said { for heard in live {
            let finds = offers(times(3, (first, heard)) + times(3, (second, heard)), show: names).map(\.fixUp.words)
            #expect(Set(finds).count == finds.count, "\(first) \(second) \(heard)")
        } } }
    }

    @Test func notOfferedWhenARuleListensForIt() {
        var listening = show
        listening.rules = [AutomationRule(name: "Tea", phrases: ["stand by t-time"])]
        #expect(offers(times(3, wrong), show: listening).isEmpty)
        listening.rules[0].isEnabled = false
        #expect(offers(times(3, wrong), show: listening).count == 1)
        listening.highlights = [HighlightRule(name: "Tea", phrases: ["T Time"])]
        #expect(offers(times(3, wrong), show: listening).isEmpty)
    }

    @Test func phrasesSilencedAreThoseTheFixUpChanges() {
        let fixUp = FixUp(find: "T Time", replacement: "Tea Time")
        var listening = show
        listening.rules = [AutomationRule(name: "A", phrases: ["T Time go", "Tea Time", "t timer"]),
                           AutomationRule(name: "B", isEnabled: false, phrases: ["T Time two"])]
        listening.highlights = [HighlightRule(name: "C", phrases: ["t time", "T Time go"])]
        #expect(listening.phrasesSilenced(by: fixUp) == ["T Time go", "t time"])
    }

    /// Rules ignore capitals and how words are split, so these change nothing.
    @Test func aFixUpForCapitalsOrSpacingSilencesNothing() {
        var listening = show
        for mode in [KeywordMatchMode.containsAny, .containsAll, .startsWith] {
            listening.rules = [AutomationRule(name: "A", phrases: ["tea time go", "teatime"], matchMode: mode)]
            for find in ["tea time", "tea-time", "teatime"] {
                #expect(listening.phrasesSilenced(by: FixUp(find: find, replacement: "Tea Time")).isEmpty, "\(mode) \(find)")
            }
        }
        // A pattern ignores capitals too, but is exact about the rest.
        listening.rules = [AutomationRule(name: "A", phrases: [#"tea time (go|now)"#, #"teatime (go|now)"#], matchMode: .regularExpression)]
        #expect(listening.phrasesSilenced(by: FixUp(find: "tea time", replacement: "Tea Time")).isEmpty)
        #expect(listening.phrasesSilenced(by: FixUp(find: "teatime", replacement: "Tea Time")) == [#"teatime (go|now)"#])
    }

    /// Settings asks about the whole list at once.
    @Test func phrasesSilencedByAListAreTheSameAsOneByOne() async {
        var listening = show
        listening.rules = [AutomationRule(name: "A", phrases: ["T Time go", "Curby", "lasers"])]
        listening.highlights = [HighlightRule(name: "B", phrases: ["TTime"])]
        let fixUps = [FixUp(find: "T Time", replacement: "Tea Time"), FixUp(find: "Curby", replacement: "Kirby"),
                      FixUp(find: "lasers", replacement: "Lasers"), FixUp(find: "T", replacement: "Tee", isEnabled: false)]
        let found = await listening.phrasesSilenced(byEach: fixUps)
        #expect(found == [fixUps[0].id: ["T Time go", "TTime"], fixUps[1].id: ["Curby"]])
        for fixUp in fixUps { #expect(found[fixUp.id] ?? [] == listening.phrasesSilenced(by: fixUp)) }
    }

    /// Judged as the rule itself matches: "TTime" also hears "T Time".
    @Test func phrasesTheRuleFindsOnlyInTheWrongFormAreSilenced() {
        let fixUp = FixUp(find: "T Time", replacement: "Tea Time")
        func silenced(_ phrases: [String], _ mode: KeywordMatchMode = .containsAny) -> [String] {
            var ruled = show, highlighted = show
            ruled.rules = [AutomationRule(name: "A", phrases: phrases, matchMode: mode)]
            highlighted.highlights = [HighlightRule(name: "A", phrases: phrases, matchMode: mode)]
            #expect(ruled.phrasesSilenced(by: fixUp) == highlighted.phrasesSilenced(by: fixUp))
            return ruled.phrasesSilenced(by: fixUp)
        }
        #expect(silenced(["TTime", "T", "Time", "Tea", "T Timer"]) == ["TTime", "T"])
        #expect(silenced([#"\bT\s+Time"#, #"T\w*\s+Time"#, "(", "(T+)+"], .regularExpression) == [#"\bT\s+Time"#])
        #expect(silenced(["T", "Time", "lasers"], .containsAll) == ["T"])
        #expect(silenced(["T", "Time"], .startsWith) == ["T"])
        var off = show
        off.rules = [AutomationRule(name: "A", isEnabled: false, phrases: ["TTime"])]
        #expect(off.phrasesSilenced(by: fixUp).isEmpty)
    }

    /// When a pattern takes too long to check, nobody can say what it hears:
    /// Settings doesn't warn, and the Review doesn't offer.
    @Test func aPatternTooSlowToCheck() async {
        let slow = "(.|..|...)+!\(UUID().uuidString)"
        let form = "Enz" + String(repeating: "o", count: 35)
        var ruled = show
        ruled.globalVocabulary = ["Enzo"]
        let session = base.session(times(3, ("Ask Enzo now.", "Ask \(form) now.")))
        func offered(_ phrase: String, _ mode: KeywordMatchMode) -> Int {
            ruled.rules = [AutomationRule(name: "A", phrases: [phrase], matchMode: mode)]
            let misheard = MisheardNames.make(segments: session.segments, clips: session.clips, show: ruled)
            return FixUpSuggestions.check(misheard: misheard, show: ruled, segments: session.segments, patternTimeLimit: 0).offered.count
        }
        #expect(offered(slow, .containsAny) == 1)
        #expect(offered(slow, .regularExpression) == 0)
        let fixUp = FixUp(find: form, replacement: "Enzo")
        #expect(await ruled.phrasesSilenced(byEach: [fixUp], patternTimeLimit: 0).isEmpty)
        // Other rules are still judged.
        ruled.rules.append(AutomationRule(name: "B", phrases: [form]))
        #expect(await ruled.phrasesSilenced(byEach: [fixUp], patternTimeLimit: 0) == [fixUp.id: [form]])
        #expect(!KeywordMatcher.stalledPatterns.contains(slow))
    }

    // MARK: The open show, which may have changed since the session

    /// The pair a review offers from the session's own copy of the show.
    private func offered() throws -> FixUp { try #require(offers(times(3, wrong)).first).fixUp }

    @Test func anOfferIsAllowedWhenTheOpenShowStillAgrees() async throws {
        let fixUp = try offered()
        #expect(show.obstacle(toAdding: fixUp) == nil)
        var open = show
        open.rules = [AutomationRule(name: "A", phrases: ["Tea Time go"]), AutomationRule(name: "B", isEnabled: false, phrases: ["T Time"])]
        open.globalVocabulary = [" tea  time "]
        #expect(open.obstacle(toAdding: fixUp) == nil)
        // Known only through a rule some channel listens for.
        open.globalVocabulary = []
        open.rules[0].phrases = ["Tea Time"]
        #expect(open.obstacle(toAdding: fixUp) == nil)
        // The same pair turned off can be turned back on.
        open.fixUps = [FixUp(find: "t-time", replacement: "Tea Time", isEnabled: false)]
        #expect(open.obstacle(toAdding: fixUp) == nil)
    }

    @Test func anOfferIsRefusedWhenItWouldSilenceTheOpenShow() throws {
        let fixUp = try offered()
        for phrase in ["T Time", "T Time go", "TTime"] {
            var open = show
            open.rules = [AutomationRule(name: "A", phrases: [phrase])]
            #expect(open.obstacle(toAdding: fixUp) == .silences(phrase))
            open.rules = []
            open.highlights = [HighlightRule(name: "A", phrases: [phrase])]
            #expect(open.obstacle(toAdding: fixUp) == .silences(phrase))
        }
        var open = show
        open.rules = [AutomationRule(name: "A", phrases: [#"\bT\s+Time"#], matchMode: .regularExpression)]
        #expect(open.obstacle(toAdding: fixUp) == .silences(#"\bT\s+Time"#))
    }

    @Test func anOfferIsRefusedWhenAPatternCannotBeChecked() {
        let slow = "(.|..|...)+!\(UUID().uuidString)"
        let fixUp = FixUp(find: "Tea" + String(repeating: "e", count: 35), replacement: "Tea Time")
        var open = show
        open.rules = [AutomationRule(name: "A", phrases: [slow], matchMode: .regularExpression)]
        #expect(open.obstacle(toAdding: fixUp, patternTimeLimit: 0) == .cannotCheck)
        #expect(!KeywordMatcher.stalledPatterns.contains(slow))
    }

    @Test func anOfferIsRefusedWhenTheOpenShowForgotTheName() throws {
        var open = show
        open.globalVocabulary = ["Marlon"]
        #expect(try open.obstacle(toAdding: offered()) == .nameNotKnown("Tea Time"))
        // A rule no channel of the show listens for doesn't teach it.
        open.rules = [AutomationRule(name: "A", phrases: ["Tea Time"], channelIDs: [UUID()])]
        #expect(try open.obstacle(toAdding: offered()) == .nameNotKnown("Tea Time"))
    }

    @Test func anOfferIsRefusedWhenTheOpenShowUsesTheWrongForm() throws {
        var open = show
        open.globalVocabulary.append("t time")
        #expect(try open.obstacle(toAdding: offered()) == .formIsUsed("T Time"))
        open = show
        open.channels.append(ChannelConfig(name: "T Time"))
        #expect(try open.obstacle(toAdding: offered()) == .formIsUsed("T Time"))
    }

    @Test func anOfferIsRefusedWhenTheListHasNoRoom() throws {
        let fixUp = try offered()
        var open = show
        let other = FixUp(find: "t-time", replacement: "Tee Time")
        open.fixUps = [other]
        #expect(open.obstacle(toAdding: fixUp) == .refused(.taken(by: other)))
        open.fixUps = (0..<FixUp.maximumCount).map { FixUp(find: "Wrong \($0)", replacement: "Right \($0)") }
        #expect(open.obstacle(toAdding: fixUp) == .refused(.full))
    }

    /// An answer worked out before the show changed must not be used after.
    @Test func aCheckIsOnlyGoodForTheShowItRead() async throws {
        let fixUp = try offered()
        let check = await show.checkAdding(fixUp)
        #expect(check.allows(fixUp, in: show))
        #expect(!check.allows(FixUp(find: "Curby", replacement: "Kirby"), in: show))
        var renamed = show
        renamed.name = "Other"
        #expect(check.allows(fixUp, in: renamed))
        let changes: [(inout ShowDocument) -> Void] = [
            { $0.rules = [AutomationRule(name: "A", phrases: ["lasers"])] },
            { $0.highlights = [HighlightRule(name: "A", phrases: ["lasers"])] },
            { $0.globalVocabulary = [] },
            { $0.fixUps = [FixUp(find: "a", replacement: "b")] },
            { $0.channels.append(ChannelConfig(name: "LX")) },
            { $0.groups.append(ChannelGroup(name: "LX", symbol: "circle")) },
        ]
        for change in changes {
            var changed = show
            change(&changed)
            #expect(!check.allows(fixUp, in: changed))
        }
        var silenced = show
        silenced.rules = [AutomationRule(name: "A", phrases: ["T Time"])]
        #expect(await !silenced.checkAdding(fixUp).allows(fixUp, in: silenced))
    }

    @Test func everyObstacleSaysWhy() {
        for obstacle in [FixUpObstacle.refused(.full), .silences("T Time"), .cannotCheck, .nameNotKnown("Tea Time"), .formIsUsed("T Time")] {
            #expect(obstacle.message.contains("Settings › Speech"))
        }
        #expect(FixUpObstacle.silences(String(repeating: "a", count: 10_000)).message.count < 250)
    }

    /// "standby T" isn't in "T Time", but this session has a line where it
    /// matched and no longer would.
    @Test func notOfferedWhenALineWouldStopFiringARule() {
        let pairs = times(3, (said: "Standby Tea Time, go.", live: "Standby T Time, go."))
        func offered(_ rule: AutomationRule) -> Bool {
            var ruled = show, highlighted = show
            ruled.rules = [rule]
            highlighted.highlights = [HighlightRule(name: "A", isEnabled: rule.isEnabled, phrases: rule.phrases,
                                                    matchMode: rule.matchMode, channelIDs: rule.channelIDs)]
            let result = !offers(pairs, show: ruled).isEmpty
            #expect(!offers(pairs, show: highlighted).isEmpty == result)
            return result
        }
        #expect(!offered(AutomationRule(name: "A", phrases: ["standby T"])))
        #expect(!offered(AutomationRule(name: "A", phrases: ["standby T"], matchMode: .startsWith)))
        #expect(!offered(AutomationRule(name: "A", phrases: ["standby T"], channelIDs: [base.sm.id])))
        #expect(!offered(AutomationRule(name: "A", phrases: ["standby T", "go"], matchMode: .containsAll)))
        // These never matched the line, or still do.
        #expect(offered(AutomationRule(name: "A", phrases: ["standby T"], channelIDs: [UUID()])))
        #expect(offered(AutomationRule(name: "A", isEnabled: false, phrases: ["standby T"])))
        #expect(offered(AutomationRule(name: "A", phrases: ["standby T", "lasers"], matchMode: .containsAll)))
        #expect(offered(AutomationRule(name: "A", phrases: ["standby T", "go"])))
        // Patterns aren't run over a session: a slow one would then be off for the show.
        #expect(offered(AutomationRule(name: "A", phrases: [#"standby T\b"#], matchMode: .regularExpression)))
    }

    @Test func aLineAlreadyFixedIsJudgedAsHeard() {
        var listening = show
        listening.rules = [AutomationRule(name: "A", phrases: ["to T"])]
        var session = base.session(times(3, wrong))
        for index in session.segments.indices {
            session.segments[index].heard = session.segments[index].text
            session.segments[index].text = "Go to Tea Time now."
        }
        let misheard = MisheardNames.make(segments: session.segments, clips: session.clips, show: listening)
        #expect(FixUpSuggestions.suggest(misheard: misheard, show: listening, segments: session.segments).isEmpty)
    }

    @Test func aDroppedOfferLeavesItsPlaceToTheNext() {
        var many = show
        let names = ["Anton", "Bellamy", "Corwin", "Dashiell", "Everard", "Fenwick"]
        many.globalVocabulary = names
        many.rules = [AutomationRule(name: "A", phrases: ["to Odd"])]
        var pairs = times(9, (said: "Go to Fenwick now.", live: "Go to Odd Wick now."))
        for name in names.dropLast() { pairs += times(3, ("Go to \(name) now.", "Go to \(name)ish now.")) }
        #expect(offers(pairs, show: many).map(\.fixUp.replacement) == Array(names.dropLast()))
    }

    /// Only what the speech model was given for that channel counts.
    @Test func aNameOnlyInARuleTheChannelDoesNotHearDoesNotCount() {
        var ruled = show
        ruled.globalVocabulary = []
        func evidence(_ rule: AutomationRule) -> [String: Int]? {
            ruled.rules = [rule]
            return base.found(times(3, wrong), show: ruled).wrong["Tea Time"]?.despiteVocabulary
        }
        #expect(evidence(AutomationRule(name: "A", isEnabled: false, phrases: ["tea time"])) == [:])
        #expect(evidence(AutomationRule(name: "A", phrases: ["tea time"], channelIDs: [UUID()])) == [:])
        #expect(evidence(AutomationRule(name: "A", phrases: ["tea time"], channelIDs: [base.sm.id])) == ["t time": 3])
        #expect(evidence(AutomationRule(name: "A", phrases: [" tea time "])) == ["t time": 3])
    }

    /// Someone else on the show is called that.
    @Test func notOfferedWhenTheShowUsesItAsAName() {
        var named = show
        named.channels.append(ChannelConfig(name: "T Time"))
        #expect(offers(times(3, wrong), show: named).isEmpty)
        named = show
        named.globalVocabulary.append("T Time")
        #expect(offers(times(3, wrong), show: named).isEmpty)
    }

    @Test func notOfferedWhenTheShowHasThatFind() {
        var has = show
        has.fixUps = [FixUp(find: "t-time", replacement: "Tea Time")]
        #expect(offers(times(3, wrong), show: has).isEmpty)
        has.fixUps[0].isEnabled = false
        #expect(offers(times(3, wrong), show: has).count == 1)
        has.fixUps[0].replacement = "Tee Time"
        #expect(offers(times(3, wrong), show: has).isEmpty)
        has.fixUps = (0..<FixUp.maximumCount).map { FixUp(find: "Wrong \($0)", replacement: "Right \($0)") }
        #expect(offers(times(3, wrong), show: has).isEmpty)
    }

    /// "10" reads as "ten" to the checks, and "T." ends a sentence to a
    /// fix-up, so these clips wouldn't have come out right.
    @Test func onlyMistakesAFixUpWouldCorrectCount() {
        #expect(offers(times(2, wrong) + times(3, (wrong.said, "Go to T. Time now."))).isEmpty)
        #expect(base.found([(wrong.said, "Go to T. Time now.")], show: show).wrong["Tea Time"]?.despiteVocabulary == [:])
    }

    /// A line is corrected by itself, so a name cut between two stays wrong.
    @Test func aNameCutBetweenLinesDoesNotCount() {
        var session = base.session(times(3, (wrong.said, "Go to T")))
        for line in session.segments {
            session.segments.append(reviewLine("Time now.", channel: base.sm.id, at: line.sessionOffset + 1))
        }
        let misheard = MisheardNames.make(segments: session.segments, clips: session.clips, show: show)
        #expect(misheard.wrong["Tea Time"]?.heardAs == ["T Time": 3])
        #expect(misheard.wrong["Tea Time"]?.despiteVocabulary == [:])
    }

    @Test func evidenceIsLowercasedWithoutAPossessive() {
        let pairs: Pairs = [wrong, ("Use Tea Time's mic.", "Use t time's mic."), ("Use Tea Time’s mic.", "Use T TIME’s mic.")]
        #expect(base.found(pairs, show: show).wrong["Tea Time"]?.despiteVocabulary == ["t time": 3])
        #expect(offers(pairs).map { $0.fixUp.find.lowercased() } == ["t time"])
    }

    @Test func mostClipsFirstAndAtMostFive() {
        var many = show
        let names = ["Anton", "Bellamy", "Corwin", "Dashiell", "Everard", "Fenwick"]
        many.globalVocabulary = names
        var pairs: Pairs = []
        for (index, name) in names.enumerated() {
            pairs += times(3 + index, ("Go to \(name) now.", "Go to \(name)ish now."))
        }
        let found = offers(pairs, show: many)
        #expect(found.map(\.fixUp.replacement) == Array(names.reversed().prefix(5)))
        #expect(found.map(\.clips) == [8, 7, 6, 5, 4])
    }

    /// Known now means given to the speech model now.
    @Test func aNameOnlyInARuleThatIsOffIsNotKnownNow() {
        var ruled = show
        ruled.globalVocabulary = []
        ruled.rules = [AutomationRule(name: "A", isEnabled: false, phrases: ["Tea Time"])]
        #expect(offers([], show: ruled, earlier: times(3, wrong), earlierShow: show).isEmpty)
        ruled.rules[0].isEnabled = true
        #expect(offers([], show: ruled, earlier: times(3, wrong), earlierShow: show).count == 1)
        ruled.rules[0].channelIDs = [UUID()]
        #expect(offers([], show: ruled, earlier: times(3, wrong), earlierShow: show).isEmpty)
        var spaced = show
        spaced.globalVocabulary = [" Tea Time "]
        #expect(written(offers(times(3, wrong), show: spaced)) == ["T Time → Tea Time"])
    }

    /// Without its own copy, a past session is matched to a show that may have
    /// learned the name since.
    @Test func aSessionWithAGuessedShowGivesNoEvidence() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "fixup-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Session 2026-11-20 1900-00.jsonl")
        let session = base.session(times(3, wrong))
        try Data(session.segments.flatMap { try TranscriptFile.line(for: $0) }).write(to: url)
        let clips = ClipsFolder.url(forTranscript: url)
        try FileManager.default.createDirectory(at: clips, withIntermediateDirectories: true)
        try ClipsFolder.save(session.clips.manifest, in: clips)
        try ClipsFolder.save(session.clips.labels, in: clips)

        let guessed = try SessionHistory.summary(transcript: url, candidates: [show]).misheard
        #expect(guessed.wrong["Tea Time"]?.heardAs == ["T Time": 3])
        #expect(guessed.wrong["Tea Time"]?.despiteVocabulary == [:])
        #expect(guessed.answers.count == 3)
        try SessionShow.save(show, forTranscript: url)
        let known = try SessionHistory.summary(transcript: url, candidates: []).misheard
        #expect(known.wrong["Tea Time"]?.despiteVocabulary == ["t time": 3])
    }

    /// The session under review can have a show that is only matched to it. The
    /// checks of the show still run, but its clips prove nothing.
    @Test func aReviewWithAGuessedShowGivesNoEvidence() {
        let session = base.session(times(3, wrong))
        func found(isCopy: Bool, history: [SessionSummary] = []) -> Finding? {
            finding(ShowReview.make(segments: session.segments, show: show, history: history, showIsSessionCopy: isCopy, clips: session.clips))
        }
        #expect(found(isCopy: true) != nil)
        #expect(found(isCopy: false) == nil)
        // Earlier sessions with their own copy still count.
        var before = SessionSummary(id: URL(filePath: "/a"), started: .now, showName: "Show", lines: 3,
                                    fillerShare: 0, unclearShare: 0, delayP90: nil)
        before.misheard = base.found(times(3, wrong), show: show)
        #expect(found(isCopy: false, history: [before])?.detail.contains("Wrong in 3 checked clips") == true)
    }

    @Test func aRepeatedClipCountsOnce() {
        var session = base.session([wrong])
        session.clips.manifest.clips = Array(repeating: session.clips.manifest.clips[0], count: 5)
        let misheard = MisheardNames.make(segments: session.segments, clips: session.clips, show: show)
        #expect(misheard.wrong["Tea Time"]?.clips == 1)
        #expect(misheard.wrong["Tea Time"]?.despiteVocabulary == ["t time": 1])
        #expect(misheard.answers.count == 1)
    }

    // MARK: What it would change

    @Test func countsAndSamplesUseThisSession() throws {
        var session = base.session(times(3, wrong))
        for index in 0..<8 { session.segments.append(reviewLine("T Time \(index).", channel: base.sm.id, at: 500 + Double(index))) }
        session.segments.append(reviewLine("At timer.", channel: base.sm.id, at: 600))
        var misheard = MisheardNames.make(segments: session.segments, clips: session.clips, show: show)
        misheard.add(base.found([wrong], show: show))
        let offer = try #require(FixUpSuggestions.suggest(misheard: misheard, show: show, segments: session.segments).first)
        #expect(offer.clips == 4)
        #expect(offer.changedLines == 11)
        #expect(offer.lines == session.segments.prefix(3).map(\.id))
        // Two different lines say more than the same one twice.
        #expect(offer.samples.map(\.before) == ["Go to T Time now.", "T Time 0."])
        #expect(offer.samples.map(\.after) == ["Go to Tea Time now.", "Tea Time 0."])
    }

    @Test func stillCountsLinesAlreadyFixed() throws {
        var session = base.session(times(3, wrong))
        for index in session.segments.indices {
            session.segments[index].heard = session.segments[index].text
            session.segments[index].text = "Go to Tea Time now."
        }
        let misheard = MisheardNames.make(segments: session.segments, clips: session.clips, show: show)
        let offer = try #require(FixUpSuggestions.suggest(misheard: misheard, show: show, segments: session.segments).first)
        #expect(offer.changedLines == 3)
        #expect(offer.samples.map(\.before) == ["Go to T Time now."])
    }

    @Test func longLinesAreCutAroundTheChange() throws {
        let long = String(repeating: "word ", count: 50) + "T Time\n" + String(repeating: "more ", count: 50_000)
        var session = base.session(times(3, wrong))
        session.segments.insert(reviewLine(long, channel: base.sm.id, at: 900), at: 0)
        let misheard = MisheardNames.make(segments: session.segments, clips: session.clips, show: show)
        let sample = try #require(FixUpSuggestions.suggest(misheard: misheard, show: show, segments: session.segments).first?.samples.first)
        #expect(sample.before.count < 130 && sample.after.count < 130)
        #expect(sample.before.hasPrefix("…word ") && sample.before.contains("word T Time more") && sample.before.hasSuffix("…"))
        #expect(sample.after.contains("word Tea Time more"))
    }

    // MARK: The finding

    func finding(_ review: ShowReview) -> Finding? { review.findings.first { $0.id.hasPrefix("fixup:") } }

    @Test func findingOffersTheFix() throws {
        let session = base.session(times(3, wrong))
        let review = ShowReview.make(segments: session.segments, show: show, clips: session.clips)
        let finding = try #require(finding(review))
        #expect(finding.id == "fixup:t time:Tea Time")
        #expect(finding.severity == .info)
        #expect(finding.title == "“Tea Time” keeps being heard as “T Time”")
        #expect(finding.detail == """
            Wrong in 3 checked clips, though it’s in the vocabulary. A fix-up would have changed 3 lines in this session. \
            Rules hear the corrected line, so it can fire cues.
            Go to T Time now. → Go to Tea Time now.
            """)
        #expect(finding.evidence == session.segments.map(\.id))
        let fix = try #require(finding.fixes.first)
        #expect(finding.fixes.count == 1)
        #expect(fix.label == "Write “Tea Time” instead")
        #expect(!show.isApplied(fix.fix))
        #expect(show.applying(fix.fix).isApplied(fix.fix))
    }

    @Test func findingCountsOneLineAndNone() throws {
        var before = SessionSummary(id: URL(filePath: "/a"), started: .now, showName: "Show", lines: 3,
                                    fillerShare: 0, unclearShare: 0, delayP90: nil)
        before.misheard = base.found(times(3, wrong), show: show)
        func detail(_ texts: [String]) -> String? {
            let lines = texts.map { reviewLine($0, channel: base.sm.id, at: 1) }
            return finding(ShowReview.make(segments: lines, show: show, history: [before]))?.detail
        }
        #expect(detail(["T Time."])?.contains("changed 1 line in") == true)
        #expect(detail(["Hello."])?.contains("changed no lines in") == true)
    }

    @Test func aGuessedShowGetsNoFixUps() {
        let session = base.session(times(3, wrong))
        #expect(finding(ShowReview.make(segments: session.segments, show: show, showIsKnown: false, clips: session.clips)) == nil)
    }

    /// Adding the wrong form to the vocabulary would undo the fix-up.
    @Test func theWrongFormIsNotAlsoAWordToAdd() {
        var session = base.session(times(3, wrong))
        for index in 0..<60 { session.segments.append(reviewLine("Go to T Time now.", channel: base.sm.id, at: 100 + Double(index))) }
        let review = ShowReview.make(segments: session.segments, show: show, clips: session.clips)
        #expect(finding(review) != nil)
        #expect(!review.suggestions.contains { $0.term == "T Time" })
    }

    // MARK: Damaged or made-up files

    @Test func oversizedAnswersAreLeftOut() {
        let huge = Array(repeating: "Tea Time", count: 200_000).joined(separator: " ")
        #expect(base.found([(huge, "Go."), ("Go.", huge)], show: show).answers == [["go"]])
    }

    @Test(.timeLimit(.minutes(5))) func manyMadeUpNamesStayQuick() {
        var hostile = show
        let names = (0..<1_000).map { "Name\($0)" }
        hostile.globalVocabulary = names
        var misheard = MisheardNames()
        for (index, name) in names.enumerated() {
            misheard.wrong[name] = .init(clips: 9, heardAs: ["Wrong\(index)": 9], despiteVocabulary: ["wrong\(index)": 9])
        }
        // Every one was really said, so none is offered and the search goes on.
        misheard.answers = (0..<500).map { answer in (0..<200).map { "wrong\((answer * 200 + $0) % names.count)" } }
        #expect(FixUpSuggestions.suggest(misheard: misheard, show: hostile, segments: []).isEmpty)
        misheard.answers = []
        #expect(FixUpSuggestions.suggest(misheard: misheard, show: hostile, segments: []).count == 5)
    }

    /// 12 pairs that change every line, each dropped by a rule that only hears
    /// it in the last lines, between a sound pair before them and one after.
    func busySession(times: Int = 1) -> (misheard: MisheardNames, show: ShowDocument, segments: [TranscriptSegment]) {
        let pairs = 0..<12
        var busy = show
        busy.globalVocabulary = ["Anton", "Zelda"] + pairs.map { "Name\($0)x" }
        busy.rules = (0..<50).map { AutomationRule(name: "A", phrases: ["lasers \($0)"]) }
            + [AutomationRule(name: "B", phrases: ["finally Odd"])]
        var misheard = MisheardNames()
        misheard.wrong["Anton"] = .init(clips: 9, despiteVocabulary: ["antonish": 9])
        misheard.wrong["Zelda"] = .init(clips: 3, despiteVocabulary: ["zeldaish": 3])
        for index in pairs { misheard.wrong["Name\(index)x"] = .init(clips: 5, despiteVocabulary: ["odd wick\(index)x": 5]) }
        let all = pairs.map { "Odd Wick\($0)x" }.joined(separator: " and ")
        let lines = ["Ask Antonish."] + (0..<20).map { "Line \($0) \(all)." }
        let texts = Array(repeating: lines, count: times).joined() + pairs.map { "Finally Odd Wick\($0)x." }
        return (misheard, busy, texts.enumerated().map { reviewLine($1, channel: base.sm.id, at: Double($0)) })
    }

    @Test(.timeLimit(.minutes(5))) func workOnRulesAndLinesIsLimited() {
        let busy = busySession()
        func check(_ limit: Int) -> FixUpSuggestions.Outcome {
            FixUpSuggestions.check(misheard: busy.misheard, show: busy.show, segments: busy.segments, maximumWork: limit)
        }
        let whole = check(FixUpSuggestions.maximumWork)
        #expect(!whole.ranOut)
        // Every rule read all 20 long lines for each of the 12 pairs.
        #expect(whole.work >= 12 * 20 * 50 * 20)
        #expect(whole.offered.map(\.fixUp.replacement) == ["Anton", "Zelda"])
        // What was checked before the work ran out stands; nothing after it does.
        let half = check(whole.work / 2)
        #expect(half.ranOut)
        #expect(half.work == whole.work / 2)
        #expect(half.offered.map(\.fixUp.replacement) == ["Anton"])
        // An offer still being checked when it ran out isn't made.
        #expect(check(1).offered.isEmpty)
    }

    @Test(.timeLimit(.minutes(5))) func aLineSaidAgainIsNotReadAgain() {
        let once = busySession(), often = busySession(times: 20)
        #expect(FixUpSuggestions.check(misheard: often.misheard, show: often.show, segments: often.segments).work
            == FixUpSuggestions.check(misheard: once.misheard, show: once.show, segments: once.segments).work)
    }

    @Test(.timeLimit(.minutes(5))) func workOnPhrasesIsLimited() {
        var busy = show
        let names = (0..<300).map { "Name\($0)x" }
        busy.globalVocabulary = names
        busy.rules = [AutomationRule(name: "A", phrases: (0..<500).map { "lasers \($0)" } + ["Odd"])]
        var misheard = MisheardNames()
        for name in names { misheard.wrong[name] = .init(clips: 5, despiteVocabulary: ["odd \(name.lowercased())ish": 5]) }
        let whole = FixUpSuggestions.check(misheard: misheard, show: busy, segments: [])
        #expect(whole.offered.isEmpty)
        // Every phrase was read for every pair.
        #expect(whole.work >= 300 * 500)
        #expect(FixUpSuggestions.check(misheard: misheard, show: busy, segments: [], maximumWork: 10_000).ranOut)
        // Patterns can be slow, so far fewer of them are run.
        busy.rules[0].matchMode = .regularExpression
        #expect(FixUpSuggestions.check(misheard: misheard, show: busy, segments: []).ranOut)
    }

    @Test(.timeLimit(.minutes(5))) func aLargeVocabularyStaysQuick() {
        var large = show
        large.globalVocabulary += (0..<5_000).map { "Royal House \($0)" }
        let found = base.found(times(200, wrong), show: large)
        #expect(found.wrong["Tea Time"]?.despiteVocabulary == ["t time": 200])
    }
}
