import Sparkle
import SwiftUI
import WilcoCore

/// Finds and installs new versions with Sparkle, and keeps it out of the way
/// of a show (`UpdateRules`).
///
/// Sparkle needs the public half of the signing key (`SUPublicEDKey`) and
/// refuses a feed or download that isn't signed with the other half. Without
/// the key, and in Debug builds, which would otherwise replace themselves
/// with a release, updates stay off.
@MainActor
@Observable
final class Updater: NSObject {
    @ObservationIgnored private weak var model: AppModel?
    private var updater: SPUUpdater?
    @ObservationIgnored private var driver: ShowSafeUserDriver?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var offerWaiting = false

    private(set) var canCheckForUpdates = false
    private(set) var checksAutomatically = false

    /// Whether this build updates itself at all.
    var isAvailable: Bool { updater != nil }

    init(model: AppModel) {
        self.model = model
        super.init()
    }

    /// Call once the main window is on screen. Sparkle may ask its question
    /// at once, and SwiftUI doesn't open the main window at launch if
    /// another window is already there.
    func start() {
        #if !DEBUG
        startSparkle()
        #endif
    }

    private func startSparkle() {
        guard updater == nil else { return }
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        guard let key, !key.isEmpty else { return }
        let driver = ShowSafeUserDriver(hostBundle: .main, delegate: self)
        driver.isCapturing = { [weak self] in self?.model?.isCapturing ?? true }
        driver.onNotice = { [weak self] in self?.tell($0) }
        let updater = SPUUpdater(hostBundle: .main, applicationBundle: .main, userDriver: driver, delegate: self)
        do {
            try updater.start()
        } catch {
            // The app is misconfigured. Updates stay off.
            model?.updateNotice("Updates are off: \(error.localizedDescription)", kind: .error)
            return
        }
        self.updater = updater
        self.driver = driver
        NotificationCenter.default.addObserver(
            self, selector: #selector(showWaitingOffer), name: NSApplication.didBecomeActiveNotification, object: nil)
        // Sparkle changes both on the main thread.
        observations = [
            updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.canCheckForUpdates = updater.canCheckForUpdates }
            },
            updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.checksAutomatically = updater.automaticallyChecksForUpdates }
            },
        ]
    }

    func checkForUpdates() {
        updater?.checkForUpdates()
    }

    func setChecksAutomatically(_ on: Bool) {
        updater?.automaticallyChecksForUpdates = on
    }

    // MARK: Staying out of a show

    /// A download must not reach the installer mid-show (`ShowSafeUserDriver`).
    func captureStarted() {
        driver?.stopDownloadIfCapturing()
    }

    private func tell(_ notice: ShowSafeUserDriver.Notice) {
        switch notice {
        case .heldForQuit:
            model?.updateNotice(
                "Wilco is capturing, so it won't restart now. The update will be installed when you quit Wilco.",
                onScreen: true)
        case .readyForQuit:
            model?.updateNotice("An update will be installed when you quit Wilco")
        case .installRefused:
            model?.updateNotice(
                "Wilco doesn't install updates while capturing. After the show, choose Wilco › Check for Updates…",
                onScreen: true)
        case .downloadStopped:
            model?.updateNotice("The update download was stopped because capture started")
        case .failed(let reason):
            model?.updateNotice("The update failed: \(reason)", kind: .error)
        }
    }

    private func mayCheck(byUser: Bool) -> Bool {
        UpdateRules.mayCheck(
            byUser: byUser, now: .now, capturing: model?.isCapturing ?? true, lastCaptureStop: model?.lastCaptureStop)
    }

    /// Refuses a check, or its result, during a show. Sparkle counts a
    /// refused check as today's, so it is run again once things are quiet.
    private func refuseDuringShow(_ check: SPUUpdateCheck) throws {
        let byUser = check == .updates
        guard !mayCheck(byUser: byUser) else { return }
        if !byUser { checkWhenQuiet() }
        throw NSError(domain: "Wilco.Updater", code: 1, userInfo: [
            NSLocalizedDescriptionKey: "Wilco doesn't check for updates while capturing.",
        ])
    }

    /// An update found by a daily check is offered when the operator next
    /// comes to Wilco, unless that is during a show.
    @objc private func showWaitingOffer() {
        guard offerWaiting, mayCheck(byUser: false) else { return }
        offerWaiting = false
        // With an offer already waiting, this brings it to the front.
        updater?.checkForUpdates()
    }

    private func checkWhenQuiet() {
        guard retry == nil else { return }
        retry = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { return }
                guard self.mayCheck(byUser: false) else { continue }
                self.retry = nil
                if self.checksAutomatically { self.updater?.checkForUpdatesInBackground() }
                return
            }
        }
    }
}

extension Updater: SPUUpdaterDelegate {
    func updaterShouldPromptForPermissionToCheck(forUpdates updater: SPUUpdater) -> Bool {
        UpdateRules.mayAsk(
            // Sparkle's own record, set the first time its updater starts.
            openedBefore: UserDefaults.standard.bool(forKey: "SUHasLaunchedBefore"),
            capturing: model?.isCapturing ?? true,
            startsCaptureOnLaunch: GeneralPreferences.startsCaptureOnLaunch())
    }

    func updater(_ updater: SPUUpdater, mayPerform updateCheck: SPUUpdateCheck) throws {
        try refuseDuringShow(updateCheck)
    }

    /// Capture may have started while the check was under way.
    func updater(_ updater: SPUUpdater, shouldProceedWithUpdate updateItem: SUAppcastItem, updateCheck: SPUUpdateCheck) throws {
        try refuseDuringShow(updateCheck)
    }

    /// A second guard: `ShowSafeUserDriver` should already have held it.
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        !(model?.isCapturing ?? true)
    }
}

/// Sparkle would show a waiting offer the next time Wilco comes to the front,
/// even mid-show, so Wilco holds it instead (`showWaitingOffer`).
extension Updater: @MainActor SPUStandardUserDriverDelegate {
    var supportsGentleScheduledUpdateReminders: Bool { true }

    /// `immediateFocus` is true just after launch, or when the Mac has been
    /// idle a while: Sparkle shows the offer now, and capture is off.
    func standardUserDriverShouldHandleShowingScheduledUpdate(
        _ update: SUAppcastItem, andInImmediateFocus immediateFocus: Bool
    ) -> Bool {
        immediateFocus && mayCheck(byUser: false)
    }

    func standardUserDriverWillHandleShowingUpdate(
        _ handleShowingUpdate: Bool, forUpdate update: SUAppcastItem, state: SPUUserUpdateState
    ) {
        offerWaiting = !handleShowingUpdate
    }

    func standardUserDriverDidReceiveUserAttention(forUpdate update: SUAppcastItem) {
        offerWaiting = false
    }

    func standardUserDriverWillFinishUpdateSession() {
        offerWaiting = false
    }
}

struct CheckForUpdatesButton: View {
    let updater: Updater
    let model: AppModel

    var body: some View {
        Button("Check for Updates…", action: updater.checkForUpdates)
            .disabled(!updater.canCheckForUpdates || model.isCapturing)
    }
}
