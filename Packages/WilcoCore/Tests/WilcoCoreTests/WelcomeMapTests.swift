import Foundation
import Testing
@testable import WilcoCore

@Suite("Welcome map")
struct WelcomeMapTests {
    private func freshDefaults() -> UserDefaults {
        UserDefaults(suiteName: "WelcomeMapTests.\(UUID())")!
    }

    @Test func sevenPagesInOrder() {
        #expect(WelcomeMap.pages.map(\.title) == [
            "Welcome to Wilco", "Show device & sidebar", "Inspector",
            "Transcript & Matrix", "Toolbar & status bar", "Speech models", "Rules & destinations",
        ])
        #expect(WelcomeMap.pages.map(\.id) == Array(0..<7))
    }

    @Test func everyBlockHasExactlyOnePage() {
        for block in WelcomeMap.Block.allCases {
            #expect(WelcomeMap.pages.filter { $0.block == block }.count == 1, "\(block)")
        }
        #expect(WelcomeMap.pages[0].block == nil)
        #expect(WelcomeMap.pageIndex(for: .speechModels) == 5)
    }

    @Test func onlyTheModelsPageOpensSettings() {
        #expect(WelcomeMap.pages.compactMap(\.settingsPage) == [.speechModels])
    }

    @Test func pagesAreShort() {
        for page in WelcomeMap.pages {
            #expect((1...5).contains(page.bullets.count), "\(page.title)")
            #expect(page.summary.count <= 110, "\(page.title)")
            for bullet in page.bullets { #expect(bullet.count <= 90, "\(bullet)") }
        }
    }

    @Test func everyPageLinksToARealGuideHeading() throws {
        let lines = Set(try GuideCoverageTests.markdown(.userGuide).components(separatedBy: "\n"))
        for page in WelcomeMap.pages {
            #expect(lines.contains("# \(page.guideHeading)") || lines.contains("## \(page.guideHeading)"),
                    "No heading “\(page.guideHeading)” in UserGuide.md")
        }
        #expect(WelcomeMap.pages[5].guideAnchor == "install-a-speech-model")
    }

    @Test func guideMentionsTheHelpItem() throws {
        #expect(try GuideCoverageTests.markdown(.userGuide).contains("Help › Welcome to Wilco"))
    }

    @Test func opensOnEveryLaunchUntilTurnedOff() {
        let defaults = freshDefaults()
        #expect(WelcomeMap.showsOnLaunch(in: defaults))
        #expect(WelcomeMap.opensAutomatically(in: defaults, capturing: false))
        #expect(WelcomeMap.opensAutomatically(in: defaults, capturing: false))
    }

    @Test func doesNotOpenOnceTurnedOff() {
        let defaults = freshDefaults()
        defaults.set(false, forKey: WelcomeMap.showsOnLaunchKey)
        #expect(!WelcomeMap.showsOnLaunch(in: defaults))
        #expect(!WelcomeMap.opensAutomatically(in: defaults, capturing: false))
    }

    @Test func showsOnLaunchIsInTheSettingsIndex() {
        #expect(SettingsIndex.entries.contains { $0.title == "Show Welcome Map When Wilco Opens" && $0.page == .general })
    }

    @Test func doesNotOpenWhenCaptureStartsOnLaunch() {
        let defaults = freshDefaults()
        defaults.set(true, forKey: GeneralPreferences.startsCaptureOnLaunchKey)
        #expect(!WelcomeMap.opensAutomatically(in: defaults, capturing: false))
    }

    /// The move-to-Applications notice comes first; the map waits for the
    /// first launch from Applications.
    @Test func waitsWhileTheMoveNoticeIsDue() {
        let defaults = freshDefaults()
        #expect(!WelcomeMap.opensAutomatically(in: defaults, capturing: false, asksToMove: true))
        #expect(WelcomeMap.opensAutomatically(in: defaults, capturing: false, asksToMove: false))
    }

    @Test func doesNotOpenWhileCapturing() {
        #expect(!WelcomeMap.opensAutomatically(in: freshDefaults(), capturing: true))
    }
}
