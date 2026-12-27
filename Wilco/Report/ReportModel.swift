import Foundation
import WilcoCore

/// One session file on disk.
struct SessionFile: Identifiable, Hashable {
    var url: URL
    var modified: Date
    var byteSize: Int
    /// The zone it was recorded in, read from the start of the file.
    var timeZone: TimeZone?

    var id: URL { url }

    /// "Session 2026-11-07 2225-51.jsonl" → the capture start, when the name
    /// allows. The name is wall-clock time in the capture zone.
    var started: Date? { TranscriptFile.started(fromFileName: url, timeZone: timeZone ?? .current) }

    var clock: CaptureClock { CaptureClock(capture: timeZone, at: started ?? modified) }
}

/// The report window: which past session is open and how it is filtered.
@MainActor
@Observable
final class ReportModel {
    enum Tab: String, CaseIterable {
        // Declaration order is the order of the picker in the window.
        case channels = "Channels"
        case log = "Chat log"
        case runOfShow = "Run of show"
        case review = "Review"
    }

    private(set) var sessions: [SessionFile] = []
    /// The show each session was recorded with, for the session list. Read
    /// in the background, so a session can be listed before its name is known.
    private(set) var showNames: [SessionFile.ID: String] = [:]
    var selection: SessionFile.ID? {
        didSet { if selection != oldValue { load() } }
    }
    private(set) var report: ShowReport?
    private(set) var isLoading = false
    private(set) var error: String?

    var tab: Tab = .channels {
        didSet { if tab == .review { loadHistoryIfNeeded() } }
    }

    /// What went wrong in the selected session, against its own show.
    private(set) var review: ShowReview?
    /// Every saved session in summary, newest first; nil until the Review
    /// tab first needs it.
    private(set) var history: [SessionSummary]?
    /// The selected session's lines and the show it was recorded with.
    /// `showIsKnown` is false when the open show stood in for one nobody saved;
    /// `showIsSessionCopy` is true only for the copy saved with the session.
    /// What the review is built from, kept until the selection changes.
    private struct ReviewInput {
        var url: URL
        var segments: [TranscriptSegment]
        var show: ShowDocument
        var showIsKnown: Bool
        var showIsSessionCopy: Bool
        var diagnostics: SessionDiagnostics?
        var clips: SessionClips?
    }

    /// A session read off disk, ready to show.
    private struct LoadedSession {
        var report: ShowReport
        var reviewInput: ReviewInput
    }

    private var reviewInput: ReviewInput?
    private var reviewTask: Task<Void, Never>?
    private var historyTask: Task<Void, Never>?
    private var clipsTask: Task<Void, Never>?
    /// What tells the Review that clips were labelled or deleted.
    struct ClipsState: Equatable {
        var finishedSessions: Int
        var deletions: Int

        @MainActor init(_ learning: LearningController) {
            finishedSessions = learning.progress.finishedSessions
            deletions = learning.deletions
        }
    }

    /// As it was when the clips were last read.
    private var clipsState: ClipsState?

    /// What the Check Clips sheet is working through: one session's clips as
    /// they were when it opened, whatever is selected or answered since.
    struct ClipsBeingChecked: Identifiable {
        let id = UUID()
        let transcript: URL
        let report: ShowReport
        let clips: [ClipToCheck]
    }

    /// Nil while the sheet is closed.
    var clipsBeingChecked: ClipsBeingChecked? {
        didSet { readAnsweredHistory() }
    }
    /// An answer was saved since the history was last asked for.
    private var historyMissesAnswers = false

    /// Findings hidden with Dismiss, as `review.dismissed` keys.
    private(set) var dismissed: Set<String> = Set(UserDefaults.standard.stringArray(forKey: ReportModel.dismissedKey) ?? [])
    static let dismissedKey = "review.dismissed"
    var searchText = ""
    /// Channels shown in the run of show and chat log; empty shows all.
    var channelFilter: Set<UUID> = []
    /// The kind of moment shown in the run of show; nil shows everything.
    var categoryFilter: ShowReport.MarkerCategory?
    /// A message the chat log should scroll to.
    var focusedMessage: UUID?

    /// The open show. A session is labelled with the show it was recorded
    /// with; this is the fallback, and wins a tie when guessing for a session
    /// recorded before shows were kept beside transcripts.
    var show = ShowDocument()
    private var loadTask: Task<Void, Never>?
    private var showNamesTask: Task<Void, Never>?

    func refresh() {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey, .fileSizeKey]
        let urls = (try? FileManager.default.contentsOfDirectory(
            at: DataLocations.transcripts, includingPropertiesForKeys: Array(keys)
        )) ?? []
        sessions = urls
            .filter { $0.pathExtension == "jsonl" }
            .compactMap { url in
                let values = try? url.resourceValues(forKeys: keys)
                let size = values?.fileSize ?? 0
                guard size > 0 else { return nil }  // a session nobody spoke in
                return SessionFile(url: url, modified: values?.contentModificationDate ?? .distantPast, byteSize: size,
                                   timeZone: CaptureTimeZone.read(transcript: url, bytes: 16 * 1024))
            }
            .sorted { $0.modified > $1.modified }
        if selection == nil || !sessions.contains(where: { $0.id == selection }) {
            selection = sessions.first?.id
        }
        loadShowNames()
    }

    private func loadShowNames() {
        showNamesTask?.cancel()
        let urls = sessions.map(\.url)
        let show = show
        showNamesTask = Task {
            let names = await Task.detached(priority: .userInitiated) {
                SessionHistory.showNames(for: urls, candidates: [show] + Self.savedShows())
            }.value
            guard !Task.isCancelled else { return }
            showNames = names
        }
    }

    var query: ShowReportSearch.Query { ShowReportSearch.Query(searchText) }

    var filteredMarkers: [ShowReport.Marker] {
        let query = query
        return report?.markers.filter { marker in
            (categoryFilter.map { $0 == marker.category } ?? true)
                && (channelFilter.isEmpty || channelFilter.contains(marker.channelID))
                && (query.isEmpty || query.matches(marker.text))
        } ?? []
    }

    var filteredMessages: [ShowReport.Message] {
        guard let report else { return [] }
        return ShowReportSearch.messages(in: report, matching: searchText, channels: channelFilter)
    }

    /// Sessions grouped by the day they started where they were recorded,
    /// newest day first.
    var sessionsByDay: [(day: Date, sessions: [SessionFile])] {
        let groups = Dictionary(grouping: sessions) { session in
            // The capture date's day, as a local midnight for the header.
            var capture = Calendar.current
            capture.timeZone = session.clock.timeZone
            let parts = capture.dateComponents([.year, .month, .day], from: session.started ?? session.modified)
            return Calendar.current.date(from: parts) ?? session.modified
        }
        return groups.keys.sorted(by: >).map { day in
            (day, groups[day, default: []].sorted { ($0.started ?? $0.modified) > ($1.started ?? $1.modified) })
        }
    }

    func toggleChannel(_ id: UUID) {
        if channelFilter.contains(id) { channelFilter.remove(id) } else { channelFilter.insert(id) }
    }

    /// A group chip: all its channels on, or all off if they already were.
    func toggleGroup(_ group: ShowReport.Group) {
        channelFilter = group.toggled(channelFilter)
    }

    /// Jumps from a marker to the line it came from.
    func showInContext(_ marker: ShowReport.Marker) {
        searchText = ""
        tab = .log
        focusedMessage = marker.messageID
    }

    /// Every saved configuration, for guessing an older session's show.
    nonisolated private static func savedShows() -> [ShowDocument] {
        let store = ConfigurationStore()
        return store.list().compactMap { try? store.document($0.id) }
    }

    /// The show name a session's dismissals are kept under.
    var reviewShowName: String {
        guard let input = reviewInput, input.showIsKnown else { return SessionHistory.unknownShow }
        let name = input.show.name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? SessionHistory.unknownShow : name
    }

    /// Dismissals belong to the show, so the same finding stays hidden next
    /// time. Vocabulary is keyed by its words, so new names still show.
    func dismissKey(_ finding: Finding) -> String {
        var key = "\(reviewShowName)|\(finding.id)"
        if finding.id == "vocabulary", let review { key += "|" + review.suggestions.map(\.term).sorted().joined(separator: ",") }
        return key
    }

    func dismiss(_ finding: Finding) { setDismissed(dismissed.union([dismissKey(finding)])) }

    func restoreDismissed(_ findings: [Finding]) { setDismissed(dismissed.subtracting(findings.map(dismissKey))) }

    private func setDismissed(_ keys: Set<String>) {
        dismissed = keys
        UserDefaults.standard.set(Array(keys).sorted(), forKey: Self.dismissedKey)
    }

    /// Posted when Settings › General brings back every dismissed finding.
    static let dismissedDidReset = Notification.Name("WilcoReviewDismissedDidReset")

    /// How many findings are hidden, across every show.
    static var dismissedCount: Int { UserDefaults.standard.stringArray(forKey: dismissedKey)?.count ?? 0 }

    /// Brings back every dismissed finding. An open Review window reloads,
    /// so its next Dismiss doesn't write the old list back.
    static func resetDismissed() {
        UserDefaults.standard.removeObject(forKey: dismissedKey)
        NotificationCenter.default.post(name: dismissedDidReset, object: nil)
    }

    func reloadDismissed() {
        dismissed = Set(UserDefaults.standard.stringArray(forKey: Self.dismissedKey) ?? [])
    }

    /// Jumps from a finding to its lines in the chat log.
    func showLines(_ finding: Finding) {
        searchText = ""
        channelFilter = finding.channelID.map { [$0] } ?? []
        tab = .log
        focusedMessage = finding.evidence.first
    }

    /// A session's clips have been labelled (or deleted): reads the
    /// selected session's labels and the earlier sessions again.
    func clipsChanged(to state: ClipsState) {
        guard state != clipsState else { return }
        // A first history read under way as the Review opens is new enough.
        // After that, one under way may have read what has since changed.
        if clipsState == nil ? history != nil : historyTask != nil { loadHistory() }
        clipsState = state
        reloadClips()
    }

    /// Reads the selected session's clips again and reviews it with them.
    private func reloadClips() {
        // A slower, older read must not replace a newer one.
        clipsTask?.cancel()
        let loading = loadTask
        clipsTask = Task {
            // A session still loading may have read its clips already.
            await loading?.value
            guard !Task.isCancelled, let url = reviewInput?.url else { return }
            let clips = await Task.detached(priority: .utility) { SessionClips.load(forTranscript: url) }.value
            guard !Task.isCancelled, reviewInput?.url == url else { return }
            reviewInput?.clips = clips
            rebuildReview()
        }
    }

    /// Opens the Check Clips sheet on the selected session.
    func checkClips() {
        guard let report, let url = reviewInput?.url, let clips = review?.clipsToCheck, !clips.isEmpty else { return }
        clipsBeingChecked = ClipsBeingChecked(transcript: url, report: report, clips: clips)
    }

    /// Saves a person's answer beside the session it was given for, which may
    /// not be the one selected by now. Returns once it is on disk; the Review
    /// catches up after that.
    func record(_ answer: ClipAnswer, for transcript: URL) async throws {
        try await ClipAnswerWriter.shared.record(answer, in: ClipsFolder.url(forTranscript: transcript))
        historyMissesAnswers = true
        if selection == transcript { reloadClips() }
        // The sheet may have closed while this was being saved.
        readAnsweredHistory()
    }

    /// Once the sheet is closed, reads the history again if anything was
    /// answered, so other sessions' reviews count it. A read already under
    /// way may have missed the answer, so it starts over.
    private func readAnsweredHistory() {
        guard clipsBeingChecked == nil, historyMissesAnswers else { return }
        historyMissesAnswers = false
        loadHistory()
    }

    private func loadHistoryIfNeeded() {
        guard history == nil, historyTask == nil else { return }
        loadHistory()
    }

    private func loadHistory() {
        historyTask?.cancel()
        let show = show
        historyTask = Task {
            let all = await Task.detached(priority: .utility) {
                (try? SessionHistory.summaries(in: DataLocations.transcripts, candidates: [show] + Self.savedShows())) ?? []
            }.value
            guard !Task.isCancelled else { return }
            history = all
            rebuildReview()
        }
    }

    /// Reviews the selected session against its show and earlier sessions of it.
    private func rebuildReview() {
        reviewTask?.cancel()
        guard let input = reviewInput else { review = nil; return }
        let started = SessionHistory.started(fromFileName: input.url, timeZone: report?.timeZone) ?? .distantFuture
        // Earlier sessions only, so an old session's review doesn't see the future.
        let earlier = SessionHistory.sameShow(as: reviewShowName, in: history ?? [], excluding: input.url)
            .filter { $0.started < started }
        reviewTask = Task {
            let built = await Task.detached(priority: .userInitiated) {
                ShowReview.make(segments: input.segments, show: input.show, history: earlier, showIsKnown: input.showIsKnown,
                                showIsSessionCopy: input.showIsSessionCopy, diagnostics: input.diagnostics,
                                  clips: input.clips)
            }.value
            // A review finished after the selection moved on belongs to another session.
            guard !Task.isCancelled, reviewInput?.url == input.url else { return }
            review = built
        }
    }

    private func load() {
        loadTask?.cancel()
        reviewTask?.cancel()
        clipsTask?.cancel()
        clipsBeingChecked = nil
        report = nil
        review = nil
        reviewInput = nil
        error = nil
        guard let url = selection else { return }
        isLoading = true
        let show = show
        loadTask = Task {
            let built = await Task.detached(priority: .userInitiated) {
                () -> Result<LoadedSession, Error> in
                Result {
                    let segments = TranscriptFile.segments(in: try Data(contentsOf: url))
                    let copy = SessionShow.load(forTranscript: url)
                    let found = copy ?? SessionShow.bestMatch(for: segments, among: [show] + Self.savedShows())
                    let recordedWith = found ?? show
                    let report = ShowReportBuilder.build(segments: segments, show: recordedWith, sourceName: url.lastPathComponent, generated: .now, transcript: url)
                    return LoadedSession(report: report, reviewInput: ReviewInput(
                        url: url, segments: segments, show: recordedWith, showIsKnown: found != nil,
                        showIsSessionCopy: copy != nil,
                        diagnostics: SessionDiagnostics.load(forTranscript: url),
                        clips: SessionClips.load(forTranscript: url)))
                }
            }.value
            guard !Task.isCancelled else { return }
            isLoading = false
            switch built {
            case .success(let loaded) where loaded.report.totalMessages == 0:
                error = "This session has no transcribed lines."
            case .success(let loaded):
                report = loaded.report
                reviewInput = loaded.reviewInput
                rebuildReview()
            case .failure(let failure):
                error = "Could not read the session: \(failure.localizedDescription)"
            }
        }
    }
}
