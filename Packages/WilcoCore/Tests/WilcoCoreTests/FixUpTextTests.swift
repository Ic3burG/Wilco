import Foundation
import Testing

@testable import WilcoCore

@Suite struct FixUpTextTests {
    let tea = FixUp(find: "T Time", replacement: "Tea Time")

    private func applied(_ text: String) -> String {
        FixUpText.applying([tea], to: text)
    }

    @Test func replacesWholeWordsIgnoringCase() {
        #expect(applied("standby t time cue five") == "standby Tea Time cue five")
    }

    @Test func leavesPartsOfWords() {
        #expect(applied("at timer") == "at timer")
    }

    @Test func keepsPossessive() {
        #expect(applied("T Time's cue") == "Tea Time's cue")
        #expect(applied("T Time’s cue") == "Tea Time’s cue")
        #expect(applied("T TIME'S cue") == "Tea Time'S cue")
    }

    @Test func aFindMayItselfBePossessive() {
        let fixUps = [tea, FixUp(find: "T Time’s", replacement: "Teatime's")]
        #expect(FixUpText.applying(fixUps, to: "T Time's cue") == "Teatime's cue")
    }

    @Test func readsHyphenAsAGap() {
        #expect(applied("T-Time, go.") == "Tea Time, go.")
        let hyphenated = FixUp(find: "T-Time", replacement: "Tea Time")
        #expect(FixUpText.applying([hyphenated], to: "T Time, go.") == "Tea Time, go.")
    }

    @Test func doesNotCrossASentence() {
        #expect(applied("T. Time to go") == "T. Time to go")
    }

    @Test func replacesEveryPlace() {
        #expect(applied("T Time, T Time") == "Tea Time, Tea Time")
    }

    @Test func keepsTheRestExactly() {
        #expect(applied("  “T  Time”…\nnow ") == "  “Tea Time”…\nnow ")
    }

    private func applied(_ find: String, _ replacement: String, to text: String) -> String {
        FixUpText.applying([FixUp(find: find, replacement: replacement)], to: text)
    }

    @Test func matchesPunctuationTypedInTheFind() {
        #expect(applied("St. Mark", "Saint Mark", to: "ask St. Mark now") == "ask Saint Mark now")
        #expect(applied("St. Mark", "Saint Mark", to: "St Mark") == "Saint Mark")
        #expect(applied("St. Mark", "Saint Mark", to: "St.Mark") == "Saint Mark")
        #expect(applied("D.J.", "Deejay", to: "D.J.") == "Deejay")
        #expect(applied("D.J.", "Deejay", to: "D J") == "Deejay")
        #expect(applied("St. Mark", "Saint Mark", to: "St, Mark") == "St, Mark")
        #expect(applied("T Time", "Tea Time", to: "T. Time to go") == "T. Time to go")
    }

    @Test func replacesTheFindsClosingPunctuation() {
        #expect(applied("D.J.", "Deejay", to: "D.J. go") == "Deejay go")
        #expect(applied("D.J.", "Deejay", to: "D.J, go") == "Deejay, go")
        #expect(applied("D.J.", "Deejay", to: "D.J . go") == "Deejay . go")
        #expect(applied("T Time", "Tea Time", to: "T Time. Go") == "Tea Time. Go")
    }

    @Test func punctuationIsAllowedOnlyForItsOwnFind() {
        let fixUps = [
            FixUp(find: "St. Mark", replacement: "Saint Mark"),
            FixUp(find: "St Mark Two", replacement: "Mark 2"),
        ]
        #expect(FixUpText.applying(fixUps, to: "St. Mark Two") == "Saint Mark Two")
        #expect(FixUpText.applying(fixUps, to: "St Mark Two") == "Mark 2")
    }

    @Test func disabledDoesNothing() {
        let off = FixUp(find: "T Time", replacement: "Tea Time", isEnabled: false)
        #expect(FixUpText.applying([off], to: "T Time") == "T Time")
    }

    @Test func longestWins() {
        let fixUps = [tea, FixUp(find: "T Time Two", replacement: "Tea Time 2")]
        #expect(FixUpText.applying(fixUps, to: "T Time Two") == "Tea Time 2")
        #expect(FixUpText.applying(fixUps, to: "T Time too") == "Tea Time too")
    }

    @Test func doesNotChain() {
        let fixUps = [FixUp(find: "a", replacement: "b"), FixUp(find: "b", replacement: "c")]
        #expect(FixUpText.applying(fixUps, to: "a") == "b")
    }

    @Test func limitsStayQuick() {
        // All share their first word, the worst case for the lookup.
        let fixUps = (0..<FixUp.maximumCount).map {
            FixUp(find: "T Time \($0)", replacement: "Tea Time \($0)")
        }
        let line = String(repeating: "T Time ", count: 10_000)
        let start = ContinuousClock.now
        #expect(FixUpText.applying(fixUps, to: line) == line)
        #expect(ContinuousClock.now - start < .seconds(5))
    }

    @Test func cleanedRejectsBlankAndLong() {
        #expect(FixUp.cleaned("") == nil)
        #expect(FixUp.cleaned("…") == nil)
        #expect(FixUp.cleaned(String(repeating: "a", count: 81)) == nil)
        #expect(FixUp.cleaned(String(repeating: "a", count: 80))?.count == 80)
        #expect(FixUp.cleaned(" T\nTime ") == "T Time")
        #expect(FixUp.cleaned("T\u{0}\t Time\r\n") == "T Time")
        #expect(FixUp.cleaned(String(repeating: "a", count: 1_000_000)) == nil)
        #expect(FixUp.cleaned(String(repeating: " ", count: 1_000_000) + "a") == nil)
    }

    @Test func wordsIgnoreCaseApostropheStyleAndHyphens() {
        let one = FixUp(find: "T-Time’s", replacement: "x")
        let other = FixUp(find: "t  time's", replacement: "y")
        #expect(one.words == ["t", "time's"])
        #expect(one.words == other.words)
    }

    @Test func decodingFillsMissingIDAndSwitch() throws {
        let data = Data(#"{"find":"T Time","replacement":"Tea Time"}"#.utf8)
        let fixUp = try JSONDecoder().decode(FixUp.self, from: data)
        #expect(fixUp.find == "T Time")
        #expect(fixUp.replacement == "Tea Time")
        #expect(fixUp.isEnabled)
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(FixUp.self, from: Data(#"{"find":"T Time"}"#.utf8))
        }
        #expect(throws: DecodingError.self) {
            try JSONDecoder().decode(FixUp.self, from: Data(#"{"replacement":"Tea Time"}"#.utf8))
        }
    }
}
