import Foundation

/// Short text the Settings › Sharing page shows: the pairing countdown, the
/// pairing window's length and when a viewer was last seen.
public enum SharingFormat {
    /// "4:59 left". Part seconds round up; never below "0:00 left".
    public static func remaining(until expiry: Date, now: Date) -> String {
        let seconds = max(0, Int(expiry.timeIntervalSince(now).rounded(.up)))
        return String(format: "%d:%02d left", seconds / 60, seconds % 60)
    }

    /// How long a pairing code works, such as "5 minutes".
    public static var windowLength: String { windowLength(seconds: ViewerPairing.windowSeconds) }

    static func windowLength(seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded()))
        return minutes == 1 ? "1 minute" : "\(minutes) minutes"
    }

    /// "connected", "not seen yet", "last seen 21:04", or with the date when
    /// it wasn't today.
    public static func seen(connected: Bool, lastSeen: Date?, now: Date = Date(), calendar: Calendar = .current) -> String {
        if connected { return "connected" }
        guard let lastSeen else { return "not seen yet" }
        var style = Date.FormatStyle(date: .omitted, time: .shortened)
        if !calendar.isDate(lastSeen, inSameDayAs: now) {
            style = Date.FormatStyle(date: .abbreviated, time: .shortened)
        }
        style.timeZone = calendar.timeZone
        return "last seen \(lastSeen.formatted(style))"
    }
}
