import Foundation

/// When Wilco may look for, talk about or install an update. A show always
/// comes first: nothing here may put up a window or restart the app while
/// capture is running.
public enum UpdateRules {
    /// Seconds after Stop before Wilco checks by itself. Capture often
    /// restarts soon after it stops, as at an intermission.
    public static let quietAfterCapture: TimeInterval = 600

    /// Whether a check may start, or its result be shown, now.
    /// A stop time in the future means the clock was set back; it doesn't
    /// hold checks up.
    public static func mayCheck(byUser: Bool, now: Date, capturing: Bool, lastCaptureStop: Date?) -> Bool {
        if capturing { return false }
        guard !byUser, let lastCaptureStop else { return true }
        return !(0..<quietAfterCapture).contains(now.timeIntervalSince(lastCaptureStop))
    }

    /// Whether to ask permission for daily checks. Not on the first open,
    /// which has enough to say already, and not on a Mac that starts
    /// capture by itself, where nobody may be there to answer.
    public static func mayAsk(openedBefore: Bool, capturing: Bool, startsCaptureOnLaunch: Bool) -> Bool {
        openedBefore && !capturing && !startsCaptureOnLaunch
    }

    public enum Restart: Equatable, Sendable {
        case now
        /// Keep running; the update goes in when the operator quits.
        case whenQuitting
        /// The update is already waiting for a quit and capture is running.
        case refuse
    }

    /// What to do when the operator clicks Install and Relaunch.
    public static func restart(capturing: Bool, alreadyHeld: Bool) -> Restart {
        guard capturing else { return .now }
        return alreadyHeld ? .refuse : .whenQuitting
    }
}
