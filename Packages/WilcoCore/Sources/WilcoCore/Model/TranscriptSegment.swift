import Foundation

/// One transcribed line. Final segments are appended to the session's
/// `.jsonl` file as they happen, one JSON object per line.
public struct TranscriptSegment: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var channelID: UUID
    public var text: String
    /// What the speech model wrote, when the show's fix-ups changed it.
    /// `nil` when `text` is as heard, and then not written to the file.
    public var heard: String?
    public var timestamp: Date
    /// Seconds since the capture session started.
    public var sessionOffset: Double
    public var isFinal: Bool
    public var confidence: Double?
    public var matchedKeywords: [String]
    public var highlights: [SegmentHighlight]
    /// The speaker's letter within this channel ("A", "B", ...). `nil` when
    /// voice changes are off or the voice is unknown. Optionals are encoded
    /// only when present, so lines without a voice are written as before.
    public var voice: String?
    /// Per-channel exchange counter, so "A in exchange 3" differs from "A in
    /// exchange 4".
    public var exchange: Int?
    /// The Mac's time zone when the line was written, as an identifier
    /// ("America/Phoenix"), so the session's times can be shown as they
    /// were on the night wherever it is opened later. Older lines have none.
    public var timeZone: String?

    /// The line as the speech model wrote it, for judging the model.
    public var engineText: String { heard ?? text }

    public init(
        id: UUID = UUID(),
        channelID: UUID,
        text: String,
        timestamp: Date,
        sessionOffset: Double,
        isFinal: Bool,
        confidence: Double? = nil,
        matchedKeywords: [String] = [],
        highlights: [SegmentHighlight] = [],
        voice: String? = nil,
        exchange: Int? = nil,
        timeZone: String? = nil,
        heard: String? = nil
    ) {
        self.id = id
        self.channelID = channelID
        self.text = text
        self.timestamp = timestamp
        self.sessionOffset = sessionOffset
        self.isFinal = isFinal
        self.confidence = confidence
        self.matchedKeywords = matchedKeywords
        self.highlights = highlights
        self.voice = voice
        self.exchange = exchange
        self.timeZone = timeZone
        self.heard = heard
    }
}

public struct SegmentHighlight: Codable, Equatable, Sendable {
    public var phrase: String
    public var tint: ChannelTint

    public init(phrase: String, tint: ChannelTint) {
        self.phrase = phrase
        self.tint = tint
    }
}
