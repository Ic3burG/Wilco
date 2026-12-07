import Foundation
import Testing
@testable import WilcoCore

@Suite("Channel editing")
struct ChannelEditingTests {
    @Test func newChannelIsNumberedAndPatchedToLowestFreeInput() {
        var show = ShowDocument()
        for input in [0, 1, 3] {
            show.channels.append(ChannelConfig(name: "In \(input)", deviceChannel: input))
        }
        show.channels.append(ChannelConfig(name: "Unpatched"))

        let added = show.addChannel()

        #expect(added.name == "Channel 5")
        #expect(added.deviceChannel == 2)
        #expect(show.channels.last == added)
    }

    @Test func renameTrimsAndIgnoresBlankNames() {
        var show = ShowDocument()
        let channel = show.addChannel()
        show.renameChannel(id: channel.id, to: "   ")
        #expect(show.channel(id: channel.id)?.name == channel.name)
        show.renameChannel(id: channel.id, to: "  Stage Manager \n")
        #expect(show.channel(id: channel.id)?.name == "Stage Manager")
        // A channel deleted mid-edit is ignored rather than crashing.
        show.renameChannel(id: UUID(), to: "Ghost")
        #expect(show.channels.count == 1)
    }

    @Test func newChannelLeavesVoiceChangesOff() throws {
        // Off until voice letters are accurate enough; channels in older
        // shows decode with it off too.
        var show = ShowDocument()
        #expect(!show.addChannel().detectsVoiceChanges)
        let old = Data(#"{"id":"\#(UUID().uuidString)","name":"SM"}"#.utf8)
        #expect(try !JSONDecoder().decode(ChannelConfig.self, from: old).detectsVoiceChanges)
    }

    @Test func newChannelUsesTheShowsDefaultEngine() {
        var show = ShowDocument()
        #expect(show.addChannel().engine == .platformDefault)
        show.defaultEngine = .parakeet
        #expect(show.addChannel().engine == .parakeet)
        // An explicit engine still wins.
        #expect(show.addChannel(engine: .whisper).engine == .whisper)
    }

    @Test func defaultEngineRoundTripsAndOlderShowsHaveNone() throws {
        var show = ShowDocument()
        show.defaultEngine = .dictation
        let decoded = try JSONDecoder().decode(ShowDocument.self, from: JSONEncoder().encode(show))
        #expect(decoded.defaultEngine == .dictation)

        let old = try JSONDecoder().decode(ShowDocument.self, from: Data(#"{"name":"Old"}"#.utf8))
        #expect(old.defaultEngine == nil)
        #expect(old.newChannelEngine == .platformDefault)

        // An engine this build doesn't know falls back to the platform default.
        let newer = try JSONDecoder().decode(ShowDocument.self, from: Data(#"{"defaultEngine":"quantum"}"#.utf8))
        #expect(newer.defaultEngine == nil)
    }

    @Test func platformDefaultIsLongForm() throws {
        #expect(SpeechEngine.platformDefault == .longForm)
        var show = try JSONDecoder().decode(ShowDocument.self, from: Data(#"{"name":"Old"}"#.utf8))
        #expect(show.addChannel().engine == .longForm)
        // An Apple engine the show names is used as it is.
        show.defaultEngine = .dictation
        #expect(show.addChannel().engine == .dictation)
    }

    @Test func newChannelUsesTheShowsDefaultLanguage() throws {
        var show = ShowDocument()
        #expect(show.addChannel().localeIdentifier == "en_US")
        show.defaultLocaleIdentifier = "en_GB"
        #expect(show.addChannel().localeIdentifier == "en_GB")

        let decoded = try JSONDecoder().decode(ShowDocument.self, from: JSONEncoder().encode(show))
        #expect(decoded.defaultLocaleIdentifier == "en_GB")
        let old = try JSONDecoder().decode(ShowDocument.self, from: Data(#"{"name":"Old"}"#.utf8))
        #expect(old.defaultLocaleIdentifier == nil)
    }

    @Test func detectAutomaticallyIsOnlyKeptForEnginesThatCanDetect() {
        var show = ShowDocument()
        show.defaultLocaleIdentifier = ChannelConfig.detectLanguageAutomatically
        show.defaultEngine = .whisper
        #expect(show.addChannel().localeIdentifier == "")
        // Apple's engines must be told the language.
        show.defaultEngine = .longForm
        #expect(show.addChannel().localeIdentifier == "en_US")
    }

    @Test func newChannelTintsCycleSoNeighboursDiffer() {
        var show = ShowDocument()
        let first = show.addChannel()
        let second = show.addChannel()
        #expect(first.tint != second.tint)
    }

    @Test func deletingAChannelRemovesItFromRulesAndHighlights() {
        var show = ShowDocument()
        let keep = show.addChannel()
        let gone = show.addChannel()
        show.rules = [AutomationRule(name: "Go", channelIDs: [keep.id, gone.id])]
        show.highlights = [HighlightRule(name: "Names", channelIDs: [gone.id])]

        show.deleteChannel(id: gone.id)

        #expect(show.channels.map(\.id) == [keep.id])
        #expect(show.rules[0].channelIDs == [keep.id])
        #expect(show.highlights[0].channelIDs.isEmpty)
    }

    @Test func updatingAMissingChannelIsANoOp() {
        var show = ShowDocument()
        let channel = show.addChannel()
        show.deleteChannel(id: channel.id)

        show.updateChannel(id: channel.id) { $0.name = "Ghost" }

        #expect(show.channels.isEmpty)
    }

    @Test func movesChannelsLikeAListReorder() {
        var show = ShowDocument()
        let a = show.addChannel(), b = show.addChannel(), c = show.addChannel()

        show.moveSidebarItems([.channel(a.id)], toParent: nil, at: 3)

        #expect(show.channels.map(\.id) == [b.id, c.id, a.id])
    }
}

@Suite("Sidebar selection")
struct SidebarItemTests {
    @Test func storageValueRoundTrips() {
        let id = UUID()
        for item in [SidebarItem.combined, .matrix, .activity, .channel(id), .group(id)] {
            #expect(SidebarItem(storageValue: item.storageValue) == item)
        }
        #expect(SidebarItem(storageValue: "nonsense") == nil)
    }

    /// Regression: an inspector outliving the channel it showed crashed.
    @Test func selectionOfDeletedChannelFallsBackToCombined() {
        var show = ShowDocument()
        let channel = show.addChannel()
        let selection = SidebarItem.channel(channel.id)
        #expect(selection.validated(in: show) == selection)

        show.deleteChannel(id: channel.id)

        #expect(selection.validated(in: show) == .combined)
    }

    @Test func selectionOfDeletedGroupFallsBackToCombined() {
        var show = ShowDocument()
        let group = show.addGroup()
        let item = SidebarItem.group(group.id)
        #expect(item.validated(in: show) == item)
        show.deleteGroup(id: group.id)
        #expect(item.validated(in: show) == .combined)
    }

    @Test func channelSelectionSurvivesDeletingItsGroup() {
        var show = ShowDocument()
        let group = show.addGroup()
        let channel = show.addChannel()
        show.assignChannel(channel.id, toGroup: group.id)
        show.deleteGroup(id: group.id)
        #expect(SidebarItem.channel(channel.id).validated(in: show) == .channel(channel.id))
    }

    @Test func groupStorageValueNamesTheGroup() {
        let id = UUID()
        #expect(SidebarItem.group(id).storageValue == "group:\(id.uuidString)")
    }
}

@Suite("Capture restarts")
struct CaptureRestartTests {
    @Test func reorderingChannelsKeepsTheSameInputs() {
        var show = ShowDocument()
        for _ in 0..<3 { show.addChannel() }
        let before = show
        show.moveSidebarItems([.channel(show.channels[0].id)], toParent: nil, at: 3)
        #expect(show.channels.map(\.id) != before.channels.map(\.id))
        #expect(show.capturesSameInputs(as: before))
    }

    @Test func changingAGroupKeepsTheSameInputs() {
        var show = ShowDocument()
        let channel = show.addChannel()
        let before = show
        show.updateChannel(id: channel.id) { $0.groupID = UUID() }
        #expect(show.capturesSameInputs(as: before))
    }

    @Test func repatchingAChannelChangesTheInputs() {
        var show = ShowDocument()
        let channel = show.addChannel()
        let before = show
        show.updateChannel(id: channel.id) { $0.deviceChannel = 7 }
        #expect(!show.capturesSameInputs(as: before))
    }

    @Test func translatingSwitchesLanguageToDetectAutomatically() {
        var channel = ChannelConfig(name: "Radio", localeIdentifier: "fr_FR", engine: .whisper)

        channel.setTranslateToEnglish(true)

        #expect(channel.translateToEnglish)
        #expect(channel.localeIdentifier == ChannelConfig.detectLanguageAutomatically)
        #expect(ChannelConfig.detectLanguageAutomatically == "")
    }

    @Test func turningTranslationOffKeepsTheLanguage() {
        var channel = ChannelConfig(name: "Radio", localeIdentifier: "", engine: .whisper, translateToEnglish: true)
        channel.localeIdentifier = "de_DE"  // picked by hand while translating

        channel.setTranslateToEnglish(false)

        #expect(!channel.translateToEnglish)
        #expect(channel.localeIdentifier == "de_DE")
    }
}
