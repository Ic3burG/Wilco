import Foundation
import Synchronization

/// The operator's edits to the paired-viewers file, written in batches on
/// the caller's serial queue (only when `ViewerEditQueue` says no server
/// holds a copy).
///
/// At quit the queue may be stuck behind a keychain prompt; `takeAll` hands
/// back every batch that hasn't started, and `apply` then skips them, so
/// the caller can write them itself and a Remove isn't lost.
public final class PairedViewersWriter: Sendable {
    public struct Written: Equatable, Sendable {
        /// The list as it now stands (what was read, with the edits applied).
        public var viewers: PairedViewers
        public var saved: Bool
    }

    private struct State {
        var next = 0
        var waiting: [Int: [ViewerEdit]] = [:]
    }

    public let file: URL
    private let state = Mutex(State())

    public init(file: URL) {
        self.file = file
    }

    /// Registers a batch; pass the ticket to `apply` on the writing queue.
    public func submit(_ edits: [ViewerEdit]) -> Int {
        state.withLock { state in
            state.next += 1
            state.waiting[state.next] = edits
            return state.next
        }
    }

    /// Reads the file, applies the batch and saves. Nil when the batch was
    /// already written or taken back by `takeAll`.
    public func apply(_ ticket: Int) -> Written? {
        guard let edits = state.withLock({ $0.waiting.removeValue(forKey: ticket) }) else { return nil }
        return Self.write(edits, to: file)
    }

    /// Every batch not yet started, oldest first. They won't be applied by
    /// `apply` any more.
    public func takeAll() -> [ViewerEdit] {
        state.withLock { state in
            let edits = state.waiting.keys.sorted().flatMap { state.waiting[$0] ?? [] }
            state.waiting = [:]
            return edits
        }
    }

    /// Reads, edits and saves the file now, on the calling thread.
    @discardableResult
    public static func write(_ edits: [ViewerEdit], to file: URL) -> Written {
        let viewers = applying(edits, to: PairedViewers.load(from: file))
        let saved = (try? viewers.save(to: file)) != nil
        return Written(viewers: viewers, saved: saved)
    }

    public static func applying(_ edits: [ViewerEdit], to list: PairedViewers) -> PairedViewers {
        var list = list
        for edit in edits {
            switch edit {
            case .remove(let id): list.viewers.removeAll { $0.id == id }
            case .removeAll: list.viewers = []
            }
        }
        return list
    }
}
