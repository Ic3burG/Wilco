import AppKit
import WilcoCore

/// Once per launch, tells the user to move Wilco into Applications when it
/// is running from the disk image or from a translocated download.
///
/// It only explains; it never copies or moves the app itself. Moving it in
/// code would mean writing into /Applications and clearing the download's
/// quarantine flag, which is the user's call to make in Finder.
@MainActor
enum InstallLocationNotice {
    static let dontShowKey = "InstallLocationNotice.dontShow"
    private static var shown = false

    /// Whether this launch shows (or showed) the notice. The welcome map
    /// waits on such a launch rather than stack a second sheet.
    static func isDue(defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: dontShowKey) && currentLocation().asksToMove
    }

    private static func currentLocation() -> InstallLocation {
        let bundle = Bundle.main.bundleURL
        let readOnly = (try? bundle.resourceValues(forKeys: [.volumeIsReadOnlyKey]))?.volumeIsReadOnly ?? false
        return InstallLocation.classify(
            bundlePath: bundle.path,
            homeDirectory: FileManager.default.homeDirectoryForCurrentUser.path,
            isOnReadOnlyVolume: readOnly
        )
    }

    static func showIfNeeded(defaults: UserDefaults = .standard) {
        guard !shown, !defaults.bool(forKey: dontShowKey) else { return }
        guard let notice = currentLocation().notice else { return }
        shown = true

        let alert = NSAlert()
        alert.messageText = notice.title
        alert.informativeText = notice.text
        alert.addButton(withTitle: "Quit and Show Applications")
        alert.addButton(withTitle: "Keep Using")
        alert.showsSuppressionButton = true
        alert.suppressionButton?.title = "Don't show this again"

        let finish: (NSApplication.ModalResponse) -> Void = { response in
            if alert.suppressionButton?.state == .on {
                defaults.set(true, forKey: dontShowKey)
            }
            guard response == .alertFirstButtonReturn else { return }
            NSWorkspace.shared.open(URL(fileURLWithPath: "/Applications", isDirectory: true))
            NSApplication.shared.terminate(nil)
        }
        if let window = NSApplication.shared.mainWindow ?? NSApplication.shared.windows.first(where: \.isVisible) {
            alert.beginSheetModal(for: window, completionHandler: finish)
        } else {
            finish(alert.runModal())
        }
    }
}
