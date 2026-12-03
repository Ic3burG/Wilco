import Foundation

/// One channel as a browser viewer sees it: enough to build a stable pill or
/// matrix column. Sent as the `channels` server-sent event.
public struct ViewerChannel: Codable, Equatable, Sendable {
    public var id: UUID
    public var name: String
    /// A `ChannelTint` raw value.
    public var tint: String

    public init(id: UUID, name: String, tint: String) {
        self.id = id
        self.name = name
        self.tint = tint
    }

    public static let maxChannels = 256
    public static let nameLimit = 64

    /// The show's channels in matrix order, capped in count and name length.
    public static func list(for show: ShowDocument) -> [ViewerChannel] {
        show.matrixColumns(.channels).prefix(maxChannels).compactMap { column in
            guard case .channel(let channel) = column else { return nil }
            return ViewerChannel(id: channel.id, name: cut(channel.name), tint: channel.tint.rawValue)
        }
    }

    /// Cut on a character boundary, then cap unicode scalars so a name of
    /// stacked combining marks cannot stay huge.
    private static func cut(_ name: String) -> String {
        var text = String(name.prefix(nameLimit))
        if text.unicodeScalars.count > nameLimit {
            text = String(String.UnicodeScalarView(text.unicodeScalars.prefix(nameLimit)))
        }
        return text
    }

    private struct Payload: Encodable { var channels: [ViewerChannel] }

    /// The list as one server-sent event: `event: channels\ndata: <json>\n\n`.
    /// JSON escapes CR and LF inside strings, so names cannot add fields or
    /// end the event early.
    public static func event(_ channels: [ViewerChannel]) -> Data {
        let json = (try? WilcoJSON.encoder().encode(Payload(channels: channels)))
            ?? Data(#"{"channels":[]}"#.utf8)
        var data = Data("event: channels\ndata: ".utf8)
        data.append(json)
        data.append(Data("\n\n".utf8))
        return data
    }
}
