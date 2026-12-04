"""Run production play-count orchestration against a gated database writer.

The gate makes reset/remove/account-change races deterministic. This tests the
actual Swift method bodies; the full iOS build validates the pinned GRDB API.
"""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


def declaration(source, signature):
    start = source.index(signature)
    opening = source.index("{", start)
    depth, end = 1, opening + 1
    while depth:
        depth += (source[end] == "{") - (source[end] == "}")
        end += 1
    return source[start:end]


HARNESS = r'''
import Foundation

nonisolated struct Song: Sendable { let id: Int }
nonisolated struct QueuedDownload { let song: Song }
enum ContentFeature { case downloads }
@MainActor enum AppFeatureAvailability { static var downloads = true }
enum DownloadDatabaseError: Error { case unavailable }
nonisolated enum L10n {
    static func format(_ key: String, _ values: CVarArg...) -> String { key }
}
nonisolated enum PlaybackPerformanceTrace {
    static func begin(_ name: StaticString, songID: Int = 0) -> Int? { nil }
    static func end(_ name: StaticString, _ state: Int?) {}
}
@MainActor final class Settings {
    var cookie = "account-a"
    var featureEnabled = true
    var automaticallyCachesFrequentlyPlayedSongs = true
    var automaticCachePlaybackThreshold = 1
    var automaticCacheQuality = 0
    func isContentFeatureEnabled(_ feature: ContentFeature) -> Bool { featureEnabled }
}
@MainActor final class Storage { func removeAllFiles() throws {} }

// SQL is represented by a small in-memory ledger. The async writer does not
// proceed until the test releases its gate; its synchronous reset runs now.
private nonisolated final class Ledger: @unchecked Sendable {
    var counts: [Int: Int] = [:]
    func execute(sql: String, arguments: [Int] = []) throws {
        if sql.contains("DELETE") { counts.removeAll() }
        else { counts[arguments[0], default: 0] += 1 }
    }
}
private extension Int {
    nonisolated static func fetchOne(_ db: Ledger, sql: String, arguments: [Int]) throws -> Int? {
        db.counts[arguments[0]]
    }
}
@MainActor private final class Writer {
    let ledger = Ledger()
    var pending: [CheckedContinuation<Void, Never>] = []
    var completed = 0
    func write<T>(_ updates: (Ledger) throws -> T) throws -> T { try updates(ledger) }
    func write<T: Sendable>(_ updates: @Sendable (Ledger) throws -> T) async throws -> T {
        await withCheckedContinuation { pending.append($0) }
        defer { completed += 1 }
        return try updates(ledger)
    }
    func vacuum() throws {}
    func release() {
        let waiting = pending
        pending.removeAll()
        for continuation in waiting { continuation.resume() }
    }
}

// EPOCH

@MainActor private final class Database {
    let databaseQueue = Writer()
    private let playbackCountEpoch = PlaybackCountEpoch()
    // DATABASE_METHODS
    func removeAllDownloads() throws {}
}

@MainActor private final class Store {
    let settings = Settings()
    let database: Database?
    let storage = Storage()
    var errorMessage: String?
    var pendingAutomaticCacheChecks: [UUID: Int] = [:]
    var queuedDownloads: [QueuedDownload] = []
    var tasks: [Int: Task<Void, Never>] = [:]
    var requestIDs: [Int: UUID] = [:]
    var activeDownloads: [Int: Bool] = [:]
    var downloads: [Int] = []
    var started: [Int] = []
    init(database: Database) { self.database = database }
    func contains(songID: Int) -> Bool { downloads.contains(songID) }
    func isDownloading(songID: Int) -> Bool { activeDownloads[songID] != nil }
    func start(_ song: Song, quality: Int) {
        started.append(song.id)
        activeDownloads[song.id] = true
    }
    func startQueuedDownloadsIfNeeded() {}
    // STORE_METHODS
}

@main private struct Regression {
    @MainActor static func until(_ condition: () -> Bool) async {
        for _ in 0..<20_000 {
            if condition() { return }
            await Task.yield()
        }
        fatalError("Timed out waiting for an asynchronous test step")
    }

    @MainActor static func finish(_ database: Database, expected: Int) async {
        database.databaseQueue.release()
        await until { database.databaseQueue.completed == expected }
        // Let the main-actor completion process the returned count.
        for _ in 0..<20 { await Task.yield() }
    }

    @MainActor static func main() async {
        // Rapid A -> B -> A: no write is canceled and each captured song is used.
        do {
            let db = Database()
            let subject = Store(database: db)
            subject.settings.automaticCachePlaybackThreshold = 2
            subject.recordPlayback(Song(id: 11))
            subject.recordPlayback(Song(id: 22))
            subject.recordPlayback(Song(id: 11))
            await until { db.databaseQueue.pending.count == 3 }
            precondition(db.databaseQueue.ledger.counts.isEmpty)
            // Reaching here while writes are gated proves main-actor progress.
            await finish(db, expected: 3)
            await until { subject.pendingAutomaticCacheChecks.isEmpty }
            precondition(db.databaseQueue.ledger.counts == [11: 2, 22: 1])
            precondition(subject.started == [11])
        }

        // Clear before the task starts AND while its transaction is queued.
        for letWriterQueue in [false, true] {
            let db = Database()
            let subject = Store(database: db)
            subject.recordPlayback(Song(id: 11))
            if letWriterQueue { await until { db.databaseQueue.pending.count == 1 } }
            subject.resetAutomaticCacheHistory()
            await until { db.databaseQueue.pending.count == 1 }
            await finish(db, expected: 1)
            precondition(db.databaseQueue.ledger.counts.isEmpty)
            precondition(subject.started.isEmpty)
            subject.recordPlayback(Song(id: 11))
            await until { db.databaseQueue.pending.count == 1 }
            await finish(db, expected: 2)
            precondition(db.databaseQueue.ledger.counts == [11: 1])
            precondition(subject.started == [11])
        }

        // Deletion, account, and preference changes suppress only delayed
        // automatic downloads. The real playback start still counts once.
        for action in 0..<5 {
            let db = Database()
            let store = Store(database: db)
            store.recordPlayback(Song(id: 11))
            await until { db.databaseQueue.pending.count == 1 }
            switch action {
            case 0: store.cancel(songID: 11)
            case 1: store.removeAll()
            case 2: store.settings.cookie = "account-b"
            case 3: store.settings.featureEnabled = false
            default: store.settings.automaticallyCachesFrequentlyPlayedSongs = false
            }
            await finish(db, expected: 1)
            precondition(db.databaseQueue.ledger.counts == [11: 1])
            precondition(store.started.isEmpty)
        }

        // Storage outlives the UI owner: an already requested count is retained.
        do {
            let db = Database()
            var store: Store? = Store(database: db)
            store?.recordPlayback(Song(id: 11))
            store = nil
            await until { db.databaseQueue.pending.count == 1 }
            await finish(db, expected: 1)
            precondition(db.databaseQueue.ledger.counts == [11: 1])
        }
        print("PASS: rapid starts, main-actor progress, reset races, removal, account/preferences, owner release")
    }
}
'''


@unittest.skipUnless(shutil.which("swiftc"), "Swift compiler is required")
class PlaybackCountAsyncTests(unittest.TestCase):
    def test_recording_and_delayed_auto_cache_actions(self):
        database = (ROOT / "MeloX/Core/Downloads/DownloadDatabase.swift").read_text()
        store = (ROOT / "MeloX/Core/Downloads/DownloadStore.swift").read_text()
        database_methods = "\n".join(declaration(database, signature) for signature in (
            "var playbackCountRevision:",
            "func recordPlayback(songID:",
            "func clearPlaybackCounts()",
        ))
        store_methods = "\n".join(declaration(store, signature) for signature in (
            "func recordPlayback(_ song:",
            "func cancel(songID:",
            "func removeAll()",
            "func resetAutomaticCacheHistory()",
        ))
        source = HARNESS.replace("// EPOCH", declaration(
            database, "private nonisolated final class PlaybackCountEpoch"
        )).replace("// DATABASE_METHODS", database_methods).replace(
            "// STORE_METHODS", store_methods
        )
        with tempfile.TemporaryDirectory() as directory:
            swift = Path(directory) / "main.swift"
            swift.write_text(source)
            executable = Path(directory) / "regression"
            result = subprocess.run(
                ["swiftc", "-parse-as-library", "-swift-version", "5",
                 "-strict-concurrency=complete", "-default-isolation", "MainActor",
                 str(swift), "-o", str(executable)],
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout.strip())


if __name__ == "__main__":
    unittest.main()
