import Foundation
import Testing
@testable import WilcoCore

/// Every labelled control on a Settings screen is named in bold in its page's
/// section of the user guide. Reads the screens themselves, because the
/// settings index is kept by hand. It can't see labels built at run time.
@Suite("Guide names every control")
struct GuideControlTests {
    /// The page each screen's file belongs to. Add new files here.
    static let pages: [String: SettingsPage] = [
        "SettingsView": .audio,
        "SpeechSettingsView": .speech,
        "FixUpsSection": .speech,
        "DestinationSettingsView": .destinations,
        "AutomationSettingsView": .rules,
        "ActionEditor": .rules,
        "MarkerSettingsView": .markers,
        "MarkerPresetsMenu": .markers,
        "GeneralSettingsView": .general,
        "LookAndFeelSettingsView": .appearance,
        "SpeechModelsSettingsView": .speechModels,
        "LearningSettingsView": .learning,
        "SharingSettingsView": .sharing,
    ]

    /// Files that show no settings.
    static let withoutSettings: Set<String> = [
        "LoginItem", "ModelInstaller", "SettingsPageHeader", "SettingsSidebar", "UnifiedToolbarWindow",
    ]

    /// Labels that only report something, so there is nothing to set.
    static let readouts: Set<String> = [
        "Using", "Voters installed", "Voice grouping", "State", "Download",
        "macOS needs you to allow Wilco in Login Items.",
    ]

    /// The literal labels of a file's controls, without its readouts.
    static func labels(in source: String) -> Set<String> {
        let control = /\b(?:Toggle|\w*Picker|TextField|SecureField|TextEditor|Stepper|Slider|LabeledContent|number)\(\s*(?:title:\s*)?"([^"\\]+)"/
        return Set(source.matches(of: control).map { String($0.1) }).subtracting(readouts)
    }

    static func undocumented(_ labels: Set<String>, on page: SettingsPage, in markdown: String) -> [String] {
        let section = GuideCoverageTests.sections(of: markdown).first { $0.heading == page.guideHeading }?.text ?? ""
        return labels.filter { !section.localizedCaseInsensitiveContains("**\($0)**") }.sorted()
    }

    static func files() throws -> [URL] {
        let folder = GuidePageTests.root.appending(path: "Wilco/Settings")
        let found = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)
        return (found?.allObjects as? [URL] ?? []).filter { $0.pathExtension == "swift" }
    }

    @Test func everyControlIsInTheUserGuide() throws {
        let markdown = try GuideCoverageTests.markdown(.userGuide)
        var found = 0
        for file in try Self.files() {
            guard let page = Self.pages[file.deletingPathExtension().lastPathComponent] else { continue }
            let labels = Self.labels(in: try String(contentsOf: file, encoding: .utf8))
            found += labels.count
            let missing = Self.undocumented(labels, on: page, in: markdown)
            #expect(missing.isEmpty, "“\(page.guideHeading)” in docs/UserGuide.md needs in bold: \(missing.joined(separator: ", "))")
        }
        #expect(found > 30, "The test no longer finds the controls")
    }

    @Test func everyFileIsAssignedToAPage() throws {
        let names = Set(try Self.files().map { $0.deletingPathExtension().lastPathComponent })
        #expect(names == Set(Self.pages.keys).union(Self.withoutSettings),
                "Give each file in Wilco/Settings its page, or list it as having no settings")
        #expect(Set(Self.pages.values) == Set(SettingsPage.allCases))
    }

    @Test func labelsAreFound() {
        let source = """
            Toggle("One", isOn: $a)
            Stepper(
                "Two", value: $b)
            DevicePicker(
                title: "Three")
            LabeledContent("Using", value: "x")
            """
        #expect(Self.labels(in: source) == ["One", "Two", "Three"])
    }

    @Test func aPassingMentionOrAnotherSectionIsNotEnough() {
        let markdown = "## Settings: Audio\n\nThe port. **Gain**\n\n## Settings: Sharing\n\n**Port**\n"
        #expect(Self.undocumented(["Port", "Gain"], on: .audio, in: markdown) == ["Port"])
    }
}
