import Foundation

/// One finished transcript line as a browser viewer sees it. Deliberately
/// small: no keywords, highlights, confidence or channel IDs leave the Mac.
public struct ViewerLine: Codable, Equatable, Sendable {
    public var id: UUID
    public var channel: String
    public var tint: String
    public var text: String
    /// ISO 8601 with a numeric offset, in the zone the line was written in.
    public var time: String
    public var voice: String?

    public init(segment: TranscriptSegment, channel: ChannelConfig?) {
        id = segment.id
        self.channel = channel?.name ?? "Unknown channel"
        tint = channel?.tint.rawValue ?? ChannelTint.gray.rawValue
        text = segment.text
        voice = segment.voice
        let zone = segment.timeZone.flatMap { TimeZone(identifier: $0) } ?? .current
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime]
        formatter.timeZone = zone
        time = formatter.string(from: segment.timestamp)
    }

    /// The line as one server-sent event: `id: <UUID>\ndata: <json>\n\n`.
    /// JSON escapes CR and LF inside strings, so speech text cannot add
    /// fields or end the event early.
    public static func event(_ line: ViewerLine) -> Data {
        let json = (try? WilcoJSON.encoder().encode(line)) ?? Data("{}".utf8)
        var data = Data("id: \(line.id.uuidString)\ndata: ".utf8)
        data.append(json)
        data.append(Data("\n\n".utf8))
        return data
    }
}
