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
    /// Most distinct addresses counted for the operator warning.
    public static let warningAddressLimit = 1_024

    public private(set) var code: String?
    public private(set) var pending: [PendingPairing] = []
    /// Wrong codes seen since the window was opened (for an operator warning; never blocks).
    public private(set) var wrongThisWindow = 0
    /// Distinct sender addresses behind those wrong codes; stops growing at 1,024.
    public var wrongAddressesThisWindow: Int { wrongKeysThisWindow.count }
    private var wrongKeysThisWindow = Set<String>()
    private var opened: Date?
    /// Wrong-code times in the last second, per normalised sender address.
    private var wrongAttempts: [String: [Date]] = [:]
    /// Requests removed without the caller being told (by `open`, `close` or a
    /// sweep). The next `expire` or `decide` returns them, so each held
    /// connection can be answered.
    private var unreported: [UUID] = []

    /// How many sender addresses currently have live throttle entries.
    var trackedAddressCount: Int { wrongAttempts.count }

    public init() {}

    /// Opens a window with this code. Requests still waiting are reported by
    /// the next `expire` or `decide`.
    public mutating func open(code: String, now: Date) {
        unreported += pending.map(\.id)
        self.code = code
        opened = now
        pending = []
        wrongAttempts = [:]
        wrongThisWindow = 0
        wrongKeysThisWindow = []
    }

    /// Closes the window. Requests still waiting are reported by the next
    /// `expire` or `decide`.
    public mutating func close() {
        unreported += pending.map(\.id)
        code = nil
        opened = nil
        pending = []
    }

    /// Wrong codes are counted per sender over a sliding second, where the
    /// sender is the normalised address (no port or scope; IPv6 by /64). While
    /// ten or more from one sender fall in the last second, every submit from
    /// it (right or wrong) is throttled; other senders are unaffected. If 256
    /// senders have live entries, a new sender is throttled too (fail closed)
    /// rather than evicting anyone. Expired requests and an expired window are
    /// dealt with first, whether or not the caller has run `expire`.
    public mutating func submit(code presented: String, name: String, address: String, now: Date) -> PairSubmit {
        sweep(now: now)
        guard let code else { return .noWindow }
        let key = Self.throttleKey(address)
        dropAgedOut(now: now)
        let recent = prune(key, now: now)
        if recent.count >= Self.wrongPerSecond { return .throttled }
        if recent.isEmpty, wrongAttempts.count >= Self.trackedAddressLimit { return .throttled }
        guard ViewerToken.constantTimeEqual(Array(presented.utf8), Array(code.utf8)) else {
            wrongAttempts[key] = recent + [now]
            wrongThisWindow += 1
            if wrongKeysThisWindow.count < Self.warningAddressLimit { wrongKeysThisWindow.insert(key) }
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
    ///   allow, expired on the way in, or left over from `open`/`close`). The
    ///   caller must answer each held connection. Empty after a plain deny
    ///   with nothing else pending.
    public struct Decision: Equatable, Sendable {
        public var viewer: PairedViewer?
        public var dropped: [UUID]
    }

    /// Allow returns the new viewer, closes the window and drops the other
    /// requests (listed in `dropped`). Deny removes only that request.
    public mutating func decide(_ id: UUID, allow: Bool, token: String, now: Date) -> Decision {
        sweep(now: now)
        guard let index = pending.firstIndex(where: { $0.id == id }) else {
            return Decision(viewer: nil, dropped: takeUnreported())
        }
        let request = pending.remove(at: index)
        guard allow else { return Decision(viewer: nil, dropped: takeUnreported()) }
        close()
        let viewer = PairedViewer(name: request.name, tokenHash: ViewerToken.hash(token), paired: now)
        return Decision(viewer: viewer, dropped: takeUnreported())
    }

    /// Drops requests older than 120 s and closes the window after 300 s.
    /// Returns the IDs removed, including any already swept or cleared by
    /// `submit`, `decide`, `open` or `close`.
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
            close()
        }
    }

    private mutating func dropAgedOut(now: Date) {
        for (key, times) in wrongAttempts where !times.contains(where: { now.timeIntervalSince($0) < 1 && $0 <= now }) {
            wrongAttempts[key] = nil
        }
    }

    private mutating func prune(_ key: String, now: Date) -> [Date] {
        let recent = (wrongAttempts[key] ?? []).filter { now.timeIntervalSince($0) < 1 && $0 <= now }
        if recent.isEmpty { wrongAttempts[key] = nil } else { wrongAttempts[key] = recent }
        return recent
    }

    /// The sender a throttle budget belongs to: no `%scope`, no port, lower
    /// case. An IPv4-mapped IPv6 address is its IPv4 address. A global
    /// unicast IPv6 address becomes its /64; link-local, unique-local,
    /// loopback and unspecified addresses keep all 128 bits, because every
    /// device on a LAN shares one such prefix. Anything unparseable is its
    /// own `raw:` key. Keys are at most 64 bytes.
    static func throttleKey(_ address: String) -> String {
        var bytes = Array(address.utf8)
        if let start = bytes.firstIndex(where: { $0 != 0x20 && $0 != 0x09 }),
           let end = bytes.lastIndex(where: { $0 != 0x20 && $0 != 0x09 }) {
            bytes = Array(bytes[start...end])
        } else {
            bytes = []
        }
        let fallback = capped("raw:" + String(decoding: bytes, as: UTF8.self).lowercased())
        guard !bytes.isEmpty, bytes.allSatisfy({ $0 > 0x20 && $0 < 0x7F }) else { return fallback }

        var host = bytes
        if host.first == UInt8(ascii: "["), let close = host.firstIndex(of: UInt8(ascii: "]")) {
            host = Array(host[1..<close])
        } else if host.filter({ $0 == UInt8(ascii: ":") }).count == 1, let colon = host.firstIndex(of: UInt8(ascii: ":")) {
            host = Array(host[..<colon])
        }
        if let percent = host.firstIndex(of: UInt8(ascii: "%")) { host = Array(host[..<percent]) }
        let text = String(decoding: host, as: UTF8.self).lowercased()

        var raw = [UInt8](repeating: 0, count: 16)
        if inet_pton(AF_INET6, text, &raw) == 1 {
            if raw[0..<10].allSatisfy({ $0 == 0 }) && raw[10] == 0xff && raw[11] == 0xff {
                return "v4:" + raw[12..<16].map { String($0) }.joined(separator: ".")
            }
            let linkLocal = raw[0] == 0xfe && (raw[1] & 0xc0) == 0x80
            let uniqueLocal = (raw[0] & 0xfe) == 0xfc
            let special = raw[0..<15].allSatisfy { $0 == 0 } && raw[15] <= 1   // :: and ::1
            let kept = (linkLocal || uniqueLocal || special) ? raw[0..<16] : raw[0..<8]
            return "v6:" + kept.map { String(format: "%02x", $0) }.joined()
        }
        var raw4 = [UInt8](repeating: 0, count: 4)
        if inet_pton(AF_INET, text, &raw4) == 1 {
            return "v4:" + raw4.map { String($0) }.joined(separator: ".")
        }
        return fallback
    }

    /// The string cut to at most 64 UTF-8 bytes, on a scalar boundary.
    private static func capped(_ key: String) -> String {
        var out = String.UnicodeScalarView()
        var size = 0
        for scalar in key.unicodeScalars {
            let width = String(scalar).utf8.count
            if size + width > 64 { break }
            size += width
            out.append(scalar)
        }
        return String(out)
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
