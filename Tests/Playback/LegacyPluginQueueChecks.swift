// Compile with iOS's PlaybackPersistence.swift; no app or network required.
import Foundation

struct Song: Codable {
    let id: Int
    let isLegacyPluginTrack: Bool
}

@main
struct LegacyPluginQueueChecks {
    @MainActor static func main() {
        let native = Song(id: 5, isLegacyPluginTrack: false)
        let retainedNegativeID = Song(id: -8, isLegacyPluginTrack: false)
        let imported = Song(id: Int.min / 2, isLegacyPluginTrack: false)
        let legacy = Song(id: -15, isLegacyPluginTrack: true)
        let suite = "legacy-plugin-test-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suite)!
        defer { defaults.removePersistentDomain(forName: suite) }
        let persistence = PlaybackPersistence(defaults: defaults)

        func snapshot(_ queue: [Song], current: Int, order: [Int]) -> PlaybackSnapshot {
            PlaybackSnapshot(
                queue: queue, currentIndex: current, progress: 73, repeatMode: "all",
                isShuffled: true, shuffledOrder: order, volume: 0.8, historySourceID: nil,
                heartModeEnabled: false, privateRoamingEnabled: false, autoplayEnabled: false,
                autoMixEnabled: true, queueModeIndicator: "shuffle"
            )
        }

        persistence.save(snapshot([legacy, native, imported, retainedNegativeID], current: 1, order: [3, 2, 0, 1]))
        let kept = persistence.load()!
        precondition(kept.queue.map(\.id) == [5, -8])
        precondition(kept.currentIndex == 0 && kept.progress == 73 && kept.shuffledOrder == [1, 0])
        precondition(persistence.load()?.queue.count == 2)

        persistence.save(snapshot([native, imported, retainedNegativeID], current: 1, order: [1, 2, 0]))
        let replaced = persistence.load()!
        precondition(replaced.currentIndex == 1 && replaced.progress == 0)
        precondition(replaced.queue.map(\.id) == [5, -8] && replaced.shuffledOrder == [1, 0])

        persistence.save(snapshot([native, legacy], current: 1, order: [1, 0]))
        let previous = persistence.load()!
        precondition(previous.currentIndex == 0 && previous.progress == 0)

        persistence.save(snapshot([imported, legacy], current: 0, order: [0, 1]))
        let empty = persistence.load()!
        precondition(empty.queue.isEmpty && empty.currentIndex == 0 && empty.shuffledOrder.isEmpty)
    }
}
