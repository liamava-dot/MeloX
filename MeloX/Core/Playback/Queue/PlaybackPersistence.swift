import Foundation

struct PlaybackSnapshot: Codable {
    let queue: [Song]
    let currentIndex: Int
    let progress: TimeInterval
    let repeatMode: String
    let isShuffled: Bool
    let shuffledOrder: [Int]
    let volume: Double
    let historySourceID: Int?
    let heartModeEnabled: Bool?
    let privateRoamingEnabled: Bool?
    let autoplayEnabled: Bool?
    let autoMixEnabled: Bool?
    let queueModeIndicator: String?

    func removingUnsupportedTracks() -> PlaybackSnapshot {
        // This range was reserved for imported files in older iOS builds.
        let localTrackIDs = Int.min / 2 ..< Int.min / 4
        let retained = queue.indices.filter {
            let track = queue[$0]
            return !track.isLegacyPluginTrack && !localTrackIDs.contains(track.id)
        }
        guard retained.count != queue.count else { return self }

        let restoredIndex = retained.firstIndex(where: { $0 >= currentIndex })
            ?? max(retained.count - 1, 0)
        let keptCurrent = retained.indices.contains(restoredIndex)
            && retained[restoredIndex] == currentIndex
        let indexMap = Dictionary(uniqueKeysWithValues: retained.enumerated().map { ($1, $0) })
        return PlaybackSnapshot(
            queue: retained.map { queue[$0] },
            currentIndex: restoredIndex,
            progress: keptCurrent ? progress : 0,
            repeatMode: repeatMode,
            isShuffled: isShuffled,
            shuffledOrder: shuffledOrder.compactMap { indexMap[$0] },
            volume: volume,
            historySourceID: historySourceID,
            heartModeEnabled: heartModeEnabled,
            privateRoamingEnabled: privateRoamingEnabled,
            autoplayEnabled: autoplayEnabled,
            autoMixEnabled: autoMixEnabled,
            queueModeIndicator: queueModeIndicator
        )
    }
}

@MainActor
final class PlaybackPersistence {
    private enum Key {
        static let snapshot = "player.playbackSnapshot"
    }

    private let defaults: UserDefaults

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> PlaybackSnapshot? {
        guard let data = defaults.data(forKey: Key.snapshot),
              let snapshot = try? JSONDecoder().decode(PlaybackSnapshot.self, from: data)
        else { return nil }
        let cleaned = snapshot.removingUnsupportedTracks()
        if cleaned.queue.count != snapshot.queue.count {
            save(cleaned)
        }
        return cleaned
    }

    func save(_ snapshot: PlaybackSnapshot) {
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        defaults.set(data, forKey: Key.snapshot)
    }

    func clear() {
        defaults.removeObject(forKey: Key.snapshot)
    }
}
