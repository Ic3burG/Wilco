import Foundation
import Network
import Security
import WilcoCore

/// Where the browser viewer listens: one port on one of this Mac's networks.
public struct ViewerServerConfiguration: Sendable {
    public var port: UInt16
    public var interface: LocalInterface
    /// The Bonjour-style name without `.local`, for the `Host` check.
    public var localHostName: String

    public init(port: UInt16 = 8443, interface: LocalInterface, localHostName: String) {
        self.port = port
        self.interface = interface
        self.localHostName = localHostName
    }
}

/// A paired browser as the operator sees it.
public struct ViewerStatus: Equatable, Sendable, Identifiable {
    public var id: UUID
    public var name: String
    /// True while it has at least one open stream.
    public var connected: Bool
    public var lastSeen: Date?

    public init(id: UUID, name: String, connected: Bool, lastSeen: Date?) {
        self.id = id
        self.name = name
        self.connected = connected
        self.lastSeen = lastSeen
    }
}

/// What the server tells the app. Delivered on the server's own queue.
/// Nothing here carries comms text.
public enum ViewerServerEvent: Sendable {
    case started(port: UInt16)
    /// `reason` is nil after `stop()`, else what went wrong ("Port 8443 is in use").
    case stopped(reason: String?)
    case pairingRequest(PendingPairing)
    /// The canonical code (show it with `ViewerPairing.displayCode`), the
    /// requests waiting, and the wrong codes and distinct sender addresses
    /// seen since the window opened, for a "many wrong codes" warning.
    case pairingChanged(code: String?, pending: [PendingPairing], wrongCodes: Int, wrongAddresses: Int)
    case viewers([ViewerStatus])
    /// Sent just before `.stopped(reason:)` when the stop is because the
    /// chosen network went away or changed, so the app can wait for it.
    case networkLost
    /// For the Activity log, such as "Pairing request from 10.0.1.40 expired".
    case notice(String)
}

/// The HTTPS server behind the browser viewer (security model §4.4, spec §12.1).
///
/// - It is created and started by the app only when the operator switches
///   sharing on, and serves one chosen network: the listener is bound to that
///   interface, and every connection must come in on it from its IPv4 subnet
///   or from IPv6 link-local, or it is closed before any request is read.
/// - A browser pairs with the code shown on the show Mac and the operator's
///   Allow, and is then known by a random token kept only as a hash.
/// - Limits: 32 connections, 20 streams, one request per connection with a
///   10 s deadline, 8 KB of headers and 512 B of body (`ViewerHTTP`), 256 KB
///   queued per stream, and 8 KB received on an open stream.
/// - What arrives is only ever answered; it never reaches automation.
///
/// Concurrency: `@unchecked Sendable` because every mutable property below
/// is read and written only on `queue`, a private serial queue. The public
/// methods do nothing but hop onto it (`async`, so none of them blocks), and
/// the listener, connections, monitors and timers all deliver their callbacks
/// on it. `events` is called on it too.
///
/// Owners must call `stop()`: while it runs, the listener, connections and
/// timers hold handlers that retain the server, so dropping the last
/// reference doesn't stop it.
public final class ViewerServer: @unchecked Sendable {
    public static let connectionLimit = 32
    public static let streamLimit = 20
    /// Bytes handed to a stream's connection and not yet taken by the network.
    public static let streamBudget = 256 * 1024
    /// Most bytes of backlog replayed to a new stream, well inside the budget,
    /// so a backlog of long lines can't drop the stream it is catching up.
    public static let replayLimit = 128 * 1024
    /// Bytes a browser may send after its request; it has no reason to send any.
    public static let receiveLimit = 8 * 1024
    static let bufferLimit = ViewerHTTP.headerLimit + ViewerHTTP.bodyLimit

    struct Timings: Sendable {
        var requestDeadline: TimeInterval = 10
        var keepalive: TimeInterval = 15
        /// A held `/pair` is answered by the pairing sweep within 120 s; this
        /// is the backstop in case that never happens.
        var holdDeadline: TimeInterval = ViewerPairing.pendingSeconds + 5
    }

    /// Waits until everything already queued has run. For tests.
    func waitUntilIdle() { queue.sync {} }

    private enum Phase {
        /// Reading the one request.
        case reading
        /// A `/pair` request waiting for the operator.
        case holding(UUID)
        /// An open event stream for this viewer.
        case streaming(UUID)
        /// The answer is on its way; then the connection closes.
        case closing
    }

    /// Touched only on `queue`.
    private final class Client {
        let connection: NWConnection
        let host: String
        var phase = Phase.reading
        var buffer = Data()
        var received = 0
        var unsent = 0
        var receiving = false
        var deadline: DispatchWorkItem?

        init(connection: NWConnection, host: String) {
            self.connection = connection
            self.host = host
        }
    }

    private struct PairBody: Decodable {
        var code: String
        var name: String?
    }

    private let queue = DispatchQueue(label: "Wilco viewer server")
    private let configuration: ViewerServerConfiguration
    private let identity: ViewerIdentity
    private let viewersFile: URL
    private let now: @Sendable () -> Date
    private let timings: Timings
    private let events: @Sendable (ViewerServerEvent) -> Void

    // Everything below is confined to `queue`.
    private var generation = 0
    private var monitors: [NWPathMonitor] = []
    private var monitorsReported = Set<Int>()
    private var listener: NWListener?
    private var running = false
    private var allowedHosts = Set<String>()
    private var origins = Set<String>()
    private var clients: [Int: Client] = [:]
    private var nextClientID = 0
    private var pairing = ViewerPairing()
    private var paired: PairedViewers
    private var backlog = ViewerBacklog()
    /// The show's channel list, nil until the app first sets one. Kept
    /// across stop and start: it describes the show, not a session.
    private var channels: [ViewerChannel]?
    private var timers: [DispatchSourceTimer] = []
    private var countersChanged = false

    public convenience init(
        configuration: ViewerServerConfiguration, identity: ViewerIdentity, viewersFile: URL,
        now: @escaping @Sendable () -> Date = Date.init,
        events: @escaping @Sendable (ViewerServerEvent) -> Void
    ) {
        self.init(configuration: configuration, identity: identity, viewersFile: viewersFile,
                  now: now, timings: Timings(), events: events)
    }

    init(
        configuration: ViewerServerConfiguration, identity: ViewerIdentity, viewersFile: URL,
        now: @escaping @Sendable () -> Date = Date.init, timings: Timings,
        events: @escaping @Sendable (ViewerServerEvent) -> Void
    ) {
        self.configuration = configuration
        self.identity = identity
        self.viewersFile = viewersFile
        self.now = now
        self.timings = timings
        self.events = events
        paired = PairedViewers.load(from: viewersFile)
    }

    // MARK: Public controls (each hops onto the queue and returns at once)

    /// Starts listening. Success is `.started(port:)`; failure is
    /// `.stopped(reason:)` naming the port or the network.
    public func start() { queue.async { self.begin() } }

    public func stop() { queue.async { self.finish(reason: nil) } }

    /// For app quit only: stops as `stop()` does and waits up to `timeout`
    /// seconds for it to finish, including its last save of the viewers
    /// file and its `.stopped` event. True when it finished in time. Never
    /// call it from an `events` handler, which runs on the server's queue:
    /// it would wait for itself until the timeout.
    public func stopAndWait(timeout: TimeInterval) -> Bool {
        let done = DispatchSemaphore(value: 0)
        queue.async {
            self.finish(reason: nil)
            done.signal()
        }
        return done.wait(timeout: .now() + max(0, timeout)) == .success
    }

    /// Sends a finished line to every open stream and keeps it for catch-up.
    public func publish(_ line: ViewerLine) {
        queue.async {
            guard self.running else { return }
            self.backlog.append(line, at: self.now())
            let event = ViewerLine.event(line)
            for id in self.streamClientIDs() { self.write(event, to: id) }
        }
    }

    public func clearBacklog() { queue.async { self.backlog.clear() } }

    /// Keeps the show's channel list for new streams and, when it differs
    /// from the last one, sends it to every open stream. `ViewerChannel.list`
    /// has already capped it in count and name length.
    public func setChannels(_ channels: [ViewerChannel]) {
        queue.async {
            guard channels != self.channels else { return }
            self.channels = channels
            let event = ViewerChannel.event(channels)
            for id in self.streamClientIDs() { self.write(event, to: id) }
        }
    }

    /// Opens a pairing window with a new code, sent in `.pairingChanged`.
    public func openPairing() {
        queue.async {
            guard self.running else { return }
            self.pairing.open(code: ViewerPairing.newCode(), now: self.now())
            self.refuse(self.pairing.expire(now: self.now()))
            self.emitPairing()
        }
    }

    public func closePairing() {
        queue.async {
            self.pairing.close()
            self.refuse(self.pairing.expire(now: self.now()))
            self.emitPairing()
        }
    }

    /// The operator's answer to a pairing request.
    public func decide(_ requestID: UUID, allow: Bool) {
        queue.async { self.settle(requestID, allow: allow) }
    }

    /// Forgets a viewer: its streams get a `removed` event and close.
    public func remove(_ viewerID: UUID) { queue.async { self.forget([viewerID], tell: true) } }

    public func removeAll() { queue.async { self.forget(Set(self.paired.viewers.map(\.id)), tell: true) } }

    /// Call when the Mac's networks change. Stops if the chosen one is gone.
    public func interfacesChanged(_ available: [LocalInterface]) {
        queue.async {
            guard self.listener != nil || !self.monitors.isEmpty else { return }
            let chosen = self.configuration.interface
            guard let match = available.first(where: { $0.id == chosen.id }) else {
                self.finish(reason: "The network \(chosen.displayName) is no longer available", networkLost: true)
                return
            }
            if match.subnet != chosen.subnet {
                self.finish(reason: "The network \(chosen.displayName) changed address", networkLost: true)
            }
        }
    }

    // MARK: Starting and stopping

    private func begin() {
        guard listener == nil, monitors.isEmpty else { return }
        generation += 1
        let current = generation
        // The listener needs the system's NWInterface for the chosen BSD name.
        // A plain monitor lists only the primary interface, so ask each type.
        let types: [NWInterface.InterfaceType] = [.wiredEthernet, .wifi, .other, .loopback, .cellular]
        monitorsReported = []
        for (index, type) in types.enumerated() {
            let monitor = NWPathMonitor(requiredInterfaceType: type)
            monitor.pathUpdateHandler = { [self] path in found(path, monitor: index, generation: current) }
            monitors.append(monitor)
            monitor.start(queue: queue)
        }
        queue.asyncAfter(deadline: .now() + 5) { [self] in
            guard current == generation, !monitors.isEmpty else { return }
            finish(reason: "The network \(configuration.interface.displayName) is not available", networkLost: true)
        }
    }

    private func found(_ path: NWPath, monitor index: Int, generation current: Int) {
        guard current == generation, !monitors.isEmpty else { return }
        if let interface = path.availableInterfaces.first(where: { $0.name == configuration.interface.id }) {
            stopMonitors()
            openListener(on: interface, generation: current)
            return
        }
        monitorsReported.insert(index)
        if monitorsReported.count == monitors.count {
            finish(reason: "The network \(configuration.interface.displayName) is not available", networkLost: true)
        }
    }

    private func stopMonitors() {
        for monitor in monitors { monitor.cancel() }
        monitors = []
    }

    private func openListener(on interface: NWInterface, generation current: Int) {
        let port = configuration.port
        guard let local = sec_identity_create(identity.identity) else {
            finish(reason: "The viewer's certificate can't be used")
            return
        }
        let tls = NWProtocolTLS.Options()
        sec_protocol_options_set_local_identity(tls.securityProtocolOptions, local)
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        let parameters = NWParameters(tls: tls, tcp: NWProtocolTCP.Options())
        parameters.requiredInterface = interface
        // Checked per connection instead, against the chosen subnet.
        parameters.acceptLocalOnly = false
        parameters.allowLocalEndpointReuse = false

        let made: NWListener
        do {
            if port == 0 {
                made = try NWListener(using: parameters)
            } else if let endpointPort = NWEndpoint.Port(rawValue: port) {
                made = try NWListener(using: parameters, on: endpointPort)
            } else {
                finish(reason: "Port \(port) can't be used")
                return
            }
        } catch {
            finish(reason: Self.reason(for: error, port: port))
            return
        }
        listener = made
        made.stateUpdateHandler = { [self] state in
            guard current == generation else { return }
            switch state {
            case .ready: ready(port: made.port?.rawValue ?? port)
            case .failed(let error): finish(reason: Self.reason(for: error, port: port))
            // Waiting means the interface can't be used just now.
            case .waiting(let error):
                if case NWError.posix(let code) = error, code == .EADDRINUSE {
                    finish(reason: Self.reason(for: error, port: port))
                } else {
                    finish(reason: "The network \(configuration.interface.displayName) is not available", networkLost: true)
                }
            default: break
            }
        }
        made.newConnectionHandler = { [self] connection in
            guard current == generation else { connection.cancel(); return }
            accept(connection)
        }
        made.start(queue: queue)
    }

    private static func reason(for error: Error, port: UInt16) -> String {
        if case NWError.posix(let code) = error, code == .EADDRINUSE { return "Port \(port) is in use" }
        return "The viewer couldn't start on port \(port)"
    }

    private func ready(port: UInt16) {
        guard !running else { return }
        running = true
        var hosts = IPv4Subnet.allowedHosts(
            localHostName: configuration.localHostName, address: configuration.interface.subnet.address, port: port)
        if port == 443 {
            // Browsers leave the default port out of Host and Origin.
            hosts.insert("\(configuration.localHostName).local".lowercased())
            hosts.insert(configuration.interface.subnet.address)
        }
        allowedHosts = hosts
        origins = Set(hosts.map { "https://" + $0 })
        timers = [
            repeating(every: 1) { [self] in sweepPairing() },
            repeating(every: timings.keepalive) { [self] in
                let comment = Data(": keepalive\n\n".utf8)
                for id in streamClientIDs() { write(comment, to: id) }
            },
        ]
        events(.started(port: port))
        emitViewers()
    }

    private func repeating(every interval: TimeInterval, _ handler: @escaping @Sendable () -> Void) -> DispatchSourceTimer {
        let timer = DispatchSource.makeTimerSource(queue: queue)
        timer.schedule(deadline: .now() + interval, repeating: interval)
        timer.setEventHandler(handler: handler)
        timer.resume()
        return timer
    }

    /// Closes everything and reports `.stopped` if anything was running,
    /// after `.networkLost` when that is why.
    private func finish(reason: String?, networkLost: Bool = false) {
        let active = listener != nil || !monitors.isEmpty || running
        generation += 1
        stopMonitors()
        listener?.cancel()
        listener = nil
        running = false
        for timer in timers { timer.cancel() }
        timers = []
        let open = clients
        clients = [:]
        var touched = false
        for client in open.values {
            client.deadline?.cancel()
            if case .holding = client.phase {
                // Best effort: tell a waiting browser no, but don't wait long for it.
                let connection = client.connection
                connection.send(
                    content: ViewerHTTP.response(status: 403), contentContext: .finalMessage, isComplete: true,
                    completion: .contentProcessed { _ in connection.cancel() })
                queue.asyncAfter(deadline: .now() + 1) { connection.cancel() }
                continue
            }
            client.connection.cancel()
            if case .streaming(let viewerID) = client.phase {
                touch(viewerID)
                touched = true
            }
        }
        if touched { save() }
        backlog.clear()
        if pairing.code != nil || !pairing.pending.isEmpty {
            pairing.close()
            _ = pairing.expire(now: now())
            emitPairing()
        }
        guard active || reason != nil else { return }
        if networkLost { events(.networkLost) }
        events(.stopped(reason: reason))
        emitViewers()
    }

    // MARK: Connections

    private func accept(_ connection: NWConnection) {
        guard clients.count < Self.connectionLimit,
              let host = Self.remoteHost(connection.endpoint), allows(host)
        else {
            connection.cancel()
            return
        }
        nextClientID += 1
        let id = nextClientID
        clients[id] = Client(connection: connection, host: host)
        connection.stateUpdateHandler = { [self] state in
            switch state {
            case .ready: connected(id)
            case .failed, .cancelled: close(id)
            case .waiting: close(id)
            default: break
            }
        }
        armDeadline(id)
        connection.start(queue: queue)
    }

    /// The peer's address, IPv4-mapped IPv6 as IPv4, IPv6 with its `%scope`.
    static func remoteHost(_ endpoint: NWEndpoint) -> String? {
        guard case .hostPort(let host, _) = endpoint else { return nil }
        switch host {
        case .ipv4(let address):
            return "\(address)".split(separator: "%").first.map(String.init)
        case .ipv6(let address):
            if let mapped = address.asIPv4 { return "\(mapped)".split(separator: "%").first.map(String.init) }
            return "\(address)"
        default:
            return nil
        }
    }

    /// In the chosen IPv4 subnet, or IPv6 link-local on the chosen interface.
    private func allows(_ host: String) -> Bool {
        let interface = configuration.interface
        if interface.subnet.contains(host) { return true }
        guard IPv4Subnet.isLinkLocalIPv6(host) else { return false }
        let parts = host.split(separator: "%")
        return parts.count == 1 || (parts.count == 2 && parts[1] == interface.id)
    }

    private func connected(_ id: Int) {
        guard let client = clients[id] else { return }
        let onInterface = client.connection.currentPath?.availableInterfaces
            .contains { $0.name == configuration.interface.id } ?? false
        guard onInterface else {
            close(id)
            return
        }
        receive(id)
    }

    /// Closes a connection still reading its request, or still sending its answer, when time is up.
    /// A held `/pair` gets the longer backstop and a 403 when it runs out;
    /// a stream has none (its budget bounds it).
    private func armDeadline(_ id: Int) {
        guard let client = clients[id] else { return }
        client.deadline?.cancel()
        let holding = if case .holding = client.phase { true } else { false }
        let item = DispatchWorkItem { [self] in
            guard let client = clients[id] else { return }
            switch client.phase {
            case .reading, .closing: close(id)
            case .holding(let requestID):
                pairing.withdraw(requestID)
                emitPairing()
                answer(id, status: 403)
            case .streaming: break
            }
        }
        client.deadline = item
        queue.asyncAfter(deadline: .now() + (holding ? timings.holdDeadline : timings.requestDeadline), execute: item)
    }

    private func receive(_ id: Int) {
        guard let client = clients[id], !client.receiving else { return }
        let most: Int
        switch client.phase {
        case .reading: most = max(1, Self.bufferLimit - client.buffer.count)
        case .holding, .streaming, .closing: most = 4096
        }
        client.receiving = true
        client.connection.receive(minimumIncompleteLength: 1, maximumLength: most) { [self] data, _, complete, error in
            clients[id]?.receiving = false
            received(id, data: data, complete: complete || error != nil)
        }
    }

    private func received(_ id: Int, data: Data?, complete: Bool) {
        guard let client = clients[id] else { return }
        switch client.phase {
        case .reading:
            if let data { client.buffer.append(data) }
            switch ViewerHTTP.parse(client.buffer) {
            case .needMore:
                if complete { close(id) }
                else if client.buffer.count >= Self.bufferLimit { answer(id, status: 431) }
                else { receive(id) }
            case .reject(let status):
                answer(id, status: status)
            case .request(let request, let consumed):
                // One request per connection: whatever follows is never parsed.
                let extra = client.buffer.count - consumed
                client.buffer = Data()
                handle(request, from: id, extra: extra)
            }
        case .holding, .streaming, .closing:
            client.received += data?.count ?? 0
            if complete || client.received > Self.receiveLimit { close(id) } else { receive(id) }
        }
    }

    private func close(_ id: Int) {
        guard let client = clients.removeValue(forKey: id) else { return }
        client.deadline?.cancel()
        client.connection.cancel()
        switch client.phase {
        case .streaming(let viewerID):
            touch(viewerID)
            save()
            emitViewers()
        case .holding(let requestID):
            // The browser gave up waiting: there is nobody left to Allow.
            pairing.withdraw(requestID)
            emitPairing()
        case .reading, .closing:
            break
        }
    }

    /// Sends a whole response, then closes (`cancel` disconnects gracefully).
    private func answer(_ id: Int, response: Data) {
        guard let client = clients[id] else { return }
        client.phase = .closing
        armDeadline(id)
        client.connection.send(
            content: response, contentContext: .finalMessage, isComplete: true,
            completion: .contentProcessed { [self] _ in close(id) })
    }

    private func answer(_ id: Int, status: Int) {
        answer(id, response: ViewerHTTP.response(status: status))
    }

    // MARK: Requests

    private func handle(_ request: ViewerRequest, from id: Int, extra: Int) {
        switch ViewerHTTP.route(request, allowedHosts: allowedHosts, origins: origins) {
        case .failure(let rejection):
            answer(id, status: rejection.status)
        case .success(.page):
            answer(id, response: ViewerPage.response())
        case .success(.me):
            answer(id, status: viewer(for: request) == nil ? 401 : 204)
        case .success(.unpair):
            guard let viewer = viewer(for: request) else { return answer(id, status: 401) }
            forget([viewer.id], tell: false)
            answer(id, status: 204)
        case .success(.stream):
            openStream(id, request: request, extra: extra)
        case .success(.pair):
            pair(id, request: request, extra: extra)
        }
    }

    private func viewer(for request: ViewerRequest) -> PairedViewer? {
        ViewerHTTP.token(from: request).flatMap { paired.viewer(forToken: $0) }
    }

    private func openStream(_ id: Int, request: ViewerRequest, extra: Int) {
        guard let client = clients[id] else { return }
        guard let viewer = viewer(for: request) else { return answer(id, status: 401) }
        guard streamClientIDs().count < Self.streamLimit, extra <= Self.receiveLimit else { return close(id) }
        client.deadline?.cancel()
        client.phase = .streaming(viewer.id)
        client.received = extra

        let lines: [ViewerLine]
        if let raw = request.headers["last-event-id"] {
            // An ID that isn't one of ours replays nothing, like an aged-out one.
            lines = UUID(uuidString: raw).map { backlog.lines(after: $0, now: now()) } ?? []
        } else {
            lines = backlog.lines(after: nil, now: now())
        }
        // The newest lines that fit in the replay limit, sent oldest first.
        var replay: [Data] = []
        var replaySize = 0
        for line in lines.reversed() {
            let event = ViewerLine.event(line)
            guard replaySize + event.count <= Self.replayLimit else { break }
            replay.append(event)
            replaySize += event.count
        }
        var data = ViewerHTTP.streamHead()
        if let channels { data.append(ViewerChannel.event(channels)) }
        for event in replay.reversed() { data.append(event) }
        write(data, to: id)

        touch(viewer.id)
        save()
        emitViewers()
        receive(id)
    }

    /// Queues bytes on a stream. One that can't keep up is closed rather
    /// than buffered without end.
    private func write(_ data: Data, to id: Int) {
        guard let client = clients[id], case .streaming = client.phase else { return }
        client.unsent += data.count
        guard client.unsent <= Self.streamBudget else { return close(id) }
        let size = data.count
        client.connection.send(content: data, completion: .contentProcessed { [self] error in
            guard let client = clients[id] else { return }
            client.unsent -= size
            if error != nil { close(id) }
        })
    }

    private func streamClientIDs() -> [Int] {
        clients.compactMap { id, client in
            if case .streaming = client.phase { id } else { nil }
        }
    }

    // MARK: Pairing

    private func pair(_ id: Int, request: ViewerRequest, extra: Int) {
        guard let client = clients[id] else { return }
        guard let body = try? WilcoJSON.decoder().decode(PairBody.self, from: request.body) else {
            return answer(id, status: 400)
        }
        // The sender is the connection's own address, never anything it says.
        switch pairing.submit(code: body.code, name: body.name ?? "", address: client.host, now: now()) {
        case .noWindow:
            answer(id, status: 403)
        case .wrongCode:
            countersChanged = true
            answer(id, status: 403)
        case .throttled, .tooManyPending:
            answer(id, status: 429)
        case .pending(let pending):
            guard extra <= Self.receiveLimit else { return close(id) }
            client.phase = .holding(pending.id)
            client.received = extra
            armDeadline(id)
            events(.pairingRequest(pending))
            emitPairing()
            receive(id)
        }
    }

    private func holder(of requestID: UUID) -> Int? {
        clients.first { _, client in
            if case .holding(let held) = client.phase { held == requestID } else { false }
        }?.key
    }

    private func settle(_ requestID: UUID, allow: Bool) {
        let token = ViewerToken.make()
        let decision = pairing.decide(requestID, allow: allow, token: token, now: now())
        if let id = holder(of: requestID) {
            if let viewer = decision.viewer, paired.viewers.count < PairedViewers.limit {
                paired.viewers.append(viewer)
                save()
                let cookie = "wilco_viewer=\(token); Secure; HttpOnly; SameSite=Strict; Path=/; Max-Age=31536000"
                answer(id, response: ViewerHTTP.response(status: 204, extraHeaders: [("Set-Cookie", cookie)]))
                emitViewers()
            } else {
                if decision.viewer != nil {
                    events(.notice("A browser wasn't paired: \(PairedViewers.limit) are paired already. Remove one first."))
                }
                answer(id, status: 403)
            }
        } else if decision.viewer != nil {
            events(.notice("The browser that asked to pair has gone; pair it again."))
        }
        refuse(decision.dropped)
        emitPairing()
    }

    /// Answers held requests that are no longer waiting.
    private func refuse(_ requestIDs: [UUID]) {
        for requestID in requestIDs {
            if let id = holder(of: requestID) { answer(id, status: 403) }
        }
    }

    /// Once a second: expire old requests and the window, and send the counters if they moved.
    private func sweepPairing() {
        let hadCode = pairing.code != nil
        let expired = pairing.expire(now: now())
        for requestID in expired {
            guard let id = holder(of: requestID), let client = clients[id] else { continue }
            events(.notice("Pairing request from \(client.host) expired"))
            answer(id, status: 403)
        }
        if !expired.isEmpty || hadCode != (pairing.code != nil) || countersChanged {
            countersChanged = false
            emitPairing()
        }
    }

    private func emitPairing() {
        events(.pairingChanged(
            code: pairing.code, pending: pairing.pending,
            wrongCodes: pairing.wrongThisWindow, wrongAddresses: pairing.wrongAddressesThisWindow))
    }

    // MARK: Paired viewers

    private func forget(_ viewerIDs: Set<UUID>, tell: Bool) {
        paired.viewers.removeAll { viewerIDs.contains($0.id) }
        save()
        for (id, client) in clients {
            guard case .streaming(let viewerID) = client.phase, viewerIDs.contains(viewerID) else { continue }
            if tell {
                answer(id, response: ViewerHTTP.removedEvent())
            } else {
                close(id)
            }
        }
        emitViewers()
    }

    private func touch(_ viewerID: UUID) {
        guard let index = paired.viewers.firstIndex(where: { $0.id == viewerID }) else { return }
        paired.viewers[index].lastSeen = now()
    }

    /// Under the process-wide viewers-file lock. Skipped once the app has
    /// written its quit edits, so a late save can't bring a removed viewer back.
    private func save() {
        if ViewersFileLock.save(paired, to: viewersFile) == .failed {
            events(.notice("The list of paired browsers couldn't be saved"))
        }
    }

    private func emitViewers() {
        let live = Set(clients.values.compactMap { client -> UUID? in
            if case .streaming(let viewerID) = client.phase { viewerID } else { nil }
        })
        events(.viewers(paired.viewers.map {
            ViewerStatus(id: $0.id, name: $0.name, connected: live.contains($0.id), lastSeen: $0.lastSeen)
        }))
    }
}
