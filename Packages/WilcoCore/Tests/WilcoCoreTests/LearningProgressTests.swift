import Foundation
import Testing
@testable import WilcoCore

@Suite("Learning progress")
struct LearningProgressTests {
    let voters = ["a": "1", "b": "1"]
    let one = URL(filePath: "/t/Session 2026-11-21 1000-00.jsonl")
    let two = URL(filePath: "/t/Session 2026-11-22 1000-00.jsonl")

    func folder() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "progress-\(UUID().uuidString)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    func session(_ name: String, clips: Int, labelled: Int?, finished: Bool = false, voters: [String: String]? = nil, in dir: URL) throws {
        let url = dir.appending(path: "Session \(name).jsonl")
        try Data("{}".utf8).write(to: url)
        let records = (0..<clips).map { ClipRecord(channel: UUID(), kind: .unclear, sessionOffset: Double($0), duration: 1, engine: "apple") }
        try ClipsFolder.save(ClipManifest(clips: records), in: ClipsFolder.url(forTranscript: url))
        guard let labelled else { return }
        let labels = records.prefix(labelled).map { ClipLabel(clip: $0.id, words: .disputed) }
        try ClipsFolder.save(ClipLabels(voters: voters ?? self.voters, clips: labels, finished: finished), in: ClipsFolder.url(forTranscript: url))
    }

    @Test func readsEverySessionNewestFirst() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try session("2026-11-20 1000-00", clips: 4, labelled: 3, finished: true, in: dir)  // one clip's audio is gone
        try session("2026-11-21 1000-00", clips: 5, labelled: 2, in: dir)
        try session("2026-11-22 1000-00", clips: 6, labelled: nil, in: dir)
        try session("2026-11-23 1000-00", clips: 0, labelled: nil, in: dir)
        let progress = LearningProgress.read(in: dir, voters: voters)
        #expect(progress.sessions.map(\.checked) == [0, 2, 3])
        #expect(progress.sessions.map(\.total) == [6, 5, 3])
        #expect((progress.checked, progress.total, progress.finishedSessions) == (5, 14, 1))
        #expect(progress.lastFinished != nil)
    }

    @Test func labelsToBeRedoneDoNotCount() throws {
        let dir = try folder()
        defer { try? FileManager.default.removeItem(at: dir) }
        try session("2026-11-20 1000-00", clips: 4, labelled: 4, finished: true, voters: ["a": "1"], in: dir)
        #expect(LearningProgress.read(in: dir, voters: voters).checked == 0)
        #expect(LearningProgress.read(in: dir, voters: nil).finishedSessions == 1)
    }

    @Test func updateStaysWithinTheTotal() {
        var progress = LearningProgress(sessions: [.init(transcript: one, checked: 0, total: 5, finished: false)])
        progress.update(one, checked: 9, total: 4)
        #expect(progress.session(for: one)?.checked == 4)
        progress.update(two, checked: 1, total: 1)
        #expect(progress.sessions.count == 1)
    }

    func state(_ sessions: [LearningProgress.Session], voters: Int? = 3, capturing: Bool = false, waiting: Bool = false,
               current: URL? = nil, failed: Set<URL> = []) -> LearningState {
        LearningState.make(progress: LearningProgress(sessions: sessions), installedVoters: voters, capturing: capturing,
                           waiting: waiting, current: current, failed: failed)
    }

    @Test func stateSaysWhatIsHappening() {
        let at = Date(timeIntervalSince1970: 5)
        let done = LearningProgress.Session(transcript: one, checked: 2, total: 2, finished: true, finishedAt: at)
        let left = LearningProgress.Session(transcript: two, checked: 1, total: 2, finished: false)
        #expect(state([]) == .noClips)
        #expect(state([done], voters: 0, capturing: true) == .allChecked(at))
        #expect(state([left], voters: 1, capturing: true) == .needsVoters)
        #expect(state([left, done], capturing: true, current: two) == .capturing)
        #expect(state([left], waiting: true) == .waiting)
        #expect(state([left], current: two) == .checking(two))
        #expect(state([left], failed: [two]) == .failed(sessions: 1))
        #expect(state([left], voters: nil) == .starting)
    }

    @Test func timeLeftFollowsTheLastClips() {
        var pace = LabellingPace()
        for i in 0..<3 { pace.clipChecked(at: Double(i) * 1000) }
        #expect(pace.secondsLeft(clips: 10) == nil)
        for i in 0..<20 { pace.clipChecked(at: 5000 + Double(i) * 90) }
        #expect(pace.secondsLeft(clips: 10) == 900)
        #expect(pace.secondsLeft(clips: -1) == 0)
    }

    @Test(arguments: [(30.0, "a few minutes left"), (1_300, "about 20 minutes left"), (3_500, "about an hour left"),
                      (28_800, "about 8 hours left"), (5_500, "about 2 hours left")])
    func timeLeftIsRough(_ seconds: Double, _ text: String) {
        #expect(LabellingPace.text(secondsLeft: seconds) == text)
    }

    @Test func oddTimesDoNotCrash() {
        for seconds in [Double.infinity, -.infinity, .nan, 1e300] { _ = LabellingPace.text(secondsLeft: seconds) }
    }
}
