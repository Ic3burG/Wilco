import AVFoundation
import WilcoCore

/// Plays one saved clip at a time, and never while capturing: the Mac's
/// output may feed comms, and a clip can hold a cue.
@MainActor
@Observable
final class ClipPlayer {
    /// A clip is playing, or being read so it can.
    private(set) var isPlaying = false
    /// The last clip asked for was missing or damaged.
    private(set) var couldNotPlay = false

    @ObservationIgnored private let isCapturing: @MainActor () -> Bool
    @ObservationIgnored private var reading: Task<Void, Never>?
    @ObservationIgnored private var player: AVAudioPlayer?
    /// The player doesn't keep its delegate.
    @ObservationIgnored private var ending: Ending?

    init(isCapturing: @escaping @MainActor () -> Bool) {
        self.isCapturing = isCapturing
    }

    /// Plays a clip from a session's `.clips` folder. The file is read and
    /// checked away from the main thread, and the system is given a new copy
    /// of its samples, never the file.
    func play(_ clip: UUID, in folder: URL) {
        stop()
        guard !isCapturing() else { return }
        isPlaying = true
        reading = Task {
            let audio = await Task.detached(priority: .userInitiated) { () -> Data? in
                guard let samples = ClipsFolder.samples(for: clip, in: folder), !samples.isEmpty else { return nil }
                return WAV.encode(samples, sampleRate: ClipsFolder.sampleRate)
            }.value
            // Stopped while it was being read. Nothing below waits, so
            // capture can't start between this and the sound.
            guard !Task.isCancelled else { return }
            start(audio)
        }
    }

    /// Silence at once, whether a clip is playing or still being read.
    func stop() {
        reading?.cancel()
        reading = nil
        player?.stop()
        player = nil
        ending = nil
        isPlaying = false
        couldNotPlay = false
    }

    private func start(_ audio: Data?) {
        guard !isCapturing() else { return stop() }
        let ending = Ending { [weak self] in self?.ended($0) }
        guard let audio, let player = try? AVAudioPlayer(data: audio) else { return failed() }
        player.delegate = ending
        self.player = player
        self.ending = ending
        if !player.play() { failed() }
    }

    private func failed() {
        stop()
        couldNotPlay = true
    }

    private func ended(_ which: ObjectIdentifier) {
        // An earlier clip's ending can arrive after the next one starts.
        guard let player, ObjectIdentifier(player) == which else { return }
        stop()
    }

    private final class Ending: NSObject, AVAudioPlayerDelegate {
        private let ended: @MainActor (ObjectIdentifier) -> Void

        init(_ ended: @escaping @MainActor (ObjectIdentifier) -> Void) { self.ended = ended }

        nonisolated func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
            let which = ObjectIdentifier(player)
            Task { @MainActor [ended] in ended(which) }
        }
    }
}
