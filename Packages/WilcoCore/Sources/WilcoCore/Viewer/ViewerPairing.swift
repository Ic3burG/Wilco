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

    /// Most sender addresses whose wrong codes are tracked at once.
    public static let trackedAddressLimit = 256

    public private(set) var code: String?
    public private(set) var pending: [PendingPairing] = []
    private var opened: Date?
    /// Wrong-code times in the last second, per sender address.
    private var wrongAttempts: [String: [Date]] = [:]
    /// Requests removed by an internal sweep that the caller has not heard about yet.
    private var unreported: [UUID] = []

    public init() {}

    public mutating func open(code: String, now: Date) {
        self.code = code
        opened = now
        pending = []
        wrongAttempts = [:]
        unreported = []
    }

    public mutating func close() {
        code = nil
        opened = nil
        pending = []
    }

    /// Wrong codes are counted per sender address over a sliding second.
    /// While ten or more from one address fall in the last second, every
    /// submit from that address (right or wrong) is throttled; other
    /// addresses are unaffected. Expired requests and an expired window are
    /// dealt with first, whether or not the caller has run `expire`.
    public mutating func submit(code presented: String, name: String, address: String, now: Date) -> PairSubmit {
        sweep(now: now)
        guard let code else { return .noWindow }
        let key = String(address.prefix(64))
        let recent = prune(key, now: now)
        if recent.count >= Self.wrongPerSecond { return .throttled }
        guard ViewerToken.constantTimeEqual(Array(presented.utf8), Array(code.utf8)) else {
            record(wrong: now, for: key, recent: recent)
            return .wrongCode
        }
        guard pending.count < Self.pendingLimit else { return .tooManyPending }
        let request = PendingPairing(name: Self.cleanName(name), address: address, asked: now)
        pending.append(request)
        return .pending(request)
    }

    /// The result of `decide`.
    /// - `viewer`: the new viewer when the request was allowed; nil for a deny
    ///   or for an ID that is unknown or has expired.
    /// - `dropped`: other requests that are no longer waiting (cleared by an
    ///   allow, or expired on the way in). The caller must answer each held
    ///   connection. Empty after a plain deny.
    public struct Decision: Equatable, Sendable {
        public var viewer: PairedViewer?
        public var dropped: [UUID]
    }

    /// Allow returns the new viewer, closes the window and drops the other
    /// requests (listed in `dropped`). Deny removes only that request.
    public mutating func decide(_ id: UUID, allow: Bool, token: String, now: Date) -> Decision {
        sweep(now: now)
        var dropped = takeUnreported()
        guard let index = pending.firstIndex(where: { $0.id == id }) else {
            return Decision(viewer: nil, dropped: dropped)
        }
        let request = pending.remove(at: index)
        guard allow else { return Decision(viewer: nil, dropped: dropped) }
        dropped += pending.map(\.id)
        close()
        let viewer = PairedViewer(name: request.name, tokenHash: ViewerToken.hash(token), paired: now)
        return Decision(viewer: viewer, dropped: dropped)
    }

    /// Drops requests older than 120 s and closes the window after 300 s.
    /// Returns the IDs removed, including any a `submit` or `decide` already swept.
    public mutating func expire(now: Date) -> [UUID] {
        sweep(now: now)
        return takeUnreported()
    }

    private mutating func takeUnreported() -> [UUID] {
        defer { unreported = [] }
        return unreported
    }

    private mutating func sweep(now: Date) {
        pending.removeAll { request in
            let old = now.timeIntervalSince(request.asked) >= Self.pendingSeconds
            if old { unreported.append(request.id) }
            return old
        }
        if let opened, now.timeIntervalSince(opened) >= Self.windowSeconds {
            unreported += pending.map(\.id)
            close()
        }
    }

    private mutating func prune(_ key: String, now: Date) -> [Date] {
        let recent = (wrongAttempts[key] ?? []).filter { now.timeIntervalSince($0) < 1 && $0 <= now }
        if recent.isEmpty { wrongAttempts[key] = nil } else { wrongAttempts[key] = recent }
        return recent
    }

    private mutating func record(wrong now: Date, for key: String, recent: [Date]) {
        if wrongAttempts[key] == nil, wrongAttempts.count >= Self.trackedAddressLimit {
            // Drop entries that have aged out, then the oldest-touched if still full.
            for (other, times) in wrongAttempts where !times.contains(where: { now.timeIntervalSince($0) < 1 }) {
                wrongAttempts[other] = nil
            }
            if wrongAttempts.count >= Self.trackedAddressLimit,
               let oldest = wrongAttempts.min(by: { ($0.value.last ?? .distantPast) < ($1.value.last ?? .distantPast) })?.key {
                wrongAttempts[oldest] = nil
            }
        }
        wrongAttempts[key] = recent + [now]
    }

    /// Trimmed, control characters dropped, at most 64 characters and at most
    /// 64 unicode scalars (so stacked combining marks can't pad it); empty
    /// becomes "Browser".
    public static func cleanName(_ name: String) -> String {
        let kept = name.unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
        var text = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > PairedViewers.nameLimit { text = String(text.prefix(PairedViewers.nameLimit)) }
        if text.unicodeScalars.count > PairedViewers.nameLimit {
            text = String(String.UnicodeScalarView(text.unicodeScalars.prefix(PairedViewers.nameLimit)))
        }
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
