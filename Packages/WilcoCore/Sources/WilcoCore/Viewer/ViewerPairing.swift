import Foundation
import Security

public struct PendingPairing: Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    public var address: String
    public var asked: Date

    public init(id: UUID = UUID(), name: String, address: String, asked: Date) {
        self.id = id
        self.name = name
        self.address = address
        self.asked = asked
    }
}

public enum PairSubmit: Equatable, Sendable {
    case noWindow, wrongCode, throttled, tooManyPending
    case pending(PendingPairing)
}

/// The pairing window: a 6-digit code on the show Mac, and requests waiting
/// for the operator's Allow. Pure state; the caller supplies the time.
public struct ViewerPairing: Sendable {
    public static let windowSeconds: TimeInterval = 300
    public static let pendingSeconds: TimeInterval = 120
    public static let pendingLimit = 3
    public static let wrongPerSecond = 10

    public private(set) var code: String?
    public private(set) var pending: [PendingPairing] = []
    private var opened: Date?
    private var wrongAttempts: [Date] = []

    public init() {}

    public mutating func open(code: String, now: Date) {
        self.code = code
        opened = now
        pending = []
        wrongAttempts = []
    }

    public mutating func close() {
        code = nil
        opened = nil
        pending = []
    }

    /// Wrong codes are counted over a sliding second across all senders.
    /// While ten or more fall in the last second, every submit is throttled.
    public mutating func submit(code presented: String, name: String, address: String, now: Date) -> PairSubmit {
        guard let code else { return .noWindow }
        wrongAttempts.removeAll { now.timeIntervalSince($0) >= 1 || $0 > now }
        if wrongAttempts.count >= Self.wrongPerSecond { return .throttled }
        guard ViewerToken.constantTimeEqual(Array(presented.utf8), Array(code.utf8)) else {
            wrongAttempts.append(now)
            return .wrongCode
        }
        guard pending.count < Self.pendingLimit else { return .tooManyPending }
        let request = PendingPairing(name: Self.cleanName(name), address: address, asked: now)
        pending.append(request)
        return .pending(request)
    }

    /// Allow returns the new viewer, closes the window and drops the other
    /// requests. Deny removes only that request.
    public mutating func decide(_ id: UUID, allow: Bool, token: String, now: Date) -> PairedViewer? {
        guard let index = pending.firstIndex(where: { $0.id == id }) else { return nil }
        let request = pending.remove(at: index)
        guard allow else { return nil }
        close()
        return PairedViewer(name: request.name, tokenHash: ViewerToken.hash(token), paired: now)
    }

    /// Drops requests older than 120 s and closes the window after 300 s.
    /// Returns the IDs removed.
    public mutating func expire(now: Date) -> [UUID] {
        var removed: [UUID] = []
        pending.removeAll { request in
            let old = now.timeIntervalSince(request.asked) >= Self.pendingSeconds
            if old { removed.append(request.id) }
            return old
        }
        if let opened, now.timeIntervalSince(opened) >= Self.windowSeconds {
            removed += pending.map(\.id)
            close()
        }
        return removed
    }

    /// Trimmed, control characters dropped, at most 64 characters; empty becomes "Browser".
    public static func cleanName(_ name: String) -> String {
        let kept = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        var text = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > PairedViewers.nameLimit { text = String(text.prefix(PairedViewers.nameLimit)) }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Browser" : text
    }

    /// Six digits, uniform: random 32-bit values at or above the largest
    /// multiple of a million are rejected, so there is no modulo bias.
    public static func newCode() -> String {
        let limit = UInt32.max - (UInt32.max % 1_000_000)
        for _ in 0..<16 {
            var bytes = [UInt8](repeating: 0, count: 4)
            if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess { break }
            let value = bytes.reduce(UInt32(0)) { $0 << 8 | UInt32($1) }
            if value < limit { return format(value % 1_000_000) }
        }
        return format(UInt32.random(in: 0..<1_000_000))
    }

    private static func format(_ n: UInt32) -> String {
        let s = String(n)
        return String(repeating: "0", count: 6 - s.count) + s
    }
}
