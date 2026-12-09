import AppKit
import WilcoCore

extension Guide {
    /// Opens the page in the default browser. It is shown there rather than
    /// in a Wilco window, so the app never renders markup.
    func open() {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "html") else { return }
        NSWorkspace.shared.open(url)
    }

    /// Opens the page at one section. Handing a `file://` URL to
    /// `NSWorkspace.open(_:)` can drop its `#fragment`, so the URL goes to the
    /// default browser directly; without one, the page opens at the top.
    func open(anchor: String) {
        guard let page = Bundle.main.url(forResource: rawValue, withExtension: "html"),
              var components = URLComponents(url: page, resolvingAgainstBaseURL: false) else { return }
        components.fragment = anchor
        guard let url = components.url,
              let browser = NSWorkspace.shared.urlForApplication(toOpen: URL(string: "https://example.invalid")!)
        else { return open() }
        NSWorkspace.shared.open([url], withApplicationAt: browser, configuration: NSWorkspace.OpenConfiguration())
    }
}
