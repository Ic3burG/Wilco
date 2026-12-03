import Foundation
import Synchronization

/// One finished transcript line as a browser viewer sees it. Deliberately
/// small: no keywords, highlights or confidence leave the Mac.
public struct ViewerLine: Codable, Equatable, Sendable {
    public var id: UUID
    /// Lets a page place the line in its column even when channels share a name.
    public var channelID: UUID
    public var channel: String
    public var tint: String
    public var text: String
    /// ISO 8601 with a numeric offset, in the zone the line was written in.
    public var time: String
    public var voice: String?

    public init(segment: TranscriptSegment, channel: ChannelConfig?) {
        id = segment.id
        channelID = segment.channelID
        self.channel = channel?.name ?? "Unknown channel"
        tint = channel?.tint.rawValue ?? ChannelTint.gray.rawValue
        text = segment.text
        voice = segment.voice
        let zone = segment.timeZone.flatMap { TimeZone(identifier: $0) } ?? .current
        time = Self.timestamp(segment.timestamp, in: zone)
    }

    /// One formatter per time zone, reused: making one per line is slow.
    /// Formatting happens under the lock, so a formatter is never shared
    /// between threads. Few zones ever appear; the cache empties at 64.
    private static let formatters = Mutex<[String: ISO8601DateFormatter]>([:])

    static func timestamp(_ date: Date, in zone: TimeZone) -> String {
        formatters.withLock { cache in
            if let formatter = cache[zone.identifier] { return formatter.string(from: date) }
            let formatter = ISO8601DateFormatter()
            formatter.formatOptions = [.withInternetDateTime]
            formatter.timeZone = zone
            if cache.count >= 64 { cache = [:] }
            cache[zone.identifier] = formatter
            return formatter.string(from: date)
        }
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
