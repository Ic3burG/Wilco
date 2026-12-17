import Foundation

/// How far labelling has got with the kept clips of every session.
public struct LearningProgress: Sendable, Equatable {
    public struct Session: Sendable, Equatable {
        public var transcript: URL
        public var checked: Int
        public var total: Int
        public var finished: Bool
        public var finishedAt: Date?

        public init(transcript: URL, checked: Int, total: Int, finished: Bool, finishedAt: Date? = nil) {
            self.transcript = transcript
            self.checked = checked
            self.total = total
            self.finished = finished
            self.finishedAt = finishedAt
        }
    }

    /// Sessions with clips, newest first.
    public var sessions: [Session]

    public init(sessions: [Session] = []) { self.sessions = sessions }

    public var checked: Int { sessions.reduce(0) { $0 + $1.checked } }
    public var total: Int { sessions.reduce(0) { $0 + $1.total } }
    public var finishedSessions: Int { sessions.filter(\.finished).count }
    public var lastFinished: Date? { sessions.compactMap(\.finishedAt).max() }

    public func session(for transcript: URL) -> Session? {
        sessions.first { $0.transcript.lastPathComponent == transcript.lastPathComponent }
    }

    public mutating func update(_ transcript: URL, checked: Int, total: Int) {
        guard let index = sessions.firstIndex(where: { $0.transcript.lastPathComponent == transcript.lastPathComponent }) else { return }
        sessions[index].total = max(total, 0)
        sessions[index].checked = min(max(checked, 0), sessions[index].total)
    }

    /// Reads the clips folders. Labels made with other voters than `voters`
    /// will be redone, so they don't count; nil takes every label as it is
    /// (too few voters are installed to redo any).
    public static func read(in transcripts: URL, voters: [String: String]?) -> LearningProgress {
        let entries = (try? FileManager.default.contentsOfDirectory(at: transcripts, includingPropertiesForKeys: nil)) ?? []
        let sessions = entries.filter { $0.pathExtension == "jsonl" }.compactMap { transcript -> Session? in
            let folder = ClipsFolder.url(forTranscript: transcript)
            guard let manifest = ClipsFolder.loadManifest(in: folder), !manifest.clips.isEmpty else { return nil }
            guard let labels = ClipsFolder.loadLabels(in: folder), voters.map(labels.stand) ?? true else {
                return Session(transcript: transcript, checked: 0, total: manifest.clips.count, finished: false)
            }
            // A clip whose audio is gone never gets a label, so a finished
            // session is full whatever its count.
            if labels.finished {
                let file = folder.appendingPathComponent(ClipsFolder.labelsName)
                let date = (try? file.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                return Session(transcript: transcript, checked: labels.clips.count, total: labels.clips.count,
                               finished: true, finishedAt: date)
            }
            return Session(transcript: transcript, checked: min(labels.clips.count, manifest.clips.count),
                           total: manifest.clips.count, finished: false)
        }
        return LearningProgress(sessions: sessions.sorted { $0.transcript.lastPathComponent > $1.transcript.lastPathComponent })
    }
}

/// What labelling is doing, or why it isn't doing anything.
public enum LearningState: Sendable, Equatable {
    case noClips
    case needsVoters
    case capturing
    /// Capture stopped a moment ago.
    case waiting
    case starting
    case checking(URL)
    /// Every session left failed; they are tried again when Wilco next opens.
    case failed(sessions: Int)
    case allChecked(Date?)

    /// `installedVoters` is nil until they have been looked up.
    public static func make(
        progress: LearningProgress, installedVoters: Int?, capturing: Bool, waiting: Bool, current: URL?, failed: Set<URL>
    ) -> LearningState {
        guard !progress.sessions.isEmpty else { return .noClips }
        let left = progress.sessions.filter { !$0.finished }
        if left.isEmpty { return .allChecked(progress.lastFinished) }
        if let installedVoters, installedVoters < 2 { return .needsVoters }
        if capturing { return .capturing }
        if waiting { return .waiting }
        if let current { return .checking(current) }
        let failedNames = Set(failed.map(\.lastPathComponent))
        if left.allSatisfy({ failedNames.contains($0.transcript.lastPathComponent) }) { return .failed(sessions: left.count) }
        return .starting
    }
}

/// How long the clips left will take, going by the last few.
public struct LabellingPace: Sendable, Equatable {
    static let window = 20
    static let minimumClips = 3
    private var times: [Double] = []

    public init() {}

    /// `seconds` is on a clock that stops while the Mac sleeps.
    public mutating func clipChecked(at seconds: Double) {
        times.append(seconds)
        if times.count > Self.window { times.removeFirst() }
    }

    public func secondsLeft(clips: Int) -> Double? {
        guard times.count > Self.minimumClips, let first = times.first, let last = times.last, last > first else { return nil }
        return (last - first) / Double(times.count - 1) * Double(max(clips, 0))
    }

    /// "about 8 hours left"; rough on purpose, as clips vary a lot in length.
    public static func text(secondsLeft: Double) -> String {
        let minutes = Int(safely: (secondsLeft / 60).rounded())
        switch minutes {
        case ..<5: return "a few minutes left"
        case ..<55: return "about \((minutes + 2) / 5 * 5) minutes left"
        case ..<90: return "about an hour left"
        default: return "about \(Int(safely: (secondsLeft / 3600).rounded())) hours left"
        }
    }
}
