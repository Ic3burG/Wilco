import Foundation

public enum ClipKind: String, Codable, Sendable { case unclear, exchange }

/// One kept clip: a stretch of one channel's audio, saved beside the session.
public struct ClipRecord: Codable, Equatable, Sendable, Identifiable {
    public var id: UUID
    public var channel: UUID
    public var kind: ClipKind
    public var sessionOffset: Double
    public var duration: Double
    public var confidence: Double?
    /// `SpeechEngine` raw value.
    public var engine: String
    /// `WhisperModel` raw value, Whisper channels only.
    public var whisperModel: String?
    /// Shared by an exchange's clips, numbered from 1 per session.
    public var exchange: Int?

    public init(
        id: UUID = UUID(), channel: UUID, kind: ClipKind, sessionOffset: Double, duration: Double,
        confidence: Double? = nil, engine: String, whisperModel: String? = nil, exchange: Int? = nil
    ) {
        self.id = id
        self.channel = channel
        self.kind = kind
        self.sessionOffset = sessionOffset
        self.duration = duration
        self.confidence = confidence
        self.engine = engine
        self.whisperModel = whisperModel
        self.exchange = exchange
    }
}

public struct ClipManifest: Codable, Equatable, Sendable {
    public var version = 1
    public var clips: [ClipRecord] = []
    /// Lines dropped because the keeper's queue was full. Lines the caps
    /// turn away aren't counted.
    public var dropped = 0

    public init(clips: [ClipRecord] = [], dropped: Int = 0) {
        self.clips = clips
        self.dropped = dropped
    }
}

public enum WordsVerdict: String, Codable, Sendable { case agreed, disputed, checked, notEnoughVoters }
public enum VoiceVerdict: String, Codable, Sendable { case agreed, disputed }

public struct ClipLabel: Codable, Equatable, Sendable {
    public var clip: UUID
    public var words: WordsVerdict
    public var text: String?
    public var candidates: [String: String]
    public var voice: VoiceVerdict?
    public var speaker: Int?
    /// Filled by a later stage; this stage only decodes and keeps it.
    public var checked: String?

    /// The words to score against: the checked text, else the voters' text
    /// when they agreed.
    public var answer: String? { checked ?? (words == .agreed ? text : nil) }

    public init(
        clip: UUID, words: WordsVerdict, text: String? = nil, candidates: [String: String] = [:],
        voice: VoiceVerdict? = nil, speaker: Int? = nil, checked: String? = nil
    ) {
        self.clip = clip
        self.words = words
        self.text = text
        self.candidates = candidates
        self.voice = voice
        self.speaker = speaker
        self.checked = checked
    }
}

public struct ClipLabels: Codable, Equatable, Sendable {
    public var version = 1
    public var voters: [String: String] = [:]
    public var clips: [ClipLabel] = []
    public var finished = false
    /// Why voices couldn't be grouped on some channel, when a speaker-grouping
    /// model failed; those channels' clips have no voice. Missing in older files.
    public var voiceError: String?

    public init(
        voters: [String: String] = [:], clips: [ClipLabel] = [], finished: Bool = false, voiceError: String? = nil
    ) {
        self.voters = voters
        self.clips = clips
        self.finished = finished
        self.voiceError = voiceError
    }

    /// Whether these labels still stand with `current` voters installed: the
    /// same voters, in the same versions. Apple's model is versioned by the
    /// whole of macOS, so its version is left out; otherwise every system
    /// update would throw away hours of labelling.
    public func stand(withVoters current: [String: String]) -> Bool {
        func comparable(_ voters: [String: String]) -> [String: String] {
            var voters = voters
            if voters[ClipVoterID.appleLongForm] != nil { voters[ClipVoterID.appleLongForm] = "" }
            return voters
        }
        return comparable(voters) == comparable(current)
    }
}

/// A session's kept clips: `Session yyyy-MM-dd HHmm-ss.clips`, a folder beside
/// the transcript holding `clips.json`, `labels.json`, one WAV per clip and,
/// once a person has settled any, `answers.json`.
/// The extension is not `.jsonl`, so the folder is never listed as a session.
public enum ClipsFolder {
    public static let fileExtension = "clips"
    static let manifestName = "clips.json"
    static let labelsName = "labels.json"
    static let answersName = "answers.json"

    public static func url(forTranscript transcript: URL) -> URL {
        transcript.deletingPathExtension().appendingPathExtension(fileExtension)
    }

    public static func audioURL(for id: UUID, in folder: URL) -> URL {
        folder.appendingPathComponent("\(id.uuidString).wav")
    }

    /// The rate clips are kept at.
    public static let sampleRate = 16_000
    /// Largest clip read: about a minute, three times the longest kept.
    static let maximumAudioBytes = 2_000_000

    /// A clip's audio; nil when it is missing, unreadable, too big or not
    /// mono 16-bit at ``sampleRate``.
    public static func samples(for id: UUID, in folder: URL) -> [Float]? {
        let url = audioURL(for: id, in: folder)
        // Opening something that isn't a file could wait for ever.
        guard (try? url.resourceValues(forKeys: [.isRegularFileKey]))?.isRegularFile == true,
              let file = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? file.close() }
        guard let data = try? file.read(upToCount: maximumAudioBytes + 1), data.count <= maximumAudioBytes,
              let decoded = try? WAV.decode(data), decoded.sampleRate == sampleRate else { return nil }
        return decoded.samples
    }

    public static func loadManifest(in folder: URL) -> ClipManifest? {
        load(ClipManifest.self, named: manifestName, in: folder)
    }

    public static func loadLabels(in folder: URL) -> ClipLabels? {
        load(ClipLabels.self, named: labelsName, in: folder)
    }

    public static func save(_ manifest: ClipManifest, in folder: URL) throws {
        try write(manifest, named: manifestName, in: folder)
    }

    public static func save(_ labels: ClipLabels, in folder: URL) throws {
        try write(labels, named: labelsName, in: folder)
    }

    /// A person's answers: none when there is no file. Throws when there is
    /// one that can't be read, so it is never mistaken for an empty one.
    public static func loadAnswers(in folder: URL) throws -> ClipAnswers {
        let data: Data
        do {
            data = try Data(contentsOf: folder.appendingPathComponent(answersName))
        } catch CocoaError.fileReadNoSuchFile {
            return ClipAnswers()
        }
        return try WilcoJSON.decoder().decode(ClipAnswers.self, from: data)
    }

    /// Adds one answer to the file. Throws, changing nothing, when the text
    /// can't be used, any of the file can't be read, a newer Wilco wrote it or
    /// the folder is gone: a person's answers can't be worked out again, and a
    /// deleted session's folder must not come back.
    ///
    /// Reads the file and writes it back without a lock, so a session needs
    /// one writer at a time.
    public static func record(_ answer: ClipAnswer, in folder: URL) throws {
        let answer = try answer.tidied()
        var answers = try loadAnswers(in: folder)
        answers.set(answer)
        // One past the limit would be saved but never read.
        guard !answers.isPartial, answers.answers.count <= ClipAnswers.maximumRead else {
            throw ClipAnswers.NotAllRead(isNewer: answers.isNewer)
        }
        try writeFile(answers, named: answersName, in: folder)
    }

    /// Bytes used by every `.clips` folder in the transcripts folder.
    public static func totalSize(in transcripts: URL) -> Int64 {
        var total: Int64 = 0
        for folder in clipsFolders(in: transcripts) {
            guard let files = FileManager.default.enumerator(
                at: folder, includingPropertiesForKeys: [.fileSizeKey, .isRegularFileKey]
            ) else { continue }
            for case let file as URL in files {
                let values = try? file.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey])
                if values?.isRegularFile == true { total += Int64(values?.fileSize ?? 0) }
            }
        }
        return total
    }

    /// Removes every `.clips` folder; transcripts and diagnostics stay. One
    /// that can't be removed doesn't save the rest: the first error is
    /// thrown at the end. The app calls this through ``ClipAnswerWriter``.
    public static func deleteAll(in transcripts: URL) throws {
        var firstError: (any Error)?
        for folder in clipsFolders(in: transcripts) {
            do {
                try FileManager.default.removeItem(at: folder)
            } catch {
                firstError = firstError ?? error
            }
        }
        if let firstError { throw firstError }
    }

    /// Transcripts whose `.clips` folder has a manifest with clips and no
    /// finished labels that still stand with `voters`, newest first by file name, so last
    /// night's show doesn't wait behind older ones.
    /// Folders with no `.jsonl` are skipped.
    public static func needingLabels(in transcripts: URL, voters: [String: String]) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: transcripts, includingPropertiesForKeys: nil)) ?? []
        return entries
            .filter { $0.pathExtension == "jsonl" }
            .filter { transcript in
                let folder = url(forTranscript: transcript)
                guard let manifest = loadManifest(in: folder), !manifest.clips.isEmpty else { return false }
                if let labels = loadLabels(in: folder), labels.finished, labels.stand(withVoters: voters) { return false }
                return true
            }
            .sorted { $0.lastPathComponent > $1.lastPathComponent }
    }

    private static func clipsFolders(in transcripts: URL) -> [URL] {
        let entries = (try? FileManager.default.contentsOfDirectory(at: transcripts, includingPropertiesForKeys: nil)) ?? []
        return entries.filter { $0.pathExtension == fileExtension }
    }

    private static func load<T: Decodable>(_ type: T.Type, named name: String, in folder: URL) -> T? {
        guard let data = try? Data(contentsOf: folder.appendingPathComponent(name)) else { return nil }
        return try? WilcoJSON.decoder().decode(type, from: data)
    }

    private static func write<T: Encodable>(_ value: T, named name: String, in folder: URL) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try writeFile(value, named: name, in: folder)
    }

    /// Fails when the folder doesn't exist.
    private static func writeFile<T: Encodable>(_ value: T, named name: String, in folder: URL) throws {
        let encoder = WilcoJSON.encoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try encoder.encode(value).write(to: folder.appendingPathComponent(name), options: .atomic)
    }
}
