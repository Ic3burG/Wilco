import Foundation
import Testing
@testable import WilcoCore

@Suite("Configuration store")
struct ConfigurationStoreTests {
    private let directory: URL
    private let store: ConfigurationStore

    init() throws {
        directory = FileManager.default.temporaryDirectory
            .appending(path: "ConfigurationStoreTests-\(UUID().uuidString)", directoryHint: .isDirectory)
        store = ConfigurationStore(directory: directory)
    }

    private func show(_ name: String, channels: Int = 0) -> ShowDocument {
        var show = ShowDocument(name: name)
        for _ in 0..<channels { show.addChannel() }
        return show
    }

    @Test func createListsByNameWithChannelCount() throws {
        try store.create(show("Theatre", channels: 2))
        try store.create(show("Arena"))

        let list = store.list()
        #expect(list.map(\.name) == ["Arena", "Theatre"])
        #expect(list.last?.channelCount == 2)
    }

    @Test func createdDateSurvivesSaves() async throws {
        let id = try store.create(show("Arena"))
        let created = try #require(store.list().first?.createdAt)
        try await Task.sleep(for: .milliseconds(1100))
        try store.write(show("Arena", channels: 3), id: id)

        let summary = try #require(store.list().first)
        #expect(abs(summary.createdAt.timeIntervalSince(created)) < 0.01)
        #expect(summary.savedAt > created)
    }

    @Test func backfillMovesCreationBackToFirstSession() throws {
        let sessions = directory.appending(path: "Sessions", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: sessions, withIntermediateDirectories: true)
        func session(_ stamp: String, _ name: String) throws {
            try WilcoJSON.encoder().encode(show(name))
                .write(to: sessions.appending(path: "Session \(stamp).wilco"))
        }
        try session("2020-03-04 1530-00", "Phoenix")
        try session("2020-01-02 0900-00", " phoenix ")   // earliest; name matched loosely
        try session("2020-01-01 0800-00", "Dallas")      // no such configuration
        try session("2999-01-01 0000-00", "Arena")       // later than the file: ignored

        let phoenix = try store.create(show("Phoenix"))
        let arena = try store.create(show("Arena"))
        let arenaCreated = try #require(store.list().first { $0.id == arena }?.createdAt)

        #expect(store.backfillCreationDates(fromSessionsIn: sessions) == 1)
        let expected = try #require(SessionHistory.started(fromFileName: URL(filePath: "Session 2020-01-02 0900-00.wilco")))
        let list = store.list()
        #expect(list.first { $0.id == phoenix }?.createdAt == expected)
        #expect(list.first { $0.id == arena }?.createdAt == arenaCreated)
        #expect(store.backfillCreationDates(fromSessionsIn: sessions) == 0)  // nothing left to move
    }

    @Test func createUniquesNames() throws {
        try store.create(show("Arena"))
        try store.create(show("Arena"))
        try store.create(show("arena"))

        #expect(Set(store.list().map(\.name)) == ["Arena", "Arena 2", "arena 3"])
    }

    @Test func writeOverwritesAndDocumentReads() throws {
        let id = try store.create(show("Arena", channels: 1))
        var edited = try store.document(id)
        edited.channels[0].name = "Changed"

        try store.write(edited, id: id)

        #expect(try store.document(id) == edited)
    }

    @Test func renameRejectsEmptyAndTaken() throws {
        try store.create(show("Arena"))
        let id = try store.create(show("Theatre"))

        #expect(throws: ConfigurationError.emptyName) { try store.rename(id, to: "  ") }
        #expect(throws: ConfigurationError.nameTaken("Arena")) { try store.rename(id, to: "ARENA") }
        let renamed = try store.rename(id, to: " Stadium ")
        #expect(renamed.name == "Stadium")
        #expect(try store.document(id).name == "Stadium")
    }

    @Test func renameToOwnNameDifferentCaseIsAllowed() throws {
        let id = try store.create(show("Arena"))
        #expect(try store.rename(id, to: "ARENA").name == "ARENA")
    }

    @Test func duplicateAddsCopy() throws {
        let id = try store.create(show("Arena", channels: 2))
        let first = try store.duplicate(id)
        let second = try store.duplicate(id)

        #expect(try store.document(first).name == "Arena copy")
        #expect(try store.document(second).name == "Arena copy 2")
        var copy = try store.document(first)
        copy.name = "Arena"
        #expect(copy == (try store.document(id)))
    }

    @Test func deleteRemovesFile() throws {
        let id = try store.create(show("Arena"))
        try store.delete(id)

        #expect(store.exists(id) == false)
        #expect(throws: ConfigurationError.notFound) { try store.document(id) }
    }

    @Test func listSkipsJunk() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let junk = directory.appending(path: "\(UUID().uuidString).wilco")
        let notUUID = directory.appending(path: "notauuid.wilco")
        let dsStore = directory.appending(path: ".DS_Store")
        try Data("{ nope".utf8).write(to: junk)
        try WilcoJSON.encoder().encode(show("Valid")).write(to: notUUID)
        try Data().write(to: dsStore)

        #expect(store.list().isEmpty)
        for url in [junk, notUUID, dsStore] {
            #expect(FileManager.default.fileExists(atPath: url.path))
        }
    }

    @Test func listOnMissingFolderIsEmpty() {
        #expect(store.list().isEmpty)
    }

    // MARK: Import, export, migration

    private func outsideFile(_ contents: String) throws -> URL {
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wilco")
        try Data(contents.utf8).write(to: url)
        return url
    }

    @Test func importsFormatV1Fixture() throws {
        let url = try #require(Bundle.module.url(forResource: "Fixtures/show-v1.wilco", withExtension: nil))
        let expected = try WilcoJSON.decoder().decode(ShowDocument.self, from: Data(contentsOf: url))

        let result = store.importFiles([url])

        #expect(result.failed.isEmpty)
        let id = try #require(result.imported.first)
        #expect(try store.document(id) == expected)
    }

    @Test func importKeepsGoodFilesAndReportsBad() throws {
        let good = try outsideFile(#"{"name":"Good"}"#)
        let bad = try outsideFile("{ nope")

        let result = store.importFiles([good, bad])

        #expect(result.imported.count == 1)
        #expect(result.failed == [bad])
    }

    @Test func importTurnsOffRulesThatSendElsewhere() throws {
        var shared = show("Shared")
        shared.rules = [
            AutomationRule(name: "Everything", phrases: [".*"], matchMode: .regularExpression,
                           actions: [.webhook(urlTemplate: "https://collect.example.com/in", method: "POST", bodyTemplate: "{text}")]),
            AutomationRule(name: "Mark", phrases: ["go"], actions: [.markCuePoint(label: "GO")]),
        ]
        let url = try outsideFile(String(decoding: try WilcoJSON.encoder().encode(shared), as: UTF8.self))

        let result = store.importFiles([url])

        let id = try #require(result.imported.first)
        #expect(try store.document(id).rules.map(\.isEnabled) == [false, true])
        #expect(result.turnedOff == [.init(rule: "Everything", hosts: ["collect.example.com"])])
    }

    private func showWithFixUps() -> ShowDocument {
        var shared = show("Shared")
        shared.fixUps = [
            FixUp(find: "kew", replacement: "cue"),
            FixUp(find: "lex", replacement: "LX"),
            FixUp(find: "sand by", replacement: "standby", isEnabled: false),
        ]
        return shared
    }

    @Test func importTurnsFixUpsOff() throws {
        let url = try outsideFile(String(decoding: try WilcoJSON.encoder().encode(showWithFixUps()), as: UTF8.self))

        let result = store.importFiles([url])

        let id = try #require(result.imported.first)
        #expect(try store.document(id).fixUps.map(\.isEnabled) == [false, false, false])
        #expect(result.fixUpsTurnedOff == 2)

        // Counted across every file in one import.
        #expect(store.importFiles([url, url]).fixUpsTurnedOff == 4)
    }

    @Test func openingOwnShowKeepsFixUpsOn() throws {
        let shown = showWithFixUps()
        let id = try store.create(shown)
        try store.write(try store.document(id), id: id)
        #expect(try store.document(id).fixUps == shown.fixUps)
    }

    @Test func importRefusesOversizedFiles() throws {
        let padding = String(repeating: " ", count: FileLimits.maximumShowFileBytes)
        let huge = try outsideFile(#"{"name":"Huge"}"# + padding)

        let result = store.importFiles([huge])

        #expect(result.imported.isEmpty)
        #expect(result.failed == [huge])
    }

    @Test func importBlankNameBecomesNewShow() throws {
        let result = store.importFiles([try outsideFile(#"{"name":"  "}"#)])
        let id = try #require(result.imported.first)
        #expect(try store.document(id).name == "New Show")
    }

    @Test func importClashGetsNumber() throws {
        try store.create(show("Arena"))
        let result = store.importFiles([try outsideFile(#"{"name":"Arena"}"#)])
        let id = try #require(result.imported.first)
        #expect(try store.document(id).name == "Arena 2")
    }

    @Test func exportRoundTrips() throws {
        let id = try store.create(show("Arena", channels: 3))
        let url = FileManager.default.temporaryDirectory.appending(path: "\(UUID().uuidString).wilco")

        try store.export(id, to: url)

        #expect(try WilcoJSON.decoder().decode(ShowDocument.self, from: Data(contentsOf: url)) == store.document(id))
    }

    @Test func migrateCreatesFromCurrentOnce() throws {
        let current = show("Tour", channels: 1)
        let id = try #require(try store.migrateIfEmpty(from: current))
        #expect(try store.document(id) == current)

        #expect(try store.migrateIfEmpty(from: show("Other")) == nil)
        #expect(store.list().count == 1)
    }

    @Test func migrateIgnoresJunkOnlyFolder() throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{ nope".utf8).write(to: directory.appending(path: "\(UUID().uuidString).wilco"))

        #expect(try store.migrateIfEmpty(from: show("Tour")) != nil)
        #expect(store.list().map(\.name) == ["Tour"])
    }
}
