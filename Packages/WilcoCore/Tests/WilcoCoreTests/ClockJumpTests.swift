import Foundation
import Testing
@testable import WilcoCore

/// The wall clock can step: a network time correction, someone setting the
/// Mac's time by hand, a Mac that slept with a flat clock battery. Cue
/// cooldowns therefore run on a clock that never goes backwards. Timers that
/// still use the wall clock must do something sensible when "now" is earlier
/// than the time they saved: nothing that guards access stays open longer.
@Suite("Clock jumps")
struct ClockJumpTests {
    let t0 = Date(timeIntervalSince1970: 1_800_000_000)
    static let steps: [TimeInterval] = [-0.5, -61, -3_600, -86_400 * 365]

    // MARK: Cue cooldowns

    private func showWithGoRule(cooldown: Double = 5) -> (ShowDocument, UUID) {
        var show = ShowDocument()
        show.addChannel()
        show.rules = [AutomationRule(name: "GO", phrases: ["go"], cooldown: cooldown)]
        return (show, show.channels[0].id)
    }

    /// Cooldowns are timed on the monotonic clock, so a wall-clock step can
    /// neither silence a rule nor let one spoken "go" fire twice.
    @Test func cooldownsRunOnTheMonotonicClock() {
        let (show, channel) = showWithGoRule()
        var evaluator = AutomationEvaluator()
        let start = ContinuousClock.now
        #expect(evaluator.evaluate(text: "Lights go", channelID: channel, in: show, at: start).count == 1)
        #expect(evaluator.evaluate(text: "Lights go", channelID: channel, in: show, at: start + .seconds(4.9)).isEmpty)
        #expect(evaluator.evaluate(text: "Sound go", channelID: channel, in: show, at: start + .seconds(5)).count == 1)
    }

    /// Cooldowns come from show files; no value may trap the comparison.
    @Test(arguments: [0, -1e300, 1e300, .nan, .infinity, Double(Int64.max)] as [Double])
    func absurdCooldownsNeverTrap(_ cooldown: Double) {
        let (show, channel) = showWithGoRule(cooldown: cooldown)
        var evaluator = AutomationEvaluator()
        let start = ContinuousClock.now
        #expect(evaluator.evaluate(text: "go", channelID: channel, in: show, at: start).count == 1)
        _ = evaluator.evaluate(text: "go", channelID: channel, in: show, at: start + .seconds(1))
    }

    // MARK: Viewer pairing

    private func openedPairing() -> ViewerPairing {
        var pairing = ViewerPairing()
        pairing.open(code: "K7RM2QX0", now: t0)
        return pairing
    }

    /// The pairing window is a security boundary: it lets a browser ask to
    /// join. A clock set back must close it, not keep it open for an hour.
    @Test(arguments: steps)
    func pairingWindowClosesWhenTheClockStepsBack(_ step: TimeInterval) {
        var pairing = openedPairing()
        _ = pairing.expire(now: t0.addingTimeInterval(step))
        #expect(pairing.code == nil, "a \(step) s clock step kept the pairing window open")
    }

    @Test(arguments: steps)
    func pendingRequestsExpireWhenTheClockStepsBack(_ step: TimeInterval) {
        var pairing = openedPairing()
        guard case .pending(let request) = pairing.submit(code: "K7RM2QX0", name: "iPad", address: "10.0.0.2", now: t0) else {
            Issue.record("expected a pending request")
            return
        }
        let expired = pairing.expire(now: t0.addingTimeInterval(step))
        #expect(expired == [request.id])
        #expect(pairing.pending.isEmpty)
    }

    @Test func pairingStillWorksWhileTheClockRunsNormally() {
        var pairing = openedPairing()
        _ = pairing.expire(now: t0.addingTimeInterval(ViewerPairing.windowSeconds - 1))
        #expect(pairing.code != nil)
        _ = pairing.expire(now: t0.addingTimeInterval(ViewerPairing.windowSeconds))
        #expect(pairing.code == nil)
    }
}
