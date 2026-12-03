import AppKit
import WilcoCore

extension Guide {
    /// Opens the page in the default browser. It is shown there rather than
    /// in a Wilco window, so the app never renders markup.
    func open() {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "html") else { return }
        NSWorkspace.shared.open(url)
    }
}
