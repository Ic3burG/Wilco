import Sparkle

/// Sparkle's own update windows, kept out of a show. While capturing, no new
/// window opens, no download carries on, and no click restarts Wilco.
///
/// A finished download starts Sparkle's installer, which may ask for an
/// administrator's password. That prompt blocks the main thread, and cues
/// with it, so a download has to stop before it gets there.
@MainActor
final class ShowSafeUserDriver: SPUStandardUserDriver {
    enum Notice {
        /// The operator clicked. The update goes in when Wilco quits.
        case heldForQuit
        /// A download finished as capture began. Same outcome, nobody asked.
        case readyForQuit
        /// The operator clicked Install on an offer left open.
        case installRefused
        case downloadStopped
        case failed(String)
    }

    var isCapturing: () -> Bool = { true }
    var onNotice: (Notice) -> Void = { _ in }

    private var cancelDownload: (() -> Void)?
    private var downloadStopped = false

    // MARK: Results

    override func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard !isCapturing() else { return acknowledgement() }
        super.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
    }

    override func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard !isCapturing() else {
            onNotice(.failed(error.localizedDescription))
            return acknowledgement()
        }
        super.showUpdaterError(error, acknowledgement: acknowledgement)
    }

    override func showUpdateFound(
        with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        let waitsForQuit = state.stage == .installing
        super.showUpdateFound(
            with: appcastItem, state: state,
            reply: holding(reply, as: waitsForQuit ? .heldForQuit : .installRefused))
    }

    // MARK: Downloading

    override func showDownloadInitiated(cancellation: @escaping () -> Void) {
        cancelDownload = cancellation
        downloadStopped = false
        stopDownloadIfCapturing()
        guard !downloadStopped else { return }
        super.showDownloadInitiated(cancellation: cancellation)
    }

    override func showDownloadDidReceiveData(ofLength length: UInt64) {
        super.showDownloadDidReceiveData(ofLength: length)
        stopDownloadIfCapturing()
    }

    override func showDownloadDidStartExtractingUpdate() {
        cancelDownload = nil
        // Can still arrive if the download ended just as it was stopped. The
        // window it opens would have nothing to close it.
        guard !downloadStopped else { return }
        super.showDownloadDidStartExtractingUpdate()
    }

    override func dismissUpdateInstallation() {
        cancelDownload = nil
        super.dismissUpdateInstallation()
    }

    /// Also called the moment capture starts, for a download that has stalled.
    func stopDownloadIfCapturing() {
        guard isCapturing(), let cancel = cancelDownload else { return }
        cancelDownload = nil
        downloadStopped = true
        onNotice(.downloadStopped)
        cancel()
    }

    // MARK: Restarting

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard !isCapturing() else {
            onNotice(.readyForQuit)
            return reply(.dismiss)
        }
        super.showReady(toInstallAndRelaunch: holding(reply, as: .heldForQuit))
    }

    /// Shown when a quit was cancelled, with a button to try it again.
    override func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void
    ) {
        super.showInstallingUpdate(withApplicationTerminated: applicationTerminated) { [weak self] in
            guard let self else { return }
            if self.isCapturing() { self.onNotice(.heldForQuit) } else { retryTerminatingApplication() }
        }
    }

    /// Turns Install into Later while capturing. If Sparkle's installer is
    /// already waiting for Wilco to quit, the update still goes in then.
    private func holding(
        _ reply: @escaping (SPUUserUpdateChoice) -> Void, as notice: Notice
    ) -> (SPUUserUpdateChoice) -> Void {
        { [weak self] choice in
            guard choice == .install, self?.isCapturing() ?? true else { return reply(choice) }
            self?.onNotice(notice)
            reply(.dismiss)
        }
    }
}
