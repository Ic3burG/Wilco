import Foundation
import Testing
@testable import WilcoCore

/// Numbers that survive repair can still trap later, when a view or the
/// review does arithmetic with them: `channel + 1`, a rate per hour, a level
/// rounded to whole decibels. Each test feeds the worst value that gets
/// through, and follows it to where it is used.
@Suite("Hostile numbers downstream")
struct HostileNumberTests {
    private func decodeChannel(deviceChannel: String) throws -> ChannelConfig {
        let json = #"{"id":"\#(UUID().uuidString)","name":"A","deviceChannel":\#(deviceChannel)}"#
        return try WilcoJSON.decoder().decode(ChannelConfig.self, from: Data(json.utf8))
    }

    /// The inspector labels an input `deviceChannel + 1`.
    @Test(arguments: ["9223372036854775807", "65536", "-1"])
    func absurdDeviceChannelsAreDropped(_ value: String) throws {
        #expect(try decodeChannel(deviceChannel: value).deviceChannel == nil)
    }

    @Test func realDeviceChannelsAreKept() throws {
        #expect(try decodeChannel(deviceChannel: "0").deviceChannel == 0)
        #expect(try decodeChannel(deviceChannel: "63").deviceChannel == 63)
    }

    @Test func deviceRatesOutsideTheRealRangeReadAsStopped() {
        for rate in [Double.nan, .infinity, -.infinity, -48_000, 0, 1e-300, 999, 1e300] {
            #expect(DeviceSampleRate.sanitised(rate) == 0, "\(rate)")
        }
        for rate in [8_000.0, 44_100, 48_000, 96_000, 192_000, 768_000] {
            #expect(DeviceSampleRate.sanitised(rate) == rate)
        }
    }

    /// `min(max(x, low), high)` keeps NaN, and a NaN font size reached
    /// `Int(fontSize)` in Settings.
    @Test func nanSizesFallBackToDefaults() {
        let appearance = TranscriptAppearance(fontSize: .nan)
        #expect(appearance.fontSize == TranscriptAppearance.defaultFontSize)
        #expect(Int(appearance.fontSize) > 0)
        var layout = MatrixLayout()
        let id = UUID()
        layout.setWidth(.nan, for: id)
        layout.setFontSize(.nan, for: id)
        #expect(layout.width(for: id).isFinite)
        #expect(layout.fontSize(for: id, default: 13).isFinite)
        for size in [-.infinity, .infinity, 1e300] {
            #expect(MatrixLayout.widthRange.contains({ var l = MatrixLayout(); l.setWidth(size, for: id); return l.width(for: id) }()))
        }
    }

    /// Diagnostics levels are dBFS. The review rounds them to whole decibels.
    @Test func diagnosticsLevelsAreRepaired() {
        let channel = UUID()
        let line = #"{"v":1,"channel":"\#(channel.uuidString)","minute":0,"audio":60,"sound":30,"rms":-1e300,"peak":1e300,"floor":-1e300,"clipped":0,"dropped":0,"droppedSeconds":0,"classified":{"speech":1e300,"music":-1e300,"singing":0}}"#
        let rows = DiagnosticsFile.rows(in: Data(line.utf8))
        let row = try? #require(rows.first)
        #expect(row?.rms == -200)
        #expect(row?.peak == 200)
        #expect(row?.floor == -200)
        #expect(row?.classified?.speech == 1)
        #expect(row?.classified?.music == 0)
    }

    /// A transcript a fraction of a nanosecond long, with a phrase heard
    /// often: "times an hour" works out near 1e304.
    @Test func phraseRatesOverAnInstantDoNotTrap() {
        var show = ShowDocument()
        show.addChannel()
        let channel = show.channels[0].id
        show.rules = [AutomationRule(name: "GO", phrases: ["go"])]
        show.highlights = [HighlightRule(name: "GO", phrases: ["go"], tint: .purple)]
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        let segments = (0..<60).map { index in
            TranscriptSegment(channelID: channel, text: "go", timestamp: start, sessionOffset: index == 0 ? 0 : 1e-300,
                              isFinal: true, matchedKeywords: ["go"], highlights: [SegmentHighlight(phrase: "go", tint: .purple)])
        }
        _ = ShowReview.make(segments: segments, show: show)
    }
}
