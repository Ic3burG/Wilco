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
    @ObservationIgnored private var controller: SPUStandardUpdaterController?
    @ObservationIgnored private var observations: [NSKeyValueObservation] = []
    @ObservationIgnored private var retry: Task<Void, Never>?
    @ObservationIgnored private var heldForQuit = false

    private(set) var canCheckForUpdates = false
    private(set) var checksAutomatically = false

    /// Whether this build updates itself at all.
    var isAvailable: Bool { controller != nil }

    init(model: AppModel) {
        self.model = model
        super.init()
        #if !DEBUG
        start()
        #endif
    }

    private func start() {
        let key = Bundle.main.object(forInfoDictionaryKey: "SUPublicEDKey") as? String
        guard let key, !key.isEmpty else { return }
        let controller = SPUStandardUpdaterController(
            startingUpdater: true,
            updaterDelegate: self,
            userDriverDelegate: nil
        )
        self.controller = controller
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

struct CheckForUpdatesButton: View {
    let updater: Updater
    let model: AppModel

    var body: some View {
        Button("Check for Updates…", action: updater.checkForUpdates)
            .disabled(!updater.canCheckForUpdates || model.isCapturing)
    }
}
