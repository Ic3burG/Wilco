/// User guides shipped inside the app, in Help menu order. Each page is made
/// from `docs/<rawValue>.md` by `GuidePage` and kept current by
/// `GuidePageTests`.
public enum Guide: String, CaseIterable, Sendable {
    case userGuide = "UserGuide"
    case quickAnswers = "QuickAnswers"
    case osc = "OSC"

    public var title: String {
        switch self {
        case .userGuide: "Wilco User Guide"
        case .quickAnswers: "Show-Day Quick Answers"
        case .osc: "Using OSC with Wilco"
        }
    }
}

extension SettingsPage {
    /// The guide the page's ? button opens. It opens at the top, because
    /// browsers drop a `#section` when an app opens a file.
    public var guide: Guide {
        switch self {
        case .destinations, .rules: .osc
        default: .userGuide
        }
    }

    /// The heading of the page's section in the user guide.
    public var guideHeading: String { "Settings: \(title)" }
}
