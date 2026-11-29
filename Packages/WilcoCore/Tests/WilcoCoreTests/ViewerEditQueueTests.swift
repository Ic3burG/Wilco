import Foundation
import Testing
@testable import WilcoCore

/// A Remove must never be undone by a server that still holds or will save
/// its own copy of the paired-viewers file.
@Suite("Viewer edit queue")
struct ViewerEditQueueTests {
    let a = UUID()
    let b = UUID()

    @Test func removeWhenFullyOffWritesTheFile() {
        var queue = ViewerEditQueue()
        #expect(queue.enqueue(.remove(a)) == .writeFile([.remove(a)]))
    }

    @Test func removeWhileLiveGoesToTheServer() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        #expect(queue.serverStarted() == nil)
        #expect(queue.enqueue(.removeAll) == .send([.removeAll]))
    }

    @Test func removeDuringStartingIsDeliveredToTheNewServerNotTheFile() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.serverStarted() == .send([.remove(a)]))
        #expect(queue.queued.isEmpty)
    }

    @Test func removeDuringAFailedStartWritesOnlyOnceNothingIsDraining() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.serverEnded() == .writeFile([.remove(a)]))
    }

    @Test func removeWhileDrainingWaitsForStopped() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        _ = queue.serverStarted()
        queue.serverStopping(1)
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.serverStopped(2) == nil)  // not the draining one
        #expect(queue.serverStopped(1) == .writeFile([.remove(a)]))
        #expect(queue.enqueue(.remove(b)) == .writeFile([.remove(b)]))
    }

    @Test func twoRestartsWithinOneDrainWaitForBoth() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        _ = queue.serverStarted()
        queue.serverStopping(1)
        queue.switchingOn()
        _ = queue.serverStarted()
        queue.serverStopping(2)
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.serverStopped(2) == nil)
        #expect(queue.serverStopped(1) == .writeFile([.remove(a)]))
    }

    @Test func aStartAbandonedWhileDrainingStillWaits() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        _ = queue.serverStarted()
        queue.serverStopping(1)
        queue.switchingOn()
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.serverEnded() == nil)
        #expect(queue.serverStopped(1) == .writeFile([.remove(a)]))
    }

    /// The old server may save its copy after the new one read the file; the
    /// edit is sent again once it has, so the live server saves last.
    @Test func editsSentWhileAnOldServerDrainsAreResentWhenItStops() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        _ = queue.serverStarted()
        queue.serverStopping(1)
        queue.switchingOn()
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.serverStarted() == .send([.remove(a)]))
        #expect(queue.enqueue(.remove(b)) == .send([.remove(b)]))
        #expect(queue.serverStopped(1) == .send([.remove(a), .remove(b)]))
        // Nothing draining any more: nothing to resend later.
        queue.serverStopping(2)
        #expect(queue.serverStopped(2) == nil)
    }

    @Test func aDrainingServerIsKnown() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        _ = queue.serverStarted()
        queue.serverStopping(7)
        #expect(queue.isDraining(7))
        _ = queue.serverStopped(7)
        #expect(!queue.isDraining(7))
    }

    // MARK: Quitting

    /// The app is ending: every server has been stopped and waited for, so
    /// whatever hasn't reached a server's saved copy is written to the file.
    @Test func quitWhileStartingReturnsTheQueuedEdits() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.quitting() == [.remove(a)])
        #expect(queue.queued.isEmpty)
        #expect(queue.quitting().isEmpty, "handed over once")
    }

    @Test func quitWhileDrainingReturnsTheQueuedEdits() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        _ = queue.serverStarted()
        queue.serverStopping(1)
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.quitting() == [.remove(a)])
        #expect(!queue.isDraining(1))
        // Nothing is left waiting for a `.stopped` that will never come.
        #expect(queue.enqueue(.remove(b)) == .writeFile([.remove(b)]))
    }

    @Test func quitWhileLiveAndAnOldServerDrainsReturnsTheResends() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        _ = queue.serverStarted()
        queue.serverStopping(1)
        queue.switchingOn()
        #expect(queue.enqueue(.remove(a)) == nil)
        #expect(queue.serverStarted() == .send([.remove(a)]))
        #expect(queue.enqueue(.remove(b)) == .send([.remove(b)]))
        #expect(queue.quitting() == [.remove(a), .remove(b)])
    }

    @Test func quitWithNothingWaitingReturnsNothing() {
        var queue = ViewerEditQueue()
        queue.switchingOn()
        _ = queue.serverStarted()
        #expect(queue.enqueue(.remove(a)) == .send([.remove(a)]))
        #expect(queue.quitting().isEmpty, "the live server saved it as it stopped")
    }
}
