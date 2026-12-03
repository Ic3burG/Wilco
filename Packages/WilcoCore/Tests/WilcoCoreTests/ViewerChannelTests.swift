import Foundation
import Testing
@testable import WilcoCore

@Suite("Viewer channels") struct ViewerChannelTests {
    private func show(_ channels: [ChannelConfig]) -> ShowDocument {
        ShowDocument(channels: channels)
    }

    @Test func listFollowsShowOrder() {
        let a = ChannelConfig(name: "SM", tint: .blue)
        let b = ChannelConfig(name: "LX", tint: .red)
        let show = show([a, b])
        let expected = show.matrixColumns(.channels).map(\.id)
        let list = ViewerChannel.list(for: show)
        #expect(list.map(\.id) == expected)
        #expect(Set(list.map(\.name)) == ["SM", "LX"])
        #expect(list.first { $0.id == a.id }?.tint == "blue")
    }

    @Test func listIsCapped() {
        let many = (0..<300).map { ChannelConfig(name: "C\($0)", tint: .gray) }
        #expect(ViewerChannel.list(for: show(many)).count == 256)
        let long = ChannelConfig(name: String(repeating: "x", count: 100), tint: .gray)
        #expect(ViewerChannel.list(for: show([long])).first?.name.count == 64)
        let marks = ChannelConfig(name: "a" + String(repeating: "\u{0301}", count: 500), tint: .gray)
        #expect((ViewerChannel.list(for: show([marks])).first?.name.unicodeScalars.count ?? 999) <= 64)
    }

    @Test func eventFraming() throws {
        let channels = [ViewerChannel(id: UUID(), name: "SM", tint: "red")]
        let text = String(decoding: ViewerChannel.event(channels), as: UTF8.self)
        let parts = text.components(separatedBy: "\n")
        #expect(parts.count == 4)
        #expect(parts[0] == "event: channels")
        #expect(parts[1].hasPrefix("data: "))
        #expect(parts[2] == "" && parts[3] == "")
        struct Payload: Decodable { var channels: [ViewerChannel] }
        let json = Data(parts[1].dropFirst(6).utf8)
        #expect(try WilcoJSON.decoder().decode(Payload.self, from: json).channels == channels)
    }

    @Test(arguments: ["a\nb", "a\r\nb", "\nevent: x\ndata: y\n\n", "\u{2028}"])
    func namesCannotForgeEvents(_ name: String) {
        let text = String(
            decoding: ViewerChannel.event([ViewerChannel(id: UUID(), name: name, tint: "red")]),
            as: UTF8.self)
        #expect(text.components(separatedBy: "\n").count == 4)
        #expect(!text.contains("\r"))
    }

    @Test func linesCarryChannelID() {
        let channel = ChannelConfig(name: "SM", tint: .blue)
        let segment = TranscriptSegment(
            channelID: channel.id, text: "Go", timestamp: Date(), sessionOffset: 0, isFinal: true)
        #expect(ViewerLine(segment: segment, channel: channel).channelID == channel.id)
        #expect(ViewerLine(segment: segment, channel: nil).channelID == channel.id)
    }
}
