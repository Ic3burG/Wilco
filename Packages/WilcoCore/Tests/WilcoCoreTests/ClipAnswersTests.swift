import Foundation
import Testing
@testable import WilcoCore

@Suite("Clip answers")
struct ClipAnswersTests {
    /// A session in a new folder with one clip per label, and its `.clips` folder.
    private func session(_ labels: [WordsVerdict?]) throws -> (transcript: URL, folder: URL, clips: [ClipRecord]) {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("answers-\(UUID().uuidString)")
        let transcript = dir.appendingPathComponent("Session 2026-12-26 1900-00.jsonl")
        let folder = ClipsFolder.url(forTranscript: transcript)
        let clips = labels.indices.map {
            ClipRecord(channel: UUID(), kind: .unclear, sessionOffset: Double($0) * 20, duration: 3, engine: "apple")
        }
        try ClipsFolder.save(ClipManifest(clips: clips), in: folder)
        try ClipsFolder.save(ClipLabels(voters: ["a": "1", "b": "1"], clips: zip(clips, labels).compactMap { clip, words in
            words.map { label(clip.id, $0) }
        }), in: folder)
        return (transcript, folder, clips)
    }

    private func label(_ clip: UUID, _ words: WordsVerdict) -> ClipLabel {
        ClipLabel(clip: clip, words: words, text: words == .agreed ? "standby T Time" : nil,
                  candidates: ["a": "standby T Time", "b": "standby tea thyme"], voice: .agreed, speaker: 2)
    }

    private func remove(_ transcript: URL) {
        try? FileManager.default.removeItem(at: transcript.deletingLastPathComponent())
    }

    private func load(_ transcript: URL) throws -> SessionClips {
        try #require(SessionClips.load(forTranscript: transcript))
    }

    @Test func answerBeatsAgreedText() throws {
        let s = try session([.agreed, .disputed, nil])
        defer { remove(s.transcript) }
        for clip in s.clips { try ClipsFolder.record(ClipAnswer(clip: clip.id, text: "Standby Tea Time"), in: s.folder) }

        let loaded = try load(s.transcript)
        #expect(loaded.answered == Set(s.clips.map(\.id)))
        #expect(Set(loaded.labels.clips.map(\.clip)) == loaded.answered, "a clip with no label gets one")
        #expect(loaded.labels.clips.count == 3)
        for label in loaded.labels.clips {
            #expect(label.answer == "Standby Tea Time")
            #expect(label.words == .checked)
        }
        let first = try #require(loaded.labels.clips.first)
        #expect(first.candidates == label(first.clip, .agreed).candidates)
        #expect(first.speaker == 2)
    }

    @Test func notSpeechHasNoAnswer() throws {
        let s = try session([.agreed, .agreed])
        defer { remove(s.transcript) }
        try ClipsFolder.record(ClipAnswer(clip: s.clips[0].id, text: nil), in: s.folder)

        let loaded = try load(s.transcript)
        #expect(loaded.answered == [s.clips[0].id])
        #expect(loaded.labels.clips[0].answer == nil)
        #expect(loaded.labels.clips[0].words == .disputed)
        #expect(loaded.labels.clips[0].text == nil)
        #expect(loaded.labels.clips[1] == label(s.clips[1].id, .agreed))
        let json = try String(contentsOf: s.folder.appendingPathComponent("answers.json"), encoding: .utf8)
        #expect(!json.contains("text"))
    }

    @Test func aLaterAnswerReplacesTheEarlier() throws {
        let s = try session([.disputed, .disputed])
        defer { remove(s.transcript) }
        try ClipsFolder.record(ClipAnswer(clip: s.clips[0].id, text: "standby T Time"), in: s.folder)
        try ClipsFolder.record(ClipAnswer(clip: s.clips[1].id, text: nil), in: s.folder)
        try ClipsFolder.record(ClipAnswer(clip: s.clips[0].id, text: "standby Tea Time"), in: s.folder)

        let answers = try ClipsFolder.loadAnswers(in: s.folder).answers
        #expect(answers.count == 2)
        #expect(answers.filter { $0.clip == s.clips[0].id } == [ClipAnswer(clip: s.clips[0].id, text: "standby Tea Time")])
        #expect(try load(s.transcript).labels.clips[0].answer == "standby Tea Time")
    }

    @Test func answersOutliveRelabelling() throws {
        let s = try session([.disputed, .disputed])
        defer { remove(s.transcript) }
        try ClipsFolder.record(ClipAnswer(clip: s.clips[0].id, text: "standby Tea Time"), in: s.folder)
        try ClipsFolder.record(ClipAnswer(clip: s.clips[1].id, text: nil), in: s.folder)
        let relabelled = ClipLabels(voters: ["c": "2"], clips: s.clips.map {
            ClipLabel(clip: $0.id, words: .agreed, text: "standby T Time", candidates: ["c": "standby T Time"])
        }, finished: true)
        try ClipsFolder.save(relabelled, in: s.folder)

        let loaded = try load(s.transcript)
        #expect(loaded.labels.clips.map(\.answer) == ["standby Tea Time", nil])
        #expect(loaded.labels.clips[0].candidates == ["c": "standby T Time"])
        #expect(ClipsFolder.loadLabels(in: s.folder) == relabelled, "labels.json itself is left alone")
    }

    @Test func recordNeverCreatesTheFolder() {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("gone-\(UUID().uuidString).clips")
        #expect(throws: (any Error).self) {
            try ClipsFolder.record(ClipAnswer(clip: UUID(), text: "standby"), in: folder)
        }
        #expect(!FileManager.default.fileExists(atPath: folder.path))
    }

    @Test(arguments: ["{", "", "{}", "[]", #"{"version":1,"answers":7}"#])
    func aDamagedFileIsNotOverwritten(_ damaged: String) throws {
        let s = try session([.agreed])
        defer { remove(s.transcript) }
        let url = s.folder.appendingPathComponent("answers.json")
        try Data(damaged.utf8).write(to: url)

        #expect(throws: (any Error).self) { try ClipsFolder.loadAnswers(in: s.folder) }
        #expect(throws: (any Error).self) {
            try ClipsFolder.record(ClipAnswer(clip: s.clips[0].id, text: "standby"), in: s.folder)
        }
        #expect(try Data(contentsOf: url) == Data(damaged.utf8))
        let loaded = try load(s.transcript)
        #expect(loaded.labels == ClipsFolder.loadLabels(in: s.folder))
        #expect(loaded.answered.isEmpty)
    }

    private func entry(_ clip: UUID, _ text: String) -> String {
        #"{"clip":"\#(clip.uuidString)","text":"\#(text)"}"#
    }

    private func write(_ entries: [String], in folder: URL) throws -> (url: URL, data: Data) {
        let url = folder.appendingPathComponent("answers.json")
        let data = Data(#"{"version":1,"answers":[\#(entries.joined(separator: ","))]}"#.utf8)
        try data.write(to: url)
        return (url, data)
    }

    /// Saving writes the whole file, so it would lose what wasn't read.
    @Test(arguments: ["7", #"{"clip":"nope","text":"standby"}"#, #"{"clip":"6F1C1B52-7C1E-4C55-9D0B-0A4E5B9B3A10","text":" "}"#])
    func anEntryThatCannotBeReadIsNotLost(_ bad: String) throws {
        let s = try session([.disputed, .disputed])
        defer { remove(s.transcript) }
        let file = try write([entry(s.clips[0].id, "standby Tea Time"), bad], in: s.folder)

        #expect(throws: ClipAnswers.NotAllRead.self) {
            try ClipsFolder.record(ClipAnswer(clip: s.clips[1].id, text: "go"), in: s.folder)
        }
        #expect(try Data(contentsOf: file.url) == file.data)
        let loaded = try load(s.transcript)
        #expect(loaded.answered == [s.clips[0].id])
        #expect(loaded.labels.clips[0].answer == "standby Tea Time")
    }

    @Test func entriesPastTheLimitAreNotLost() throws {
        let s = try session([.disputed, .disputed])
        defer { remove(s.transcript) }
        let full = [entry(s.clips[0].id, "standby Tea Time")]
            + (1..<ClipAnswers.maximumRead).map { _ in entry(UUID(), "go") }
        for entries in [full, full + [entry(UUID(), "go")]] {
            let file = try write(entries, in: s.folder)
            #expect(throws: ClipAnswers.NotAllRead.self) {
                try ClipsFolder.record(ClipAnswer(clip: s.clips[1].id, text: "go"), in: s.folder)
            }
            #expect(try Data(contentsOf: file.url) == file.data)
            #expect(try load(s.transcript).labels.clips[0].answer == "standby Tea Time")
        }
        // A full list can still have an answer changed.
        _ = try write(full, in: s.folder)
        try ClipsFolder.record(ClipAnswer(clip: s.clips[0].id, text: "standby T Time"), in: s.folder)
        #expect(try load(s.transcript).labels.clips[0].answer == "standby T Time")
    }

    @Test func repeatedClipsStillSave() throws {
        let s = try session([.disputed, .disputed])
        defer { remove(s.transcript) }
        let clip = s.clips[0].id
        _ = try write([entry(clip, "standby T Time"), entry(clip, "standby Tea Time")], in: s.folder)
        try ClipsFolder.record(ClipAnswer(clip: s.clips[1].id, text: "go"), in: s.folder)
        #expect(try ClipsFolder.loadAnswers(in: s.folder).answers
            == [ClipAnswer(clip: clip, text: "standby Tea Time"), ClipAnswer(clip: s.clips[1].id, text: "go")])
    }

    @Test func answersAreCleaned() throws {
        #expect(ClipAnswer.cleaned(" Standby\nTea\u{0}Time\r\n\t cue  five ") == "Standby Tea Time cue five")
        #expect(ClipAnswer.cleaned(" \n ") == nil)
        #expect(ClipAnswer.cleaned("...") == nil)
        #expect(ClipAnswer.cleaned(String(repeating: "x", count: 500))?.count == 500)
        #expect(ClipAnswer.cleaned(String(repeating: "x", count: 501)) == nil)

        let s = try session([.disputed])
        defer { remove(s.transcript) }
        let clip = s.clips[0].id
        try ClipsFolder.record(ClipAnswer(clip: clip, text: "standby\nTea Time"), in: s.folder)
        // Text with nothing usable in it must not turn into "Not speech".
        #expect(throws: ClipAnswer.Unusable.self) {
            try ClipsFolder.record(ClipAnswer(clip: clip, text: "  "), in: s.folder)
        }
        #expect(try ClipsFolder.loadAnswers(in: s.folder).answers == [ClipAnswer(clip: clip, text: "standby Tea Time")])
    }

    @Test func noAnswersFile() throws {
        let s = try session([.agreed, .disputed, nil])
        defer { remove(s.transcript) }
        #expect(try ClipsFolder.loadAnswers(in: s.folder) == ClipAnswers())
        let loaded = try load(s.transcript)
        #expect(loaded.manifest == ClipsFolder.loadManifest(in: s.folder))
        #expect(loaded.labels == ClipsFolder.loadLabels(in: s.folder))
        #expect(loaded.answered.isEmpty)
    }

    @Test func answersForOtherClipsAreIgnored() throws {
        let s = try session([.agreed])
        defer { remove(s.transcript) }
        try ClipsFolder.record(ClipAnswer(clip: UUID(), text: "standby Tea Time"), in: s.folder)
        let loaded = try load(s.transcript)
        #expect(loaded.labels == ClipsFolder.loadLabels(in: s.folder))
        #expect(loaded.answered.isEmpty)
    }

    /// A newer Wilco may keep things here that this one would write away.
    @Test func aNewerFileIsReadButNotWritten() throws {
        let s = try session([.disputed, .disputed])
        defer { remove(s.transcript) }
        let file = s.folder.appendingPathComponent("answers.json")
        let newer = Data(#"{"version":2,"answers":[{"clip":"\#(s.clips[0].id.uuidString)","text":"standby Tea Time","by":"A"}]}"#.utf8)
        try newer.write(to: file)
        #expect(throws: ClipAnswers.NotAllRead.self) {
            try ClipsFolder.record(ClipAnswer(clip: s.clips[1].id, text: "standby"), in: s.folder)
        }
        #expect(try Data(contentsOf: file) == newer)
        #expect(try load(s.transcript).labels.clips[0].answer == "standby Tea Time")
    }
}
