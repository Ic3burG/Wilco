import Foundation
import Testing
@testable import WilcoCore

/// What sharing does after its network drops: wait 15 s for the same
/// interface on the same subnet, then restart on it, or stop for good.
@Suite("Sharing recovery")
struct SharingRecoveryTests {
    let home = IPv4Subnet(address: "10.0.1.20", netmask: "255.255.255.0")!
    var recovery: SharingRecovery { SharingRecovery(interfaceID: "en0", subnet: home, lostAt: 100) }

    @Test func sameInterfaceAndSubnetBackAt10sRestarts() {
        #expect(recovery.decide([:], now: 105) == .keepWaiting)
        #expect(recovery.decide(["en0": home], now: 110) == .restart)
    }

    @Test func aNewAddressInTheSameSubnetRestarts() {
        let renewed = IPv4Subnet(address: "10.0.1.77", netmask: "255.255.255.0")!
        #expect(recovery.decide(["en0": renewed], now: 103) == .restart)
    }

    @Test func backWithADifferentSubnetGivesUp() {
        let other = IPv4Subnet(address: "192.168.5.3", netmask: "255.255.255.0")!
        #expect(recovery.decide(["en0": other], now: 104) == .giveUp)
        let wider = IPv4Subnet(address: "10.0.1.20", netmask: "255.255.0.0")!
        #expect(recovery.decide(["en0": wider], now: 104) == .giveUp)
    }

    @Test func aSelfAssignedAddressIsNotBackYet() {
        // A Mac waiting for DHCP gives itself 169.254.x.x for a moment.
        let selfAssigned = IPv4Subnet(address: "169.254.10.3", netmask: "255.255.0.0")!
        #expect(recovery.decide(["en0": selfAssigned], now: 104) == .keepWaiting)
        #expect(recovery.decide(["en0": home], now: 108) == .restart)
    }

    @Test func notBackBy15sGivesUp() {
        #expect(recovery.decide([:], now: 114.9) == .keepWaiting)
        #expect(recovery.decide([:], now: 115) == .giveUp)
        #expect(recovery.decide(["en0": home], now: 115) == .giveUp, "too late, even if it is back now")
    }

    @Test func aDifferentInterfaceNeverRestarts() {
        #expect(recovery.decide(["en1": home], now: 105) == .keepWaiting)
        #expect(recovery.decide(["en1": home, "en7": home], now: 116) == .giveUp)
    }

    @Test func sameNetworkComparesTheNetworkNotTheAddress() {
        #expect(home.sameNetwork(as: IPv4Subnet(address: "10.0.1.200", netmask: "255.255.255.0")!))
        #expect(!home.sameNetwork(as: IPv4Subnet(address: "10.0.2.20", netmask: "255.255.255.0")!))
        #expect(IPv4Subnet(address: "169.254.1.1", netmask: "255.255.0.0")!.isSelfAssigned)
        #expect(!home.isSelfAssigned)
    }
}
