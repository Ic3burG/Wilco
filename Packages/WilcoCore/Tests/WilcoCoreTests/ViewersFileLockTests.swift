import Foundation
import Testing
@testable import WilcoCore

/// Every write of the paired-viewers file goes through one lock, and after
/// the quit write nothing else may save over it.
@Suite("Viewers file lock")
struct ViewersFileLockTests {
    let a = PairedViewer(name: "A", tokenHash: ViewerToken.hash("a"), paired: Date(timeIntervalSince1970: 1_800_000_000))
    let b = PairedViewer(name: "B", tokenHash: ViewerToken.hash("b"), paired: Date(timeIntervalSince1970: 1_800_000_000))

    private func file(with viewers: [PairedViewer]) throws -> URL {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "viewers-lock-\(UUID().uuidString)").appending(path: "Viewers.json")
        try PairedViewers(viewers: viewers).save(to: file)
        return file
    }

    @Test func aServerSaveAfterTheQuitWriteIsSkipped() throws {
        let url = try file(with: [a, b])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        // A server that never got the Remove still holds both viewers.
        let staleCopy = PairedViewers(viewers: [a, b])
        let written = ViewersFileLock.quit(url, applying: [.remove(a.id)])
        #expect(written.saved)
        #expect(ViewersFileLock.save(staleCopy, to: url) == .skipped)
        #expect(ViewersFileLock.edit(url, [.removeAll]) == nil, "operator edits after quit are skipped too")
        #expect(PairedViewers.load(from: url).viewers.map(\.id) == [b.id], "as the quit write left it")
    }

    @Test func quitWithNoEditsCreatesNoFile() {
        let dir = FileManager.default.temporaryDirectory.appending(path: "viewers-lock-\(UUID().uuidString)")
        let url = dir.appending(path: "Viewers.json")
        defer { try? FileManager.default.removeItem(at: dir) }
        _ = ViewersFileLock.quit(url, applying: [])
        #expect(!FileManager.default.fileExists(atPath: url.path))
        #expect(!FileManager.default.fileExists(atPath: dir.path))
        #expect(ViewersFileLock.save(PairedViewers(viewers: [a]), to: url) == .skipped, "still closed")
        #expect(!FileManager.default.fileExists(atPath: url.path))
    }

    @Test func quitWithNoEditsLeavesExistingFileUntouched() throws {
        let url = try file(with: [a, b])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        let past = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: past], ofItemAtPath: url.path)
        let before = try Data(contentsOf: url)
        let written = ViewersFileLock.quit(url, applying: [])
        #expect(written.saved)
        #expect(written.viewers.viewers.map(\.id) == [a.id, b.id])
        #expect(try Data(contentsOf: url) == before)
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        #expect(attrs[.modificationDate] as? Date == past)
        #expect(ViewersFileLock.save(PairedViewers(viewers: []), to: url) == .skipped)
    }

    @Test func savesBeforeQuitAreWritten() throws {
        let url = try file(with: [a, b])
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        #expect(ViewersFileLock.save(PairedViewers(viewers: [b]), to: url) == .saved)
        #expect(ViewersFileLock.edit(url, [.remove(b.id)])?.viewers.viewers.isEmpty == true)
        #expect(PairedViewers.load(from: url).viewers.isEmpty)
    }

    @Test func quittingOneFileLeavesOthersAlone() throws {
        let one = try file(with: [a])
        let two = try file(with: [a])
        defer {
            try? FileManager.default.removeItem(at: one.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: two.deletingLastPathComponent())
        }
        _ = ViewersFileLock.quit(one, applying: [])
        #expect(ViewersFileLock.save(PairedViewers(viewers: [b]), to: two) == .saved)
        #expect(ViewersFileLock.save(PairedViewers(viewers: [b]), to: one) == .skipped)
    }

    /// Concurrent edits from many threads all land: load→apply→save is one step.
    @Test func concurrentEditsAreSerialised() async throws {
        let many = (0..<40).map { PairedViewer(name: "V\($0)", tokenHash: ViewerToken.hash("v\($0)"), paired: Date()) }
        let url = try file(with: many)
        defer { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
        await withTaskGroup(of: Void.self) { group in
            for viewer in many { group.addTask { _ = ViewersFileLock.edit(url, [.remove(viewer.id)]) } }
        }
        #expect(PairedViewers.load(from: url).viewers.isEmpty)
    }
}
