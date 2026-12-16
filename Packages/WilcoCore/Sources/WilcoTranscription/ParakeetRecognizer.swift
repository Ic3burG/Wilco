import FluidAudio
import Foundation
import WilcoCore

public enum ParakeetLanguages {
    /// The Parakeet language for a channel's locale identifier. Empty means
    /// detect; a language the model doesn't have also gives nil.
    public static func language(for identifier: String) -> Language? {
        guard !identifier.isEmpty else { return nil }
        let code = identifier.split(whereSeparator: { $0 == "_" || $0 == "-" }).first.map { $0.lowercased() } ?? ""
        return Language(rawValue: code)
    }
}

/// Parakeet transcribes each utterance whole. All channels share one
/// `AsrManager`, which takes their utterances one at a time.
public struct ParakeetRecognizer: UtteranceRecognizer {
    let store: ParakeetModelStore
    let language: Language?
    /// Boosts the channel's vocabulary; nil when it doesn't apply.
    let booster: ParakeetBooster?

    public init(store: ParakeetModelStore, language: Language?, vocabulary: [String] = []) {
        self.init(store: store, language: language, vocabulary: vocabulary, rescorer: ParakeetVocabulary.rescorerConfig)
    }

    /// `rescorer` is for tests that compare rescorer settings.
    init(store: ParakeetModelStore, language: Language?, vocabulary: [String], rescorer: VocabularyRescorer.Config) {
        self.store = store
        self.language = language
        booster = ParakeetVocabulary.applies(language: language, terms: vocabulary)
            ? ParakeetBooster(store: store, terms: vocabulary, config: rescorer) : nil
    }

    public func prepare() async throws {
        _ = try await store.manager()
        // Load the vocabulary model now rather than on the first call.
        _ = await booster?.current()
    }

    public func recognize(_ samples: [Float]) async throws -> Recognition? {
        // Counted before the model loads, so no preview starts while a
        // final line waits for it.
        let gate = store.previewGate
        await gate.beginFinal()
        do {
            let recognition = try await recognizeFinal(samples)
            await gate.endFinal()
            return recognition
        } catch {
            await gate.endFinal()
            throw error
        }
    }

    /// Transcribes the audio so far, without vocabulary boosting, only when
    /// no final line is in flight on the shared model. Nil when skipped or
    /// when anything goes wrong: a missed preview costs nothing.
    public func preview(_ samples: [Float]) async -> Recognition? {
        let gate = store.previewGate
        guard await gate.tryBeginPreview() else { return nil }
        let recognition = try? await previewUnchecked(samples)
        await gate.endPreview()
        return recognition
    }

    private func previewUnchecked(_ samples: [Float]) async throws -> Recognition {
        let manager = try await store.manager()
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let audio = Self.padded(samples)
        let result = try await manager.transcribe(audio, decoderState: &state, language: language)
        let heard = Self.withoutInventedEnding(result, audio: audio)
        return Recognition(text: heard.text, confidence: heard.confidence)
    }

    /// Parakeet refuses clips under a second; short calls ("Copy that.") get
    /// trailing silence.
    private static func padded(_ samples: [Float]) -> [Float] {
        let minimum = ASRConstants.minimumRequiredSamples(forSampleRate: 16_000)
        return samples.count < minimum ? samples + [Float](repeating: 0, count: minimum - samples.count) : samples
    }

    private func recognizeFinal(_ samples: [Float]) async throws -> Recognition? {
        let manager = try await store.manager()
        let audio = Self.padded(samples)
        var state = TdtDecoderState.make(decoderLayers: await manager.decoderLayerCount)
        let result = try await manager.transcribe(audio, decoderState: &state, language: language)
        // Before the vocabulary step, so it can't turn an invented word into a name.
        let heard = Self.withoutInventedEnding(result, audio: audio)
        var text = heard.text
        var words = Self.words(from: heard.timings)
        if let session = await booster?.current(),
           case let timings = heard.timings, !timings.isEmpty,
           // With 10 terms or fewer this is always true; larger
           // vocabularies skip the CTC pass when no word is close to a term.
           session.hasCTCRescoringCandidates(text: text, tokenTimings: timings),
           // Without a replacement, rescore hands back `text` unchanged,
           // which `accepts` refuses.
           let rescored = await session.rescore(text: text, tokenTimings: timings, audioSamples: audio),
           ParakeetVocabulary.accepts(original: text, rescored: rescored.text) {
            text = rescored.text
            // The timings were for the text before the rescore.
            words = ParakeetVocabulary.retimed(words, to: text)
        }
        return Recognition(text: text, confidence: heard.confidence, words: words)
    }

    private static func withoutInventedEnding(
        _ result: ASRResult, audio: [Float]
    ) -> (text: String, confidence: Double, timings: [TokenTiming]) {
        let timings = result.tokenTimings ?? []
        guard let kept = ParakeetEnding.trimmed(timings, audioSeconds: Double(audio.count) / 16_000) else {
            return (result.text, Double(result.confidence), timings)
        }
        return (ParakeetEnding.text(of: kept), ParakeetEnding.confidence(of: kept), kept)
    }

    /// Words from Parakeet's sub-word tokens: a token starting with "▁" (or a
    /// space) starts a word, the rest continue it. Times are seconds from the
    /// start of the audio given to the model.
    static func words(from tokens: [TokenTiming]) -> [TimedWord] {
        buildWordTimings(from: tokens).map { TimedWord(text: $0.word, start: $0.startTime, end: $0.endTime) }
    }
}
