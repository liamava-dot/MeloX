"""Compile the real lyric parsers, worker, service, and store with controlled I/O.

Run with Xcode's Swift 6.2+ toolchain. Fixtures verify source selection and exact
worker/direct-parser equivalence. Signpost interception checks worker execution
and deterministically cancels/supersedes loads while real parsing is in flight.
No network, account, simulator, or arbitrary timing-based race is required.
"""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]
LYRICS = ROOT / "MeloX/Core/Lyrics"
SOURCES = (
    "LyricModels.swift",
    "LyricSourceModels.swift",
    "LyricSourceMerger.swift",
    "LyricParser.swift",
    "LyricDuetParser.swift",
    "LyricVocalDurationEstimator.swift",
    "QRCLyricNormalizer.swift",
    "TTMLDocument.swift",
    "TTMLLyricParser.swift",
    "AMLLLyricMetadata.swift",
    "LyricsResolutionWorker.swift",
    "LyricsService.swift",
    "LyricsStore.swift",
)


HARNESS = r'''
import Foundation

nonisolated struct Artist: Sendable { let name: String }
nonisolated struct Album: Sendable { let name: String }
nonisolated struct Song: Sendable {
    let id: Int
    let name: String
    let artists = [Artist(name: "Artist")]
    let album: Album? = Album(name: "Album")
    let durationMS = 120_000
}
nonisolated enum L10n {
    static func string(_ key: String) -> String { key }
    static func format(_ key: String, _ values: CVarArg...) -> String { key }
}
@MainActor final class AppSettings {
    var lyricsSourcePreference: LyricSourcePreference = .automatic
    var lyricsAMLLSourceEnabled = false
    var lyricsQQMusicSourceEnabled = false
}
@MainActor final class NeteaseAPI {
    var requests: [Int: Int] = [:]
    var response: (Int, Int) -> NeteaseLyricPayload = { id, _ in
        Fixtures.netease(lrc: "[00:01.00]Song \(id)")
    }
    func neteaseLyrics(id: Int) async throws -> NeteaseLyricPayload {
        requests[id, default: 0] += 1
        return response(id, requests[id]!)
    }
}
@MainActor final class AMLLLyricsClient {
    var response: String?
    func lyrics(songID: Int) async throws -> String {
        guard let response else { throw LyricSourceError.noLyrics }
        return response
    }
}
@MainActor final class QQMusicLyricsClient {
    var response: QQLyricPayload?
    func lyrics(for song: LyricsSongMetadata) async throws -> QQLyricPayload {
        guard let response else { throw LyricSourceError.noLyrics }
        return response
    }
}

// This substitutes only the trace sink, not any parsing or load implementation.
// The semaphore is used by this test to hold a real worker call at its signpost
// while the main actor cancels it or starts later track generations.
nonisolated final class ResolutionProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var calls: [(String, Bool)] = []
    private var blockName: String?
    private var entered = false
    private var gate: DispatchSemaphore?

    func reset(blocking name: String? = nil) {
        lock.lock()
        calls = []
        blockName = name
        entered = false
        gate = name == nil ? nil : DispatchSemaphore(value: 0)
        lock.unlock()
    }
    func record(_ name: String) {
        lock.lock()
        calls.append((name, Thread.isMainThread))
        let shouldBlock = blockName == name && !entered
        let waitingGate = shouldBlock ? gate : nil
        if shouldBlock { entered = true }
        lock.unlock()
        if let waitingGate {
            precondition(waitingGate.wait(timeout: .now() + 15) == .success,
                         "Main actor did not release the worker test gate")
        }
    }
    func unblock() {
        lock.lock()
        let waitingGate = gate
        lock.unlock()
        waitingGate?.signal()
    }
    var hasEntered: Bool {
        lock.lock(); defer { lock.unlock() }
        return entered
    }
    var allCallsOffMain: Bool {
        lock.lock(); defer { lock.unlock() }
        return !calls.isEmpty && calls.allSatisfy { !$0.1 }
    }
}
nonisolated enum PlaybackPerformanceTrace {
    static let probe = ResolutionProbe()
    static func begin(_ name: StaticString, songID: Int = 0) -> Int? {
        probe.record(String(describing: name))
        return 1
    }
    static func end(_ name: StaticString, _ interval: Int?) {}
}

nonisolated enum Fixtures {
    static let song = Song(id: 1, name: "Song")
    static let lrc = "[00:01.00]Hello\n[00:04.00]World"
    static let yrc = "[1000,2000](1000,1000,0)Hel(2000,1000,0)lo\n[4000,1000](4000,1000,0)World"
    static let translation = "[00:01.00]你好\n[00:04.00]世界"
    static let qrc = "[1000,2000]Hel(1000,1000)lo(2000,1000)\n[4000,1000]World(4000,1000)"
    static let ttml = """
    <tt xmlns="http://www.w3.org/ns/ttml" xmlns:amll="http://www.example.com/amll">
      <head><metadata>
        <amll:meta key="ncmMusicId" value="1"/>
        <amll:meta key="musicName" value="Song"/>
        <amll:meta key="artists" value="Artist"/>
      </metadata></head>
      <body><div>
        <p begin="1s" end="3s"><span begin="1s" end="2s">Hel</span><span begin="2s" end="3s">lo</span></p>
        <p begin="4s" end="5s">World</p>
      </div></body>
    </tt>
    """
    static func netease(
        lrc: String? = nil, yrc: String? = nil,
        translation: String? = nil, pure: Bool = false
    ) -> NeteaseLyricPayload {
        NeteaseLyricPayload(
            yrc: yrc, lrc: lrc, translatedYRC: nil,
            translatedLRC: translation, romanizedYRC: nil,
            romanizedLRC: nil, isPureMusic: pure
        )
    }
    static func collection(
        amll: String? = nil, netease: NeteaseLyricPayload? = nil,
        qq: QQLyricPayload? = nil
    ) -> LyricSourceCollection {
        LyricSourceCollection(amllTTML: amll, netease: netease, qqMusic: qq)
    }
}

@main struct Regression {
    @MainActor static func require(_ condition: Bool, _ message: String) {
        guard condition else {
            print("FAIL: \(message)")
            exit(1)
        }
    }
    @MainActor static func waitUntil(_ condition: () -> Bool) async throws {
        for _ in 0..<3_000 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(1))
        }
        require(false, "Timed out waiting for a controlled test event")
    }

    @MainActor static func fixtureEquivalence() async throws {
        let worker = LyricsResolutionWorker()
        let qq = QQLyricPayload(verbatim: Fixtures.qrc, lineSynchronized: Fixtures.lrc,
                               translation: Fixtures.translation, romanization: nil)
        let fixtures: [LyricSourceCollection] = [
            Fixtures.collection(netease: Fixtures.netease(lrc: Fixtures.lrc)),
            Fixtures.collection(netease: Fixtures.netease(lrc: Fixtures.lrc, yrc: Fixtures.yrc,
                                                        translation: Fixtures.translation)),
            Fixtures.collection(amll: Fixtures.ttml,
                                netease: Fixtures.netease(lrc: Fixtures.lrc), qq: qq),
            Fixtures.collection(qq: qq),
            Fixtures.collection(netease: Fixtures.netease(pure: true)),
            Fixtures.collection(amll: "invalid XML", netease: Fixtures.netease(lrc: "invalid LRC")),
            Fixtures.collection(),
        ]
        for input in fixtures {
            for preference in LyricSourcePreference.allCases {
                let expected = LyricSourceMerger.resolve(input, preference: preference)
                PlaybackPerformanceTrace.probe.reset()
                let actual = try await worker.resolve(input, preference: preference)
                require(actual == expected, "Worker changed complete parsed result for \(preference)")
                require(PlaybackPerformanceTrace.probe.allCallsOffMain,
                        "LyricsResolve executed on the main thread")
            }
        }
        let translated = try await worker.resolve(fixtures[1], preference: .netease)
        require(translated?.quality == .neteaseVerbatim, "YRC quality changed")
        require(translated?.lines.first?.text == "Hello", "YRC text changed")
        require(translated?.lines.first?.translation == "你好", "Translation alignment changed")
        require(translated?.lines.first?.syllables.count == 2, "Word timings changed")
        let preferred = try await worker.resolve(fixtures[2], preference: .automatic)
        require(preferred?.source == .amll && preferred?.quality == .amllTTML,
                "Automatic source priority changed")
        let pure = try await worker.resolve(fixtures[4], preference: .automatic)
        require(pure?.isPureMusic == true && pure?.lines.first?.text == "ui.lyrics.instrumental",
                "Pure music fallback changed")

        let song = LyricsSongMetadata(song: Fixtures.song)
        let metadataFixtures = [
            Fixtures.ttml,
            Fixtures.ttml.replacingOccurrences(of: "value=\"1\"", with: "value=\"2\""),
            "<tt><body/></tt>", "invalid XML",
        ]
        for ttml in metadataFixtures {
            let expected = AMLLLyricMetadata(ttml: ttml)?.matches(song: song) ?? true
            PlaybackPerformanceTrace.probe.reset()
            let actual = try await worker.acceptsAMLL(ttml, for: song)
            require(actual == expected, "AMLL acceptance behavior changed")
            require(PlaybackPerformanceTrace.probe.allCallsOffMain,
                    "AMLL metadata XML matching executed on the main thread")
        }
        print("PASS: 28 exact parser/worker comparisons, golden lyrics, and 4 AMLL metadata cases")
    }

    @MainActor static func serviceBehavior() async throws {
        let api = NeteaseAPI()
        api.response = { _, _ in Fixtures.netease(lrc: Fixtures.lrc) }
        let settings = AppSettings()
        settings.lyricsAMLLSourceEnabled = true
        let amll = AMLLLyricsClient()
        amll.response = Fixtures.ttml
        let service = LyricsService(api: api, settings: settings, amllClient: amll)
        let song = LyricsSongMetadata(song: Fixtures.song)
        var updates: [ResolvedLyrics] = []
        let result = try await service.load(for: song) { updates.append($0) }
        require(updates.map(\.source) == [.netease, .amll],
                "Initial NetEase then automatic upgrade publication changed")
        require(result == updates.last, "Final result differs from last published upgrade")

        updates = []
        _ = try await service.load(for: song) { updates.append($0) }
        require(updates == [result], "Cached high-quality result was downgraded or duplicated")

        // A new service must reject a mismatched AMLL song before resolution.
        amll.response = Fixtures.ttml.replacingOccurrences(of: "value=\"1\"", with: "value=\"2\"")
        let mismatchService = LyricsService(api: api, settings: settings, amllClient: amll)
        let mismatch = try await mismatchService.load(for: song) { _ in }
        require(mismatch.source == .netease, "Mismatched AMLL metadata was accepted")

        // Cancellation before entry must also suppress the synchronous cache hit.
        var cancelledUpdates = 0
        let cancelled = Task { @MainActor in
            try await service.load(for: song) { _ in cancelledUpdates += 1 }
        }
        cancelled.cancel()
        do {
            _ = try await cancelled.value
            require(false, "Cancelled cache request returned successfully")
        } catch is CancellationError {}
        require(cancelledUpdates == 0, "Cancelled cache request published lyrics")
        print("PASS: source upgrades, cache publication, metadata rejection, cancelled cache entry")
    }

    @MainActor static func cancellationDuringParsing() async throws {
        let api = NeteaseAPI()
        let service = LyricsService(api: api, settings: AppSettings())
        let probe = PlaybackPerformanceTrace.probe
        probe.reset(blocking: "LyricsResolve")
        var updates = 0
        let task = Task { @MainActor in
            try await service.load(for: LyricsSongMetadata(song: Fixtures.song)) { _ in updates += 1 }
        }
        try await waitUntil { probe.hasEntered }
        // Reaching this point while the worker is blocked proves main-actor
        // liveness. Cancellation occurs inside a real parser invocation.
        task.cancel()
        probe.unblock()
        do {
            _ = try await task.value
            require(false, "Cancelled in-flight parser returned successfully")
        } catch is CancellationError {}
        require(updates == 0, "Cancelled in-flight parser published stale lyrics")
        require(probe.allCallsOffMain, "Parser gate blocked the main thread")
        print("PASS: cancellation during worker parsing suppresses publication")

        let worker = LyricsResolutionWorker()
        probe.reset(blocking: "LyricsMetadataMatch")
        let matching = Task { @MainActor in
            try await worker.acceptsAMLL(Fixtures.ttml, for: LyricsSongMetadata(song: Fixtures.song))
        }
        try await waitUntil { probe.hasEntered }
        matching.cancel()
        probe.unblock()
        do {
            _ = try await matching.value
            require(false, "Cancelled AMLL matching returned successfully")
        } catch is CancellationError {}
        require(probe.allCallsOffMain, "AMLL metadata matching blocked the main thread")
        print("PASS: cancellation during AMLL metadata matching rejects its result")
    }

    @MainActor static func rapidReplacement(cancelObsolete: Bool) async throws {
        let api = NeteaseAPI()
        api.response = { id, request in
            Fixtures.netease(lrc: "[00:01.00]\(id == 1 ? "A" : "B")\(request)")
        }
        let store = LyricsStore(service: LyricsService(api: api, settings: AppSettings()))
        let a = Song(id: 1, name: "A")
        let b = Song(id: 2, name: "B")
        let probe = PlaybackPerformanceTrace.probe
        probe.reset(blocking: "LyricsResolve")
        let first = Task { @MainActor in await store.load(for: a) }
        try await waitUntil { probe.hasEntered }
        let middle = Task { @MainActor in await store.load(for: b) }
        try await waitUntil { api.requests[2] == 1 }
        let last = Task { @MainActor in await store.load(for: a) }
        try await waitUntil { api.requests[1] == 2 }
        if cancelObsolete { first.cancel(); middle.cancel() }
        probe.unblock()
        await first.value
        await middle.value
        await last.value
        require(store.songID == 1 && store.lyrics.first?.text == "A2" && !store.isLoading,
                "An obsolete A/B request overwrote the last A generation")
        require(probe.allCallsOffMain, "Rapid replacement parsed on the main thread")
        print("PASS: A → B → A with obsolete cancellation=\(cancelObsolete)")
    }

    @MainActor static func main() async throws {
        try await fixtureEquivalence()
        try await serviceBehavior()
        try await cancellationDuringParsing()
        try await rapidReplacement(cancelObsolete: false)
        try await rapidReplacement(cancelObsolete: true)
    }
}
'''


class LyricsBackgroundResolutionTests(unittest.TestCase):
    def test_real_parsers_source_selection_and_cancelled_replacements(self):
        compiler = shutil.which("swiftc")
        if compiler is None:
            self.skipTest("Swift compiler unavailable; run on the Xcode CI runner")
        with tempfile.TemporaryDirectory() as directory:
            harness = Path(directory) / "Regression.swift"
            harness.write_text(HARNESS)
            executable = Path(directory) / "regression"
            compile_result = subprocess.run(
                [compiler, "-parse-as-library", "-swift-version", "6",
                 "-default-isolation", "MainActor",
                 "-enable-upcoming-feature", "NonisolatedNonsendingByDefault",
                 *(str(LYRICS / source) for source in SOURCES),
                 str(harness), "-o", str(executable)],
                capture_output=True, text=True, timeout=180,
            )
            self.assertEqual(compile_result.returncode, 0, compile_result.stderr)
            result = subprocess.run(
                [str(executable)], capture_output=True, text=True, timeout=90,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout.strip())


if __name__ == "__main__":
    unittest.main()
