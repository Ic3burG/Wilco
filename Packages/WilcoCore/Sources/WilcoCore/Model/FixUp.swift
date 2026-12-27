import Foundation

/// A "heard this, write that" pair that corrects a name the speech model
/// keeps getting wrong.
public struct FixUp: Codable, Hashable, Identifiable, Sendable {
    /// Longest `find` or `replacement`, in characters.
    public static let maximumLength = 80
    /// Most fix-ups one show keeps.
    public static let maximumCount = 200
    /// Most entries read from a show file. The rest are never looked at, so a
    /// file can't hold up opening with millions of them.
    static let maximumRead = 1_000

    public var id: UUID
    public var find: String
    public var replacement: String
    public var isEnabled: Bool

    public init(id: UUID = UUID(), find: String, replacement: String, isEnabled: Bool = true) {
        self.id = id
        self.find = find
        self.replacement = replacement
        self.isEnabled = isEnabled
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decodeIfPresent(UUID.self, forKey: .id) ?? UUID()
        find = try container.decode(String.self, forKey: .find)
        replacement = try container.decode(String.self, forKey: .replacement)
        isEnabled = try container.decodeIfPresent(Bool.self, forKey: .isEnabled) ?? true
    }

    /// The words `find` is matched by. Two finds with the same words are the
    /// same find.
    var words: [String] { FixUpText.words(in: find).map(\.key) }

    /// `text` as one tidy line: newlines and control characters become
    /// spaces, runs of spaces become one and the ends are trimmed. `nil`
    /// when no letter or digit is left or it is over ``maximumLength``.
    public static func cleaned(_ text: String) -> String? {
        cleaned(text, maximumLength: maximumLength)
    }

    /// The same for text with its own length limit.
    static func cleaned(_ text: String, maximumLength: Int) -> String? {
        // Checked first, so a huge string from a damaged file costs nothing.
        guard text.utf8.dropFirst(maximumLength * inputBytesPerCharacter).isEmpty else { return nil }
        let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let line = text.unicodeScalars
            .split { separators.contains($0) }
            .map { String($0) }
            .joined(separator: " ")
        guard line.count <= maximumLength, line.contains(where: { $0.isLetter || $0.isNumber })
        else { return nil }
        return line
    }

    /// Room for a character of any ordinary script.
    private static let inputBytesPerCharacter = 25
}

// MARK: Adding by hand

extension FixUp {
    /// Why a pair can't be added.
    public enum Refusal: Equatable, Sendable {
        /// A text has no letter or digit.
        case blank
        /// A text is over ``FixUp/maximumLength``.
        case tooLong
        /// Both texts are exactly the same.
        case same
        /// This fix-up already has the same `find`.
        case taken(by: FixUp)
        /// The list has ``FixUp/maximumCount``.
        case full

        /// What to tell the person, or `nil` when it's plain to see.
        public var message: String? {
            switch self {
            case .blank, .same: nil
            case .tooLong: "Each side can have up to \(FixUp.maximumLength) characters."
            case .taken(let fixUp): "“\(fixUp.find)” already has a fix-up."
            case .full: "This show has \(FixUp.maximumCount) fix-ups, the most it can keep."
            }
        }
    }

    /// Why this pair can't join `list`, or `nil` when it can.
    public static func refusal(find: String, replacement: String, in list: [FixUp]) -> Refusal? {
        guard let cleanFind = cleaned(find), let cleanReplacement = cleaned(replacement) else {
            let isTooLong = [find, replacement].contains { text in
                cleaned(text) == nil && text.contains { $0.isLetter || $0.isNumber }
            }
            return isTooLong ? .tooLong : .blank
        }
        guard cleanFind != cleanReplacement else { return .same }
        let words = FixUp(find: cleanFind, replacement: cleanReplacement).words
        if let taken = list.first(where: { $0.words == words }) { return .taken(by: taken) }
        return list.count < maximumCount ? nil : .full
    }

    /// `list` with this pair at the end, tidied and on, or `nil` when it
    /// can't be added.
    public static func adding(find: String, replacement: String, to list: [FixUp]) -> [FixUp]? {
        guard refusal(find: find, replacement: replacement, in: list) == nil,
              let find = cleaned(find), let replacement = cleaned(replacement) else { return nil }
        return list + [FixUp(find: find, replacement: replacement)]
    }

    /// The warning for phrases a fix-up stops rules hearing, or `nil` for none.
    public static func silencedWarning(_ phrases: [String]) -> String? {
        guard !phrases.isEmpty else { return nil }
        var named = phrases.prefix(3).map(quoted)
        if named.count == 1 { return "A rule or highlight listens for \(named[0]) and won’t hear it any more." }
        if phrases.count > named.count { named.append("\(phrases.count - named.count) more") }
        let list = named.dropLast().joined(separator: ", ") + " and " + named[named.count - 1]
        return "Rules or highlights listen for \(list) and won’t hear them any more."
    }

    /// Phrases come from the show, so can be any length.
    static func quoted(_ phrase: String) -> String { "“\(phrase.count > 40 ? phrase.prefix(40) + "…" : phrase[...])”" }
}
