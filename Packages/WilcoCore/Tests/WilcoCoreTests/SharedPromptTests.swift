import Foundation
import Testing
@testable import WilcoCore

@Suite("Shared prompt")
struct SharedPromptTests {
    private let main = UUID()
    private let other = UUID()

    /// Regression: the Save As New sheet opened and closed forever, because
    /// opening it made its window stop appearing active.
    @Test func staysOpenWhenItsWindowStopsAppearingActive() {
        var prompt = SharedPrompt()
        prompt.request()
        prompt.offer(to: main, appearsActive: true)
        #expect(prompt.isPresented(in: main))

        prompt.offer(to: main, appearsActive: false)
        #expect(prompt.isPresented(in: main))
    }

    @Test func onlyOneWindowShowsIt() {
        var prompt = SharedPrompt()
        prompt.request()
        prompt.offer(to: other, appearsActive: false)
        prompt.offer(to: main, appearsActive: true)
        // Clicking the other window mustn't open a second copy.
        prompt.offer(to: other, appearsActive: true)
        #expect(prompt.isPresented(in: main))
        #expect(!prompt.isPresented(in: other))
    }

    /// Asked for with Settings in front, or as the quit prompt closes.
    @Test func waitsForAWindowToBecomeActive() {
        var prompt = SharedPrompt()
        prompt.request()
        prompt.offer(to: main, appearsActive: false)
        #expect(!prompt.isPresented(in: main))
        prompt.offer(to: main, appearsActive: true)
        #expect(prompt.isPresented(in: main))
    }

    @Test func closesAndCanBeAskedForAgain() {
        var prompt = SharedPrompt()
        prompt.request()
        prompt.offer(to: main, appearsActive: true)
        prompt.dismissed(in: other)
        #expect(prompt.isPresented(in: main))

        prompt.dismissed(in: main)
        #expect(!prompt.isRequested)
        prompt.offer(to: main, appearsActive: true)
        #expect(!prompt.isPresented(in: main))

        prompt.request()
        prompt.offer(to: other, appearsActive: true)
        #expect(prompt.isPresented(in: other))
    }
}
