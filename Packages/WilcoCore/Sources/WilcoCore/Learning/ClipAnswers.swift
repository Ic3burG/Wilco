import Foundation

/// What a person said a clip's words are.
public struct ClipAnswer: Codable, Equatable, Sendable {
    /// Longest `text`, in characters.
    public static let maximumLength = 500

    public var clip: UUID
    /// The words. `nil` means "Not speech".
    public var text: String?

    public init(clip: UUID, text: String?) {
        self.clip = clip
        self.text = text
    }

    /// `text` as one tidy line, or `nil` when no letter or digit is left or
    /// it is over ``maximumLength``. See ``FixUp/cleaned(_:)``.
    public static func cleaned(_ text: String) -> String? {
        FixUp.cleaned(text, maximumLength: maximumLength)
    }

    /// The answer's text is blank or too long, so it can't be kept.
    public struct Unusable: Error {}

    /// This answer with its text cleaned. Throws rather than dropping the
    /// text, because an answer without any means "Not speech".
    func tidied() throws -> ClipAnswer {
        guard let text else { return self }
        guard let line = Self.cleaned(text) else { throw Unusable() }
        return ClipAnswer(clip: clip, text: line)
    }
}

/// A person's answers for one session, kept in `answers.json`. They have a
/// file of their own because `labels.json` is rewritten as clips are labelled.
public struct ClipAnswers: Codable, Equatable, Sendable {
    /// Most entries read from a file, several times what a session's clips
    /// need. The rest aren't decoded or kept, which is the slow part, so a
    /// file with millions of them can't hold up a review for long.
    static let maximumRead = 1_000
    /// The newest version of the file this build knows.
    static let currentVersion = 1

    public var version = currentVersion
    /// One per clip.
    public private(set) var answers: [ClipAnswer] = []
    /// Whether the file held entries that aren't in `answers`: ones that
    /// couldn't be used, or past ``maximumRead``; or is from a newer Wilco,
    /// which may keep things this build can't see. Never written, and no part
    /// of being equal. Repeats of a clip don't count.
    private(set) var isPartial = false

    /// Whether a newer Wilco wrote the file.
    var isNewer: Bool { version > Self.currentVersion }

    private enum CodingKeys: String, CodingKey { case version, answers }

    public static func == (a: ClipAnswers, b: ClipAnswers) -> Bool {
        a.version == b.version && a.answers == b.answers
    }

    public init() {}

    /// One entry at a time, so one this build can't read is skipped rather
    /// than losing the rest. Stops at a fixed number, read or skipped.
    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        version = try container.decodeIfPresent(Int.self, forKey: .version) ?? 1
        isPartial = isNewer
        var list: any UnkeyedDecodingContainer
        do {
            list = try container.nestedUnkeyedContainer(forKey: .answers)
        } catch {
            // A newer Wilco may keep its answers some other way.
            if isNewer { return }
            throw error
        }
        for _ in 0..<Self.maximumRead where !list.isAtEnd {
            if let answer = try? list.decode(ClipAnswer.self) {
                if let tidy = try? answer.tidied() { set(tidy) } else { isPartial = true }
            } else {
                isPartial = true
                // A failed read stays where it is, so step over the entry.
                _ = try? list.superDecoder()
            }
        }
        if !list.isAtEnd { isPartial = true }
    }

    /// The file holds entries this build can't read or has no room for, or a
    /// newer Wilco wrote it, so writing it back would lose some.
    public struct NotAllRead: Error {
        var isNewer = false
    }

    /// Adds an answer, in place of any earlier one for the same clip.
    public mutating func set(_ answer: ClipAnswer) {
        if let index = answers.firstIndex(where: { $0.clip == answer.clip }) {
            answers[index] = answer
        } else {
            answers.append(answer)
        }
    }
}
