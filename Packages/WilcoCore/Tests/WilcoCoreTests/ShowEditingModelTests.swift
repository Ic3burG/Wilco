import Foundation
import Testing
@testable import WilcoCore

/// Stateful random testing: hundreds of random edit sequences (add, delete,
/// rename, reorder, group, drag, save and reopen), with the show's
/// invariants checked after every step. Hand-written tests cover the edits
/// one at a time; bugs that need five edits in a particular order show up
/// here. Seeded, and a failure prints the steps, so it can be replayed.
@Suite("Show editing sequences")
struct ShowEditingModelTests {
    private struct Xorshift: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state ^= state << 13; state ^= state >> 7; state ^= state << 17
            return state
        }
    }

    /// Indexes a drop can arrive with, real and absurd.
    private static let dropIndexes = [Int.min, -1, 0, 1, 2, 5, Int.max]

    private func randomItems(in show: ShowDocument, using rng: inout Xorshift) -> [SidebarItem] {
        var pool = show.channels.map { SidebarItem.channel($0.id) } + show.groups.map { .group($0.id) }
        pool.append(.channel(UUID()))  // a stale row
        pool.append(.combined)
        let count = Int.random(in: 1...3, using: &rng)
        // Repeats allowed: a drag can name a row twice.
        return (0..<count).map { _ in pool.randomElement(using: &rng)! }
    }

    private func randomParent(in show: ShowDocument, using rng: inout Xorshift) -> ChannelGroup.ID? {
        switch Int.random(in: 0..<4, using: &rng) {
        case 0: nil
        case 1: UUID()  // a folder that no longer exists
        default: show.groups.randomElement(using: &rng)?.id
        }
    }

    /// One random edit; returns a description for the replay log.
    private func step(_ show: inout ShowDocument, using rng: inout Xorshift) throws -> String {
        switch Int.random(in: 0..<10, using: &rng) {
        case 0:
            let channel = show.addChannel()
            return "addChannel \(channel.id.uuidString.prefix(4))"
        case 1:
            guard let id = show.channels.randomElement(using: &rng)?.id else { return "deleteChannel (none)" }
            show.deleteChannel(id: id)
            return "deleteChannel \(id.uuidString.prefix(4))"
        case 2:
            guard let id = show.channels.randomElement(using: &rng)?.id else { return "rename (none)" }
            show.renameChannel(id: id, to: Bool.random(using: &rng) ? "   " : "Renamed")
            return "renameChannel"
        case 3:
            let group = show.addGroup()
            return "addGroup \(group.id.uuidString.prefix(4))"
        case 4:
            let id = show.groups.randomElement(using: &rng)?.id ?? UUID()
            show.deleteGroup(id: id)
            return "deleteGroup \(id.uuidString.prefix(4))"
        case 5:
            let id = show.groups.randomElement(using: &rng)?.id ?? UUID()
            show.renameGroup(id: id, to: "Folder")
            return "renameGroup"
        case 6, 7:
            let items = randomItems(in: show, using: &rng)
            let parent = randomParent(in: show, using: &rng)
            let index = Self.dropIndexes.randomElement(using: &rng)!
            show.moveSidebarItems(items, toParent: parent, at: index)
            return "move \(items.count) items → \(parent.map { String($0.uuidString.prefix(4)) } ?? "top") at \(index)"
        case 8:
            guard let id = show.channels.randomElement(using: &rng)?.id else { return "assign (none)" }
            let parent = randomParent(in: show, using: &rng)
            show.assignChannel(id, toGroup: parent)
            return "assignChannel → \(parent.map { String($0.uuidString.prefix(4)) } ?? "top")"
        default:
            // Save and reopen.
            let data = try WilcoJSON.encoder().encode(show)
            show = try WilcoJSON.decoder().decode(ShowDocument.self, from: data)
            return "save and reopen"
        }
    }

    /// What must hold after any sequence of edits.
    private func violations(in show: ShowDocument) throws -> [String] {
        var problems: [String] = []
        let channelIDs = show.channels.map(\.id), groupIDs = show.groups.map(\.id)
        if Set(channelIDs).count != channelIDs.count { problems.append("duplicate channel IDs") }
        if Set(groupIDs).count != groupIDs.count { problems.append("duplicate group IDs") }

        let shown = show.channelsInDisplayOrder.map(\.id)
        if shown.sorted(by: { $0.uuidString < $1.uuidString }) != channelIDs.sorted(by: { $0.uuidString < $1.uuidString }) {
            problems.append("display order doesn't show every channel exactly once")
        }
        // The documented invariant: `channels` is already in display order.
        if shown != channelIDs {
            let short = { (ids: [UUID]) in ids.map { String($0.uuidString.prefix(4)) }.joined(separator: ",") }
            problems.append("channels array is not in display order (stored \(short(channelIDs)), shown \(short(shown)))")
        }

        let top = show.sidebarChildren(of: nil)
        if Set(top).count != top.count { problems.append("sidebar top level repeats a row") }
        if Set(top.compactMap { if case .group(let id) = $0 { id } else { nil } }) != Set(groupIDs) {
            problems.append("sidebar doesn't list every folder once")
        }
        for channel in show.channels {
            if let group = channel.groupID, show.group(id: group) == nil {
                problems.append("channel names a missing folder")
            }
        }

        // Save and reopen gives the same show.
        let reopened = try WilcoJSON.decoder().decode(ShowDocument.self, from: WilcoJSON.encoder().encode(show))
        if reopened.channels != show.channels { problems.append("channels change on save and reopen") }
        if reopened.groups != show.groups { problems.append("folders change on save and reopen") }
        if reopened.sidebarChildren(of: nil) != top { problems.append("sidebar changes on save and reopen") }
        return problems
    }

    @Test(arguments: 0..<6)
    func randomEditSequencesKeepTheShowConsistent(_ batch: Int) throws {
        for run in 0..<50 {
            let seed = UInt64(0xC0FFEE) &+ UInt64(batch * 1_000 + run)
            var rng = Xorshift(state: seed)
            var show = ShowDocument()
            var log: [String] = []
            for _ in 0..<40 {
                log.append(try step(&show, using: &rng))
                let problems = try violations(in: show)
                if !problems.isEmpty {
                    let steps = log.joined(separator: "\n  ")
                    Issue.record("seed \(seed): \(problems.joined(separator: "; ")) after:\n  \(steps)")
                    return
                }
            }
        }
    }
}
