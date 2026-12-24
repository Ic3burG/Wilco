import Foundation
import Testing
@testable import WilcoCore

@Suite("Update rules")
struct UpdateRulesTests {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    func mayCheck(byUser: Bool = false, capturing: Bool = false, stopped secondsAgo: TimeInterval? = nil) -> Bool {
        UpdateRules.mayCheck(byUser: byUser, now: now, capturing: capturing,
                             lastCaptureStop: secondsAgo.map { now.addingTimeInterval(-$0) })
    }

    @Test func nothingIsCheckedWhileCapturing() {
        #expect(!mayCheck(capturing: true))
        #expect(!mayCheck(byUser: true, capturing: true))
        #expect(!mayCheck(capturing: true, stopped: 86_400))
    }

    @Test func aDailyCheckWaitsOutAnIntermission() {
        #expect(mayCheck())
        #expect(!mayCheck(stopped: 0))
        #expect(!mayCheck(stopped: 599))
        #expect(mayCheck(stopped: 600))
    }

    @Test func theOperatorCanCheckRightAfterStopping() {
        #expect(mayCheck(byUser: true, stopped: 1))
    }

    @Test func aClockSetBackDoesNotBlockChecks() {
        #expect(mayCheck(stopped: -86_400))
    }

    @Test func permissionIsAskedOnlyWhenSomeoneIsThere() {
        #expect(UpdateRules.mayAsk(openedBefore: true, capturing: false, startsCaptureOnLaunch: false))
        #expect(!UpdateRules.mayAsk(openedBefore: false, capturing: false, startsCaptureOnLaunch: false))
        #expect(!UpdateRules.mayAsk(openedBefore: true, capturing: true, startsCaptureOnLaunch: false))
        #expect(!UpdateRules.mayAsk(openedBefore: true, capturing: false, startsCaptureOnLaunch: true))
    }

    @Test func aShowIsNeverRestarted() {
        #expect(UpdateRules.restart(capturing: false, alreadyHeld: false) == .now)
        #expect(UpdateRules.restart(capturing: false, alreadyHeld: true) == .now)
        #expect(UpdateRules.restart(capturing: true, alreadyHeld: false) == .whenQuitting)
        #expect(UpdateRules.restart(capturing: true, alreadyHeld: true) == .refuse)
    }
}
