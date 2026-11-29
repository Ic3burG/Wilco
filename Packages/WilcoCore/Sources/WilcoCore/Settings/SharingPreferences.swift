import Foundation

/// Settings › Sharing: where the browser viewer listens, kept in
/// `UserDefaults` for this Mac, never in a show.
///
/// Only the port and the chosen network are stored. The switch itself is
/// never written anywhere, so sharing is off at every launch and nothing
/// but the operator's click turns it on.
public enum SharingPreferences {
    public static let portKey = "sharing.port"
    public static let interfaceKey = "sharing.interface"
    /// Every key this type writes.
    public static let keys = [portKey, interfaceKey]

    public static let portDefault: UInt16 = 8443
    /// Below 1024 needs privileges; above 65535 isn't a port.
    public static let portRange: ClosedRange<Int> = 1024...65535

    public static func clampedPort(_ value: Int) -> UInt16 {
        UInt16(min(max(value, portRange.lowerBound), portRange.upperBound))
    }

    /// The stored port, clamped; a missing or wrong-typed value is the default.
    public static func port(in defaults: UserDefaults = .standard) -> UInt16 {
        guard let stored = defaults.object(forKey: portKey) as? Int else { return portDefault }
        return clampedPort(stored)
    }

    public static func setPort(_ value: Int, in defaults: UserDefaults = .standard) {
        defaults.set(Int(clampedPort(value)), forKey: portKey)
    }

    /// The BSD name of the chosen network, such as `en0`.
    public static func interfaceID(in defaults: UserDefaults = .standard) -> String? {
        guard let stored = defaults.object(forKey: interfaceKey) as? String, !stored.isEmpty else { return nil }
        return stored
    }

    public static func setInterfaceID(_ id: String?, in defaults: UserDefaults = .standard) {
        if let id, !id.isEmpty {
            defaults.set(id, forKey: interfaceKey)
        } else {
            defaults.removeObject(forKey: interfaceKey)
        }
    }
}
