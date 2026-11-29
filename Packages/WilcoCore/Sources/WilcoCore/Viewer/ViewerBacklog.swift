import Foundation

/// The most recent lines a browser viewer can catch up on: a new viewer gets
/// the last few, and a reconnecting one (Last-Event-ID) gets only the lines
/// it missed. Held in memory only; nothing is written to disk.
public struct ViewerBacklog: Sendable {
    public static let lineLimit = 50
    public static let seconds: TimeInterval = 300

    private struct Entry: Sendable {
        var line: ViewerLine
        var at: Date
    }

    private var entries: [Entry] = []

    public init() {}

    public mutating func append(_ line: ViewerLine, at: Date) {
        entries.append(Entry(line: line, at: at))
        if entries.count > Self.lineLimit {
            entries.removeFirst(entries.count - Self.lineLimit)
        }
    }

    /// Lines still inside the window, oldest first. `nil` asks for all of them.
    /// A known `lastID` returns only the lines after it. An unknown or aged-out
    /// `lastID` returns nothing, so the viewer is not replayed stale lines.
    public func lines(after lastID: UUID?, now: Date) -> [ViewerLine] {
        let fresh = entries.filter { now.timeIntervalSince($0.at) < Self.seconds }
        guard let lastID else { return fresh.map(\.line) }
        guard let index = fresh.firstIndex(where: { $0.line.id == lastID }) else { return [] }
        return fresh[(index + 1)...].map(\.line)
    }

    public mutating func clear() {
        entries.removeAll()
    }
}
