import Foundation
import Testing
@testable import WilcoCore

@Suite("Sharing preferences")
struct SharingPreferencesTests {
    typealias Prefs = SharingPreferences

    static func freshDefaults() throws -> (UserDefaults, String) {
        let name = "wilco-tests-\(UUID().uuidString)"
        return (try #require(UserDefaults(suiteName: name)), name)
    }

    @Test func portDefaultsTo8443() throws {
        let (defaults, name) = try Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(Prefs.port(in: defaults) == 8443)
        #expect(Prefs.interfaceID(in: defaults) == nil)
    }

    @Test func portIsClamped() throws {
        #expect(Prefs.clampedPort(80) == 1024)
        #expect(Prefs.clampedPort(70000) == 65535)
        #expect(Prefs.clampedPort(-5) == 1024)
        #expect(Prefs.clampedPort(9000) == 9000)

        let (defaults, name) = try Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        // A hand-edited value out of range is clamped on read too.
        defaults.set(80, forKey: Prefs.portKey)
        #expect(Prefs.port(in: defaults) == 1024)
        defaults.set(70000, forKey: Prefs.portKey)
        #expect(Prefs.port(in: defaults) == 65535)
        defaults.set("eighty", forKey: Prefs.portKey)
        #expect(Prefs.port(in: defaults) == 8443)
        Prefs.setPort(9000, in: defaults)
        #expect(Prefs.port(in: defaults) == 9000)
    }

    @Test func interfaceRoundTripsAndClears() throws {
        let (defaults, name) = try Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        Prefs.setInterfaceID("en0", in: defaults)
        #expect(Prefs.interfaceID(in: defaults) == "en0")
        Prefs.setInterfaceID(nil, in: defaults)
        #expect(Prefs.interfaceID(in: defaults) == nil)
        defaults.set(42, forKey: Prefs.interfaceKey)
        #expect(Prefs.interfaceID(in: defaults) == nil)
    }

    /// The sharing switch is off at every launch: nothing that could hold
    /// "on" is ever written.
    @Test func neverStoresOn() throws {
        let (defaults, name) = try Self.freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        Prefs.setPort(9000, in: defaults)
        Prefs.setInterfaceID("en0", in: defaults)
        let written = Set(defaults.persistentDomain(forName: name)?.keys.map { $0 } ?? [])
        #expect(written == Set(Prefs.keys))
        for key in Prefs.keys {
            let last = key.split(separator: ".").last.map(String.init)?.lowercased() ?? ""
            #expect(!last.contains("enabled"))
            #expect(!["on", "ison", "enabled", "active", "running"].contains(last))
        }
    }
}
