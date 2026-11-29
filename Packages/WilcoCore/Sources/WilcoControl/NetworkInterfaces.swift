import Foundation
import SystemConfiguration
import WilcoCore

/// One of this Mac's networks the browser viewer could be offered on.
public struct LocalInterface: Equatable, Sendable, Identifiable {
    /// The BSD name, such as `en0`.
    public var id: String
    /// The hardware port name ("Wi-Fi", "Ethernet"), else the BSD name.
    public var displayName: String
    public var subnet: IPv4Subnet
}

extension LocalInterface: Hashable {
    public func hash(into hasher: inout Hasher) {
        hasher.combine(id)
        hasher.combine(subnet.address)
    }
}

public enum NetworkInterfaces {
    /// Names that are never a place for a show-floor viewer: loopback,
    /// tunnels, Apple Wireless Direct Link, low-latency WLAN, bridges,
    /// personal hotspot, and similar.
    private static let skippedPrefixes = ["lo", "utun", "awdl", "llw", "bridge", "ap", "gif", "stf", "anpi"]

    /// Up, running, non-virtual IPv4 networks. `en0` first, then by name.
    /// Read from the system's dynamic store, so no raw memory is touched.
    public static func current() -> [LocalInterface] {
        guard let store = SCDynamicStoreCreate(nil, "Wilco" as CFString, nil, nil) else { return [] }
        func value(_ key: String) -> [String: Any]? {
            SCDynamicStoreCopyValue(store, key as CFString) as? [String: Any]
        }
        guard let listed = value("State:/Network/Interface")?["Interfaces"] as? [String] else { return [] }

        let names = portNames()
        var seen = Set<String>()
        var result: [LocalInterface] = []
        for name in listed where !seen.contains(name) {
            guard !skippedPrefixes.contains(where: name.hasPrefix),
                  let ipv4 = value("State:/Network/Interface/\(name)/IPv4"),
                  let address = (ipv4["Addresses"] as? [String])?.first,
                  let mask = (ipv4["SubnetMasks"] as? [String])?.first,
                  let subnet = IPv4Subnet(address: address, netmask: mask)
            else { continue }
            if let active = value("State:/Network/Interface/\(name)/Link")?["Active"] as? Bool, !active { continue }
            seen.insert(name)
            result.append(LocalInterface(id: name, displayName: names[name] ?? name, subnet: subnet))
        }
        return result.sorted {
            if ($0.id == "en0") != ($1.id == "en0") { return $0.id == "en0" }
            return $0.id < $1.id
        }
    }

    /// The Bonjour-style local host name (without `.local`), else "Mac".
    public static func localHostName() -> String {
        if let name = SCDynamicStoreCopyLocalHostName(nil) as String?, !name.isEmpty { return name }
        return "Mac"
    }

    /// BSD name to the port's localized name, from System Settings' own list.
    private static func portNames() -> [String: String] {
        guard let all = SCNetworkInterfaceCopyAll() as? [SCNetworkInterface] else { return [:] }
        var names: [String: String] = [:]
        for port in all {
            if let bsd = SCNetworkInterfaceGetBSDName(port) as String?,
               let display = SCNetworkInterfaceGetLocalizedDisplayName(port) as String?, !display.isEmpty {
                names[bsd] = display
            }
        }
        return names
    }
}
