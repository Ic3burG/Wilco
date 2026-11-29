import Testing
import WilcoControl

@Suite struct NetworkInterfacesTests {
    @Test func listsOnlyUsableIPv4() {
        let skipped = ["lo", "utun", "awdl", "llw", "bridge", "ap", "gif", "stf", "anpi"]
        let found = NetworkInterfaces.current()
        for item in found {
            #expect(!item.id.isEmpty)
            #expect(!item.displayName.isEmpty)
            #expect(!skipped.contains(where: item.id.hasPrefix))
            #expect(item.subnet.contains(item.subnet.address))
        }
        #expect(Set(found.map(\.id)).count == found.count)
        if let en0 = found.firstIndex(where: { $0.id == "en0" }) { #expect(en0 == 0) }
    }

    @Test func localHostNameIsNotEmpty() {
        #expect(!NetworkInterfaces.localHostName().isEmpty)
    }
}
