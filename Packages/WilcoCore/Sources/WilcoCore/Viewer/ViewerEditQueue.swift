import Foundation

/// An operator's change to the paired-viewer list.
public enum ViewerEdit: Equatable, Sendable {
    case remove(UUID)
    case removeAll
}

/// Decides where a Remove goes so that no server can undo it.
///
/// A viewer server reads the paired-viewers file when it is made and saves
/// its own copy when it changes and when it stops. So the file is written
/// directly only when sharing is fully off and no stopped server has yet
/// said it stopped. Otherwise an edit goes to the live server, or waits:
/// for the server being started (it is sent to it), or for every stopping
/// server to report `.stopped` (then the file is written).
///
/// Edits sent to a live server while an older one is still stopping are
/// sent again once all older ones have stopped, since one of them may have
/// saved its copy after the live server read the file.
///
/// Pure state: the caller says what happened and performs what comes back.
public struct ViewerEditQueue: Sendable {
    public enum Action: Equatable, Sendable {
        /// Give these to the live server.
        case send([ViewerEdit])
        /// Apply these to the paired-viewers file; no server holds a copy.
        case writeFile([ViewerEdit])
    }

    private enum State { case off, starting, live }

    private var state = State.off
    /// Edits waiting for a server to start or for every stopping one to stop.
    public private(set) var queued: [ViewerEdit] = []
    /// Servers told to stop that haven't reported `.stopped`.
    public private(set) var draining = Set<Int>()
    /// Edits already sent while something was draining, to send again after.
    private var resend: [ViewerEdit] = []

    public init() {}

    public func isDraining(_ server: Int) -> Bool { draining.contains(server) }

    public mutating func enqueue(_ edit: ViewerEdit) -> Action? {
        switch state {
        case .live:
            if !draining.isEmpty { resend.append(edit) }
            return .send([edit])
        case .starting:
            queued.append(edit)
            return nil
        case .off:
            guard draining.isEmpty else {
                queued.append(edit)
                return nil
            }
            return .writeFile([edit])
        }
    }

    /// The switch went on; a server is being made.
    public mutating func switchingOn() {
        state = .starting
    }

    /// The new server is the current one and has been told to start.
    public mutating func serverStarted() -> Action? {
        state = .live
        guard !queued.isEmpty else { return nil }
        let edits = queued
        queued = []
        if !draining.isEmpty { resend += edits }
        return .send(edits)
    }

    /// Back to off with no server left to stop: a start that failed or was
    /// abandoned before a server ran, or a server that stopped by itself
    /// (it saved before reporting it).
    public mutating func serverEnded() -> Action? {
        state = .off
        return flushIfSettled()
    }

    /// The current server was told to stop; it saves and then reports `.stopped`.
    public mutating func serverStopping(_ server: Int) {
        state = .off
        draining.insert(server)
    }

    /// A stopping server reported `.stopped`; it won't touch the file again.
    public mutating func serverStopped(_ server: Int) -> Action? {
        guard draining.remove(server) != nil, draining.isEmpty else { return nil }
        switch state {
        case .live:
            let edits = resend
            resend = []
            return edits.isEmpty ? nil : .send(edits)
        case .starting:
            // The server being made may have read the file before the last save.
            queued = resend + queued
            resend = []
            return nil
        case .off:
            return flushIfSettled()
        }
    }

    /// The app is quitting and every server has been stopped and waited for
    /// (or the wait ran out): the edits no server has saved, to apply to the
    /// file now. Edits sent to a live server with nothing draining aren't
    /// included; that server saved them as it stopped. Leaves the queue off
    /// and settled.
    public mutating func quitting() -> [ViewerEdit] {
        let edits = resend + queued
        resend = []
        queued = []
        draining = []
        state = .off
        return edits
    }

    private mutating func flushIfSettled() -> Action? {
        guard draining.isEmpty else { return nil }
        let edits = resend + queued
        resend = []
        queued = []
        return edits.isEmpty ? nil : .writeFile(edits)
    }
}
