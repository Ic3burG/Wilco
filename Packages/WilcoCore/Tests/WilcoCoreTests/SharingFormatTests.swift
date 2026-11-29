import Foundation
import Testing
@testable import WilcoCore

@Suite("Sharing page text")
struct SharingFormatTests {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    @Test func remainingShowsMinutesAndSeconds() {
        #expect(SharingFormat.remaining(until: now.addingTimeInterval(300), now: now) == "5:00 left")
        #expect(SharingFormat.remaining(until: now.addingTimeInterval(65), now: now) == "1:05 left")
        // Part seconds round up, so the last second shows as 0:01, not 0:00.
        #expect(SharingFormat.remaining(until: now.addingTimeInterval(0.2), now: now) == "0:01 left")
    }

    @Test func remainingNeverGoesBelowZero() {
        #expect(SharingFormat.remaining(until: now, now: now) == "0:00 left")
        #expect(SharingFormat.remaining(until: now.addingTimeInterval(-90), now: now) == "0:00 left")
    }

    @Test func windowLengthFollowsThePairingWindow() {
        #expect(SharingFormat.windowLength == "5 minutes")
        #expect(SharingFormat.windowLength(seconds: 60) == "1 minute")
        #expect(SharingFormat.windowLength(seconds: 120) == "2 minutes")
    }

    @Test func seenSaysConnectedNotSeenOrWhen() {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC") ?? .current
        #expect(SharingFormat.seen(connected: true, lastSeen: now, now: now, calendar: calendar) == "connected")
        #expect(SharingFormat.seen(connected: false, lastSeen: nil, now: now, calendar: calendar) == "not seen yet")
        let today = SharingFormat.seen(connected: false, lastSeen: now.addingTimeInterval(-60), now: now, calendar: calendar)
        let older = SharingFormat.seen(connected: false, lastSeen: now.addingTimeInterval(-3 * 86_400), now: now, calendar: calendar)
        #expect(today.hasPrefix("last seen "))
        #expect(older.hasPrefix("last seen "))
        // An earlier day also names the date, so it's longer than a time alone.
        #expect(older.count > today.count)
    }
}
