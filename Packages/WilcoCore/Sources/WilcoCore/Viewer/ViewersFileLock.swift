import Foundation
import Synchronization

/// The one way the paired-viewers file is written, from any thread: the
/// operator's edits (`PairedViewersWriter`) and a viewer server saving its
/// copy. One process-wide lock covers each load→apply→save, so no two
/// writes interleave.
///
/// At quit, `quit` closes the file to every later write under the same
/// lock and then applies the last edits, so a server that saves late
/// can't put a removed viewer back. The flag is kept per file path, so
/// tests with their own files don't affect one another.
public enum ViewersFileLock {
    public enum SaveResult: Equatable, Sendable { case saved, failed, skipped }

    /// Paths closed by `quit`, guarded by the lock that every write holds.
    private static let closed = Mutex<Set<String>>([])

    private static func key(_ file: URL) -> String { file.standardizedFileURL.path }

    /// A server saving its whole copy. Skipped after `quit`.
    public static func save(_ viewers: PairedViewers, to file: URL) -> SaveResult {
        closed.withLock { closed in
            guard !closed.contains(key(file)) else { return .skipped }
            return (try? viewers.save(to: file)) != nil ? .saved : .failed
        }
    }

    /// Reads, edits and saves the file as one step. Nil after `quit`.
    public static func edit(_ file: URL, _ edits: [ViewerEdit]) -> PairedViewersWriter.Written? {
        edit(file) { edits }
    }

    /// The same, with the edits claimed under the lock (nil claims nothing),
    /// so a batch is never taken and then refused by a quit in between.
    static func edit(_ file: URL, claim: () -> [ViewerEdit]?) -> PairedViewersWriter.Written? {
        closed.withLock { closed in
            guard !closed.contains(key(file)), let edits = claim() else { return nil }
            return write(edits, to: file)
        }
    }

    /// App quit: closes this file to every later write, then applies these edits.
    /// With no edits the file is not read-modified or written, so an idle quit
    /// never creates it or changes its date.
    @discardableResult
    public static func quit(_ file: URL, applying edits: [ViewerEdit]) -> PairedViewersWriter.Written {
        quit(file) { edits }
    }

    static func quit(_ file: URL, claim: () -> [ViewerEdit]) -> PairedViewersWriter.Written {
        closed.withLock { closed in
            closed.insert(key(file))
            let edits = claim()
            // Nothing to apply: leave the file as it is (and don't create it).
            guard !edits.isEmpty else {
                return PairedViewersWriter.Written(viewers: PairedViewers.load(from: file), saved: true)
            }
            return write(edits, to: file)
        }
    }

    /// Only ever called with the lock held.
    private static func write(_ edits: [ViewerEdit], to file: URL) -> PairedViewersWriter.Written {
        let viewers = PairedViewersWriter.applying(edits, to: PairedViewers.load(from: file))
        let saved = (try? viewers.save(to: file)) != nil
        return PairedViewersWriter.Written(viewers: viewers, saved: saved)
    }
}
