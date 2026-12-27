import Foundation
import Testing
@testable import WilcoCore

@Suite("Clip check")
struct ClipCheckTests {
    private func clip(_ duration: Double = 3, channel: UUID = UUID(), at offset: Double = 20) -> ClipToCheck {
        ClipToCheck(id: UUID(), channel: channel, sessionOffset: offset, duration: duration,
                    candidates: [.init(voter: "A", text: "standby Tea Time"), .init(voter: "B", text: "standby T Time")])
    }

    /// Types `text` and saves it, as the sheet does.
    private func save(_ text: String, in check: inout ClipCheck) throws {
        check.draft = text
        check.saved(try #require(check.answer()))
    }

    // MARK: Working through the clips

    @Test func savingMovesOnWithAnEmptyDraft() throws {
        var check = ClipCheck(clips: [clip(), clip()])
        #expect(check.index == 0)
        check.draft = " standby  Tea Time "
        #expect(check.answer() == ClipAnswer(clip: check.clips[0].id, text: "standby Tea Time"))
        try save("standby Tea Time", in: &check)
        #expect(check.index == 1)
        #expect(check.current == check.clips[1])
        #expect(check.draft == "")
    }

    @Test func cannotSaveNothing() {
        var check = ClipCheck(clips: [clip()])
        for (draft, canSave) in [
            ("", false), ("  ", false), ("...", false), ("standby Tea Time", true),
            (String(repeating: "x", count: ClipAnswer.maximumLength), true),
            (String(repeating: "x", count: ClipAnswer.maximumLength + 1), false),
        ] {
            check.draft = draft
            #expect(check.canSave == canSave)
            #expect((check.answer() != nil) == canSave)
        }
        check.skip()
        check.draft = "standby"
        #expect(!check.canSave, "there is no clip left to answer for")
    }

    @Test func backBringsTheAnswerBack() throws {
        var check = ClipCheck(clips: [clip(), clip()])
        #expect(!check.canGoBack)
        try save("standby Tea Time", in: &check)
        #expect(check.canGoBack)
        check.draft = "half typed"
        check.back()
        #expect(check.index == 0)
        #expect(check.draft == "standby Tea Time")
        #expect(!check.canGoBack)
        check.back()
        #expect(check.index == 0)

        try save("standby T Time", in: &check)
        check.back()
        #expect(check.draft == "standby T Time", "the later answer")
    }

    @Test func backAfterSkipOrNotSpeech() {
        var check = ClipCheck(clips: [clip(), clip(), clip()])
        check.draft = "half typed"
        check.skip()
        check.saved(ClipAnswer(clip: check.clips[1].id, text: nil))
        #expect(check.index == 2)
        check.back()
        #expect(check.index == 1)
        #expect(check.draft == "")
        check.back()
        #expect(check.index == 0)
        #expect(check.draft == "")
    }

    /// The field is empty on such a clip, so the sheet says it was answered.
    @Test func backShowsNotSpeech() throws {
        var check = ClipCheck(clips: [clip(), clip(), clip()])
        #expect(!check.wasNotSpeech)
        check.saved(ClipAnswer(clip: check.clips[0].id, text: nil))
        #expect(!check.wasNotSpeech, "that was the clip before")
        try save("standby Tea Time", in: &check)
        check.back()
        #expect(!check.wasNotSpeech)
        check.back()
        #expect(check.wasNotSpeech)
        try save("standby", in: &check)
        check.back()
        #expect(!check.wasNotSpeech, "the later answer")
    }

    @Test func typingIsUnsavedUntilItIsSaved() throws {
        var check = ClipCheck(clips: [clip(), clip()])
        for (draft, unsaved) in [
            ("", false), (" \n", false), ("standby T Time", false), ("standby T Time go", true), ("?", true),
            (String(repeating: "x", count: ClipAnswer.maximumLength + 1), true),
        ] {
            check.draft = draft
            #expect(check.hasUnsavedTyping == unsaved, "“\(draft.prefix(20))”")
        }
        try save("standby cue five", in: &check)
        #expect(!check.hasUnsavedTyping)
        check.back()
        #expect(!check.hasUnsavedTyping, "it is what was saved")
        check.draft += " go"
        #expect(check.hasUnsavedTyping)
    }

    @Test func skipMovesOn() {
        var check = ClipCheck(clips: [clip(), clip()])
        check.draft = "half typed"
        check.skip()
        #expect(check.index == 1)
        #expect(check.draft == "")
    }

    @Test func theEnd() throws {
        var check = ClipCheck(clips: [clip(), clip()])
        check.skip()
        try save("standby Tea Time", in: &check)
        #expect(check.current == nil)
        check.skip()
        #expect(check.index == 2)
        check.back()
        #expect(check.current == check.clips[1])
        #expect(check.draft == "standby Tea Time")

        #expect(ClipCheck(clips: []).current == nil)
    }

    /// A save can finish after the person has moved on.
    @Test func anAnswerForAnotherClipDoesNotMoveOn() {
        var check = ClipCheck(clips: [clip(), clip(), clip()])
        check.skip()
        check.draft = "typing"
        check.saved(ClipAnswer(clip: check.clips[0].id, text: "standby"))
        #expect(check.index == 1)
        #expect(check.draft == "typing")
        check.back()
        #expect(check.draft == "standby")
    }

    // MARK: The card and the clip's time

    @Test func minutesRoundUp() {
        #expect(ClipCheck.minutes(for: [clip()]) == 1)
        #expect(ClipCheck.minutes(for: [clip(20), clip(20)]) == 1)
        #expect(ClipCheck.minutes(for: [clip(20), clip(20.5)]) == 2)
        #expect(ClipCheck.minutes(for: (0..<6).map { _ in clip(3) }) == 2)
        for duration in [Double.nan, .infinity, -.infinity, 1e300, -1e300] {
            #expect((1...2).contains(ClipCheck.minutes(for: [clip(duration)])))
        }
    }

    @Test func aClipHasTheTimeOfItsLine() throws {
        let channel = ChannelConfig(name: "LX"), other = ChannelConfig(name: "SM")
        var show = ShowDocument()
        show.channels = [channel, other]
        let start = Date(timeIntervalSince1970: 1_780_000_000)
        func line(_ channel: ChannelConfig, _ offset: Double, _ text: String) -> TranscriptSegment {
            TranscriptSegment(channelID: channel.id, text: text, timestamp: start.addingTimeInterval(offset + 4),
                              sessionOffset: offset, isFinal: true)
        }
        let report = ShowReportBuilder.build(
            segments: [line(channel, 5, "early"), line(other, 20, "elsewhere"), line(channel, 19.8, "standby"), line(channel, 23, "next")],
            show: show, sourceName: "x", generated: start)
        #expect(report.message(for: clip(3, channel: channel.id, at: 20))?.text == "standby")
        #expect(report.message(for: clip(3, channel: channel.id, at: 60)) == nil)
    }

    // MARK: Reading the audio

    private func folder() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("check-\(UUID().uuidString).clips")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    @Test func samplesRefuseOtherFormats() throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        func read(_ data: Data) throws -> [Float]? {
            let id = UUID()
            try data.write(to: ClipsFolder.audioURL(for: id, in: folder))
            return ClipsFolder.samples(for: id, in: folder)
        }
        let good = WAV.encode([0, 0.5, -0.5, 1])
        #expect(try read(good)?.count == 4)
        #expect(try read(WAV.encode([0, 0.5], sampleRate: 48_000)) == nil)
        var stereo = good
        stereo[22] = 2
        #expect(try read(stereo) == nil)
        #expect(try read(good.dropLast(2)) == nil)
        #expect(try read(good.prefix(20)) == nil)
        #expect(try read(Data()) == nil)
        #expect(ClipsFolder.samples(for: UUID(), in: folder) == nil)

        let most = (ClipsFolder.maximumAudioBytes - 44) / 2
        #expect(try read(WAV.encode([Float](repeating: 0, count: most)))?.count == most)
        #expect(try read(WAV.encode([Float](repeating: 0, count: most + 1))) == nil)

        // Not a file, so opening it could wait for ever.
        let pipe = UUID()
        try #require(mkfifo(ClipsFolder.audioURL(for: pipe, in: folder).path, 0o600) == 0)
        #expect(ClipsFolder.samples(for: pipe, in: folder) == nil)
    }

    // MARK: Saving

    @Test func savesAtTheSameTimeAreAllKept() async throws {
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clips = (0..<40).map { _ in UUID() }
        try await withThrowingTaskGroup(of: Void.self) { group in
            for clip in clips {
                group.addTask { try await ClipAnswerWriter.shared.record(ClipAnswer(clip: clip, text: "standby"), in: folder) }
            }
            try await group.waitForAll()
        }
        #expect(Set(try ClipsFolder.loadAnswers(in: folder).answers.map(\.clip)) == Set(clips))
    }

    /// Deleting takes its turn with the saves, so none can land in a folder
    /// that is half gone and make the delete fail.
    @Test func deletingDuringSavesLeavesNothing() async throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("delete-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        for _ in 0..<10 {
            let folder = dir.appendingPathComponent("Session.clips")
            try ClipsFolder.save(ClipManifest(), in: folder)
            await withThrowingTaskGroup(of: Void.self) { group in
                for _ in 0..<20 {
                    group.addTask { try? await ClipAnswerWriter.shared.record(ClipAnswer(clip: UUID(), text: "standby"), in: folder) }
                }
                group.addTask { try await ClipAnswerWriter.shared.deleteAll(in: dir) }
                await #expect(throws: Never.self) { try await group.waitForAll() }
            }
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }
    }

    @Test func aFailedSaveSaysWhy() async throws {
        let answer = ClipAnswer(clip: UUID(), text: "standby Tea Time")
        func reason(_ answer: ClipAnswer, _ folder: URL) async -> String? {
            do {
                try await ClipAnswerWriter.shared.record(answer, in: folder)
                return nil
            } catch { return error.localizedDescription }
        }
        let folder = try folder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let unreadable = "some of this session's earlier answers can't be read, and saving would lose them."
        for damaged in ["{", #"{"version":1,"answers":[{"clip":"nope"}]}"#] {
            let file = folder.appendingPathComponent("answers.json")
            try Data(damaged.utf8).write(to: file)
            #expect(await reason(answer, folder) == unreadable)
            #expect(try Data(contentsOf: file) == Data(damaged.utf8))
        }
        for newer in [#"{"version":2,"answers":[]}"#, #"{"version":2,"answers":[{"clip":"nope"}]}"#, #"{"version":2,"people":{}}"#] {
            try Data(newer.utf8).write(to: folder.appendingPathComponent("answers.json"))
            #expect(await reason(answer, folder) == "a newer Wilco saved this session's answers, and saving here could lose some.")
        }
        try FileManager.default.removeItem(at: folder)
        #expect(await reason(answer, folder) == "this session's clips have been deleted.")
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        #expect(await reason(ClipAnswer(clip: UUID(), text: " "), folder) == "the text is blank or too long.")
    }
}
