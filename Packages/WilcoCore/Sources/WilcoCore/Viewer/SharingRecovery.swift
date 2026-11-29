import Foundation

/// What sharing does after its network drops (spec §10.4): it waits up to
/// 15 s for the same interface to come back on the same IPv4 subnet, then
/// starts listening again there. It never moves to another interface, and
/// a different subnet on the same interface ends sharing.
///
/// Pure: the caller passes what interfaces exist now, by BSD name, and a
/// monotonic time in seconds (so a clock change can't stretch the wait).
public struct SharingRecovery: Equatable, Sendable {
    public static let graceSeconds: TimeInterval = 15

    public enum Decision: Equatable, Sendable {
        /// Not back yet; ask again later.
        case keepWaiting
        /// The same interface is back on the same subnet: start again on it.
        case restart
        /// Too late, or back somewhere else: stop for good.
        case giveUp
    }

    /// The chosen interface's BSD name, such as `en0`.
    public let interfaceID: String
    public let subnet: IPv4Subnet
    /// When the network was lost, on the same clock as `now` below.
    public let lostAt: TimeInterval

    public init(interfaceID: String, subnet: IPv4Subnet, lostAt: TimeInterval) {
        self.interfaceID = interfaceID
        self.subnet = subnet
        self.lostAt = lostAt
    }

    public func decide(_ available: [String: IPv4Subnet], now: TimeInterval) -> Decision {
        let late = now - lostAt >= Self.graceSeconds
        if let back = available[interfaceID] {
            if back.sameNetwork(as: subnet) { return late ? .giveUp : .restart }
            // A self-assigned address is what a Mac shows while it waits for DHCP.
            if !back.isSelfAssigned { return .giveUp }
        }
        return late ? .giveUp : .keepWaiting
    }
}
