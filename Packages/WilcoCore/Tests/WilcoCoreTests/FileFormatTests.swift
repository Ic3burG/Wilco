import Foundation
import Testing
@testable import WilcoCore

/// Show and transcript files in format version 1 must keep opening. The
/// fixtures keep the exact JSON structure of real files with identifying text
/// replaced.
@Suite("File format compatibility")
struct FileFormatTests {
    private func fixture(_ name: String) throws -> Data {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/\(name)", withExtension: nil))
        return try Data(contentsOf: url)
    }

    @Test func unknownEngineDecodesAsPlatformDefault() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"SM","engine":"quantum"}"#
        let channel = try JSONDecoder().decode(ChannelConfig.self, from: Data(json.utf8))
        #expect(channel.engine == SpeechEngine.platformDefault)
        #expect(channel.name == "SM")
    }

    @Test func missingEngineDecodesAsLongForm() throws {
        let json = #"{"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"SM"}"#
        let channel = try JSONDecoder().decode(ChannelConfig.self, from: Data(json.utf8))
        #expect(channel.engine == .longForm)
    }

    @Test func parakeetEngineRoundTrips() throws {
        let channel = ChannelConfig(name: "SM", engine: .parakeet)
        let decoded = try JSONDecoder().decode(ChannelConfig.self, from: JSONEncoder().encode(channel))
        #expect(decoded.engine == .parakeet)
    }

    @Test func parakeetIsSelectable() {
        #expect(SpeechEngine.selectable.contains(.parakeet))
        #expect(SpeechEngine.selectable.contains(.whisper))
    }

    @Test func decodesShowFile() throws {
        let show = try WilcoJSON.decoder().decode(ShowDocument.self, from: fixture("show-v1.wilco"))

        #expect(show.formatVersion == 1)
        #expect(show.name == "New Show")
        #expect(show.channels.count == 15)
        #expect(show.mcpPort == 8787)
        #expect(show.mosPort == 10540)
        #expect(show.whisperModel == WhisperModel.base.rawValue)

        let first = try #require(show.channels.first)
        #expect(first.id == UUID(uuidString: "39810948-EF13-449A-BD50-3B5A55BB058B"))
        #expect(first.tint == .blue)
        #expect(first.deviceChannel == 0)
        #expect(first.groupID == nil)
        #expect(first.engine == .longForm)
        #expect(first.latencyProfile == .leadAndCorrect)

        #expect(show.channels.contains { $0.engine == .whisper && $0.localeIdentifier == "en" })
    }

    @Test func showSurvivesRoundTrip() throws {
        let original = try WilcoJSON.decoder().decode(ShowDocument.self, from: fixture("show-v1.wilco"))
        let reencoded = try WilcoJSON.encoder().encode(original)
        #expect(try WilcoJSON.decoder().decode(ShowDocument.self, from: reencoded) == original)
    }

    /// Channels used to carry their own vocabulary. Those terms now join the
    /// show's vocabulary when the file opens, so nothing biased before is
    /// lost or left where it can't be seen or edited.
    @Test func channelVocabularyMovesIntoShowVocabulary() throws {
        let json = #"""
        {"globalVocabulary":["Standby","Kinesys"],
         "channels":[
           {"id":"6F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"SM","vocabulary":["DSM"," kinesys ","Pyro"]},
           {"id":"7F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"LX","vocabulary":["pyro","",  "Followspot"]},
           {"id":"8F9619FF-8B86-D011-B42D-00CF4FC964FF","name":"Sound"}
         ]}
        """#
        let show = try WilcoJSON.decoder().decode(ShowDocument.self, from: Data(json.utf8))
        #expect(show.globalVocabulary == ["Standby", "Kinesys", "DSM", "Pyro", "Followspot"])
        #expect(show.channels.count == 3)

        let saved = try #require(String(data: WilcoJSON.encoder().encode(show), encoding: .utf8))
        #expect(!saved.contains("\"vocabulary\""))
    }

    @Test func showVocabularyIsLeftAloneWithoutChannelTerms() throws {
        let json = #"{"globalVocabulary":["Standby","standby"," Go "]}"#
        let show = try WilcoJSON.decoder().decode(ShowDocument.self, from: Data(json.utf8))
        #expect(show.globalVocabulary == ["Standby", "standby", " Go "])
    }

    @Test func missingKeysFallBackToDefaults() throws {
        let show = try WilcoJSON.decoder().decode(ShowDocument.self, from: Data(#"{"name":"Tour"}"#.utf8))
        #expect(show.name == "Tour")
        #expect(show.formatVersion == ShowDocument.currentFormatVersion)
        #expect(show.channels.isEmpty)
        #expect(show.mcpPort == 8787)
        #expect(show.mosID == "wilco")
    }

    @Test func decodesTranscriptAndSkipsTornLastLine() throws {
        let segments = TranscriptFile.segments(in: try fixture("session-v1.jsonl"))

        #expect(segments.count == 2)
        #expect(segments[0].text == "Standby lighting cue five.")
        #expect(segments[0].timestamp == Date(timeIntervalSince1970: 1_794_104_725))
        #expect(segments[1].confidence == 0.9087241379310345)
    }

    @Test func segmentWithoutVoiceEncodesExactlyAsBefore() throws {
        let segment = TranscriptSegment(channelID: UUID(), text: "Go", timestamp: .now, sessionOffset: 1, isFinal: true)
        let json = String(decoding: try WilcoJSON.encoder().encode(segment), as: UTF8.self)
        #expect(!json.contains("voice") && !json.contains("exchange"))
    }

    @Test func segmentVoiceRoundTrips() throws {
        let segment = TranscriptSegment(
            channelID: UUID(), text: "Go", timestamp: Date(timeIntervalSince1970: 1_794_104_725),
            sessionOffset: 1, isFinal: true, voice: "B", exchange: 3
        )
        let data = try WilcoJSON.encoder().encode(segment)
        let decoded = try WilcoJSON.decoder().decode(TranscriptSegment.self, from: data)
        #expect(decoded == segment)
        #expect(String(decoding: data, as: UTF8.self).contains(#""voice":"B""#))
    }

    @Test func existingTranscriptFixturesStillDecode() throws {
        let segments = TranscriptFile.segments(in: try fixture("session-v1.jsonl"))
        #expect(!segments.isEmpty)
        #expect(segments.allSatisfy { $0.voice == nil && $0.exchange == nil && $0.heard == nil })
    }

    @Test func showWithoutVoiceSettingsDecodesDefaults() throws {
        let show = try WilcoJSON.decoder().decode(ShowDocument.self, from: fixture("show-v1.wilco"))
        #expect(show.voiceChanges == .standard)
        #expect(!show.channels.isEmpty)
        #expect(show.channels.allSatisfy { !$0.detectsVoiceChanges })
    }

    @Test func olderShowHasNoFixUps() throws {
        let fixtures = try #require(Bundle.module.url(forResource: "Fixtures", withExtension: nil))
        let shows = try FileManager.default.contentsOfDirectory(at: fixtures, includingPropertiesForKeys: nil)
            .filter { $0.pathExtension == "wilco" }
        #expect(!shows.isEmpty)
        for url in shows {
            let show = try WilcoJSON.decoder().decode(ShowDocument.self, from: Data(contentsOf: url))
            #expect(show.fixUps == [], "\(url.lastPathComponent)")
        }
    }

    @Test func fixUpsRoundTrip() throws {
        var show = ShowDocument()
        show.fixUps = [FixUp(find: "T Time", replacement: "Tea Time"),
                       FixUp(find: "Stage Write", replacement: "Stage Right", isEnabled: false)]
        let decoded = try WilcoJSON.decoder().decode(ShowDocument.self, from: WilcoJSON.encoder().encode(show))
        #expect(decoded == show)
    }

    @Test func voiceSettingsRoundTrip() throws {
        var show = ShowDocument(channels: [ChannelConfig(name: "SM")])
        show.channels[0].detectsVoiceChanges = true
        show.voiceChanges = VoiceChangeSettings(threshold: 0.4, exchangeGap: 30, shortLine: 2)
        let decoded = try WilcoJSON.decoder().decode(ShowDocument.self, from: WilcoJSON.encoder().encode(show))
        #expect(decoded == show)
    }

    @Test func transcriptLineIsSingleLineISO8601() throws {
        let segment = TranscriptSegment(
            channelID: UUID(),
            text: "Go",
            timestamp: Date(timeIntervalSince1970: 1_794_104_725),
            sessionOffset: 1.5,
            isFinal: true
        )
        let line = String(decoding: try TranscriptFile.line(for: segment), as: UTF8.self)

        #expect(line.hasSuffix("}\n"))
        #expect(line.dropLast().contains("\n") == false)
        #expect(line.contains(#""timestamp":"2026-11-08T02:25:25Z""#))
    }

    @Test func sessionFileName() {
        let start = Date(timeIntervalSince1970: 1_794_104_751)
        let name = TranscriptFile.fileName(for: start, timeZone: TimeZone(identifier: "America/Chicago")!)
        #expect(name == "Session 2026-11-07 2025-51.jsonl")
    }

    /// Checks the user's own show when it is present. Skipped elsewhere, such as CI.
    @Test(.enabled(if: FileManager.default.fileExists(atPath: FileFormatTests.liveShowPath)))
    func decodesLiveShowOnThisMac() throws {
        let data = try Data(contentsOf: URL(fileURLWithPath: Self.liveShowPath))
        _ = try WilcoJSON.decoder().decode(ShowDocument.self, from: data)
    }

    static let liveShowPath = DataLocations.root.appending(path: ShowFile.currentName).path
}
