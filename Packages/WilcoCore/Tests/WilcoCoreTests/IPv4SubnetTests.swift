import Testing
@testable import WilcoCore

@Suite("IPv4Subnet")
struct IPv4SubnetTests {
    @Test func containsSameSubnet() throws {
        let subnet = try #require(IPv4Subnet(address: "10.0.1.20", netmask: "255.255.255.0"))
        #expect(subnet.contains("10.0.1.99"))
        #expect(!subnet.contains("10.0.2.1"))
    }

    @Test func rejectsOddForms() throws {
        #expect(IPv4Subnet(address: "134744072", netmask: "255.255.255.0") == nil)
        #expect(IPv4Subnet(address: "010.0.1.20", netmask: "255.255.255.0") == nil)
        #expect(IPv4Subnet(address: "::1", netmask: "255.255.255.0") == nil)
        #expect(IPv4Subnet(address: "", netmask: "255.255.255.0") == nil)
        #expect(IPv4Subnet(address: "10.0.1.20", netmask: "") == nil)
        let subnet = try #require(IPv4Subnet(address: "10.0.1.20", netmask: "255.255.255.0"))
        #expect(!subnet.contains("10.0.1.256"))
        #expect(!subnet.contains("134744072"))
        #expect(!subnet.contains(""))
    }

    @Test func embeddedNulDoesNotBypassStrictParse() throws {
        #expect(IPv4Subnet(address: "10.0.1.20\0", netmask: "255.255.255.0") == nil)
        #expect(IPv4Subnet(address: "10.0.1.20", netmask: "255.255.255.0\0x") == nil)
        let subnet = try #require(IPv4Subnet(address: "10.0.1.20", netmask: "255.255.255.0"))
        #expect(!subnet.contains("10.0.1.20\0.evil"))
        #expect(!subnet.contains("10.0.1.20 "))
        #expect(!IPv4Subnet.isLinkLocalIPv6("fe80::1\0junk"))
        #expect(!IPv4Subnet.isLinkLocalIPv6("fe80::1%en0\0"))
        #expect(!IPv4Subnet.isLinkLocalIPv6("fe80::1%en 0"))
        #expect(!IPv4Subnet.isLinkLocalIPv6("fe80::1%en0%x"))
    }

    @Test func nonContiguousNetmaskIsRejected() {
        #expect(IPv4Subnet(address: "10.0.1.20", netmask: "255.0.255.0") == nil)
        #expect(IPv4Subnet(address: "10.0.1.20", netmask: "0.0.0.255") == nil)
    }

    @Test func allowedHostsAreNameAndAddressWithPort() {
        #expect(IPv4Subnet.allowedHosts(localHostName: "Show-Mac", address: "10.0.1.20", port: 8443)
            == ["show-mac.local:8443", "10.0.1.20:8443"])
    }

    @Test func linkLocalIPv6() {
        #expect(IPv4Subnet.isLinkLocalIPv6("fe80::1%en0"))
        #expect(IPv4Subnet.isLinkLocalIPv6("FE80::abcd"))
        #expect(IPv4Subnet.isLinkLocalIPv6("febf::1"))
        #expect(!IPv4Subnet.isLinkLocalIPv6("fec0::1"))
        #expect(!IPv4Subnet.isLinkLocalIPv6("fe00::1"))
        #expect(!IPv4Subnet.isLinkLocalIPv6("2001:db8::1"))
        #expect(!IPv4Subnet.isLinkLocalIPv6("::1"))
        #expect(!IPv4Subnet.isLinkLocalIPv6("10.0.0.1"))
    }
}
