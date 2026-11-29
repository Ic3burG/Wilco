import Foundation
import Testing
@testable import WilcoCore

/// Operator edits to the viewers file go through one writer, so at quit the
/// batches still waiting behind slow work can be taken back and written.
@Suite("Paired viewers writer")
struct PairedViewersWriterTests {
    let a = PairedViewer(name: "A", tokenHash: ViewerToken.hash("a"), paired: Date(timeIntervalSince1970: 1_800_000_000))
    let b = PairedViewer(name: "B", tokenHash: ViewerToken.hash("b"), paired: Date(timeIntervalSince1970: 1_800_000_000))
    let c = PairedViewer(name: "C", tokenHash: ViewerToken.hash("c"), paired: Date(timeIntervalSince1970: 1_800_000_000))

    private func fileWithViewers() throws -> URL {
        let file = FileManager.default.temporaryDirectory
            .appending(path: "viewers-writer-\(UUID().uuidString)").appending(path: "Viewers.json")
        try PairedViewers(viewers: [a, b, c]).save(to: file)
        return file
    }

    @Test func appliesABatchToTheFile() throws {
        let file = try fileWithViewers()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let writer = PairedViewersWriter(file: file)
        let ticket = writer.submit([.remove(a.id)])
        let result = try #require(writer.apply(ticket))
        #expect(result.saved)
        #expect(result.viewers.viewers.map(\.id) == [b.id, c.id])
        #expect(PairedViewers.load(from: file).viewers.map(\.id) == [b.id, c.id])
        #expect(writer.apply(ticket) == nil, "a batch is written once")
    }

    @Test func takeAllClaimsWaitingBatchesOldestFirst() throws {
        let file = try fileWithViewers()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let writer = PairedViewersWriter(file: file)
        let first = writer.submit([.remove(a.id)])
        let second = writer.submit([.remove(b.id), .removeAll])
        #expect(writer.takeAll() == [.remove(a.id), .remove(b.id), .removeAll])
        #expect(writer.apply(first) == nil, "taken back, so the queue skips it")
        #expect(writer.apply(second) == nil)
        #expect(writer.takeAll().isEmpty)
        #expect(PairedViewers.load(from: file).viewers.count == 3, "nothing written by the writer itself")
    }

    /// At quit, batches still waiting on a stuck queue are written with the
    /// last edits, and nothing the queue does later can write the file.
    @Test func quitWritesWaitingBatchesAndClosesTheFile() throws {
        let file = try fileWithViewers()
        defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
        let writer = PairedViewersWriter(file: file)
        let waiting = writer.submit([.remove(a.id)])
        let written = writer.quit(applying: [.remove(b.id)])
        #expect(written.saved)
        #expect(written.viewers.viewers.map(\.id) == [c.id])
        #expect(writer.apply(waiting) == nil)
        #expect(writer.apply(writer.submit([.removeAll])) == nil, "closed after quit")
        #expect(ViewersFileLock.save(PairedViewers(viewers: [a, b, c]), to: file) == .skipped)
        #expect(PairedViewers.load(from: file).viewers.map(\.id) == [c.id])
    }

    @Test func applyingEdits() {
        let list = PairedViewers(viewers: [a, b, c])
        #expect(PairedViewersWriter.applying([.remove(b.id)], to: list).viewers.map(\.id) == [a.id, c.id])
        #expect(PairedViewersWriter.applying([.remove(UUID())], to: list) == list)
        #expect(PairedViewersWriter.applying([.removeAll], to: list).viewers.isEmpty)
    }
}
