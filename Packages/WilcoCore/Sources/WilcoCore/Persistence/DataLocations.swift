import Foundation

/// Where Wilco keeps its data: `~/Library/Application Support/Wilco`.
public enum DataLocations {
    public static var root: URL {
        URL.applicationSupportDirectory.appending(path: "Wilco", directoryHint: .isDirectory)
    }

    public static var transcripts: URL { root.appending(path: "Transcripts", directoryHint: .isDirectory) }
    /// Saved show setups, one `‹UUID›.wilco` each.
    public static var configurations: URL { root.appending(path: "Configurations", directoryHint: .isDirectory) }
    /// The browsers allowed to watch the live transcript (mode 0600).
    public static var viewers: URL { root.appending(path: "Viewers.json") }
    /// Named marker sets for the report, one `‹UUID›.json` each.
    public static var markerPresets: URL { root.appending(path: "Presets/Markers", directoryHint: .isDirectory) }
    /// WhisperKit download base; models live under `models/argmaxinc/whisperkit-coreml/<variant>`.
    public static var whisperModels: URL { root.appending(path: "WhisperModels", directoryHint: .isDirectory) }
    /// Parakeet models, one folder per model repository.
    public static var parakeetModels: URL { root.appending(path: "ParakeetModels", directoryHint: .isDirectory) }
    /// Parakeet Ultra, which labelling uses as one voter.
    public static var parakeetUltraModels: URL { root.appending(path: "ParakeetUltraModels", directoryHint: .isDirectory) }
    /// The speaker-separation model used to label exchanges.
    public static var sortformerModels: URL { root.appending(path: "SortformerModels", directoryHint: .isDirectory) }
    /// The speaker-embedding model used to tell voices apart.
    public static var voiceModels: URL { root.appending(path: "VoiceModels", directoryHint: .isDirectory) }
}
