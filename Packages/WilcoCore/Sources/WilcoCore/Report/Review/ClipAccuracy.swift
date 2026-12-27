import Foundation

/// A session's saved clips and the answers for them, a person's first.
public struct SessionClips: Sendable {
    public var manifest: ClipManifest
    public var labels: ClipLabels
    /// Clips a person has settled, "Not speech" included.
    public var answered: Set<UUID>

    public init(manifest: ClipManifest, labels: ClipLabels, answered: Set<UUID> = []) {
        self.manifest = manifest
        self.labels = labels
        self.answered = answered
    }

    /// Nil when the session has no `.clips` folder, or it has no manifest or no labels yet.
    public static func load(forTranscript transcript: URL) -> SessionClips? {
        let folder = ClipsFolder.url(forTranscript: transcript)
        guard let manifest = ClipsFolder.loadManifest(in: folder),
              let labels = ClipsFolder.loadLabels(in: folder) else { return nil }
        var clips = SessionClips(manifest: manifest, labels: labels)
        // Answers that can't be read count as none here; the labels still help.
        if let answers = try? ClipsFolder.loadAnswers(in: folder) { clips.lay(answers) }
        return clips
    }

    /// Lays a person's answers over the labels. Answers for clips that aren't
    /// in the manifest are ignored.
    private mutating func lay(_ answers: ClipAnswers) {
        let known = Set(manifest.clips.map(\.id))
        let settled = answers.answers.filter { known.contains($0.clip) }
        let byClip = Dictionary(settled.map { ($0.clip, $0) }, uniquingKeysWith: { _, last in last })
        let labelled = Set(labels.clips.map(\.clip))
        labels.clips += settled.filter { !labelled.contains($0.clip) }.map { ClipLabel(clip: $0.clip, words: .disputed) }
        for index in labels.clips.indices {
            guard let answer = byClip[labels.clips[index].clip] else { continue }
            labels.clips[index].checked = answer.text
            if answer.text == nil {
                labels.clips[index].words = .disputed
                labels.clips[index].text = nil
            } else {
                labels.clips[index].words = .checked
            }
        }
        answered = Set(byClip.keys)
    }
}

/// How often the live transcript got the words of the hard lines wrong.
public enum ClipAccuracy {
    /// A line can start a little before the clip does (the clip is cut from
    /// the audio that line's speech began in).
    static let leadSeconds = 0.5

    /// A line starting this close to the clip's end belongs to what follows.
    static let endSlackSeconds = 0.1

    /// Final lines on the clip's channel with sessionOffset in [start − 0.5, start + duration − 0.1), in order, joined by spaces.
    /// The end is exclusive with slack: in an exchange the next line often starts at (or within rounding of)
    /// this clip's end, and pulling it in would count the neighbour's words as errors.
    /// Lines are as the speech model wrote them, so fix-ups don't hide its mistakes.
    public static func liveText(for clip: ClipRecord, in segments: [TranscriptSegment]) -> String {
        liveLines(for: clip, in: segments).map(\.engineText).joined(separator: " ")
    }

    /// The lines `liveText` is made of.
    static func liveLines(for clip: ClipRecord, in segments: [TranscriptSegment]) -> [TranscriptSegment] {
        segments
            .filter {
                $0.isFinal && $0.channelID == clip.channel
                    && line(at: $0.sessionOffset, startsInClipAt: clip.sessionOffset, lasting: clip.duration)
            }
            .sorted { $0.sessionOffset < $1.sessionOffset }
    }

    /// Whether a line on the clip's channel that starts at `offset` was said in the clip.
    static func line(at offset: Double, startsInClipAt start: Double, lasting duration: Double) -> Bool {
        offset >= start - leadSeconds && offset < start + duration - endSlackSeconds
    }

    /// Per channel: clips with an answer, and the live text's word errors against the answers.
    /// Clips without a label or without an answer are left out.
    public static func perChannel(segments: [TranscriptSegment], clips: SessionClips) -> [UUID: (clips: Int, errors: WordErrors)] {
        let answers = Dictionary(clips.labels.clips.compactMap { label in label.answer.map { (label.clip, $0) } },
                                 uniquingKeysWith: { first, _ in first })
        var result: [UUID: (clips: Int, errors: WordErrors)] = [:]
        for clip in clips.manifest.clips {
            guard let answer = answers[clip.id] else { continue }
            let errors = WordErrorRate.compare(
                reference: TranscriptNormalizer.words(answer),
                hypothesis: TranscriptNormalizer.words(liveText(for: clip, in: segments)))
            let soFar = result[clip.channel] ?? (0, WordErrors())
            result[clip.channel] = (soFar.clips + 1, soFar.errors + errors)
        }
        return result
    }
}
