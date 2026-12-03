import Foundation
import Testing
@testable import WilcoCore

@Suite("Viewer lines") struct ViewerLineTests {
    private func line(text: String = "Standby", voice: String? = nil) -> ViewerLine {
        let segment = TranscriptSegment(
            channelID: UUID(), text: text, timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            sessionOffset: 1, isFinal: true, voice: voice)
        return ViewerLine(segment: segment, channel: ChannelConfig(name: "SM", tint: .blue))
    }

    @Test func encodesNameTintAndZonedTime() throws {
        // 2026-11-30T04:04:12Z
        let segment = TranscriptSegment(
            channelID: UUID(), text: "Go", timestamp: Date(timeIntervalSince1970: 1_796_011_452),
            sessionOffset: 0, isFinal: true, timeZone: "America/Phoenix")
        let viewer = ViewerLine(segment: segment, channel: ChannelConfig(name: "SM", tint: .blue))
        #expect(viewer.time == "2026-11-29T21:04:12-07:00")
        #expect(viewer.channel == "SM")
        #expect(viewer.tint == "blue")
        #expect(viewer.id == segment.id)
    }

    @Test func missingChannelIsUnknownAndGray() {
        let segment = TranscriptSegment(
            channelID: UUID(), text: "Go", timestamp: Date(), sessionOffset: 0, isFinal: true)
        let viewer = ViewerLine(segment: segment, channel: nil)
        #expect(viewer.channel == "Unknown channel")
        #expect(viewer.tint == "gray")
    }

    @Test func sendsNoKeywordsHighlightsOrConfidence() throws {
        let segment = TranscriptSegment(
            channelID: UUID(), text: "Go", timestamp: Date(), sessionOffset: 0, isFinal: true,
            confidence: 0.9, matchedKeywords: ["go"],
            highlights: [SegmentHighlight(phrase: "go", tint: .red)])
        let viewer = ViewerLine(segment: segment, channel: nil)
        let json = try WilcoJSON.encoder().encode(viewer)
        let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(Set(object.keys) == ["id", "channelID", "channel", "tint", "text", "time"])

        let voiced = try WilcoJSON.encoder().encode(line(voice: "A"))
        let voicedObject = try #require(try JSONSerialization.jsonObject(with: voiced) as? [String: Any])
        #expect(Set(voicedObject.keys) == ["id", "channelID", "channel", "tint", "text", "time", "voice"])
    }

    @Test(arguments: ["a\nb", "a\r\nb", "\ndata: fake\n\n", "event: x\nid: y", "\u{2028}\u{2029}"])
    func speechCannotForgeEvents(_ text: String) {
        let event = String(decoding: ViewerLine.event(line(text: text)), as: UTF8.self)
        #expect(event.components(separatedBy: "\n").count == 4)
        #expect(event.hasPrefix("id: ") && event.hasSuffix("\n\n"))
        #expect(!event.contains("\r"))
    }

    @Test func longLineEncodesAsOneEvent() throws {
        let text = String(repeating: "x", count: 20_000)
        let viewer = line(text: text)
        let event = String(decoding: ViewerLine.event(viewer), as: UTF8.self)
        let parts = event.components(separatedBy: "\n")
        #expect(parts.count == 4)
        #expect(parts[0] == "id: \(viewer.id.uuidString)")
        let json = try #require(parts[1].dropFirst("data: ".count).data(using: .utf8))
        #expect(try WilcoJSON.decoder().decode(ViewerLine.self, from: json).text == text)
    }
}
