import Foundation
import Testing
@testable import WilcoCore

@Suite("Viewer pairing")
struct ViewerPairingTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)

    private func opened() -> ViewerPairing {
        var p = ViewerPairing()
        p.open(code: "123456", now: t0)
        return p
    }

    @Test func noCodeWithoutWindow() {
        var p = ViewerPairing()
        #expect(p.code == nil)
        #expect(p.submit(code: "123456", name: "x", address: "a", now: t0) == .noWindow)
    }

    @Test func wrongCodeNeverClosesWindow() {
        var p = opened()
        for i in 0..<100 {
            let r = p.submit(code: "000000", name: "x", address: "a", now: t0.addingTimeInterval(Double(i) * 0.2))
            #expect(r == .wrongCode)
        }
        #expect(p.code == "123456")
        let r = p.submit(code: "123456", name: "iPad", address: "a", now: t0.addingTimeInterval(20.5))
        guard case .pending = r else { Issue.record("expected pending, got \(r)"); return }
    }

    @Test func wrongCodesAreThrottled() {
        var p = opened()
        for i in 0..<10 {
            #expect(p.submit(code: "000000", name: "x", address: "a", now: t0.addingTimeInterval(Double(i) * 0.05)) == .wrongCode)
        }
        #expect(p.submit(code: "000000", name: "x", address: "a", now: t0.addingTimeInterval(0.6)) == .throttled)
        #expect(p.submit(code: "123456", name: "x", address: "a", now: t0.addingTimeInterval(0.7)) == .throttled)
        // A second later the window has slid past.
        let r = p.submit(code: "123456", name: "x", address: "a", now: t0.addingTimeInterval(1.6))
        guard case .pending = r else { Issue.record("expected pending, got \(r)"); return }
    }

    @Test func atMostThreePending() {
        var p = opened()
        for _ in 0..<3 {
            guard case .pending = p.submit(code: "123456", name: "x", address: "a", now: t0) else {
                Issue.record("expected pending"); return
            }
        }
        #expect(p.submit(code: "123456", name: "x", address: "a", now: t0) == .tooManyPending)
    }

    @Test func allowMakesViewerAndClosesWindow() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "123456", name: "iPad", address: "a", now: t0),
              case .pending = p.submit(code: "123456", name: "Other", address: "b", now: t0) else {
            Issue.record("expected pending"); return
        }
        let token = ViewerToken.make()
        guard let viewer = p.decide(a.id, allow: true, token: token, now: t0.addingTimeInterval(5)) else {
            Issue.record("expected a viewer"); return
        }
        #expect(viewer.tokenHash == ViewerToken.hash(token))
        #expect(viewer.name == "iPad")
        #expect(p.code == nil)
        #expect(p.pending.isEmpty)
    }

    @Test func denyKeepsWindowOpen() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "123456", name: "x", address: "a", now: t0) else {
            Issue.record("expected pending"); return
        }
        #expect(p.decide(a.id, allow: false, token: "t", now: t0) == nil)
        #expect(p.code == "123456")
        #expect(p.pending.isEmpty)
    }

    @Test func pendingExpiresAfter120Seconds() {
        var p = opened()
        guard case .pending(let a) = p.submit(code: "123456", name: "x", address: "a", now: t0) else {
            Issue.record("expected pending"); return
        }
        #expect(p.expire(now: t0.addingTimeInterval(119)).isEmpty)
        #expect(p.expire(now: t0.addingTimeInterval(121)) == [a.id])
        #expect(p.pending.isEmpty)
        #expect(p.code == "123456")
    }

    @Test func windowClosesAfter300Seconds() {
        var p = opened()
        _ = p.expire(now: t0.addingTimeInterval(299))
        #expect(p.code != nil)
        _ = p.expire(now: t0.addingTimeInterval(301))
        #expect(p.code == nil)
    }

    @Test func codesAreSixDigits() {
        var seen = Set<String>()
        for _ in 0..<1_000 {
            let c = ViewerPairing.newCode()
            #expect(c.utf8.count == 6 && c.utf8.allSatisfy { $0 >= 0x30 && $0 <= 0x39 })
            seen.insert(c)
        }
        #expect(seen.count > 900)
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
            guard case .pending(let r) = q.submit(code: "123456", name: raw, address: "a", now: t0) else { return "?" }
            return r.name
        }
        #expect(name("  iPad\u{0}\n") == "iPad")
        #expect(name(String(repeating: "a", count: 100)).count == 64)
        #expect(name("") == "Browser")
        #expect(name("\u{0}\n") == "Browser")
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
