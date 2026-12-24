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
    private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var heldForQuit = false
    @ObservationIgnored private var offerWaiting = false

    private(set) var canCheckForUpdates = false
    private(set) var checksAutomatically = false

    /// Whether this build updates itself at all.
    var isAvailable: Bool { controller != nil }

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
        guard controller == nil else { return }
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        guard let key, !key.isEmpty else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: self
        )
        self.controller = controller
        NotificationCenter.default.addObserver(
            self, selector: #selector(showWaitingOffer), name: NSApplication.didBecomeActiveNotification, object: nil)
        // Sparkle changes both on the main thread.
        observations = [
            controller.updater.observe(\.canCheckForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.canCheckForUpdates = updater.canCheckForUpdates }
            },
            controller.updater.observe(\.automaticallyChecksForUpdates, options: [.initial, .new]) { [weak self] updater, _ in
                MainActor.assumeIsolated { self?.checksAutomatically = updater.automaticallyChecksForUpdates }
            },
        ]
    }

    func checkForUpdates() {
        controller?.checkForUpdates(nil)
    }

    func setChecksAutomatically(_ on: Bool) {
        controller?.updater.automaticallyChecksForUpdates = on
    }

    // MARK: Staying out of a show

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
        controller?.updater.checkForUpdates()
    }

    private func checkWhenQuiet() {
        guard retry == nil else { return }
        retry = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                guard let self else { return }
                guard self.mayCheck(byUser: false) else { continue }
                self.retry = nil
                if self.checksAutomatically { self.controller?.updater.checkForUpdatesInBackground() }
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

    /// Asked on every click of Install and Relaunch, before the method below.
    func updaterShouldRelaunchApplication(_ updater: SPUUpdater) -> Bool {
        UpdateRules.restart(capturing: model?.isCapturing ?? true, alreadyHeld: heldForQuit) != .refuse
    }

    /// Sparkle asks this once per update. The handler is dropped on purpose:
    /// the installer is already waiting for Wilco to quit, and finishes then.
    func updater(
        _ updater: SPUUpdater, shouldPostponeRelaunchForUpdate item: SUAppcastItem,
        untilInvokingBlock installHandler: @escaping () -> Void
    ) -> Bool {
        guard UpdateRules.restart(capturing: model?.isCapturing ?? true, alreadyHeld: heldForQuit) == .whenQuitting
        else { return false }
        heldForQuit = true
        model?.lastMessage = "Wilco is capturing, so it won't restart now. The update will be installed when you quit Wilco."
        return true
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
