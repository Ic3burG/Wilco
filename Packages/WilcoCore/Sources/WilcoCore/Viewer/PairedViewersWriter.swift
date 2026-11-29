import Foundation
import Synchronization

/// The operator's edits to the paired-viewers file, written in batches on
/// the caller's serial queue (only when `ViewerEditQueue` says no server
/// holds a copy).
///
/// Each batch is claimed and written inside `ViewersFileLock`, so at quit
/// `quit(applying:)` writes every batch not yet written plus the last
/// edits, and closes the file to any later write, even if the queue is
/// stuck behind a keychain prompt. No Remove is lost and none is undone.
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
        ViewersFileLock.edit(file) { state.withLock { $0.waiting.removeValue(forKey: ticket) } }
    }

    /// App quit: under the file lock, every batch not yet written and then
    /// `edits` are applied, and the file is closed to every later write.
    @discardableResult
    public func quit(applying edits: [ViewerEdit]) -> Written {
        ViewersFileLock.quit(file) { takeAll() + edits }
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
