import Foundation

/// A prompt asked for by the app rather than by one window, such as the
/// Save As New name sheet: the menu can ask for it from any window. The
/// first window that can show it and is active takes it, and keeps it until
/// it's answered.
///
/// Showing it only while its window appears active would loop: the open
/// sheet makes the window inactive, which closes the sheet, which makes the
/// window active and opens it again.
public struct SharedPrompt: Equatable, Sendable {
    public private(set) var isRequested = false
    private var owner: UUID?

    public init() {}

    public mutating func request() {
        isRequested = true
    }

    /// Call for each window when the request starts and when the window
    /// becomes active. With no active window at first (Settings is in front,
    /// say), the request waits for one.
    public mutating func offer(to window: UUID, appearsActive: Bool) {
        if isRequested, owner == nil, appearsActive { owner = window }
    }

    public func isPresented(in window: UUID) -> Bool {
        isRequested && owner == window
    }

    /// The user closed the prompt. Ignored from a window not showing it.
    public mutating func dismissed(in window: UUID) {
        guard isPresented(in: window) else { return }
        self = SharedPrompt()
    }
}
