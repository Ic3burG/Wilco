import FluidAudio
import Foundation

/// Removes the ending Parakeet sometimes makes up when a short call stops
/// ("Copy" heard as "Copy that one"). It puts every invented word on the last
/// step of the audio, where nobody could have said them all.
enum ParakeetEnding {
    /// How close to the end of the audio the invented words sit. The
    /// model's steps are 0.08 s and the last part-step isn't used.
    static let window = 0.25

    /// The word pieces without an invented ending, or nil when there is none.
    /// A single word stays, since a short real word can end there. So does a
    /// line with nothing before the pile-up: losing a real line is worse.
    static func trimmed(_ tokens: [TokenTiming], audioSeconds: Double) -> [TokenTiming]? {
        let wordStarts = tokens.indices.filter { $0 == tokens.startIndex || startsWord(tokens[$0].token) }
        guard let last = wordStarts.last else { return nil }
        let time = tokens[last].startTime
        guard time >= audioSeconds - window else { return nil }
        let piled = wordStarts.filter { abs(tokens[$0].startTime - time) < 0.001 }
        guard piled.count >= 2, let first = piled.first else { return nil }
        let kept = Array(tokens[..<first])
        return text(of: kept).isEmpty ? nil : kept
    }

    /// Joins word pieces the way FluidAudio does.
    static func text(of tokens: [TokenTiming]) -> String {
        tokens.map(\.token).joined()
            .replacingOccurrences(of: "▁", with: " ")
            .trimmingCharacters(in: .whitespaces)
    }

    static func confidence(of tokens: [TokenTiming]) -> Double {
        tokens.isEmpty ? 0 : tokens.reduce(0) { $0 + Double($1.confidence) } / Double(tokens.count)
    }

    private static func startsWord(_ piece: String) -> Bool {
        piece.hasPrefix("▁") || piece.hasPrefix(" ")
    }
}
