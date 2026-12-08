import Testing
@testable import WilcoCore

@Suite struct InstallLocationTests {
    let home = "/Users/op"

    func classify(_ path: String, readOnly: Bool = false) -> InstallLocation {
        InstallLocation.classify(bundlePath: path, homeDirectory: home, isOnReadOnlyVolume: readOnly)
    }

    @Test func applicationsFoldersNeedNothing() {
        #expect(classify("/Applications/Wilco.app") == .applications)
        #expect(classify("/Applications/Show Tools/Wilco.app") == .applications)
        #expect(classify("/Users/op/Applications/Wilco.app") == .applications)
        #expect(!classify("/Applications/Wilco.app").asksToMove)
    }

    @Test func theDiskImageAsksToMove() {
        let location = classify("/Volumes/Wilco 0.4.1/Wilco.app", readOnly: true)
        #expect(location == .diskImage)
        #expect(location.asksToMove)
        #expect(location.notice?.text.contains("disk image") == true)
    }

    @Test func aTranslocatedCopyAsksToMove() {
        let path = "/private/var/folders/xy/abc123/T/AppTranslocation/0A1B2C3D-0000-1111-2222-333344445555/d/Wilco.app"
        #expect(classify(path, readOnly: true) == .translocated)
        #expect(classify(path, readOnly: false) == .translocated)
        #expect(classify(path).asksToMove)
    }

    /// A writable external drive or a build folder is a deliberate choice,
    /// so running from Xcode never shows the notice.
    @Test func deliberatePlacesAreLeftAlone() {
        #expect(classify("/Volumes/Show SSD/Wilco.app") == .elsewhere)
        #expect(classify("/Users/op/Library/Developer/Xcode/DerivedData/Wilco-abc/Build/Products/Debug/Wilco.app") == .elsewhere)
        #expect(classify("/Users/op/Downloads/Wilco.app") == .elsewhere)
        #expect(!classify("/Volumes/Show SSD/Wilco.app").asksToMove)
    }

    /// Names that only look like the folders don't count.
    @Test func lookalikeFoldersDontCount() {
        #expect(classify("/ApplicationsOld/Wilco.app") == .elsewhere)
        #expect(classify("/Users/op/Applications Backup/Wilco.app") == .elsewhere)
        #expect(classify("/Users/op/Downloads/AppTranslocationNotes/Wilco.app") == .elsewhere)
        #expect(classify("/Volumes", readOnly: true) == .elsewhere)
    }

    /// `..` can't walk a path out of a folder into Applications.
    @Test func dotDotIsResolvedFirst() {
        #expect(classify("/Applications/../Users/op/Downloads/Wilco.app") == .elsewhere)
        #expect(classify("/Volumes/Wilco/../../Applications/Wilco.app", readOnly: true) == .applications)
    }

    @Test func anOddHomeFolderAddsNothing() {
        for odd in ["", "/", "relative/home"] {
            #expect(InstallLocation.classify(bundlePath: "/Applications/Wilco.app", homeDirectory: odd, isOnReadOnlyVolume: false) == .applications)
            #expect(InstallLocation.classify(bundlePath: "/Applications2/Wilco.app", homeDirectory: odd, isOnReadOnlyVolume: false) == .elsewhere)
        }
    }
}
