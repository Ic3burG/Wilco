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

    /// The `Host` header values a browser may use to reach the viewer, lowercased.
    public static func allowedHosts(localHostName: String, address: String, port: UInt16) -> Set<String> {
        [
            "\(localHostName).local:\(port)".lowercased(),
            "\(address):\(port)".lowercased(),
        ]
    }

    /// True for an IPv6 link-local address (`fe80::/10`). Any `%scope` suffix is ignored.
    public static func isLinkLocalIPv6(_ address: String) -> Bool {
        let bare = address.split(separator: "%", maxSplits: 1, omittingEmptySubsequences: false).first.map(String.init) ?? ""
        var raw = in6_addr()
        guard inet_pton(AF_INET6, bare, &raw) == 1 else { return false }
        let bytes = raw.__u6_addr.__u6_addr8
        return bytes.0 == 0xfe && bytes.1 & 0xc0 == 0x80
    }

    /// Host-order value of a dotted quad, or nil.
    private static func parse(_ text: String) -> UInt32? {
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
}
