import CryptoKit
import Foundation
import Security

/// A browser the operator has allowed. Only the SHA-256 of its token is kept.
public struct PairedViewer: Codable, Equatable, Identifiable, Sendable {
    public var id: UUID
    public var name: String
    /// SHA-256 of the token, 64 lowercase hex characters.
    public var tokenHash: String
    public var paired: Date
    public var lastSeen: Date?

    public init(id: UUID = UUID(), name: String, tokenHash: String, paired: Date, lastSeen: Date? = nil) {
        self.id = id
        self.name = name
        self.tokenHash = tokenHash
        self.paired = paired
        self.lastSeen = lastSeen
    }
}

public enum ViewerToken {
    /// 32 random bytes as base64url without padding (43 characters).
    public static func make() -> String {
        var bytes = [UInt8](repeating: 0, count: 32)
        if SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) != errSecSuccess {
            var generator = SystemRandomNumberGenerator()
            for i in bytes.indices { bytes[i] = UInt8.random(in: .min ... .max, using: &generator) }
        }
        return Data(bytes).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    /// SHA-256 of the token's UTF-8 bytes, lowercase hex.
    public static func hash(_ token: String) -> String {
        SHA256.hash(data: Data(token.utf8)).map { String(format: "%02x", $0) }.joined()
    }

    /// True for exactly 64 bytes, each 0-9 or a-f.
    static func isHexHash(_ string: String) -> Bool {
        let bytes = Array(string.utf8)
        guard bytes.count == 64 else { return false }
        return bytes.allSatisfy { ($0 >= 0x30 && $0 <= 0x39) || ($0 >= 0x61 && $0 <= 0x66) }
    }

    /// Byte compare that visits every byte of equal-length input (no early exit).
    static func constantTimeEqual(_ a: [UInt8], _ b: [UInt8]) -> Bool {
        guard a.count == b.count else { return false }
        var difference: UInt8 = 0
        for i in a.indices { difference |= a[i] ^ b[i] }
        return difference == 0
    }
}

/// The browsers allowed to watch, kept in `Viewers.json` (mode 0600).
public struct PairedViewers: Codable, Equatable, Sendable {
    public var viewers: [PairedViewer]
    public static let limit = 50
    public static let nameLimit = 64

    public init(viewers: [PairedViewer] = []) {
        self.viewers = viewers
    }

    /// The viewer whose stored hash matches this token. Every stored hash is
    /// compared; the loop never stops at a match.
    public func viewer(forToken token: String) -> PairedViewer? {
        let presented = Array(ViewerToken.hash(token).utf8)
        var found: PairedViewer?
        for viewer in viewers where ViewerToken.constantTimeEqual(presented, Array(viewer.tokenHash.utf8)) {
            found = found ?? viewer
        }
        return found
    }

    /// Missing or unreadable files give an empty list; readable ones are repaired.
    public static func load(from url: URL) -> PairedViewers {
        guard let data = try? Data(contentsOf: url),
              var loaded = try? WilcoJSON.decoder().decode(PairedViewers.self, from: data) else {
            return PairedViewers()
        }
        loaded.repair()
        return loaded
    }

    /// Atomic write, then owner-only permissions.
    public func save(to url: URL) throws {
        try FileManager.default.createDirectory(
            at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try WilcoJSON.encoder().encode(self).write(to: url, options: .atomic)
        try FileManager.default.setAttributes([.posixPermissions: 0o600], ofItemAtPath: url.path)
    }
}
