import Foundation
import Testing
@testable import WilcoCore

/// The user guide covers every setting, so a new one can't ship undocumented.
/// This finds missing settings; it can't tell whether an explanation is right.
@Suite("Guide coverage")
struct GuideCoverageTests {
    struct Section {
        var part = ""
        var heading: String
        var lines: [String] = []
        var text: String { lines.joined(separator: "\n") }
    }

    /// The guide's `##` sections, in order, outside fenced code.
    static func sections(of markdown: String) -> [Section] {
        var sections: [Section] = []
        var part = ""
        var inCode = false
        for line in markdown.components(separatedBy: "\n") {
            if line.hasPrefix("```") { inCode.toggle() }
            if !inCode, line.hasPrefix("## ") {
                sections.append(Section(part: part, heading: String(line.dropFirst(3))))
            } else if !inCode, line.hasPrefix("# ") {
                part = String(line.dropFirst(2))
            } else if !sections.isEmpty {
                sections[sections.count - 1].lines.append(line)
            }
        }
        return sections
    }

    /// Settings pages with no section, and settings not named in their own
    /// page's section.
    static func missing(from markdown: String) -> [String] {
        let sections = sections(of: markdown)
        return SettingsPage.allCases.flatMap { page -> [String] in
            guard let section = sections.first(where: { $0.heading == page.guideHeading }) else {
                return ["a section called “\(page.guideHeading)”"]
            }
            return SettingsIndex.entries
                .filter { $0.page == page && !section.text.localizedCaseInsensitiveContains($0.title) }
                .map { "“\($0.title)” in “\(page.guideHeading)”" }
        }
    }

    static func markdown(_ guide: Guide) throws -> String {
        try String(contentsOf: GuidePageTests.root.appending(path: "docs/\(guide.rawValue).md"), encoding: .utf8)
    }

    // MARK: User guide

    @Test func everySettingIsInTheUserGuide() throws {
        let missing = Self.missing(from: try Self.markdown(.userGuide))
        #expect(missing.isEmpty, "docs/UserGuide.md needs: \(missing.joined(separator: ", "))")
    }

    @Test func settingsSectionsAreInSidebarOrder() throws {
        let headings = Self.sections(of: try Self.markdown(.userGuide)).map(\.heading)
        #expect(headings.filter { $0.hasPrefix("Settings: ") } == SettingsPage.allCases.map(\.guideHeading))
    }

    @Test func aSettingInTheWrongSectionIsMissing() {
        let missing = Self.missing(from: "## Settings: Audio\n\nTheme\n\n## Settings: Appearance\n\nText Size\n")
        #expect(missing.contains("“Theme” in “Settings: Appearance”"))
        #expect(!missing.contains("“Text Size” in “Settings: Appearance”"))
    }

    // MARK: Quick answers

    static func problems() throws -> [Section] {
        sections(of: try markdown(.quickAnswers)).filter { $0.part == "Right now" }
    }

    /// Numbered steps, each joined with its indented continuation lines.
    static func steps(in section: Section) -> [String] {
        var steps: [String] = []
        for line in section.lines {
            if let range = line.range(of: #"^\d+\. "#, options: .regularExpression) {
                steps.append(String(line[range.upperBound...]))
            } else if line.hasPrefix("   "), !steps.isEmpty {
                steps[steps.count - 1] += " " + line.trimmingCharacters(in: .whitespaces)
            }
        }
        return steps
    }

    @Test func quickAnswersAreShort() throws {
        let problems = try Self.problems()
        #expect(problems.count >= 8)
        for problem in problems {
            let steps = Self.steps(in: problem)
            #expect((1...3).contains(steps.count), "“\(problem.heading)” has \(steps.count) steps")
            for step in steps {
                #expect(step.count <= 160, "“\(problem.heading)”: “\(step)” is \(step.count) characters")
            }
        }
    }

    @Test func quickAnswersLinkOn() throws {
        for problem in try Self.problems() {
            #expect(problem.text.contains("](UserGuide.md#") || problem.text.contains("](OSC.md#"),
                    "“\(problem.heading)” doesn't link to the full explanation")
        }
    }

    @Test func checklistIsShort() throws {
        let checklist = try #require(Self.sections(of: try Self.markdown(.quickAnswers)).first { $0.heading == "Checklist" })
        let lines = checklist.lines.filter { $0.hasPrefix("- ") || $0.first?.isNumber == true }
        #expect((1...8).contains(lines.count))
    }
}
