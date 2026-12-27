import Foundation
import Observation
import WilcoCore
import WilcoTranscription

/// Labels kept clips in the background once a show is over. The rule for
/// when it may run is `LearningSchedule`; this only does the work, and stops
/// the moment capture starts.
@MainActor
@Observable
final class LearningController {
    /// Every session's clips, as last read, with the session being labelled
    /// kept up to the clip.
    private(set) var progress = LearningProgress()
    /// The session being labelled now.
    private(set) var current: URL?
    /// How many voters are installed; nil until they have been looked up.
    private(set) var installedVoters: Int?
    /// Counts Delete All Clips, so an open Review knows to read again even
    /// when no more or fewer sessions are finished.
    private(set) var deletions = 0
    private var pace = LabellingPace()

    @ObservationIgnored private let isCapturing: @MainActor () -> Bool
    @ObservationIgnored private let lastCaptureStop: @MainActor () -> Date?
    @ObservationIgnored private let ultra: ParakeetModelStore
    @ObservationIgnored private let whisper: WhisperModelStore
    @ObservationIgnored private var task: Task<Void, Never>?
    /// Counts runs, so a finished run's updates can't touch the next one.
    @ObservationIgnored private var run = 0
    /// Labelling must not start while clips are being deleted.
    @ObservationIgnored private var isDeleting = false
    @ObservationIgnored private var tick: Timer?
    @ObservationIgnored private var afterStop: Timer?
    /// Sessions that failed to label since the app started, so a broken file
    /// isn't retried every minute. Cleared only by relaunching.
    private var skipped: Set<URL> = []

    init(
        ultra: ParakeetModelStore, whisper: WhisperModelStore,
        isCapturing: @escaping @MainActor () -> Bool, lastCaptureStop: @escaping @MainActor () -> Date?
    ) {
        self.ultra = ultra
        self.whisper = whisper
        self.isCapturing = isCapturing
        self.lastCaptureStop = lastCaptureStop
    }

    var state: LearningState {
        LearningState.make(
            progress: progress, installedVoters: installedVoters, capturing: isCapturing(),
            waiting: !LearningSchedule.mayRun(now: .now, capturing: false, lastCaptureStop: lastCaptureStop()),
            current: current, failed: skipped
        )
    }

    /// "about 8 hours left", once a few clips have shown how long they take.
    var timeLeft: String? {
        guard current != nil else { return nil }
        return pace.secondsLeft(clips: progress.total - progress.checked).map(LabellingPace.text)
    }

    /// Checks now and every minute from here on.
    func start() {
        tick = Timer.scheduledTimer(withTimeInterval: 60, repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        check()
    }

    /// Starts labelling if it is allowed, there is something to label and
    /// enough models are installed.
    func check() {
        guard task == nil, !isDeleting,
              LearningSchedule.mayRun(now: .now, capturing: isCapturing(), lastCaptureStop: lastCaptureStop())
        else { return }
        let ultra = ultra, whisper = whisper, skipped = skipped
        run += 1
        let thisRun = run
        // One stream per run keeps updates in order and lets us drop late ones.
        let (updates, progress) = AsyncStream.makeStream(of: Update.self)
        let reader = Task { @MainActor [weak self] in
            for await update in updates where self?.run == thisRun { self?.apply(update) }
        }
        task = Task.detached(priority: .background) { [weak self] in
            // Models may have been installed since the last check.
            let voters = await ClipVoters.installed(ultra: ultra, whisper: whisper)
            let labeller = ClipLabeller(voters: voters, diarizers: Self.installedDiarizers())
            // With too few voters nothing will be redone, so old labels count as they are.
            let standing = voters.count >= 2 ? labeller.voterVersions : nil
            progress.yield(.read(Self.readProgress(voters: standing), voters: voters.count))
            if voters.count >= 2, !Task.isCancelled {
                let sessions = ClipsFolder.needingLabels(in: DataLocations.transcripts, voters: labeller.voterVersions)
                    .filter { !skipped.contains($0) }
                for transcript in sessions {
                    if Task.isCancelled { break }
                    // Belt and braces: never label while capture is running or about to.
                    if await self?.mayContinue() != true { break }
                    progress.yield(.started(transcript))
                    do {
                        try await Self.label(transcript, with: labeller) { done, total in
                            progress.yield(.clip(transcript, done: done, total: total))
                        }
                    } catch is CancellationError {
                        break
                    } catch {
                        await self?.skip(transcript)
                    }
                    progress.yield(.read(Self.readProgress(voters: standing), voters: voters.count))
                }
            }
            progress.finish()
            await reader.value
            await self?.finished(run: thisRun)
        }
    }

    private enum Update: Sendable {
        case read(LearningProgress, voters: Int)
        case started(URL)
        case clip(URL, done: Int, total: Int)
    }

    private func apply(_ update: Update) {
        switch update {
        case .read(let read, let voters):
            // The same value again would redraw the report for nothing.
            if progress != read { progress = read }
            if installedVoters != voters { installedVoters = voters }
        case .started(let transcript):
            current = transcript
        case .clip(let transcript, let done, let total):
            progress.update(transcript, checked: done, total: total)
            pace.clipChecked(at: ProcessInfo.processInfo.systemUptime)
        }
    }

    /// Deletes every clip. Labelling stops first: it saves what it has as it
    /// stops, which would put a deleted session's words back. Refuses while
    /// capturing, which may have started since the question was asked.
    func deleteAllClips() async throws {
        guard !isCapturing() else { throw CaptureIsRunning() }
        isDeleting = true
        defer {
            isDeleting = false
            deletions += 1
            refresh()
        }
        while let task {
            task.cancel()
            await task.value
        }
        guard !isCapturing() else { throw CaptureIsRunning() }
        try await ClipAnswerWriter.shared.deleteAll(in: DataLocations.transcripts)
    }

    struct CaptureIsRunning: Error {}

    /// Reads the clips folders again: clips were deleted, or a capture added some.
    func refresh() {
        guard task == nil else { return }
        check()
        guard task == nil else { return }
        let ultra = ultra, whisper = whisper
        Task { [weak self] in
            let read = await Task.detached(priority: .utility) {
                let voters = await ClipVoters.installed(ultra: ultra, whisper: whisper)
                let versions = ClipLabeller(voters: voters, diarizers: []).voterVersions
                return (Self.readProgress(voters: voters.count >= 2 ? versions : nil), voters.count)
            }.value
            guard self?.task == nil else { return }
            self?.apply(.read(read.0, voters: read.1))
        }
    }

    nonisolated private static func readProgress(voters: [String: String]?) -> LearningProgress {
        LearningProgress.read(in: DataLocations.transcripts, voters: voters)
    }

    /// Capture is starting: stop at once. Labels made so far are already saved.
    func captureStarted() {
        task?.cancel()
        afterStop?.invalidate()
        afterStop = nil
    }

    /// Capture stopped: look again once the wait is over.
    func captureStopped() {
        afterStop?.invalidate()
        afterStop = Timer.scheduledTimer(withTimeInterval: LearningSchedule.delayAfterCapture, repeats: false) { [weak self] _ in
            MainActor.assumeIsolated { self?.check() }
        }
        // Shows the new session's clips while it waits.
        refresh()
    }

    private func skip(_ url: URL) { skipped.insert(url) }

    private func mayContinue() -> Bool {
        LearningSchedule.mayRun(now: .now, capturing: isCapturing(), lastCaptureStop: lastCaptureStop())
    }

    private func finished(run finishedRun: Int) {
        guard run == finishedRun else { return }
        task = nil
        current = nil
        pace = LabellingPace()
    }

    nonisolated private static func installedDiarizers() -> [any ClipDiarizer] {
        let all: [any ClipDiarizer] = [PipelineClipDiarizer(), SortformerClipDiarizer()]
        return all.filter { $0.isInstalled() }
    }

    nonisolated private static func label(
        _ transcript: URL, with labeller: ClipLabeller, progress: @escaping @Sendable (Int, Int) -> Void
    ) async throws {
        let show = SessionShow.load(forTranscript: transcript) ?? bestMatch(for: transcript)
        try await labeller.label(transcript: transcript, show: show, progress: progress)
    }

    nonisolated private static func bestMatch(for transcript: URL) -> ShowDocument? {
        guard let data = try? Data(contentsOf: transcript) else { return nil }
        let store = ConfigurationStore()
        let shows = store.list().compactMap { try? store.document($0.id) }
        return SessionShow.bestMatch(for: TranscriptFile.segments(in: data), among: shows)
    }
}
