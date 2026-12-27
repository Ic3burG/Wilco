import Foundation

/// A past session in a few numbers, for trends and for name counts.
public struct SessionSummary: Sendable, Identifiable {
    /// The session's `.jsonl` file.
    public var id: URL
    public var started: Date
    /// The zone it was recorded in, when known (see ``CaptureTimeZone``).
    public var timeZone: TimeZone?
    public var showName: String
    public var lines: Int
    public var fillerShare: Double
    public var unclearShare: Double
    public var delayP90: Double?
    public var names = NameCounts()
    /// Names the live text got wrong on this session's labelled clips.
    public var misheard = MisheardNames()
    /// Word errors on this session's labelled clips, for channels with at least one.
    public var clipErrors: [UUID: WordErrors] = [:]
    /// How many labelled clips each channel in `clipErrors` had.
    public var clipCounts: [UUID: Int] = [:]
    /// The error rate over every labelled clip in the session; nil when there are none.
    public var clipErrorRate: Double? {
        guard !clipErrors.isEmpty else { return nil }
        return clipErrors.values.reduce(WordErrors(), +).rate
    }

    public init(id: URL, started: Date, showName: String, lines: Int, fillerShare: Double, unclearShare: Double,
                delayP90: Double?) {
        self.id = id
        self.started = started
        self.showName = showName
        self.lines = lines
        self.fillerShare = fillerShare
        self.unclearShare = unclearShare
        self.delayP90 = delayP90
    }
}

public enum SessionHistory {
    public static let unknownShow = "Unknown show"

    /// Summarises one session. Its show is the copy saved beside it, else
    /// the candidate sharing the most channels.
    public static func summary(transcript: URL, candidates: [ShowDocument]) throws -> SessionSummary {
        let segments = TranscriptFile.segments(in: try Data(contentsOf: transcript))
        let stats = SessionStats.make(segments)
        let copy = SessionShow.load(forTranscript: transcript)
        let show = copy ?? SessionShow.bestMatch(for: segments, among: candidates)
        let zone = CaptureTimeZone.of(segments, transcript: transcript)
        var summary = SessionSummary(
            id: transcript,
            started: started(fromFileName: transcript, timeZone: zone) ?? Date(timeIntervalSince1970: stats.start),
            showName: showName(of: show),
            lines: stats.lines, fillerShare: stats.fillerShare, unclearShare: stats.unclearShare,
            delayP90: stats.delayP90
        )
        summary.names = NameCounts.make(segments)
        summary.timeZone = zone
        if let clips = SessionClips.load(forTranscript: transcript) {
            for (channel, scored) in ClipAccuracy.perChannel(segments: segments, clips: clips) {
                summary.clipErrors[channel] = scored.errors
                summary.clipCounts[channel] = scored.clips
            }
            summary.misheard = MisheardNames.make(segments: segments, clips: clips, show: show ?? ShowDocument(),
                                                  showIsSessionCopy: copy != nil)
        }
        return summary
    }

    private static func showName(of show: ShowDocument?) -> String {
        let name = show?.name.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? unknownShow : name
    }

    /// The show each session was recorded with, by name, found the same way
    /// as ``summary(transcript:candidates:)``. Only a session without a saved
    /// copy has its lines read, so this is quick enough for a list.
    public static func showNames(for transcripts: [URL], candidates: [ShowDocument]) -> [URL: String] {
        var names: [URL: String] = [:]
        for transcript in transcripts {
            if Task.isCancelled { break }
            let show = SessionShow.load(forTranscript: transcript) ?? (try? Data(contentsOf: transcript)).flatMap {
                SessionShow.bestMatch(for: TranscriptFile.segments(in: $0), among: candidates)
            }
            names[transcript] = showName(of: show)
        }
        return names
    }

    /// Every readable, non-empty session in a folder, newest first.
    public static func summaries(in folder: URL, candidates: [ShowDocument]) throws -> [SessionSummary] {
        try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "jsonl" }
            .compactMap { try? summary(transcript: $0, candidates: candidates) }
            .filter { $0.lines > 0 }
            .sorted { $0.started > $1.started }
    }

    /// Sessions of the named show other than `excluding`, newest first.
    public static func sameShow(as name: String, in all: [SessionSummary], excluding: URL) -> [SessionSummary] {
        all.filter { $0.showName == name && $0.id.resolvingSymlinksInPath() != excluding.resolvingSymlinksInPath() }
            .sorted { $0.started > $1.started }
    }

    /// "Session 2026-11-07 2225-51.jsonl" → its start, the name being wall
    /// clock in the capture zone (this Mac's when that isn't known).
    public static func started(fromFileName url: URL, timeZone: TimeZone? = nil) -> Date? {
        TranscriptFile.started(fromFileName: url, timeZone: timeZone ?? .current)
    }
}
