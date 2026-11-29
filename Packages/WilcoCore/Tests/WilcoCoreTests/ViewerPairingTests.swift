import Foundation
import Testing
@testable import WilcoCore

@Suite("Viewer pairing")
struct ViewerPairingTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func opened() -> ViewerPairing {
        var p = ViewerPairing()
        p.open(code: "K7RM2QX0", now: t0)
        return p
    }

    @Test func noCodeWithoutWindow() {
        var p = ViewerPairing()
        #expect(p.code == nil)
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0) == .noWindow)
    }

    @Test func wrongCodeNeverClosesWindow() {
        var p = opened()
        for i in 0..<100 {
            let r = p.submit(code: "AAAAAAAA", name: "x", address: "a", now: t0.addingTimeInterval(Double(i) * 0.2))
            #expect(r == .wrongCode)
        }
        #expect(p.code == "K7RM2QX0")
        let r = p.submit(code: "K7RM2QX0", name: "iPad", address: "a", now: t0.addingTimeInterval(20.5))
        guard case .pending = r else { Issue.record("expected pending, got \(r)"); return }
    }

    @Test func wrongCodesAreThrottledPerAddress() {
        var p = opened()
        for i in 0..<10 {
            #expect(p.submit(code: "AAAAAAAA", name: "x", address: "a", now: t0.addingTimeInterval(Double(i) * 0.05)) == .wrongCode)
        }
        #expect(p.submit(code: "AAAAAAAA", name: "x", address: "a", now: t0.addingTimeInterval(0.6)) == .throttled)
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0.addingTimeInterval(0.7)) == .throttled)
        // A second after the burst the window has slid past.
        let r = p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0.addingTimeInterval(1.6))
        guard case .pending = r else { Issue.record("expected pending, got \(r)"); return }
    }

    @Test func otherSendersAreNotThrottled() {
        var p = opened()
        for _ in 0..<11 { _ = p.submit(code: "AAAAAAAA", name: "x", address: "A", now: t0) }
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "A", now: t0) == .throttled)
        guard case .pending = p.submit(code: "K7RM2QX0", name: "b", address: "B", now: t0) else {
            Issue.record("B should not be throttled"); return
        }
    }

    @Test func trackedAddressesAreBounded() {
        var p = opened()
        for i in 0..<1_000 {
            _ = p.submit(code: "AAAAAAAA", name: "x", address: "addr\(i)", now: t0.addingTimeInterval(Double(i) * 0.0001))
        }
        #expect(p.trackedAddressCount <= ViewerPairing.trackedAddressLimit)
    }

    @Test func fullTableFailsClosed() {
        var p = opened()
        for i in 0..<256 {
            #expect(p.submit(code: "AAAAAAAA", name: "x", address: "addr\(i)", now: t0) == .wrongCode)
        }
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "newcomer", now: t0.addingTimeInterval(0.5)) == .throttled)
        #expect(p.trackedAddressCount == 256)
        // An address already tracked is not blocked by the full table.
        #expect(p.submit(code: "AAAAAAAA", name: "x", address: "addr0", now: t0.addingTimeInterval(0.5)) == .wrongCode)
        guard case .pending = p.submit(code: "K7RM2QX0", name: "x", address: "newcomer", now: t0.addingTimeInterval(1.6)) else {
            Issue.record("expected pending after a second"); return
        }
    }

    @Test func throttleKeysAreNormalised() {
        #expect(ViewerPairing.throttleKey("10.0.1.5:1111") == ViewerPairing.throttleKey("10.0.1.5:2222"))
        #expect(ViewerPairing.throttleKey("[fe80::1]:443") == ViewerPairing.throttleKey("fe80::1%en0"))
        #expect(ViewerPairing.throttleKey("FE80::1") == ViewerPairing.throttleKey("fe80::1"))
        #expect(ViewerPairing.throttleKey("fe80::1%en0") != ViewerPairing.throttleKey("fe80::2%en0"))
        #expect(ViewerPairing.throttleKey("fd00::1") != ViewerPairing.throttleKey("fd00::2"))
        #expect(ViewerPairing.throttleKey("::1") != ViewerPairing.throttleKey("::"))
        #expect(ViewerPairing.throttleKey("::ffff:10.0.1.5") == ViewerPairing.throttleKey("10.0.1.5"))
        #expect(ViewerPairing.throttleKey("::ffff:10.0.1.5") != ViewerPairing.throttleKey("::1"))
        #expect(ViewerPairing.throttleKey("::ffff:10.0.1.5") != ViewerPairing.throttleKey("::ffff:10.0.1.6"))
        #expect(ViewerPairing.throttleKey("not an ip").hasPrefix("raw:"))
        #expect(ViewerPairing.throttleKey(String(repeating: "\u{e9}", count: 100)).utf8.count <= 64)
        #expect(ViewerPairing.throttleKey("2001:DB8:1:2::a") == ViewerPairing.throttleKey("2001:db8:1:2::b"))
        #expect(ViewerPairing.throttleKey("2001:db8:1:2::a") != ViewerPairing.throttleKey("2001:db8:1:3::a"))
        #expect(ViewerPairing.throttleKey("10.0.1.5") != ViewerPairing.throttleKey("10.0.1.6"))
        #expect(ViewerPairing.throttleKey(String(repeating: "z", count: 500)).utf8.count <= 64)
        #expect(ViewerPairing.throttleKey("a\u{0}b") != ViewerPairing.throttleKey("a"))
    }

    @Test func sameSenderDifferentPortsShareABudget() {
        var p = opened()
        for i in 0..<10 { _ = p.submit(code: "AAAAAAAA", name: "x", address: "10.0.1.5:\(1000 + i)", now: t0) }
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "10.0.1.5:9999", now: t0) == .throttled)
    }

    @Test func sameIPv6PrefixSharesABudget() {
        var p = opened()
        for i in 0..<10 { _ = p.submit(code: "AAAAAAAA", name: "x", address: "2001:db8:1:2::\(i + 1)", now: t0) }
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "2001:db8:1:2::ff", now: t0) == .throttled)
    }

    @Test func wrongCodesAreCountedPerWindow() {
        var p = opened()
        for i in 0..<30 { _ = p.submit(code: "AAAAAAAA", name: "x", address: "10.0.0.\(i % 3)", now: t0.addingTimeInterval(Double(i) * 2)) }
        #expect(p.wrongThisWindow == 30)
        #expect(p.wrongAddressesThisWindow == 3)
        // Counting never blocks the right code from a quiet sender.
        guard case .pending = p.submit(code: "K7RM2QX0", name: "x", address: "10.0.0.9", now: t0.addingTimeInterval(61)) else {
            Issue.record("expected pending"); return
        }
        p.open(code: "B7RM2QX0", now: t0.addingTimeInterval(62))
        #expect(p.wrongThisWindow == 0 && p.wrongAddressesThisWindow == 0)
    }

    @Test func warningAddressSetStopsGrowing() {
        var p = opened()
        // 1,100 distinct senders, one wrong code each, 0.2 s apart (220 s, inside
        // the 300 s window), so no sender is throttled and the table never fills.
        for i in 0..<1_100 {
            #expect(p.submit(code: "AAAAAAAA", name: "x", address: "host\(i)", now: t0.addingTimeInterval(Double(i) * 0.2)) == .wrongCode)
        }
        #expect(p.wrongThisWindow == 1_100)
        #expect(p.wrongAddressesThisWindow == ViewerPairing.warningAddressLimit)
    }

    @Test func openAndCloseReportWaitingRequests() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "K7RM2QX0", name: "a", address: "a", now: t0) else {
            Issue.record("expected pending"); return
        }
        p.close()
        #expect(p.pending.isEmpty)
        #expect(p.expire(now: t0.addingTimeInterval(1)) == [a.id])
        #expect(p.expire(now: t0.addingTimeInterval(2)).isEmpty)

        p.open(code: "K7RM2QX0", now: t0)
        guard case .pending(let b) = p.submit(code: "K7RM2QX0", name: "b", address: "b", now: t0),
              case .pending(let c) = p.submit(code: "K7RM2QX0", name: "c", address: "c", now: t0) else {
            Issue.record("expected pending"); return
        }
        p.open(code: "CCCCCCCC", now: t0.addingTimeInterval(1))
        let d = p.decide(UUID(), allow: false, token: "t", now: t0.addingTimeInterval(1))
        #expect(Set(d.dropped) == [b.id, c.id])
    }

    @Test func submitEnforcesWindowWithoutExpire() {
        var p = opened()
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0.addingTimeInterval(301)) == .noWindow)
        #expect(p.code == nil)
    }

    @Test func decideEnforcesPendingLimitWithoutExpire() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0) else {
            Issue.record("expected pending"); return
        }
        let d = p.decide(a.id, allow: true, token: "t", now: t0.addingTimeInterval(121))
        #expect(d.viewer == nil)
        #expect(d.dropped == [a.id])
    }

    @Test func allowReportsTheOtherPendingIDs() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "K7RM2QX0", name: "a", address: "a", now: t0),
              case .pending(let b) = p.submit(code: "K7RM2QX0", name: "b", address: "b", now: t0),
              case .pending(let c) = p.submit(code: "K7RM2QX0", name: "c", address: "c", now: t0) else {
            Issue.record("expected pending"); return
        }
        let d = p.decide(b.id, allow: true, token: "t", now: t0)
        #expect(d.viewer != nil)
        #expect(Set(d.dropped) == [a.id, c.id])
    }

    @Test func stackedCombiningMarksAreCapped() {
        let name = "a" + String(repeating: "\u{301}", count: 5_000)
        #expect(ViewerPairing.cleanName(name).unicodeScalars.count <= 64)
        var file = PairedViewers(viewers: [PairedViewer(name: name, tokenHash: String(repeating: "a", count: 64), paired: Date(timeIntervalSince1970: 1_700_000_000))])
        file.repair()
        #expect(file.viewers.first.map { $0.name.unicodeScalars.count <= 64 } == true)
    }

    @Test func atMostThreePending() {
        var p = opened()
        for _ in 0..<3 {
            guard case .pending = p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0) else {
                Issue.record("expected pending"); return
            }
        }
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0) == .tooManyPending)
    }

    @Test func allowMakesViewerAndClosesWindow() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "K7RM2QX0", name: "iPad", address: "a", now: t0),
              case .pending = p.submit(code: "K7RM2QX0", name: "Other", address: "b", now: t0) else {
            Issue.record("expected pending"); return
        }
        let token = ViewerToken.make()
        guard let viewer = p.decide(a.id, allow: true, token: token, now: t0.addingTimeInterval(5)).viewer else {
            Issue.record("expected a viewer"); return
        }
        #expect(viewer.tokenHash == ViewerToken.hash(token))
        #expect(viewer.name == "iPad")
        #expect(p.code == nil)
        #expect(p.pending.isEmpty)
    }

    @Test func denyKeepsWindowOpen() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0) else {
            Issue.record("expected pending"); return
        }
        #expect(p.decide(a.id, allow: false, token: "t", now: t0) == ViewerPairing.Decision(viewer: nil, dropped: []))
        #expect(p.code == "K7RM2QX0")
        #expect(p.pending.isEmpty)
    }

    @Test func pendingExpiresAfter120Seconds() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0) else {
            Issue.record("expected pending"); return
        }
        #expect(p.expire(now: t0.addingTimeInterval(119)).isEmpty)
        #expect(p.expire(now: t0.addingTimeInterval(121)) == [a.id])
        #expect(p.pending.isEmpty)
        #expect(p.code == "K7RM2QX0")
    }

    @Test func windowClosesAfter300Seconds() {
        var p = opened()
        _ = p.expire(now: t0.addingTimeInterval(299))
        #expect(p.code != nil)
        _ = p.expire(now: t0.addingTimeInterval(301))
        #expect(p.code == nil)
    }

    @Test func codesAreEightCrockfordSymbols() {
        var seen = Set<String>()
        for _ in 0..<1_000 {
            let c = ViewerPairing.newCode()
            #expect(c.utf8.count == 8 && c.utf8.allSatisfy { ViewerPairing.codeAlphabet.contains($0) })
            seen.insert(c)
        }
        #expect(seen.count > 990)
    }

    @Test func symbolsAreRoughlyUniform() {
        var counts = [UInt8: Int]()
        for _ in 0..<12_500 {
            for b in ViewerPairing.newCode().utf8 { counts[b, default: 0] += 1 }
        }
        #expect(counts.count == 32)
        for (symbol, n) in counts { #expect((2_700...3_550).contains(n), "symbol \(symbol) appeared \(n) times") }
    }

    @Test func displayCodeHasHyphen() {
        #expect(ViewerPairing.displayCode("K7RM2QXD") == "K7RM-2QXD")
    }

    @Test func normalisesTypedCode() {
        #expect(ViewerPairing.normalisedCode("k7rm-2qxd") == "K7RM2QXD")
        #expect(ViewerPairing.normalisedCode(" K7RM 2QXD ") == "K7RM2QXD")
        #expect(ViewerPairing.normalisedCode("K7RM\u{2013}2QXD") == nil)
        #expect(ViewerPairing.normalisedCode("K7RM2QXO") == "K7RM2QX0")
        #expect(ViewerPairing.normalisedCode("IiLl0O1o") == "11110010")
    }

    @Test func normalisedRejects() {
        #expect(ViewerPairing.normalisedCode("K7RM2QX") == nil)
        #expect(ViewerPairing.normalisedCode("K7RM2QXDD") == nil)
        #expect(ViewerPairing.normalisedCode("K7RM2QXU") == nil)
        #expect(ViewerPairing.normalisedCode("K7RM\u{0}2QXD") == nil)
        #expect(ViewerPairing.normalisedCode("") == nil)
        #expect(ViewerPairing.normalisedCode(String(repeating: "A", count: 100_000)) == nil)
    }

    @Test func typedVariantPairs() {
        var p = ViewerPairing()
        p.open(code: "K7RM2QX0", now: t0)
        guard case .pending = p.submit(code: "k7rm-2qxo", name: "x", address: "a", now: t0) else {
            Issue.record("expected pending"); return
        }
    }

    @Test func malformedCodeCountsAsWrongAndThrottles() {
        var p = ViewerPairing()
        p.open(code: "K7RM2QX0", now: t0)
        for _ in 0..<10 { #expect(p.submit(code: "nope", name: "x", address: "a", now: t0) == .wrongCode) }
        #expect(p.submit(code: "K7RM2QX0", name: "x", address: "a", now: t0) == .throttled)
    }

    @Test func tokensAreUniqueAndHashed() {
        let a = ViewerToken.make(), b = ViewerToken.make()
        #expect(a != b)
        #expect(a.count == 43)
        #expect(!a.contains("=") && !a.contains("+") && !a.contains("/"))
        #expect(ViewerToken.isHexHash(ViewerToken.hash(a)))
    }

    @Test func hexCheckIsByBytes() {
        #expect(!ViewerToken.isHexHash("zz"))
        #expect(!ViewerToken.isHexHash(String(repeating: "A", count: 64)))
        #expect(!ViewerToken.isHexHash(String(repeating: "a", count: 63) + "\u{e9}"))
        #expect(ViewerToken.isHexHash(String(repeating: "0f", count: 32)))
    }

    @Test func viewerLookupByToken() {
        let token = ViewerToken.make()
        let viewer = PairedViewer(name: "iPad", tokenHash: ViewerToken.hash(token), paired: t0)
        let other = PairedViewer(name: "Other", tokenHash: ViewerToken.hash("x"), paired: t0)
        let all = PairedViewers(viewers: [other, viewer])
        #expect(all.viewer(forToken: token)?.id == viewer.id)
        #expect(all.viewer(forToken: "nope") == nil)
        #expect(all.viewer(forToken: "") == nil)
    }

    @Test func namesAreCleaned() {
        let p = opened()
        func name(_ raw: String) -> String {
            var q = p
            guard case .pending(let r) = q.submit(code: "K7RM2QX0", name: raw, address: "a", now: t0) else { return "?" }
            return r.name
        }
        #expect(name("  iPad\u{0}\n") == "iPad")
        #expect(name(String(repeating: "a", count: 100)).count == 64)
        #expect(name("") == "Browser")
        #expect(name("\u{0}\n") == "Browser")
    }

    @Test func formatCharactersAreDropped() {
        // Right-to-left override and friends could make a name read as something else.
        #expect(ViewerPairing.cleanName("iPad\u{202E}gnp.exe") == "iPadgnp.exe")
        #expect(ViewerPairing.cleanName("\u{2066}Phone\u{2069}\u{200B}\u{FEFF}") == "Phone")
        #expect(ViewerPairing.cleanName("\u{202A}\u{202B}\u{202C}\u{202D}") == "Browser")
    }

    @Test func withdrawRemovesOnlyThatRequestAndKeepsTheWindow() {
        var p = opened()
        guard case .pending(let one) = p.submit(code: "K7RM2QX0", name: "One", address: "a", now: t0),
              case .pending(let two) = p.submit(code: "K7RM2QX0", name: "Two", address: "b", now: t0)
        else { Issue.record("expected pending"); return }
        p.withdraw(one.id)
        #expect(p.pending.map(\.id) == [two.id])
        #expect(p.code == "K7RM2QX0", "the window stays open")
        #expect(p.expire(now: t0).isEmpty, "a withdrawn request isn't reported as dropped")
        #expect(p.decide(one.id, allow: true, token: "t", now: t0).viewer == nil, "nobody to pair")
        #expect(p.code == "K7RM2QX0")
        p.withdraw(UUID())
        #expect(p.pending.map(\.id) == [two.id])
    }

    @Test func savesAndLoadsRoundTrip() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "viewers-\(UUID().uuidString)", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: dir) }
        let url = dir.appending(path: "Viewers.json")
        let saved = PairedViewers(viewers: [PairedViewer(
            name: "iPad", tokenHash: ViewerToken.hash("t"),
            paired: Date(timeIntervalSince1970: 1_700_000_000),
            lastSeen: Date(timeIntervalSince1970: 1_700_000_100))])
        try saved.save(to: url)
        #expect(PairedViewers.load(from: url) == saved)
        let mode = try FileManager.default.attributesOfItem(atPath: url.path)[.posixPermissions] as? Int
        #expect(mode == 0o600)
        #expect(PairedViewers.load(from: dir.appending(path: "missing.json")).viewers.isEmpty)
    }
}
