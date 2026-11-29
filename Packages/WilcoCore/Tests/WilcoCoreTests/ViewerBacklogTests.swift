import Foundation
import Testing
@testable import WilcoCore

@Suite("Viewer backlog") struct ViewerBacklogTests {
    private func line(_ text: String) -> ViewerLine {
        let segment = TranscriptSegment(
            channelID: UUID(), text: text, timestamp: Date(timeIntervalSince1970: 1_700_000_000),
            sessionOffset: 0, isFinal: true)
        return ViewerLine(segment: segment, channel: ChannelConfig(name: "SM", tint: .blue))
    }

    @Test func freshOpenGetsLastFifty() {
        var backlog = ViewerBacklog()
        let lines = (1...60).map { line("Line \($0)") }
        for viewerLine in lines {
            backlog.append(viewerLine, at: Date(timeIntervalSince1970: 0))
        }
        let got = backlog.lines(after: nil, now: Date(timeIntervalSince1970: 0))
        #expect(got.count == ViewerBacklog.lineLimit)
        #expect(got.first == lines[10])
        #expect(got.last == lines[59])
    }

    @Test func oldLinesAgeOut() {
        var backlog = ViewerBacklog()
        let old = line("Old")
        backlog.append(old, at: Date(timeIntervalSince1970: 1_000))
        #expect(backlog.lines(after: nil, now: Date(timeIntervalSince1970: 1_299)) == [old])
        #expect(backlog.lines(after: nil, now: Date(timeIntervalSince1970: 1_301)).isEmpty)
    }

    @Test func reconnectGetsOnlyNewerLines() {
        var backlog = ViewerBacklog()
        let lines = (1...10).map { line("Line \($0)") }
        for viewerLine in lines {
            backlog.append(viewerLine, at: Date(timeIntervalSince1970: 0))
        }
        let got = backlog.lines(after: lines[6].id, now: Date(timeIntervalSince1970: 0))
        #expect(got == Array(lines[7...9]))
    }

    @Test func unknownIDGetsNothing() {
        var backlog = ViewerBacklog()
        backlog.append(line("Standby"), at: Date(timeIntervalSince1970: 0))
        #expect(backlog.lines(after: UUID(), now: Date(timeIntervalSince1970: 0)).isEmpty)
    }

    @Test func agedOutIDGetsNothing() {
        var backlog = ViewerBacklog()
        let early = line("Early")
        backlog.append(early, at: Date(timeIntervalSince1970: 0))
        backlog.append(line("Later"), at: Date(timeIntervalSince1970: 400))
        #expect(backlog.lines(after: early.id, now: Date(timeIntervalSince1970: 400)).isEmpty)
    }

    @Test func clearEmpties() {
        var backlog = ViewerBacklog()
        backlog.append(line("Standby"), at: Date(timeIntervalSince1970: 0))
        backlog.clear()
        #expect(backlog.lines(after: nil, now: Date(timeIntervalSince1970: 0)).isEmpty)
    }
}
