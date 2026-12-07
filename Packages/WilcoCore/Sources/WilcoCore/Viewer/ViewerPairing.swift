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

/// The pairing window: an 8-character code on the show Mac, and requests waiting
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
        let candidate = Self.normalisedCode(presented)
        guard let candidate, ViewerToken.constantTimeEqual(Array(candidate.utf8), Array(code.utf8)) else {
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

    /// The browser behind this request went away: it stops waiting for the
    /// operator. The window stays open, and nobody is told it was dropped,
    /// since there is no connection left to answer.
    public mutating func withdraw(_ id: UUID) {
        pending.removeAll { $0.id == id }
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
            // A clock set back ends a request too: these timers guard access, so
            // they fail closed rather than stay open until the clock catches up.
            let age = now.timeIntervalSince(request.asked)
            let old = age < 0 || age >= Self.pendingSeconds
            if old { unreported.append(request.id) }
            return old
        }
        if let opened, case let age = now.timeIntervalSince(opened), age < 0 || age >= Self.windowSeconds {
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

    /// Trimmed, control and format characters dropped (bidi overrides and
    /// isolates, zero-width characters), at most 64 characters and at most
    /// 64 unicode scalars (so stacked combining marks can't pad it); empty
    /// becomes "Browser".
    public static func cleanName(_ name: String) -> String {
        let kept = name.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) && $0.properties.generalCategory != .format
        }
        var text = String(String.UnicodeScalarView(kept)).trimmingCharacters(in: .whitespacesAndNewlines)
        if text.count > PairedViewers.nameLimit { text = String(text.prefix(PairedViewers.nameLimit)) }
        if text.unicodeScalars.count > PairedViewers.nameLimit {
            text = String(String.UnicodeScalarView(text.unicodeScalars.prefix(PairedViewers.nameLimit)))
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        return text.isEmpty ? "Browser" : text
    }

    /// Crockford base32: digits and letters without I, L, O or U.
    static let codeAlphabet = Array("0123456789ABCDEFGHJKMNPQRSTVWXYZ".utf8)
    static let codeLength = 8

    /// Eight Crockford symbols, uniform: each symbol is the low 5 bits of a
    /// random byte, and 32 divides 256, so there is no bias.
    public static func newCode() -> String {
        var bytes = [UInt8](repeating: 0, count: codeLength)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            for i in bytes.indices { bytes[i] = UInt8.random(in: .min ... .max, using: &generator) }
        }
        return String(decoding: bytes.map { codeAlphabet[Int($0 & 0x1F)] }, as: UTF8.self)
    }

    /// The code as shown to the operator: `XXXX-XXXX`.
    public static func displayCode(_ code: String) -> String {
        let symbols = Array(code.utf8)
        guard symbols.count == codeLength else { return code }
        return String(decoding: symbols[0..<4], as: UTF8.self) + "-" + String(decoding: symbols[4..<8], as: UTF8.self)
    }

    /// What a person typed, as the canonical code: upper case, hyphens and
    /// spaces removed, O read as 0 and I or L as 1. Nil when any other byte
    /// falls outside the alphabet or the length isn't 8. Checked by bytes.
    public static func normalisedCode(_ input: String) -> String? {
        var out: [UInt8] = []
        for byte in input.utf8 {
            var b = byte
            if b >= 0x61 && b <= 0x7A { b -= 0x20 }
            if b == UInt8(ascii: "-") || b == UInt8(ascii: " ") { continue }
            if b == UInt8(ascii: "O") { b = UInt8(ascii: "0") }
            if b == UInt8(ascii: "I") || b == UInt8(ascii: "L") { b = UInt8(ascii: "1") }
            guard codeAlphabet.contains(b), out.count < codeLength else { return nil }
            out.append(b)
        }
        return out.count == codeLength ? String(decoding: out, as: UTF8.self) : nil
    }
}
