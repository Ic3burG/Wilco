import Foundation

extension ShowDocument {
    /// Terms biased into a channel's recogniser: show vocabulary, then
    /// phrases of enabled rules and highlights that listen to this channel. Phrases come back spelled the way rules expect.
    public func vocabulary(for channelID: ChannelConfig.ID) -> [String] {
        vocabulary { $0.isEmpty || $0.contains(channelID) }
    }

    /// Every term some channel of the show gets from ``vocabulary(for:)``.
    var vocabularyOfAllChannels: [String] {
        let own = Set(channels.map(\.id))
        return vocabulary { $0.isEmpty || !$0.isDisjoint(with: own) }
    }

    private func vocabulary(where applies: (Set<UUID>) -> Bool) -> [String] {
        var terms = globalVocabulary
        terms += rules.filter { $0.isEnabled && applies($0.channelIDs) }.flatMap(\.phrases)
        terms += highlights.filter { $0.isEnabled && applies($0.channelIDs) }.flatMap(\.phrases)

        var seen = Set<String>()
        return terms
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty && seen.insert($0.lowercased()).inserted }
    }
}
