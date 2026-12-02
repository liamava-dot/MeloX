import Foundation

nonisolated struct PlaybackSnapshot: Codable, Sendable {
    let queue: [Song]
    let currentIndex: Int
    let progress: TimeInterval
    let repeatMode: String
    let isShuffled: Bool
    let shuffledOrder: [Int]
    let volume: Double
    let historySourceID: Int?
    let heartModeEnabled: Bool?
    let autoplayEnabled: Bool?
    let autoMixEnabled: Bool?
    let queueModeIndicator: String?
}

@MainActor
final class PlaybackPersistence {
    private nonisolated enum Key {
        static let snapshot = "player.playbackSnapshot"
    }

    private static let storageQueue = DispatchQueue(label: "MeloX.PlaybackPersistence", qos: .utility)
    private let defaults: UserDefaults
    private var pendingWrite: DispatchWorkItem?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
    }

    func load() -> PlaybackSnapshot? {
        let data = Self.storageQueue.sync { defaults.data(forKey: Key.snapshot) }
        guard let data else { return nil }
        return try? JSONDecoder().decode(PlaybackSnapshot.self, from: data)
    }

    func save(_ snapshot: PlaybackSnapshot) {
        enqueue(snapshot)
    }

    func clear() {
        enqueue(nil)
    }

    private func enqueue(_ snapshot: PlaybackSnapshot?) {
        // Progress ticks and track changes can supersede a save before it starts.
        pendingWrite?.cancel()
        let write = Self.makeWrite(snapshot, defaults: defaults)
        pendingWrite = write
        Self.storageQueue.async(execute: write)
    }

    private nonisolated static func makeWrite(
        _ snapshot: PlaybackSnapshot?, defaults: UserDefaults
    ) -> DispatchWorkItem {
        DispatchWorkItem {
            guard let snapshot else {
                defaults.removeObject(forKey: Key.snapshot)
                return
            }
            guard let data = try? JSONEncoder().encode(snapshot) else { return }
            defaults.set(data, forKey: Key.snapshot)
        }
    }
}
