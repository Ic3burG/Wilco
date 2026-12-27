import Foundation
import Testing
@testable import WilcoCore

/// Fix-ups on their way through a show: from the engine's final line to the
/// rules, the screen and the session file.
@Suite("Fix-ups on lines")
struct FixUpLineTests {
    let channel = ChannelConfig(name: "SM")
    let fixUps = [FixUp(find: "T Time", replacement: "Tea Time")]
    let now = Date(timeIntervalSince1970: 1_000)

    func event(_ text: String, final: Bool = true, line: UUID = UUID(), stage: LineStage = .complete) -> TranscriptionEvent {
        TranscriptionEvent(channelID: channel.id, text: text, isFinal: final, sessionOffset: 1, confidence: nil,
                           lineID: line, stage: stage)
    }

    var show: ShowDocument {
        var show = ShowDocument(name: "Show", channels: [channel],
                                rules: [AutomationRule(name: "Tea", phrases: ["Tea Time"])])
        show.fixUps = fixUps
        return show
    }

    @Test func finalLineIsFixedAndKeepsHeard() throws {
        var timeline = TranscriptTimeline()
        let settled = timeline.apply(event(" Standby T Time\n").applying(fixUps), at: now)
        let segment = try #require(settled)
        #expect(segment.text == "Standby Tea Time")
        #expect(segment.heard == "Standby T Time")
        #expect(segment.engineText == "Standby T Time")
        #expect(timeline.segments == [segment])

        let read = TranscriptFile.segments(in: try TranscriptFile.line(for: segment))
        #expect(read.map(\.heard) == ["Standby T Time"])
        #expect(read.map(\.text) == ["Standby Tea Time"])
    }

    @Test func untouchedLineHasNoHeard() throws {
        var timeline = TranscriptTimeline()
        let line = event("Standby LX")
        #expect(line.applying(fixUps) == line)
        let settled = timeline.apply(line.applying(fixUps), at: now)
        let segment = try #require(settled)
        #expect(segment.engineText == "Standby LX")
        #expect(!String(decoding: try TranscriptFile.line(for: segment), as: UTF8.self).contains("heard"))
    }

    /// A match that writes the same words back is not a correction.
    @Test(arguments: ["Tea Time", "Tea Time "])
    func sameWordsBackHaveNoHeard(_ replacement: String) {
        let line = event("Standby Tea Time ")
        #expect(line.applying([FixUp(find: "tea time", replacement: replacement)]) == line)
    }

    @Test func previewIsLeftAlone() {
        let preview = event("Standby T Time", final: false)
        #expect(preview.applying(fixUps) == preview)
    }

    @Test func ruleHearsTheFixedLine() {
        var evaluator = AutomationEvaluator()
        let heard = event("Standby T Time")
        let cueTime = ContinuousClock.now
        #expect(evaluator.evaluate(text: heard.text, channelID: channel.id, in: show, at: cueTime).isEmpty)
        let firings = evaluator.evaluate(text: heard.applying(show.fixUps).text, channelID: channel.id, in: show, at: cueTime)
        #expect(firings.map(\.rule.name) == ["Tea"])
    }

    /// Voice analysis can split a line inside a name. The rules have already
    /// heard the whole corrected line; the pieces are stored as heard.
    @Test func splitInsideANameLosesNothing() {
        let line = UUID()
        let whole = event("standby T Time go", line: line, stage: .recognized).applying(show.fixUps)
        #expect(whole.text == "standby Tea Time go")

        var evaluator = AutomationEvaluator()
        var pending = PendingLines()
        let firings = evaluator.evaluate(text: whole.text, channelID: channel.id, in: show, at: .now)
        pending.recognized(line, text: whole.text, keywords: AutomationEvaluator.matchedKeywords(firings), at: now)

        var timeline = TranscriptTimeline()
        timeline.apply(whole, at: now)
        #expect(timeline.volatile[channel.id] == "standby Tea Time go")
        for (text, voice) in [("standby T", "A"), ("Time go", "B")] {
            let piece = event(text, line: line, stage: .annotated(voice: voice, exchange: 1)).applying(show.fixUps)
            timeline.apply(piece, at: now) { segment in
                segment.matchedKeywords = pending.keywords(forPiece: segment.text, of: line, at: now)
            }
        }
        #expect(timeline.segments.map(\.text) == ["standby T", "Time go"])
        #expect(timeline.segments.allSatisfy { $0.heard == nil })
        #expect(timeline.segments.flatMap(\.matchedKeywords) == ["Tea Time"])
        #expect(pending.count == 0)
    }

    /// The usual split, between names, corrects the piece that has the name.
    @Test func wholeNameInAPieceIsFixed() {
        var timeline = TranscriptTimeline()
        for text in ["standby T Time", "go"] {
            timeline.apply(event(text, stage: .annotated(voice: nil, exchange: 1)).applying(fixUps), at: now)
        }
        #expect(timeline.segments.map(\.text) == ["standby Tea Time", "go"])
        #expect(timeline.segments.map(\.heard) == ["standby T Time", nil])
    }
}
