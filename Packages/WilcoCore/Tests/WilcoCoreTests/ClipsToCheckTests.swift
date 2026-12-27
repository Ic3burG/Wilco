import Foundation
import Testing
@testable import WilcoCore

@Suite("Clips to check")
struct ClipsToCheckTests {
    let deck = ChannelConfig(name: "SM")
    let fly = ChannelConfig(name: "Fly")
    var show: ShowDocument { ShowDocument(name: "Show", channels: [deck, fly]) }

    /// One clip every 20 s on the first channel, each heard two ways.
    private func session(_ heard: [(String, String)], words: WordsVerdict = .disputed, finished: Bool = true) -> SessionClips {
        var clips = SessionClips(manifest: ClipManifest(), labels: ClipLabels(finished: finished))
        for (first, second) in heard {
            add([ClipVoterID.parakeetUltra: first, ClipVoterID.appleLongForm: second], to: &clips, words: words)
        }
        return clips
    }

    @discardableResult
    private func add(_ candidates: [String: String], to clips: inout SessionClips, channel: ChannelConfig? = nil,
                     words: WordsVerdict = .disputed, id: UUID = UUID(), at: Double? = nil) -> UUID {
        clips.manifest.clips.append(ClipRecord(
            id: id, channel: (channel ?? deck).id, kind: .unclear,
            sessionOffset: at ?? Double(clips.manifest.clips.count) * 20, duration: 3, engine: "parakeet"))
        clips.labels.clips.append(ClipLabel(
            clip: id, words: words, text: words == .agreed ? candidates.values.min() : nil, candidates: candidates))
        return id
    }

    /// What `SessionClips.load` makes of a person's answer.
    private func answer(_ id: UUID, _ text: String?, in clips: inout SessionClips) {
        for index in clips.labels.clips.indices where clips.labels.clips[index].clip == id {
            clips.labels.clips[index].checked = text
            clips.labels.clips[index].words = text == nil ? .disputed : .checked
        }
        clips.answered.insert(id)
    }

    private func list(_ clips: SessionClips, show: ShowDocument? = nil, names: Set<String> = []) -> [ClipToCheck] {
        ClipsToCheck.list(clips: clips, show: show ?? self.show, names: names)
    }

    private func offsets(_ clips: SessionClips, show: ShowDocument? = nil, names: Set<String> = []) -> [Double] {
        list(clips, show: show, names: names).map(\.sessionOffset)
    }

    // MARK: Which qualify

    @Test func onlyDisputedClipsWithNames() {
        var clips = session([("standby Tea Time", "standby tea thyme"), ("standby cue five", "Okay, Standby Cue Five, Go.")])
        add([ClipVoterID.parakeetUltra: "standby Tea Time"], to: &clips, words: .agreed)
        add([ClipVoterID.parakeetUltra: "standby Tea Time"], to: &clips, words: .notEnoughVoters)
        let first = clips.manifest.clips[0]
        #expect(list(clips) == [ClipToCheck(
            id: first.id, channel: deck.id, sessionOffset: 0, duration: 3,
            candidates: [.init(voter: "Parakeet Ultra", text: "standby Tea Time"),
                         .init(voter: "Apple Long-form", text: "standby tea thyme")])])
    }

    @Test func aFirstWordAloneIsNotAName() {
        let clips = session([("Enzo, stand by", "end so stand by")])
        #expect(list(clips).isEmpty)
        #expect(list(clips, names: ["Enzo"]).count == 1)
        var known = show
        known.globalVocabulary = ["Enzo"]
        #expect(list(clips, show: known).count == 1)
    }

    /// "Will" or "Tab" known as a name must not bring in every line with the word.
    @Test func knownNamesNeedACapital() {
        #expect(list(session([("close the tab", "close a tab")]), names: ["Tab"]).isEmpty)
        #expect(list(session([("TAB, stand by", "tap stand by")]), names: ["Tab"]).count == 1)
        #expect(list(session([("Tab’s here", "tabs here")]), names: ["Tab"]).count == 1)
    }

    @Test func showNamesAndVocabularyMatchInAnyCase() {
        var known = ShowDocument(name: "Show", channels: [deck, ChannelConfig(name: "Followspot")],
                                 groups: [ChannelGroup(name: "Front of House", symbol: "star")], globalVocabulary: ["Tea & Cake", "enzo", "cue five"])
        for text in ["go followspot", "ask front of house", "the tea and cake song", "the tea & cake song", "that's enzo's mic",
                     "that’s enzo’s mic"] {
            #expect(list(session([(text, "something else")]), show: known).count == 1, "\(text)")
        }
        for text in ["go follow spot", "in front of the house", "enzos", "cue five"] {
            #expect(list(session([(text, "something else")]), show: known).isEmpty, "\(text)")
        }
        known.globalVocabulary = []
        #expect(list(session([("that's enzo's mic", "something else")]), show: known).isEmpty)
    }

    @Test func vocabularyIsPerChannel() {
        var show = show
        show.highlights = [HighlightRule(name: "Names", phrases: ["tea time"], channelIDs: [deck.id])]
        var clips = session([])
        add([ClipVoterID.parakeetUltra: "tea time now"], to: &clips, channel: fly)
        #expect(list(clips, show: show).isEmpty)
        add([ClipVoterID.parakeetUltra: "tea time now"], to: &clips, channel: deck)
        #expect(offsets(clips, show: show) == [20])
    }

    // MARK: Order and limit

    @Test func commonestNamesFirst() {
        let clips = session([("ask Marlon", "ask marl on"), ("ask Enzo", "ask end so"), ("tell ENZO", "tell end so"),
                             ("ask Kirby", "ask curby"), ("is Enzo's mic on", "is end so mic on")])
        #expect(offsets(clips) == [20, 40, 80, 0, 60])
    }

    @Test func sameTimeGoesByID() {
        let ids = (0..<8).map { _ in UUID() }
        for order in [ids, ids.reversed()] {
            var clips = session([])
            for id in order { add([ClipVoterID.parakeetUltra: "ask Enzo"], to: &clips, id: id, at: 5) }
            #expect(list(clips).map(\.id) == ids.sorted { $0.uuidString < $1.uuidString })
        }
    }

    @Test func fifteenAtMostEvenAfterAnswering() {
        var clips = session(Array(repeating: ("ask Enzo", "ask end so"), count: 20))
        let before = list(clips)
        #expect(before.map(\.sessionOffset) == (0..<15).map { Double($0) * 20 })
        for clip in before.prefix(4) { answer(clip.id, "ask Enzo", in: &clips) }
        answer(before[4].id, nil, in: &clips)
        #expect(list(clips) == Array(before.dropFirst(5)))
    }

    /// An answer can show that a word is a name. That must not add clips
    /// while the person is still working through the list.
    @Test func answersDoNotBringInMoreClips() {
        var clips = session([("ask Kirby", "ask curby"), ("Enzo, stand by", "end so stand by")])
        let segments = clips.manifest.clips.map { reviewLine("ask end so", channel: deck.id, at: $0.sessionOffset) }
        #expect(ShowReview.make(segments: segments, show: show, clips: clips).clipsToCheck.map(\.sessionOffset) == [0])
        answer(clips.manifest.clips[0].id, "ask Enzo", in: &clips)
        #expect(ShowReview.make(segments: segments, show: show, clips: clips).clipsToCheck.isEmpty)

        // From an earlier session it does count.
        var earlier = SessionSummary(id: URL(fileURLWithPath: "/earlier.jsonl"), started: .now, showName: "Show", lines: 1,
                                     fillerShare: 0, unclearShare: 0, delayP90: nil)
        earlier.misheard.names = ["Enzo"]
        #expect(ShowReview.make(segments: segments, show: show, history: [earlier], clips: clips)
            .clipsToCheck.map(\.sessionOffset) == [20])
    }

    @Test func notSpeechLeavesTheList() {
        var clips = session([("ask Enzo", "ask end so"), ("ask Enzo", "ask end so")])
        answer(clips.manifest.clips[0].id, nil, in: &clips)
        #expect(offsets(clips) == [20])
    }

    @Test func nothingWhileLabelling() {
        #expect(list(session([("ask Enzo", "ask end so")], finished: false)).isEmpty)
        #expect(ShowReview.make(segments: [], show: show).clipsToCheck.isEmpty)
    }

    // MARK: What is offered for each

    @Test func sameWordsShownOnce() {
        var clips = session([("Go to Tea Time.", "go to tea time")])
        add([ClipVoterID.whisperLarge: "ask\nEnzo", ClipVoterID.appleLongForm: " ... ", "zz": "ask end so", "aa": "ask ends oh",
             ClipVoterID.parakeetUltra: ""], to: &clips)
        #expect(list(clips).map(\.candidates) == [
            [.init(voter: "Parakeet Ultra", text: "Go to Tea Time.")],
            [.init(voter: "Whisper large-v3", text: "ask Enzo"), .init(voter: "Another model", text: "ask ends oh"),
             .init(voter: "Another model", text: "ask end so")],
        ])
    }

    /// The name counts even when the shown spelling is the one without a capital.
    @Test func aCapitalInARepeatCounts() {
        #expect(list(session([("go to tea time", "Go to Tea Time.")])).count == 1)
    }

    @Test(.timeLimit(.minutes(2))) func madeUpFilesStayQuick() {
        let word = "tea "
        var show = show
        show.globalVocabulary = (0..<5_000).map { "tea tea tea x\($0)" } + [String(repeating: "Tea", count: 400_000), "", "&", "’s"]
        var clips = session([])
        let repeated = add([ClipVoterID.parakeetUltra: "ask Enzo"], to: &clips)
        for _ in 0..<3_000 { add([ClipVoterID.parakeetUltra: "ask Kirby"], to: &clips, id: repeated) }
        let long = String(repeating: word, count: 120)
        for _ in 0..<5_000 {
            add([ClipVoterID.parakeetUltra: long, ClipVoterID.appleLongForm: long + "x"], to: &clips, channel: ChannelConfig(name: "Gone"))
        }
        add([ClipVoterID.parakeetUltra: "ask Enzo " + String(repeating: word, count: 1_000_000)], to: &clips)
        clips.manifest.clips[0].sessionOffset = .nan
        clips.manifest.clips[0].duration = -.infinity
        #expect(list(clips, show: show).map(\.id) == [repeated])

        var crowded = session([])
        add(Dictionary(uniqueKeysWithValues: (0..<10_000).map { ("model \($0)", "ask Enzo x\($0)") }), to: &crowded)
        #expect(list(crowded).first?.candidates.count == ClipsToCheck.maximumCandidates)
    }

    // MARK: In the review

    @Test func answersFeedTheReview() {
        var show = show
        show.globalVocabulary = ["Tea Time"]
        var clips = session(Array(repeating: ("Go to T Time now.", "Go to Tea Time now."), count: 3))
        let segments = clips.manifest.clips.map { reviewLine("Go to T Time now.", channel: deck.id, at: $0.sessionOffset) }
        func review() -> ShowReview { ShowReview.make(segments: segments, show: show, clips: clips) }
        func fixUps() -> [String] {
            review().findings.flatMap(\.fixes).compactMap { if case .addFixUp(let fixUp) = $0.fix { fixUp.find } else { nil } }
        }
        #expect(fixUps().isEmpty)
        #expect(review().clipsToCheck.count == 3)
        for clip in clips.manifest.clips { answer(clip.id, "Go to Tea Time now.", in: &clips) }
        #expect(fixUps() == ["T Time"])
        #expect(review().clipsToCheck.isEmpty)
    }
}
