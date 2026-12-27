import Foundation

/// A "heard this, write that" pair that corrects a name the speech model
/// keeps getting wrong.
public struct FixUp: Codable, Hashable, Identifiable, Sendable {
    /// Longest `find` or `replacement`, in characters.
    public static let maximumLength = 80
    /// Most fix-ups one show keeps.
    public static let maximumCount = 200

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
        // Checked first, so a huge string from a damaged file costs nothing.
        guard text.utf8.dropFirst(maximumInputBytes).isEmpty else { return nil }
        let separators = CharacterSet.whitespacesAndNewlines.union(.controlCharacters)
        let line = text.unicodeScalars
            .split { separators.contains($0) }
            .map { String($0) }
            .joined(separator: " ")
        guard line.count <= maximumLength, line.contains(where: { $0.isLetter || $0.isNumber })
        else { return nil }
        return line
    }

    /// Room for ``maximumLength`` characters of any ordinary script.
    private static let maximumInputBytes = 2_000
}
