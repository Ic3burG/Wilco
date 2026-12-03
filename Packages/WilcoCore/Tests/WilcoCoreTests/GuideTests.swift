import Testing
@testable import WilcoCore

@Suite("Guides")
struct GuideTests {
    @Test func helpMenuOrder() {
        #expect(Guide.allCases == [.userGuide, .quickAnswers, .osc])
    }

    @Test func titles() {
        #expect(Guide.allCases.map(\.title)
            == ["Wilco User Guide", "Show-Day Quick Answers", "Using OSC with Wilco"])
    }

    @Test func oscPagesOpenTheOSCGuideAndTheRestTheUserGuide() {
        for page in SettingsPage.allCases {
            let expected: Guide = page == .destinations || page == .rules ? .osc : .userGuide
            #expect(page.guide == expected)
        }
    }

    @Test func settingsSectionHeadings() {
        #expect(SettingsPage.speechModels.guideHeading == "Settings: Speech Models")
        #expect(GuidePage.slug(SettingsPage.rules.guideHeading) == "settings-rules--highlights")
    }
}
