import SwiftUI
import WilcoCore

/// The one-line summary at the top of each Settings page, so a newcomer can
/// tell what the page is for before reading its controls. The page's name
/// is in the title bar, as in System Settings.
struct SettingsPageHeader: View {
    let page: SettingsPage

    var body: some View {
        HStack(alignment: .center) {
            Text(page.summary)
                .foregroundStyle(.secondary)
            Spacer(minLength: 8)
            if let guide = page.guide {
                HelpLink(action: guide.open)
                    .help("Open “\(guide.title)”")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 20)
        .padding(.top, 12)
    }
}

extension SettingsPage {
    /// The guide the page's ? button opens, if it has one.
    var guide: Guide? {
        switch self {
        case .destinations, .rules: .osc
        default: nil
        }
    }

    var summary: String {
        switch self {
        case .audio: "Where this show's sound comes from."
        case .speech: "How this show's channels are transcribed."
        case .destinations: "Consoles and machines rules can send to."
        case .rules: "What happens when a phrase is heard."
        case .markers: "Run-of-show moments the report picks out."
        case .general: "How Wilco behaves on this Mac."
        case .appearance: "How the transcript looks on this Mac."
        case .speechModels: "Downloads shared by every show on this Mac."
        case .learning: "Clips Wilco keeps to learn from your shows."
        case .sharing: "Let people on this network read the transcript in a browser."
        }
    }
}
