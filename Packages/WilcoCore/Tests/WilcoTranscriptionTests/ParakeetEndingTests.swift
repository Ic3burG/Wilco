import FluidAudio
import Testing
@testable import WilcoTranscription

/// Parakeet sometimes finishes a short call by itself, with every invented
/// word on the last step of the audio. Words here are made up.
@Suite struct ParakeetEndingTests {
    private func piece(_ text: String, _ start: Double, _ confidence: Float = 0.9) -> TokenTiming {
        TokenTiming(token: text, tokenId: 0, startTime: start, endTime: start + 0.08, confidence: confidence)
    }

    private func trimmedText(_ tokens: [TokenTiming], audioSeconds: Double) -> String? {
        ParakeetEnding.trimmed(tokens, audioSeconds: audioSeconds).map(ParakeetEnding.text)
    }

    @Test func wordsPiledOnTheLastStepAreDropped() {
        let tokens = [
            piece(" Stand", 0.16), piece("by", 0.32),
            piece(" the", 1.12, 0.2), piece(" lamp", 1.12, 0.1), piece("s", 1.12, 1), piece(".", 1.12, 0.4),
        ]
        #expect(trimmedText(tokens, audioSeconds: 1.24) == "Standby")
    }

    @Test func theMarkerCanBeAnUnderscoreBlock() {
        let tokens = [piece("▁Copy", 0.16), piece("▁that", 1.12), piece("▁one", 1.12)]
        #expect(trimmedText(tokens, audioSeconds: 1.24) == "Copy")
    }

    @Test func aFullStopAfterTheInventedWordsGoesToo() {
        let tokens = [piece(" Copy", 0.16), piece(" that", 1.04), piece(" one", 1.04), piece(".", 1.12)]
        #expect(trimmedText(tokens, audioSeconds: 1.24) == "Copy")
    }

    @Test func aWordOneStepBeforeThePileUpGoesToo() {
        // The made-up ending can start one 0.08 s step early.
        let tokens = [piece(" Copy", 0.32), piece(" that", 1.28), piece(" one", 1.36), piece(" now", 1.36), piece(".", 1.36)]
        #expect(trimmedText(tokens, audioSeconds: 1.5) == "Copy")
        // Two steps before is a word of its own.
        let apart = [piece(" Copy", 0.32), piece(" that", 1.2), piece(" one", 1.36), piece(" now", 1.36)]
        #expect(trimmedText(apart, audioSeconds: 1.5) == "Copy that")
    }

    @Test func punctuationOnTheLastRealWordStays() {
        let tokens = [piece(" Copy", 0.16), piece(",", 1.12), piece(" that", 1.12), piece(" one", 1.12)]
        #expect(trimmedText(tokens, audioSeconds: 1.24) == "Copy,")
    }

    @Test func oneWordOnTheLastStepStays() {
        let tokens = [piece(" Lamps", 0.16), piece(" g", 1.12), piece("o", 1.12), piece(".", 1.12)]
        #expect(ParakeetEnding.trimmed(tokens, audioSeconds: 1.24) == nil)
    }

    @Test func wordsTogetherAwayFromTheEndStay() {
        let tokens = [piece(" Copy", 0.16), piece(" that", 0.8), piece(" one", 0.8)]
        #expect(ParakeetEnding.trimmed(tokens, audioSeconds: 2) == nil)
    }

    @Test func aLineThatIsAllPileUpStays() {
        let tokens = [piece(" Copy", 1.12), piece(" that", 1.12), piece(" one", 1.12)]
        #expect(ParakeetEnding.trimmed(tokens, audioSeconds: 1.24) == nil)
        // The first piece counts as a word even without a marker.
        #expect(ParakeetEnding.trimmed([piece("Copy", 1.12), piece(" that", 1.12)], audioSeconds: 1.24) == nil)
    }

    @Test func nothingToTrimInNothing() {
        #expect(ParakeetEnding.trimmed([], audioSeconds: 1) == nil)
        #expect(ParakeetEnding.confidence(of: []) == 0)
    }

    @Test func confidenceDescribesTheWordsThatStay() throws {
        let tokens = [piece(" Stand", 0.16, 0.5), piece("by", 0.32, 1), piece(" the", 1.12, 0.1), piece(" lamp", 1.12, 0.1)]
        let kept = try #require(ParakeetEnding.trimmed(tokens, audioSeconds: 1.24))
        #expect(abs(ParakeetEnding.confidence(of: kept) - 0.75) < 0.001)
    }
}
