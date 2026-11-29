import AppKit

/// User guides shipped inside the app, so they open without a network.
/// Each page is made from `docs/<name>.md` by `GuidePage` and kept current
/// by `GuidePageTests`.
enum Guide: String, CaseIterable {
    case osc = "OSC"

    var title: String {
        switch self {
        case .osc: "Using OSC with Wilco"
        }
    }

    /// Opens the page in the default browser. It's shown there rather than
    /// in a Wilco window, so the app never renders markup.
    func open() {
        guard let url = Bundle.main.url(forResource: rawValue, withExtension: "html") else { return }
        NSWorkspace.shared.open(url)
    }
}
