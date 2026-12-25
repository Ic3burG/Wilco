import Sparkle

/// Sparkle's own update windows, kept out of a show. While capturing, no
/// result, error or "ready to install" window opens, and no click restarts
/// Wilco: the update goes in when the operator quits instead.
///
/// Every restart Sparkle can ask for passes through here.
@MainActor
final class ShowSafeUserDriver: SPUStandardUserDriver {
    var isCapturing: () -> Bool = { true }
    /// An update is waiting for a quit. `clicked`: the operator just asked
    /// for it, rather than a download finishing by itself.
    var onHeld: (_ clicked: Bool) -> Void = { _ in }

    override func showUpdateNotFoundWithError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard !isCapturing() else { return acknowledgement() }
        super.showUpdateNotFoundWithError(error, acknowledgement: acknowledgement)
    }

    override func showUpdaterError(_ error: any Error, acknowledgement: @escaping () -> Void) {
        guard !isCapturing() else { return acknowledgement() }
        super.showUpdaterError(error, acknowledgement: acknowledgement)
    }

    /// An update already downloaded goes straight to installing from here.
    override func showUpdateFound(
        with appcastItem: SUAppcastItem, state: SPUUserUpdateState, reply: @escaping (SPUUserUpdateChoice) -> Void
    ) {
        let restarts = state.stage == .installing
        super.showUpdateFound(with: appcastItem, state: state, reply: restarts ? holding(reply) : reply)
    }

    override func showReady(toInstallAndRelaunch reply: @escaping (SPUUserUpdateChoice) -> Void) {
        guard !isCapturing() else {
            onHeld(false)
            return reply(.dismiss)
        }
        super.showReady(toInstallAndRelaunch: holding(reply))
    }

    /// Shown when a quit was cancelled, with a button to try it again.
    override func showInstallingUpdate(
        withApplicationTerminated applicationTerminated: Bool, retryTerminatingApplication: @escaping () -> Void
    ) {
        super.showInstallingUpdate(withApplicationTerminated: applicationTerminated) { [weak self] in
            guard let self else { return }
            if self.isCapturing() { self.onHeld(true) } else { retryTerminatingApplication() }
        }
    }

    /// Sparkle's installer is already waiting for Wilco to quit, so
    /// dismissing leaves the update to go in then.
    private func holding(_ reply: @escaping (SPUUserUpdateChoice) -> Void) -> (SPUUserUpdateChoice) -> Void {
        { [weak self] choice in
            guard choice == .install, self?.isCapturing() ?? true else { return reply(choice) }
            self?.onHeld(true)
            reply(.dismiss)
        }
    }
}
