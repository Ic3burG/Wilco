import CryptoKit
import Foundation
import Network
import Security
import Synchronization
import Testing
@testable import WilcoControl
import WilcoCore

/// Runs the real HTTPS server on loopback with a throwaway identity from
/// `Fixtures/viewer-test-identity.p12`, imported memory-only so nothing
/// touches the keychain. Not gated: these run on CI. Every wait is bounded
/// at 30 s because CI runners can be very slow.
@Suite("Viewer server", .serialized)
struct ViewerServerTests {
    static let wait: Duration = .seconds(30)

    // MARK: Fixtures

    struct TestIdentity {
        var identity: ViewerIdentity
        /// SHA-256 of the certificate's DER bytes.
        var fingerprint: Data
    }

    static func loadIdentity() throws -> TestIdentity {
        let url = try #require(Bundle.module.url(
            forResource: "viewer-test-identity", withExtension: "p12", subdirectory: "Fixtures"))
        let data = try Data(contentsOf: url)
        var items: CFArray?
        let options: [String: Any] = [
            kSecImportExportPassphrase as String: "wilco-test",
            kSecImportToMemoryOnly as String: true,
        ]
        #expect(SecPKCS12Import(data as CFData, options as CFDictionary, &items) == errSecSuccess)
        let first = try #require((items as? [[String: Any]])?.first)
        let value = try #require(first[kSecImportItemIdentity as String])
        let ref = value as CFTypeRef
        try #require(CFGetTypeID(ref) == SecIdentityGetTypeID())
        let identity = ref as! SecIdentity
        var certificate: SecCertificate?
        #expect(SecIdentityCopyCertificate(identity, &certificate) == errSecSuccess)
        let der = SecCertificateCopyData(try #require(certificate)) as Data
        let fingerprint = Data(SHA256.hash(data: der))
        return TestIdentity(
            identity: ViewerIdentity(identity: identity, fingerprint: fingerprint.map { String(format: "%02X", $0) }.joined(separator: ":"), dnsName: "localhost"),
            fingerprint: fingerprint)
    }

    static let loopback = LocalInterface(
        id: "lo0", displayName: "Loopback", subnet: IPv4Subnet(address: "127.0.0.1", netmask: "255.0.0.0")!)

    static func line(_ text: String, id: UUID = UUID()) -> ViewerLine {
        let json = #"{"id":"\#(id.uuidString)","channel":"Stage","tint":"blue","text":"\#(text)","time":"2026-11-29T10:00:00Z"}"#
        // Decoding is the only public way to make a line without a segment.
        return try! WilcoJSON.decoder().decode(ViewerLine.self, from: Data(json.utf8))
    }

    /// Two viewers already paired, with known tokens.
    static let tokenA = "token-a-0123456789abcdefghijklmnopqrstuvwxyz"
    static let tokenB = "token-b-0123456789abcdefghijklmnopqrstuvwxyz"

    // MARK: Harness

    final class EventLog: Sendable {
        let list = Mutex<[ViewerServerEvent]>([])
    }

    final class Harness: Sendable {
        let server: ViewerServer
        let identity: TestIdentity
        let folder: URL
        let viewersFile: URL
        let viewerA: PairedViewer
        let viewerB: PairedViewer
        private let log = EventLog()

        init(
            port: UInt16 = 0, interface: LocalInterface = ViewerServerTests.loopback,
            timings: ViewerServer.Timings = ViewerServer.Timings(requestDeadline: 10, keepalive: 15)
        ) throws {
            identity = try ViewerServerTests.loadIdentity()
            folder = FileManager.default.temporaryDirectory.appending(path: "wilco-viewer-\(UUID().uuidString)")
            viewersFile = folder.appending(path: "Viewers.json")
            viewerA = PairedViewer(name: "Phone A", tokenHash: ViewerToken.hash(ViewerServerTests.tokenA), paired: Date())
            viewerB = PairedViewer(name: "Phone B", tokenHash: ViewerToken.hash(ViewerServerTests.tokenB), paired: Date())
            try PairedViewers(viewers: [viewerA, viewerB]).save(to: viewersFile)
            let log = self.log
            server = ViewerServer(
                configuration: ViewerServerConfiguration(port: port, interface: interface, localHostName: "wilco-test"),
                identity: identity.identity, viewersFile: viewersFile, timings: timings,
                events: { event in log.list.withLock { $0.append(event) } })
        }

        func allEvents() -> [ViewerServerEvent] { log.list.withLock { $0 } }

        /// Waits for the first event (old or new) that `match` accepts.
        func event<T: Sendable>(_ match: @Sendable (ViewerServerEvent) -> T?) async throws -> T {
            let deadline = ContinuousClock.now + ViewerServerTests.wait
            while ContinuousClock.now < deadline {
                if let found = allEvents().lazy.compactMap(match).first { return found }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("Timed out waiting for an event; saw \(allEvents())")
            throw CancellationError()
        }

        /// Starts the server and returns the port it is on.
        func start() async throws -> UInt16 {
            server.start()
            return try await event { if case .started(let port) = $0 { port } else { nil } }
        }

        func stop() {
            server.stop()
            try? FileManager.default.removeItem(at: folder)
        }

        /// The last `.viewers` list seen.
        func latestViewers() -> [ViewerStatus]? {
            allEvents().reversed().lazy.compactMap { if case .viewers(let list) = $0 { list } else { nil } }.first
        }

        func waitForViewers(_ match: @Sendable ([ViewerStatus]) -> Bool) async throws {
            let deadline = ContinuousClock.now + ViewerServerTests.wait
            while ContinuousClock.now < deadline {
                if let list = latestViewers(), match(list) { return }
                try await Task.sleep(for: .milliseconds(10))
            }
            Issue.record("Timed out waiting for viewers; last was \(String(describing: latestViewers()))")
            throw CancellationError()
        }
    }

    /// A TLS client that trusts only the fixture's certificate.
    final class Client: Sendable {
        let connection: NWConnection
        private let queue = DispatchQueue(label: "test.viewer.client")
        private let state = Mutex<(data: Data, ready: Bool, closed: Bool)>((Data(), false, false))
        let reading: Bool

        init(port: UInt16, fingerprint: Data, reading: Bool = true) {
            self.reading = reading
            let tls = NWProtocolTLS.Options()
            let queue = self.queue
            sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
                let ref = sec_trust_copy_ref(trust).takeRetainedValue()
                let chain = SecTrustCopyCertificateChain(ref) as? [SecCertificate] ?? []
                let leaf = chain.first.map { Data(SHA256.hash(data: SecCertificateCopyData($0) as Data)) }
                complete(leaf == fingerprint)
            }, queue)
            connection = NWConnection(
                host: "127.0.0.1", port: NWEndpoint.Port(rawValue: port)!,
                using: NWParameters(tls: tls, tcp: NWProtocolTCP.Options()))
        }

        var text: String { String(decoding: state.withLock { $0.data }, as: UTF8.self) }
        var isClosed: Bool { state.withLock { $0.closed } }
        var isReady: Bool { state.withLock { $0.ready } }

        /// Connects. False when the connection failed or was closed first.
        @discardableResult
        func start() async throws -> Bool {
            connection.stateUpdateHandler = { [self] update in
                switch update {
                case .ready:
                    state.withLock { $0.ready = true }
                    if reading { receive() }
                case .failed, .cancelled: state.withLock { $0.closed = true }
                case .waiting: connection.cancel()
                default: break
                }
            }
            connection.start(queue: queue)
            let deadline = ContinuousClock.now + ViewerServerTests.wait
            while ContinuousClock.now < deadline {
                let (ready, closed) = state.withLock { ($0.ready, $0.closed) }
                if ready { return true }
                if closed { return false }
                try await Task.sleep(for: .milliseconds(5))
            }
            return false
        }

        private func receive() {
            connection.receive(minimumIncompleteLength: 1, maximumLength: 65_536) { [self] data, _, complete, error in
                if let data { state.withLock { $0.data.append(data) } }
                if complete || error != nil {
                    state.withLock { $0.closed = true }
                    connection.cancel()
                } else {
                    receive()
                }
            }
        }

        func send(_ text: String) { send(Data(text.utf8)) }

        func send(_ data: Data) {
            connection.send(content: data, completion: .contentProcessed { _ in })
        }

        func waitFor(_ predicate: (String) -> Bool) async throws -> Bool {
            let deadline = ContinuousClock.now + ViewerServerTests.wait
            while ContinuousClock.now < deadline {
                if predicate(text) { return true }
                try await Task.sleep(for: .milliseconds(5))
            }
            return predicate(text)
        }

        func waitFor(_ needle: String) async throws -> Bool { try await waitFor { $0.contains(needle) } }

        func waitClosed(within limit: Duration = ViewerServerTests.wait) async throws -> Bool {
            let deadline = ContinuousClock.now + limit
            while ContinuousClock.now < deadline {
                if isClosed { return true }
                try await Task.sleep(for: .milliseconds(5))
            }
            return isClosed
        }

        func cancel() { connection.cancel() }
    }

    // MARK: Requests

    static func get(_ path: String, port: UInt16, host: String? = nil, headers: [String] = []) -> String {
        var text = "GET \(path) HTTP/1.1\r\nHost: \(host ?? "127.0.0.1:\(port)")\r\n"
        for header in headers { text += header + "\r\n" }
        return text + "\r\n"
    }

    static func post(_ path: String, port: UInt16, body: String, headers: [String] = []) -> String {
        var text = "POST \(path) HTTP/1.1\r\nHost: 127.0.0.1:\(port)\r\nOrigin: https://127.0.0.1:\(port)\r\n"
        text += "Content-Type: application/json\r\nContent-Length: \(Data(body.utf8).count)\r\n"
        for header in headers { text += header + "\r\n" }
        return text + "\r\n" + body
    }

    static func status(_ response: String) -> Int? {
        let parts = response.split(separator: " ", maxSplits: 2)
        guard parts.count >= 2, parts[0] == "HTTP/1.1" else { return nil }
        return Int(parts[1])
    }

    /// One request on a fresh connection, read until the server closes it.
    func exchange(_ request: String, harness: Harness, port: UInt16) async throws -> String {
        let client = Client(port: port, fingerprint: harness.identity.fingerprint)
        #expect(try await client.start())
        client.send(request)
        #expect(try await client.waitClosed(), "the server closes after one answer")
        return client.text
    }

    func openStream(token: String, harness: Harness, port: UInt16, reading: Bool = true, headers: [String] = []) async throws -> Client {
        let client = Client(port: port, fingerprint: harness.identity.fingerprint, reading: reading)
        #expect(try await client.start())
        client.send(Self.get("/stream", port: port, headers: ["Cookie: wilco_viewer=\(token)"] + headers))
        if reading { #expect(try await client.waitFor("retry: 3000")) }
        return client
    }

    func pairingCode(_ harness: Harness) async throws -> String {
        try await harness.event { if case .pairingChanged(let code?, _, _, _) = $0 { code } else { nil } }
    }

    // MARK: Tests

    @Test func meReportsPairing() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()

        let without = try await exchange(Self.get("/me", port: port), harness: harness, port: port)
        #expect(Self.status(without) == 401)
        let with = try await exchange(Self.get("/me", port: port, headers: ["Cookie: wilco_viewer=\(Self.tokenA)"]), harness: harness, port: port)
        #expect(Self.status(with) == 204)
        #expect(with.contains("Cache-Control: no-store"))
        #expect(with.contains("Connection: close"))
        #expect(!with.contains("Access-Control"))
    }

    @Test func servesThePage() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let page = try await exchange(Self.get("/", port: port), harness: harness, port: port)
        #expect(Self.status(page) == 200)
        #expect(page.contains("Content-Security-Policy: default-src 'none'"))
    }

    @Test func pairsAfterAllowAndStreamsLines() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        harness.server.openPairing()
        let code = try await pairingCode(harness)

        let client = Client(port: port, fingerprint: harness.identity.fingerprint)
        #expect(try await client.start())
        client.send(Self.post("/pair", port: port, body: #"{"code":"\#(ViewerPairing.displayCode(code).lowercased())","name":"Test phone"}"#))
        let request = try await harness.event { if case .pairingRequest(let p) = $0 { p } else { nil } }
        #expect(request.name == "Test phone")
        #expect(request.address == "127.0.0.1")
        try await Task.sleep(for: .milliseconds(100))
        #expect(!client.isClosed, "the request is held until the operator decides")

        harness.server.decide(request.id, allow: true)
        #expect(try await client.waitClosed())
        #expect(Self.status(client.text) == 204)
        let cookieLine = try #require(client.text.components(separatedBy: "\r\n").first { $0.hasPrefix("Set-Cookie: ") })
        #expect(cookieLine.hasSuffix("; Secure; HttpOnly; SameSite=Strict; Path=/; Max-Age=31536000"))
        let token = String(cookieLine.dropFirst("Set-Cookie: wilco_viewer=".count).prefix { $0 != ";" })
        #expect(token.count == 43)

        // The file now holds the new viewer, by hash only.
        let saved = PairedViewers.load(from: harness.viewersFile)
        #expect(saved.viewer(forToken: token)?.name == "Test phone")
        #expect(try !String(contentsOf: harness.viewersFile, encoding: .utf8).contains(token))

        let stream = try await openStream(token: token, harness: harness, port: port)
        let first = Self.line("first line"), second = Self.line("second line")
        harness.server.publish(first)
        harness.server.publish(second)
        #expect(try await stream.waitFor("second line"))
        let text = stream.text
        let a = try #require(text.range(of: "id: \(first.id.uuidString)"))
        let b = try #require(text.range(of: "id: \(second.id.uuidString)"))
        #expect(a.lowerBound < b.lowerBound)
        #expect(!stream.isClosed)
        stream.cancel()
    }

    @Test func wrongCodeIs403AndWindowStaysOpen() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        harness.server.openPairing()
        let code = try await pairingCode(harness)
        let wrong = code == "00000000" ? "11111111" : "00000000"

        let answer = try await exchange(Self.post("/pair", port: port, body: #"{"code":"\#(wrong)","name":"x"}"#), harness: harness, port: port)
        #expect(Self.status(answer) == 403)
        let counted = try await harness.event { event -> Int? in
            if case .pairingChanged(_, _, let wrongCodes, let addresses) = event, wrongCodes >= 1 { addresses } else { nil }
        }
        #expect(counted == 1)

        let client = Client(port: port, fingerprint: harness.identity.fingerprint)
        #expect(try await client.start())
        client.send(Self.post("/pair", port: port, body: #"{"code":"\#(code)","name":"Second try"}"#))
        let request = try await harness.event { if case .pairingRequest(let p) = $0 { p } else { nil } }
        #expect(request.name == "Second try")
        client.cancel()
    }

    @Test func denyIs403() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        harness.server.openPairing()
        let code = try await pairingCode(harness)
        let client = Client(port: port, fingerprint: harness.identity.fingerprint)
        #expect(try await client.start())
        client.send(Self.post("/pair", port: port, body: #"{"code":"\#(code)","name":"Nope"}"#))
        let request = try await harness.event { if case .pairingRequest(let p) = $0 { p } else { nil } }
        harness.server.decide(request.id, allow: false)
        #expect(try await client.waitClosed())
        #expect(Self.status(client.text) == 403)
        #expect(!client.text.contains("Set-Cookie"))
        #expect(PairedViewers.load(from: harness.viewersFile).viewers.count == 2)
    }

    @Test func pairingWithoutWindowAndBadBody() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let closed = try await exchange(Self.post("/pair", port: port, body: #"{"code":"00000000","name":"x"}"#), harness: harness, port: port)
        #expect(Self.status(closed) == 403)
        harness.server.openPairing()
        _ = try await pairingCode(harness)
        let junk = try await exchange(Self.post("/pair", port: port, body: "not json"), harness: harness, port: port)
        #expect(Self.status(junk) == 400)
    }

    @Test func streamWithoutTokenIs401() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let none = try await exchange(Self.get("/stream", port: port), harness: harness, port: port)
        #expect(Self.status(none) == 401)
        let wrong = try await exchange(Self.get("/stream", port: port, headers: ["Cookie: wilco_viewer=nope"]), harness: harness, port: port)
        #expect(Self.status(wrong) == 401)
    }

    @Test func unpairForgetsTheViewer() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let answer = try await exchange(
            Self.post("/unpair", port: port, body: "{}", headers: ["Cookie: wilco_viewer=\(Self.tokenA)"]), harness: harness, port: port)
        #expect(Self.status(answer) == 204)
        #expect(PairedViewers.load(from: harness.viewersFile).viewer(forToken: Self.tokenA) == nil)
        let again = try await exchange(Self.get("/me", port: port, headers: ["Cookie: wilco_viewer=\(Self.tokenA)"]), harness: harness, port: port)
        #expect(Self.status(again) == 401)
    }

    @Test func removeSendsRemovedAndCloses() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let stream = try await openStream(token: Self.tokenA, harness: harness, port: port)
        try await harness.waitForViewers { $0.first { $0.id == harness.viewerA.id }?.connected == true }

        harness.server.remove(harness.viewerA.id)
        #expect(try await stream.waitFor("event: removed\ndata: {}\n\n"))
        #expect(try await stream.waitClosed())
        #expect(PairedViewers.load(from: harness.viewersFile).viewers.map(\.id) == [harness.viewerB.id])
        try await harness.waitForViewers { $0.map(\.id) == [harness.viewerB.id] }
    }

    @Test func reconnectWithLastEventID() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let lines = (1...5).map { Self.line("line number \($0)") }
        for line in lines { harness.server.publish(line) }

        // A fresh viewer gets the whole backlog.
        let fresh = try await openStream(token: Self.tokenA, harness: harness, port: port)
        #expect(try await fresh.waitFor("line number 5"))
        #expect(fresh.text.contains("line number 1"))
        fresh.cancel()

        let again = try await openStream(token: Self.tokenB, harness: harness, port: port, headers: ["Last-Event-ID: \(lines[2].id.uuidString)"])
        #expect(try await again.waitFor("line number 5"))
        #expect(again.text.contains("line number 4"))
        for missing in 1...3 { #expect(!again.text.contains("line number \(missing)")) }
        again.cancel()
    }

    @Test func longLineIsDelivered() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let stream = try await openStream(token: Self.tokenA, harness: harness, port: port)
        let text = String(repeating: "abcdefghij", count: 2_048)
        harness.server.publish(Self.line(text + "END"))
        #expect(try await stream.waitFor(text + "END"))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!stream.isClosed)
        stream.cancel()
    }

    @Test func slowViewerIsDropped() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let slow = try await openStream(token: Self.tokenA, harness: harness, port: port, reading: false)
        let fast = try await openStream(token: Self.tokenB, harness: harness, port: port)
        try await harness.waitForViewers { $0.allSatisfy(\.connected) }

        // Up to 4 MB in batches of 100 KB. The reading viewer takes each
        // batch before the next, as a real one keeps up; the other never reads.
        let chunk = String(repeating: "x", count: 10_000)
        var last = Self.line("")
        for batch in 0..<40 {
            for i in 0..<10 {
                last = Self.line(chunk + "#\(batch)-\(i)")
                harness.server.publish(last)
            }
            let needle = last.id.uuidString
            #expect(try await fast.waitFor { $0.suffix(65_536).contains(needle) })
            if harness.latestViewers()?.first(where: { $0.id == harness.viewerA.id })?.connected == false { break }
        }
        try await harness.waitForViewers { list in
            list.first { $0.id == harness.viewerA.id }?.connected == false
                && list.first { $0.id == harness.viewerB.id }?.connected == true
        }
        #expect(try await fast.waitFor(last.id.uuidString))
        #expect(!fast.isClosed)
        slow.cancel()
        fast.cancel()
    }

    @Test func slowlorisIsClosed() async throws {
        let harness = try Harness(timings: ViewerServer.Timings(requestDeadline: 1, keepalive: 15))
        defer { harness.stop() }
        let port = try await harness.start()
        let client = Client(port: port, fingerprint: harness.identity.fingerprint)
        #expect(try await client.start())
        let started = ContinuousClock.now
        client.send("GET / HTT")
        #expect(try await client.waitClosed())
        #expect(ContinuousClock.now - started < .seconds(1 + 20))
        #expect(!client.text.contains("200 OK"))
    }

    @Test func idleStreamGetsKeepalive() async throws {
        let harness = try Harness(timings: ViewerServer.Timings(requestDeadline: 10, keepalive: 0.2))
        defer { harness.stop() }
        let port = try await harness.start()
        let stream = try await openStream(token: Self.tokenA, harness: harness, port: port)
        #expect(try await stream.waitFor(": keepalive\n\n"))
        stream.cancel()
    }

    @Test func extraBytesOnAStreamCloseIt() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let stream = try await openStream(token: Self.tokenA, harness: harness, port: port)
        stream.send(Data(repeating: 0x41, count: 4_000))
        try await Task.sleep(for: .milliseconds(200))
        #expect(!stream.isClosed, "a few stray bytes are ignored")
        stream.send(Data(repeating: 0x41, count: 5_000))
        #expect(try await stream.waitClosed())
    }

    @Test func tooManyConnectionsAreClosed() async throws {
        let harness = try Harness(timings: ViewerServer.Timings(requestDeadline: 60, keepalive: 15))
        defer { harness.stop() }
        let port = try await harness.start()
        var open: [Client] = []
        for _ in 0..<ViewerServer.connectionLimit {
            let client = Client(port: port, fingerprint: harness.identity.fingerprint)
            #expect(try await client.start())
            open.append(client)
        }
        let extra = Client(port: port, fingerprint: harness.identity.fingerprint)
        let ready = try await extra.start()
        if ready { #expect(try await extra.waitClosed()) }
        #expect(extra.isClosed)
        #expect(open.allSatisfy { !$0.isClosed })
        for client in open { client.cancel() }
    }

    @Test func tooManyStreamsAreClosed() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        var streams: [Client] = []
        for _ in 0..<ViewerServer.streamLimit {
            streams.append(try await openStream(token: Self.tokenA, harness: harness, port: port))
        }
        let extra = Client(port: port, fingerprint: harness.identity.fingerprint)
        #expect(try await extra.start())
        extra.send(Self.get("/stream", port: port, headers: ["Cookie: wilco_viewer=\(Self.tokenA)"]))
        #expect(try await extra.waitClosed())
        #expect(!extra.text.contains("retry: 3000"))
        for stream in streams { stream.cancel() }
    }

    @Test func wrongHostIs421() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let answer = try await exchange(Self.get("/me", port: port, host: "evil.example:\(port)"), harness: harness, port: port)
        #expect(Self.status(answer) == 421)
        let byName = try await exchange(Self.get("/me", port: port, host: "WILCO-TEST.local:\(port)"), harness: harness, port: port)
        #expect(Self.status(byName) == 401)
    }

    @Test func peerOutsideTheSubnetIsClosed() async throws {
        let elsewhere = LocalInterface(
            id: "lo0", displayName: "Loopback", subnet: IPv4Subnet(address: "10.99.0.1", netmask: "255.255.0.0")!)
        let harness = try Harness(interface: elsewhere)
        defer { harness.stop() }
        let port = try await harness.start()
        let client = Client(port: port, fingerprint: harness.identity.fingerprint)
        let ready = try await client.start()
        if ready {
            client.send(Self.get("/me", port: port, host: "10.99.0.1:\(port)"))
            #expect(try await client.waitClosed())
        }
        #expect(client.isClosed)
        #expect(Self.status(client.text) == nil, "nothing is answered")
    }

    @Test func portInUseFailsCleanly() async throws {
        let first = try Harness()
        defer { first.stop() }
        let port = try await first.start()
        let second = try Harness(port: port)
        defer { second.stop() }
        second.server.start()
        let reason = try await second.event { if case .stopped(let reason?) = $0 { reason } else { nil } }
        #expect(reason == "Port \(port) is in use")
        #expect(!second.allEvents().contains { if case .started = $0 { true } else { false } })
    }

    @Test func stopsWhenInterfaceDisappears() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let stream = try await openStream(token: Self.tokenA, harness: harness, port: port)
        harness.server.interfacesChanged([Self.loopback])
        try await Task.sleep(for: .milliseconds(100))
        #expect(!stream.isClosed, "still there, so nothing changes")

        harness.server.interfacesChanged([])
        let reason = try await harness.event { if case .stopped(let reason?) = $0 { reason } else { nil } }
        #expect(reason == "The network Loopback is no longer available")
        #expect(try await stream.waitClosed())
    }

    @Test func stopClosesEverything() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        let stream = try await openStream(token: Self.tokenA, harness: harness, port: port)
        harness.server.stop()
        _ = try await harness.event { if case .stopped(nil) = $0 { true } else { nil } }
        #expect(try await stream.waitClosed())
        let late = Client(port: port, fingerprint: harness.identity.fingerprint)
        #expect(try await late.start() == false, "nothing is listening any more")
    }

    @Test func publishNeverBlocks() async throws {
        let harness = try Harness()
        defer { harness.stop() }
        let port = try await harness.start()
        var streams: [Client] = []
        for _ in 0..<ViewerServer.streamLimit {
            streams.append(try await openStream(token: Self.tokenA, harness: harness, port: port, reading: false))
        }
        try await harness.waitForViewers { $0.first { $0.id == harness.viewerA.id }?.connected == true }
        let line = Self.line(String(repeating: "y", count: 2_000))
        let started = ContinuousClock.now
        for _ in 0..<1_000 { harness.server.publish(line) }
        #expect(ContinuousClock.now - started < .seconds(1))
        for stream in streams { stream.cancel() }
    }
}
