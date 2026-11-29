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
    /// Counts each switch-on, so late work and events from an earlier one are dropped.
    @ObservationIgnored private var generation = 0
    /// Where operator edits to the viewer list go; servers are known by generation.
    @ObservationIgnored private var edits = ViewerEditQueue()
    @ObservationIgnored private var monitor: NWPathMonitor?
    /// Network updates, kept apart from `work` so a keychain prompt can't hold them up.
    @ObservationIgnored private let networkQueue = DispatchQueue(label: "Wilco sharing networks")

    /// Keychain work, the viewers file and server creation, one at a time and off the main actor.
    @ObservationIgnored private let work = DispatchQueue(label: "Wilco sharing")
    private let identityStore: ViewerIdentityStore
    private let viewersFile: URL
    private let defaults: UserDefaults

    init(
        identityStore: ViewerIdentityStore = ViewerIdentityStore(),
        viewersFile: URL = DataLocations.viewers,
        defaults: UserDefaults = .standard
    ) {
        self.identityStore = identityStore
        self.viewersFile = viewersFile
        self.defaults = defaults
        port = SharingPreferences.port(in: defaults)
        interfaceID = SharingPreferences.interfaceID(in: defaults)
        interfaces = NetworkInterfaces.current()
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
        let hostName = NetworkInterfaces.localHostName()
        work.async { [weak self] in
            let result = Result { try store.remake(localHostName: hostName) }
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

    func refreshInterfaces() {
        interfaces = NetworkInterfaces.current()
        server?.interfacesChanged(interfaces)
    }

    /// App quit: owners must stop the server.
    func shutDown() {
        switchOff()
    }

    // MARK: Switching

    private func switchOn() {
        guard phase == .off else { return }
        message = nil
        interfaces = NetworkInterfaces.current()
        guard let interfaceID, let chosen = interfaces.first(where: { $0.id == interfaceID }) else {
            message = "Pick a network"
            return
        }
        generation += 1
        let current = generation
        phase = .starting
        edits.switchingOn()
        startMonitoring()

        let store = identityStore
        let hostName = NetworkInterfaces.localHostName()
        let configuration = ViewerServerConfiguration(port: port, interface: chosen, localHostName: hostName)
        let file = viewersFile
        let events: @Sendable (ViewerServerEvent) -> Void = { [weak self] event in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.handle(event, generation: current) }
            }
        }
        work.async { [weak self] in
            let result = Result { () throws -> (ViewerServer, String, String) in
                let identity = try store.loadOrCreate(localHostName: hostName)
                try Self.signOnce(with: identity)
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
                        self.address = "https://\(dnsName):\(configuration.port)"
                        self.ipAddress = "https://\(chosen.subnet.address):\(configuration.port)"
                        server.start()
                        self.perform(self.edits.serverStarted())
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
        if stopping != nil {
            edits.serverStopping(generation)
        } else {
            perform(edits.serverEnded())
        }
        generation += 1
        phase = .off
        server = nil
        stopMonitoring()
        code = nil
        codeExpiry = nil
        pending = []
        wrongCodes = 0
        wrongAddresses = 0
        address = nil
        ipAddress = nil
        if edits.draining.isEmpty && edits.queued.isEmpty { reloadViewersFromFile() }
    }

    // MARK: Server events

    private func handle(_ event: ViewerServerEvent, generation eventGeneration: Int) {
        if case .stopped = event, edits.isDraining(eventGeneration) {
            let action = edits.serverStopped(eventGeneration)
            perform(action)
            if action == nil, server == nil, edits.draining.isEmpty, edits.queued.isEmpty { reloadViewersFromFile() }
            return
        }
        guard eventGeneration == generation, phase != .off else { return }
        switch event {
        case .started:
            phase = .on
        case .stopped(let reason):
            message = reason ?? "Sharing stopped"
            if let reason { onNotice?(reason) }
            tearDown(stopping: nil)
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
        let file = viewersFile
        work.async { [weak self] in
            var paired = PairedViewers.load(from: file)
            for edit in list {
                switch edit {
                case .remove(let id): paired.viewers.removeAll { $0.id == id }
                case .removeAll: paired.viewers = []
                }
            }
            let saved = (try? paired.save(to: file)) != nil
            let statuses = Self.statuses(paired)
            DispatchQueue.main.async {
                MainActor.assumeIsolated {
                    guard let self, self.server == nil else { return }
                    self.viewers = statuses
                    if !saved { self.message = "The list of paired browsers couldn't be saved" }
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
        guard phase != .off else { return }
        refreshInterfaces()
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
