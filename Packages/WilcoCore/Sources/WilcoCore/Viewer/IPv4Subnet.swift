import Foundation

/// An IPv4 network (address plus netmask), used to keep the browser viewer to
/// the one network the show Mac chose, and to check the HTTP `Host` header.
///
/// Addresses are parsed with `inet_pton`, which accepts only strict dotted
/// quads. Forms such as `134744072`, `010.8.8.8` or `0x7f.1` are refused.
public struct IPv4Subnet: Equatable, Sendable {
    /// The interface's own address, as given.
    public let address: String
    private let network: UInt32
    private let mask: UInt32

    /// Nil when either string is not a dotted-quad IPv4 address, or the mask
    /// is not a run of one bits followed by zero bits.
    public init?(address: String, netmask: String) {
        guard let ip = Self.parse(address), let mask = Self.parse(netmask) else { return nil }
        // A valid netmask's complement is 2^n - 1, so adding one clears every bit it set.
        let inverted = ~mask
        guard inverted & (inverted &+ 1) == 0 else { return nil }
        self.address = address
        self.mask = mask
        self.network = ip & mask
    }

    /// True when `address` is a strict dotted-quad inside this subnet.
    public func contains(_ address: String) -> Bool {
        guard let ip = Self.parse(address) else { return false }
        return ip & mask == network
    }

    /// True when both are the same network with the same mask, whatever
    /// each interface's own address is.
    public func sameNetwork(as other: IPv4Subnet) -> Bool {
        network == other.network && mask == other.mask
    }

    /// True for a self-assigned address (169.254.0.0/16).
    public var isSelfAssigned: Bool {
        guard let ip = Self.parse(address) else { return false }
        return ip & 0xFFFF_0000 == 0xA9FE_0000
    }

    /// The `Host` header values a browser may use to reach the viewer, lowercased.
    public static func allowedHosts(localHostName: String, address: String, port: UInt16) -> Set<String> {
        [
            "\(localHostName).local:\(port)".lowercased(),
            "\(address):\(port)".lowercased(),
        ]
    }

    /// True for an IPv6 link-local address (`fe80::/10`). Any `%scope` suffix is ignored.
    public static func isLinkLocalIPv6(_ address: String) -> Bool {
        // Swift's C-string bridging stops at a NUL, so check every byte first.
        let parts = address.split(separator: "%", maxSplits: 2, omittingEmptySubsequences: false)
        guard parts.count <= 2 else { return false }
        for byte in parts[0].utf8 where !(isDigit(byte) || isHexLetter(byte) || byte == UInt8(ascii: ":") || byte == UInt8(ascii: ".")) {
            return false
        }
        if parts.count == 2 {
            guard !parts[1].isEmpty else { return false }
            for byte in parts[1].utf8 where !(isDigit(byte) || isLetter(byte)) { return false }
        }
        let bare = String(parts[0])
        var raw = in6_addr()
        guard inet_pton(AF_INET6, bare, &raw) == 1 else { return false }
        let bytes = raw.__u6_addr.__u6_addr8
        return bytes.0 == 0xfe && bytes.1 & 0xc0 == 0x80
    }

    /// Host-order value of a dotted quad, or nil.
    private static func parse(_ text: String) -> UInt32? {
        // Swift's C-string bridging stops at a NUL, so only digits and dots may reach inet_pton.
        for byte in text.utf8 where !(isDigit(byte) || byte == UInt8(ascii: ".")) { return nil }
        // Darwin's inet_pton accepts leading zeros ("010.0.1.20"), which some
        // parsers read as octal. Refuse them so every reader agrees on the address.
        for part in text.split(separator: ".", omittingEmptySubsequences: false)
        where part.count > 1 && part.first == "0" {
            return nil
        }
        var raw = in_addr()
        guard inet_pton(AF_INET, text, &raw) == 1 else { return nil }
        return UInt32(bigEndian: raw.s_addr)
    }

    private static func isDigit(_ b: UInt8) -> Bool { b >= 0x30 && b <= 0x39 }
    private static func isHexLetter(_ b: UInt8) -> Bool { (b | 0x20) >= 0x61 && (b | 0x20) <= 0x66 }
    private static func isLetter(_ b: UInt8) -> Bool { (b | 0x20) >= 0x61 && (b | 0x20) <= 0x7a }
}
