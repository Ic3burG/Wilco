import Foundation

/// A person's way through the clips to check: which clip is showing, what
/// they have typed and what they have answered so far.
public struct ClipCheck: Sendable {
    public let clips: [ClipToCheck]
    /// The clip showing, or `clips.count` once there are none left.
    public private(set) var index = 0
    /// What has been typed or picked for this clip.
    public var draft = ""
    private var answers: [UUID: ClipAnswer] = [:]

    public init(clips: [ClipToCheck]) { self.clips = clips }

    /// Nil after the last clip.
    public var current: ClipToCheck? { clips.indices.contains(index) ? clips[index] : nil }
    public var canSave: Bool { answer() != nil }
    public var canGoBack: Bool { index > 0 }

    /// This clip has been answered Not Speech, which leaves the field empty.
    public var wasNotSpeech: Bool { current.flatMap { answers[$0.id] }.map { $0.text == nil } ?? false }

    /// Something was typed that leaving would lose. A model's text picked and
    /// left as it was doesn't count: picking it again is one click.
    public var hasUnsavedTyping: Bool {
        guard let current, !draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return false }
        return draft != answers[current.id]?.text && !current.candidates.contains { $0.text == draft }
    }

    /// The draft as this clip's answer; nil when it can't be saved.
    public func answer() -> ClipAnswer? {
        guard let current, let text = ClipAnswer.cleaned(draft) else { return nil }
        return ClipAnswer(clip: current.id, text: text)
    }

    /// Moves on without an answer, dropping the draft.
    public mutating func skip() {
        guard current != nil else { return }
        index += 1
        draft = ""
    }

    /// Notes an answer that is safely on disk, and moves on if its clip is
    /// still the one showing.
    public mutating func saved(_ answer: ClipAnswer) {
        answers[answer.clip] = answer
        if answer.clip == current?.id { skip() }
    }

    /// Returns to the clip before, with what was answered for it.
    public mutating func back() {
        guard canGoBack else { return }
        index -= 1
        draft = current.flatMap { answers[$0.id]?.text } ?? ""
    }

    /// Whole minutes the clips take to check, rounded up: their length and
    /// ten seconds each to answer.
    public static func minutes(for clips: [ClipToCheck]) -> Int {
        let seconds = clips.reduce(0) { $0 + $1.repaired.duration + 10 }
        return Int(safely: (seconds / 60).rounded(.up))
    }
}

extension ShowReport {
    /// The first line heard during a clip, so the clip can show the time the
    /// chat log shows.
    public func message(for clip: ClipToCheck) -> Message? {
        messages.first {
            $0.channelID == clip.channel
                && ClipAccuracy.line(at: $0.elapsed, startsInClipAt: clip.sessionOffset, lasting: clip.duration)
        }
    }
}

/// Saves a person's answers one at a time, whichever window or session they
/// come from. Each save reads the file and writes it back, so two at once
/// could lose an answer.
public actor ClipAnswerWriter {
    public static let shared = ClipAnswerWriter()

    /// Why an answer wasn't saved, to follow "Couldn't save: ".
    public struct NotSaved: LocalizedError {
        let reason: String
        public var errorDescription: String? { reason }
    }

    /// See ``ClipsFolder/record(_:in:)``. Throws ``NotSaved``.
    public func record(_ answer: ClipAnswer, in folder: URL) throws {
        do {
            try ClipsFolder.record(answer, in: folder)
        } catch {
            throw NotSaved(reason: Self.reason(for: error, in: folder))
        }
    }

    /// Deletes every session's clips, answers included, in turn with the
    /// saves: one landing in a half-deleted folder would make this fail.
    /// See ``ClipsFolder/deleteAll(in:)``.
    public func deleteAll(in transcripts: URL) throws { try ClipsFolder.deleteAll(in: transcripts) }

    private static func reason(for error: any Error, in folder: URL) -> String {
        switch error {
        case is ClipAnswer.Unusable:
            "the text is blank or too long."
        case let error as ClipAnswers.NotAllRead where error.isNewer:
            "a newer Wilco saved this session's answers, and saving here could lose some."
        case is ClipAnswers.NotAllRead, is DecodingError:
            "some of this session's earlier answers can't be read, and saving would lose them."
        case _ where !FileManager.default.fileExists(atPath: folder.path):
            "this session's clips have been deleted."
        default:
            error.localizedDescription
        }
    }
}
