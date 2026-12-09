import Foundation

/// The first-launch map of Wilco's window: one short page per area, each
/// linked to its section of the user guide. The text is built in; nothing
/// here comes from a show or from speech.
public enum WelcomeMap {
    /// An area of the drawing. `toolbar` covers the toolbar and the status bar.
    public enum Block: String, CaseIterable, Sendable {
        case sidebar, inspector, transcript, toolbar, speechModels, rules
    }

    public struct Page: Sendable, Equatable, Identifiable {
        /// Position in `pages`, from 0.
        public let id: Int
        public let title: String
        public let summary: String
        public let bullets: [String]
        /// The exact heading text in `UserGuide.md`.
        public let guideHeading: String
        /// The area highlighted on the drawing; nil highlights nothing.
        public let block: Block?
        /// A Settings page the map can open directly.
        public let settingsPage: SettingsPage?

        public var guideAnchor: String { GuidePage.slug(guideHeading) }
    }

    public static let pages: [Page] = [
        Page(
            id: 0, title: "Welcome to Wilco",
            summary: "Wilco listens to your comms, writes down what is said, and can fire cues when it hears the right words.",
            bullets: [
                "Click a block on the map, or use ← and →, to see what each part does.",
                "Everything runs on this Mac. No audio leaves it.",
                "Open this again from Help › Welcome to Wilco, or from Settings › General.",
            ],
            guideHeading: "Your first show", block: nil, settingsPage: nil),
        Page(
            id: 1, title: "Show device & sidebar",
            summary: "Pick your interface, then add a channel for each comms line.",
            bullets: [
                "Choose the show device in the menu at the top of the sidebar.",
                "Press ⌘N or click + for each channel. ⇧⌘N makes a group.",
                "Drag channels to reorder them or to put them in a group.",
                "A moving bar is the level. A cable with a slash means not patched.",
            ],
            guideHeading: "Choose the show device", block: .sidebar, settingsPage: nil),
        Page(
            id: 2, title: "Inspector",
            summary: "Click a channel to patch it and choose how it is transcribed.",
            bullets: [
                "Hardware Channel picks the input that feeds the channel.",
                "Device gives one channel a different interface.",
                "Engine and Language choose how speech becomes text.",
                "Mute transcription keeps the meter but stops writing words.",
            ],
            guideHeading: "Inspector", block: .inspector, settingsPage: nil),
        Page(
            id: 3, title: "Transcript & Matrix",
            summary: "What was said, on every channel, as it happens.",
            bullets: [
                "Italic words are still being heard. The finished line replaces them.",
                "Click a channel's button above the transcript to show only it.",
                "Matrix gives each channel or group its own column.",
            ],
            guideHeading: "Transcript and channel matrix", block: .transcript, settingsPage: nil),
        Page(
            id: 4, title: "Toolbar & status bar",
            summary: "Start the show, and keep an eye on your devices while it runs.",
            bullets: [
                "Start and Stop capture. Show Report opens the report afterwards.",
                "Configurations saves and loads whole show setups (⇧⌘O).",
                "The status bar shows each device: green is capturing, orange is reconnecting.",
            ],
            guideHeading: "Status bar and Activity", block: .toolbar, settingsPage: nil),
        Page(
            id: 5, title: "Speech models",
            summary: "A speech model turns sound into text on this Mac. Most are a download.",
            bullets: [
                "Dictation uses the model macOS already has.",
                "Long-form needs one model per language.",
                "Parakeet is about 600 MB. Whisper is 75 MB to about 3 GB.",
                "Download before show day, while you have a good connection.",
            ],
            guideHeading: "Install a speech model", block: .speechModels, settingsPage: .speechModels),
        Page(
            id: 6, title: "Rules & destinations",
            summary: "Turn a call such as “go” into a cue.",
            bullets: [
                "Settings › Destinations: where cues go, by OSC, MIDI or webhook.",
                "Settings › Rules & Highlights: the words to listen for.",
                "Rules use finished lines only.",
                "Activity in the sidebar shows what each rule did.",
            ],
            guideHeading: "Make and test a rule", block: .rules, settingsPage: nil),
    ]

    /// The page that explains `block`.
    public static func pageIndex(for block: Block) -> Int {
        pages.firstIndex { $0.block == block } ?? 0
    }

    /// Settings › General › Show welcome map when Wilco opens, and the map's
    /// own "Don't show this again on launch" box (its opposite). Kept in this
    /// Mac's preferences; a show file can't set it.
    public static let showsOnLaunchKey = "welcome.showsOnLaunch"
    public static let showsOnLaunchDefault = true

    public static func showsOnLaunch(in defaults: UserDefaults = .standard) -> Bool {
        defaults.object(forKey: showsOnLaunchKey) as? Bool ?? showsOnLaunchDefault
    }

    /// Whether the map should open by itself as Wilco opens: while the
    /// setting is on, and never when capture is running or set to start as
    /// Wilco opens. When the move-to-Applications notice is due
    /// (`asksToMove`), the map waits rather than stack a second sheet.
    public static func opensAutomatically(
        in defaults: UserDefaults = .standard, capturing: Bool, asksToMove: Bool = false
    ) -> Bool {
        showsOnLaunch(in: defaults)
            && !GeneralPreferences.startsCaptureOnLaunch(in: defaults)
            && !capturing
            && !asksToMove
    }
}
