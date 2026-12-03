import Foundation
import Network
import Security
import WilcoControl
import WilcoCore

/// Settings › Sharing: the browser viewer's switch and everything the page
/// shows (address, code, requests, viewers), over one `ViewerServer`.
///
/// - The switch is off at every launch and is never stored; only the port
///   and the chosen network are (`SharingPreferences`).
/// - Switching on loads the keychain identity off the main actor, signs once
///   so any keychain prompt appears now, while the operator is at Settings,
///   rather than when the first browser connects, then starts the server on
///   the chosen network. Any failure turns the switch back off with a short
///   sentence in `message`. Nothing in `message` ever comes from comms.
/// - The server's events arrive on its queue and are moved to the main
///   actor in order. Events from a server already replaced are ignored.
/// - The paired-viewers file is never written while any server might still
///   hold or save its copy of it: while one is being started or running, a
///   Remove goes to that server; while a stopped one hasn't reported
///   `.stopped`, it waits. Only fully off with nothing stopping is the file
///   edited here. `ViewerEditQueue` makes that decision (and is tested), so
///   a revoked viewer can't be brought back by a server saving late.
/// - If the chosen network drops while sharing, sharing stops and never
///   restarts by itself: a subnet can't tell the venue network from a guest
///   network on the same addresses. `stoppedUnexpectedly` keeps a status-bar
///   item up, and Settings offers one click to resume on that same
///   interface once it is back. It never offers or moves to another network.
/// - At quit, servers are stopped and waited for (2 s at most), then edits
///   still waiting are written and the viewers file is closed to any later
///   server save (`ViewersFileLock`).
/// - Reading the Mac's networks and its host name happens off the main actor.
@MainActor
@Observable
final class SharingController {
    // MARK: What Settings shows

    /// The switch. Setting it starts or stops sharing.
    var isOn: Bool {
        get { phase != .off }
        set { newValue ? switchOn() : switchOff() }
    }

    /// True from the switch going on until the server is listening.
    var isStarting: Bool { phase == .starting }

    /// Sharing stopped without the operator asking (the network was lost,
    /// or the server failed). The status bar and Settings show it until
    /// sharing is switched on again or the operator dismisses it.
    private(set) var stoppedUnexpectedly = false
    /// The network that was lost, when that is why sharing stopped.
    private(set) var lostNetwork: LocalInterface?

    /// The lost network as it is now, when the same interface is back and
    /// is still the chosen one: what Resume would start on.
    var resumableNetwork: LocalInterface? {
        guard stoppedUnexpectedly, let lost = lostNetwork, interfaceID == lost.id else { return nil }
        return interfaces.first { $0.id == lost.id }
    }

    var port: UInt16 {
        didSet {
            guard port != oldValue else { return }
            let clamped = SharingPreferences.clampedPort(Int(port))
            // Setting the clamped value runs this again, which stores it.
            guard clamped == port else { port = clamped; return }
            SharingPreferences.setPort(Int(port), in: defaults)
            restartIfOn()
        }
    }

    /// The chosen network's BSD name, such as `en0`.
    var interfaceID: String? {
        didSet {
            guard interfaceID != oldValue else { return }
            SharingPreferences.setInterfaceID(interfaceID, in: defaults)
            restartIfOn()
        }
    }

    /// This Mac's usable networks, kept current while sharing is on.
    private(set) var interfaces: [LocalInterface] = []
    /// The pairing code as shown ("K7RM-2QXD") while a pairing window is open.
    private(set) var code: String?
    /// When the shown code stops working, for the page's countdown.
    private(set) var codeExpiry: Date?
    private(set) var pending: [PendingPairing] = []
    private(set) var viewers: [ViewerStatus] = []
    /// Wrong codes and distinct sender addresses since the window opened.
    private(set) var wrongCodes = 0
    private(set) var wrongAddresses = 0
    /// The certificate's SHA-256, for checking by eye.
    private(set) var fingerprint: String?
    /// A short sentence about the last problem, such as "Pick a network".
    var message: String?
    /// `https://<LocalHostName>.local:<port>` while on.
    private(set) var address: String?
    /// The same with the chosen network's IPv4 address, for browsers that can't resolve `.local`.
    private(set) var ipAddress: String?

    static let wrongCodeWarning = 50
    var showsWrongCodeWarning: Bool { wrongCodes >= Self.wrongCodeWarning }

    var connectedViewers: Int { viewers.filter(\.connected).count }

    /// Server notices, for the Activity log. Never comms text.
    @ObservationIgnored var onNotice: ((String) -> Void)?

    // MARK: State

    private enum Phase { case off, starting, on }

    private var phase = Phase.off
    @ObservationIgnored private var server: ViewerServer?
    /// Servers told to stop that haven't reported `.stopped`, by generation,
    /// so quitting can wait for them.
    @ObservationIgnored private var stopping: [Int: ViewerServer] = [:]
    /// Counts each server start, so late work and events from an earlier one are dropped.
    @ObservationIgnored private var generation = 0
    /// Where operator edits to the viewer list go; servers are known by generation.
    @ObservationIgnored private var edits = ViewerEditQueue()
    @ObservationIgnored private var monitor: NWPathMonitor?
    /// Network updates, kept apart from `work` so a keychain prompt can't hold them up.
    @ObservationIgnored private let networkQueue = DispatchQueue(label: "Wilco sharing networks")
    /// The network the current server was started on.
    @ObservationIgnored private var serving: LocalInterface?
    /// The current server said its stop is a network loss.
    @ObservationIgnored private var networkLost = false
    @ObservationIgnored private var quitting = false
    /// The show's channels as last sent (or remembered for the next server).
    @ObservationIgnored private var channels: [ViewerChannel] = []

    /// Keychain work, the viewers file and server creation, one at a time and off the main actor.
    @ObservationIgnored private let work = DispatchQueue(label: "Wilco sharing")
    private let identityStore: ViewerIdentityStore
    private let viewersFile: URL
    private let writer: PairedViewersWriter
    private let defaults: UserDefaults

    init(
        identityStore: ViewerIdentityStore = ViewerIdentityStore(),
        viewersFile: URL = DataLocations.viewers,
        defaults: UserDefaults = .standard
    ) {
        self.identityStore = identityStore
        self.viewersFile = viewersFile
        writer = PairedViewersWriter(file: viewersFile)
        self.defaults = defaults
        port = SharingPreferences.port(in: defaults)
        interfaceID = SharingPreferences.interfaceID(in: defaults)
        refreshInterfaces()
        reloadViewersFromFile()
    }

    // MARK: Lines

    /// Sends a finished line to paired browsers while sharing is on.
    func publish(_ segment: TranscriptSegment, show: ShowDocument) {
        guard phase == .on, let server else { return }
        server.publish(ViewerLine(segment: segment, channel: show.channel(id: segment.channelID)))
    }

    /// Capture stopped: the next show's viewers don't catch up on this one.
    func clearBacklog() {
        server?.clearBacklog()
    }

    // MARK: Show

    /// The open show changed. Builds the capped channel list and, only when
    /// it differs from the last one, remembers it and hands it to the server.
    func showChanged(_ show: ShowDocument) {
        let list = ViewerChannel.list(for: show)
        guard list != channels else { return }
        channels = list
        server?.setChannels(list)
    }

    // MARK: Pairing and viewers

    func pair() { server?.openPairing() }
    func cancelPairing() { server?.closePairing() }
    func allow(_ id: UUID) { server?.decide(id, allow: true) }
    func deny(_ id: UUID) { server?.decide(id, allow: false) }

    func remove(_ id: UUID) {
        if server == nil { viewers.removeAll { $0.id == id } }
        perform(edits.enqueue(.remove(id)))
    }

    func removeAll() {
        if server == nil { viewers = [] }
        perform(edits.enqueue(.removeAll))
    }

    /// Makes a new key and certificate. Every browser then sees a warning
    /// again. Sharing restarts with it if it was on.
    func makeNewCertificate() {
        let wasOn = isOn
        if wasOn { switchOff() }
        message = nil
        let store = identityStore
        work.async { [weak self] in
            let result = Result { try store.remake(localHostName: NetworkInterfaces.localHostName()) }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch result {
                    case .success(let identity):
                        self.fingerprint = identity.fingerprint
                        if wasOn { self.switchOn() }
                    case .failure(let error):
                        self.message = Self.sentence(for: error)
                    }
                }
            }
        }
    }

    /// Reads the Mac's networks off the main actor, then shows them and
    /// tells a running server.
    func refreshInterfaces() {
        readInterfaces { [weak self] list in
            guard let self else { return }
            self.interfaces = list
            self.server?.interfacesChanged(list)
        }
    }

    /// Settings › Sharing's Resume button: switches on again with the
    /// stored network and port, only when it is the lost network and it is
    /// back. Never starts on any other interface.
    func resume() {
        guard resumableNetwork != nil else { return }
        switchOn()
    }

    /// The operator has read why sharing stopped.
    func dismissStopped() {
        clearStopped()
    }

    /// App quit. Stops every server and waits for each to finish its last
    /// save (2 s in all at most). Then, under the viewers-file lock, it
    /// closes the file to every later write and writes the edits no server
    /// saved: batches not yet written, those queued while a server was
    /// starting or stopping, and those sent to a server that a stopping one
    /// might have overwritten. A server too slow to stop can no longer save
    /// over them; only its own last "last seen" update may be lost.
    func shutDown() {
        guard !quitting else { return }
        quitting = true
        let deadline = Self.uptime() + 2
        var servers = Array(stopping.values)
        if let server { servers.append(server) }
        for server in servers {
            _ = server.stopAndWait(timeout: max(0, deadline - Self.uptime()))
        }
        let unsaved = edits.quitting()
        generation += 1
        phase = .off
        server = nil
        stopping = [:]
        stopMonitoring()
        writer.quit(applying: unsaved)
    }

    // MARK: Switching

    private func switchOn() {
        guard phase == .off, !quitting else { return }
        message = nil
        clearStopped()
        guard interfaceID != nil else {
            message = "Pick a network"
            return
        }
        generation += 1
        let current = generation
        phase = .starting
        edits.switchingOn()
        startMonitoring()
        readInterfaces { [weak self] list in
            guard let self, self.generation == current, self.phase == .starting else { return }
            self.interfaces = list
            guard let interfaceID = self.interfaceID, let chosen = list.first(where: { $0.id == interfaceID }) else {
                self.message = "Pick a network"
                self.tearDown(stopping: nil)
                return
            }
            self.startServer(on: chosen, generation: current)
        }
    }

    /// Loads the identity and makes a server on `work`, then starts it.
    /// The phase is `.starting` and `generation` is this start's.
    private func startServer(on chosen: LocalInterface, generation current: Int) {
        serving = chosen
        networkLost = false
        let store = identityStore
        let port = port
        let file = viewersFile
        let events: @Sendable (ViewerServerEvent) -> Void = { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(event, generation: current) }
            }
        }
        work.async { [weak self] in
            let result = Result { () throws -> (ViewerServer, String, String) in
                // Read here, off the main actor: it asks the system configuration daemon.
                let hostName = NetworkInterfaces.localHostName()
                let identity = try store.loadOrCreate(localHostName: hostName)
                try Self.signOnce(with: identity)
                let configuration = ViewerServerConfiguration(port: port, interface: chosen, localHostName: hostName)
                // Made here: it reads the viewers file as it starts.
                let server = ViewerServer(
                    configuration: configuration, identity: identity, viewersFile: file, events: events)
                return (server, identity.fingerprint, identity.dnsName)
            }
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self else { return }
                    switch result {
                    case .success(let (server, fingerprint, dnsName)):
                        self.fingerprint = fingerprint
                        guard self.generation == current, self.phase == .starting else { return }
                        self.server = server
                        self.address = "https://\(dnsName):\(port)"
                        self.ipAddress = "https://\(chosen.subnet.address):\(port)"
                        // Queued Removes reach the server's queue before it starts listening.
                        self.perform(self.edits.serverStarted())
                        server.setChannels(self.channels)
                        server.start()
                    case .failure(let error):
                        guard self.generation == current, self.phase == .starting else { return }
                        self.message = Self.sentence(for: error)
                        self.tearDown(stopping: nil)
                    }
                }
            }
        }
    }

    private func switchOff() {
        guard phase != .off else { return }
        let stopping = server
        stopping?.stop()
        tearDown(stopping: stopping)
    }

    private func restartIfOn() {
        guard isOn else { return }
        switchOff()
        switchOn()
    }

    /// Back to off. `stopping` is a server that was told to stop and will
    /// still report it; nil when it already stopped or never started.
    private func tearDown(stopping: ViewerServer?) {
        // No time limit: a stopping server always reports `.stopped` after
        // its last save. Until it does, edits wait (or go to a newer server).
        if let stopping {
            edits.serverStopping(generation)
            self.stopping[generation] = stopping
        } else {
            perform(edits.serverEnded())
        }
        generation += 1
        phase = .off
        server = nil
        serving = nil
        networkLost = false
        stopMonitoring()
        clearServerState()
        address = nil
        ipAddress = nil
        if edits.draining.isEmpty && edits.queued.isEmpty { reloadViewersFromFile() }
    }

    private func clearServerState() {
        code = nil
        codeExpiry = nil
        pending = []
        wrongCodes = 0
        wrongAddresses = 0
    }

    // MARK: Stopping unexpectedly

    /// Ends sharing without the operator asking, and says so in the status
    /// bar and Settings. After a network loss it keeps watching the Mac's
    /// networks so Settings can offer Resume once that interface is back;
    /// it never restarts by itself.
    private func stopForGood(_ reason: String, lost: LocalInterface?) {
        message = lost == nil ? reason : nil
        onNotice?(reason)
        tearDown(stopping: nil)
        stoppedUnexpectedly = true
        lostNetwork = lost
        if lost != nil {
            startMonitoring()
            refreshInterfaces()
        }
    }

    private func clearStopped() {
        stoppedUnexpectedly = false
        if lostNetwork != nil, phase == .off { stopMonitoring() }
        lostNetwork = nil
    }

    nonisolated private static func uptime() -> TimeInterval { ProcessInfo.processInfo.systemUptime }

    // MARK: Server events

    private func handle(_ event: ViewerServerEvent, generation eventGeneration: Int) {
        guard !quitting else { return }
        if case .stopped = event, edits.isDraining(eventGeneration) {
            stopping[eventGeneration] = nil
            let action = edits.serverStopped(eventGeneration)
            perform(action)
            if action == nil, server == nil, edits.draining.isEmpty, edits.queued.isEmpty { reloadViewersFromFile() }
            return
        }
        guard eventGeneration == generation, phase != .off else { return }
        switch event {
        case .started:
            phase = .on
        case .networkLost:
            networkLost = true
        case .stopped(let reason):
            if phase == .on {
                // Stopped while sharing, so the operator may not be looking: say so until seen.
                stopForGood(reason ?? "Sharing stopped", lost: networkLost ? serving : nil)
            } else {
                message = reason ?? "Sharing stopped"
                if let reason { onNotice?(reason) }
                tearDown(stopping: nil)
            }
        case .pairingRequest(let request):
            if !pending.contains(where: { $0.id == request.id }) { pending.append(request) }
        case .pairingChanged(let code, let pending, let wrongCodes, let wrongAddresses):
            let shown = code.map(ViewerPairing.displayCode)
            if shown != self.code {
                codeExpiry = shown == nil ? nil : Date().addingTimeInterval(ViewerPairing.windowSeconds)
            }
            self.code = shown
            self.pending = pending
            self.wrongCodes = wrongCodes
            self.wrongAddresses = wrongAddresses
        case .viewers(let list):
            viewers = list
        case .notice(let text):
            onNotice?(text)
        }
    }

    // MARK: Viewer edits

    private func perform(_ action: ViewerEditQueue.Action?) {
        switch action {
        case .send(let list):
            for edit in list {
                switch edit {
                case .remove(let id): server?.remove(id)
                case .removeAll: server?.removeAll()
                }
            }
        case .writeFile(let list):
            write(list)
        case nil:
            break
        }
    }

    /// Only ever called for `.writeFile`: no server holds a copy of the file.
    private func write(_ list: [ViewerEdit]) {
        let writer = writer
        let ticket = writer.submit(list)
        work.async { [weak self] in
            guard let written = writer.apply(ticket) else { return }
            let statuses = Self.statuses(written.viewers)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.server == nil else { return }
                    self.viewers = statuses
                    if !written.saved { self.message = "The list of paired browsers couldn't be saved" }
                }
            }
        }
    }

    private func reloadViewersFromFile() {
        let file = viewersFile
        work.async { [weak self] in
            let statuses = Self.statuses(PairedViewers.load(from: file))
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.server == nil else { return }
                    self.viewers = statuses
                }
            }
        }
    }

    nonisolated private static func statuses(_ list: PairedViewers) -> [ViewerStatus] {
        list.viewers.map { ViewerStatus(id: $0.id, name: $0.name, connected: false, lastSeen: $0.lastSeen) }
    }

    // MARK: Networks

    /// `NetworkInterfaces.current()` on `networkQueue`; `then` runs on the main actor.
    private func readInterfaces(_ then: @escaping @MainActor @Sendable ([LocalInterface]) -> Void) {
        networkQueue.async {
            let list = NetworkInterfaces.current()
            DispatchQueue.main.async {
                MainActor.assumeIsolated { then(list) }
            }
        }
    }

    private func startMonitoring() {
        stopMonitoring()
        let monitor = NWPathMonitor()
        monitor.pathUpdateHandler = { [weak self] _ in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.networksChanged() }
            }
        }
        monitor.start(queue: networkQueue)
        self.monitor = monitor
    }

    private func stopMonitoring() {
        monitor?.cancel()
        monitor = nil
    }

    private func networksChanged() {
        switch phase {
        // After a network loss, so Settings knows when Resume can be offered.
        case .off: if lostNetwork != nil { refreshInterfaces() }
        case .starting, .on: refreshInterfaces()
        }
    }

    // MARK: Keychain

    private enum SharingFailure: Error { case keyUnusable }

    /// One throwaway signature with the identity's private key, so a
    /// keychain prompt appears now rather than during the first TLS handshake.
    nonisolated private static func signOnce(with identity: ViewerIdentity) throws {
        var key: SecKey?
        guard SecIdentityCopyPrivateKey(identity.identity, &key) == errSecSuccess, let key,
              SecKeyCreateSignature(key, .ecdsaSignatureMessageX962SHA256, Data("wilco".utf8) as CFData, nil) != nil
        else { throw SharingFailure.keyUnusable }
    }

    nonisolated private static func sentence(for error: any Error) -> String {
        if let failure = error as? SelfSignedCertificate.Failure, failure == .badDNSName {
            return "This Mac's local name can't be used for a certificate. Change it in System Settings › General › Sharing."
        }
        if error is SharingFailure {
            return "Wilco couldn't use its certificate. Allow keychain access and try again."
        }
        return "Wilco couldn't make its certificate in the keychain."
    }
}
