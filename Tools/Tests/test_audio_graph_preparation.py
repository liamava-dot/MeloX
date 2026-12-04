"""Exercise the real iOS deck/EQ code with gated, deterministic audio stubs.

The stubs replace AVFoundation/AudioStreaming only. The production preparation,
ownership transfer, cancellation, delegate guards and teardown code is compiled
with the app's default MainActor/approachable-concurrency settings.
"""

from pathlib import Path
import shutil
import subprocess
import tempfile
import unittest


ROOT = Path(__file__).resolve().parents[2]


STUBS = r'''
import Foundation

nonisolated final class Harness: @unchecked Sendable {
    static let shared = Harness()
    private let lock = NSLock()
    private var events: [String] = []
    private var gates: [String: DispatchSemaphore] = [:]
    private var players: [String: WeakPlayer] = [:]
    private var activeBuilds = 0
    private var maximumBuilds = 0

    func reset() {
        lock.lock(); defer { lock.unlock() }
        events = []; gates = [:]; players = [:]
        activeBuilds = 0; maximumBuilds = 0
    }
    func hold(_ event: String) {
        lock.lock(); defer { lock.unlock() }
        gates[event] = DispatchSemaphore(value: 0)
    }
    func release(_ event: String) {
        lock.lock(); let gate = gates[event]; lock.unlock()
        gate?.signal()
    }
    func record(_ event: String) {
        lock.lock(); events.append(event); lock.unlock()
    }
    func arrive(_ event: String) {
        lock.lock(); events.append(event); let gate = gates[event]; lock.unlock()
        gate?.wait()
    }
    func contains(_ event: String) -> Bool {
        lock.lock(); defer { lock.unlock() }; return events.contains(event)
    }
    func history() -> [String] {
        lock.lock(); defer { lock.unlock() }; return events
    }
    func beginBuild(_ name: String) {
        precondition(!Thread.isMainThread, "audio graph construction ran on main")
        lock.lock(); activeBuilds += 1; maximumBuilds = max(maximumBuilds, activeBuilds); lock.unlock()
        arrive("build:\(name)")
    }
    func endBuild(_ player: AudioStreaming.AudioPlayer) {
        lock.lock(); activeBuilds -= 1; players[player.name] = WeakPlayer(player); lock.unlock()
    }
    func player(_ name: String) -> AudioStreaming.AudioPlayer? {
        lock.lock(); defer { lock.unlock() }; return players[name]?.value
    }
    func maxBuilds() -> Int {
        lock.lock(); defer { lock.unlock() }; return maximumBuilds
    }
}
private nonisolated final class WeakPlayer {
    weak var value: AudioStreaming.AudioPlayer?
    init(_ value: AudioStreaming.AudioPlayer) { self.value = value }
}

nonisolated enum PlaybackPerformanceTrace {
    static func begin(_ name: StaticString, songID: Int = 0) -> Int? { nil }
    static func end(_ name: StaticString, _ interval: Int?) {}
}
nonisolated struct PlaybackSource: Sendable {
    let url: URL
    var preferredForwardBufferDuration: Double { 8 }
}
nonisolated enum AudioPlaybackState { case idle, loading, paused, playing }
nonisolated enum AudioPlayerState { case ready, running, playing, paused, stopped, bufferring, error, disposed }
nonisolated enum AudioPlayerStopReason { case eof, userAction }
nonisolated enum AudioPlayerError: Error { case failed }
nonisolated struct AudioEntryId: Equatable { let id: String }
typealias AVAudioChannelCount = UInt32
nonisolated struct AVAudioFormat: Sendable {
    let name: String
    var channelCount: AVAudioChannelCount { 2 }
}
nonisolated enum AudioPlaybackFormat {
    @concurrent static func load(from url: URL) async -> AVAudioFormat? {
        AVAudioFormat(name: url.lastPathComponent)
    }
}
nonisolated struct AudioPlayerConfiguration {
    let bufferSizeInSeconds: Double
    let secondsRequiredToStartPlaying: Double
    let gracePeriodAfterSeekInSeconds: Double
}
nonisolated enum AudioEqualizerBand: CaseIterable {
    case low, high
    static let count = 2
    var centerFrequency: Double { self == .low ? 120 : 7000 }
}
nonisolated struct AudioEqualizerConfiguration: Equatable, Sendable {
    let isEnabled: Bool
    let preamp: Double
    let bandGains: [Double]
    static let disabled = Self(isEnabled: false, preamp: 0, bandGains: [0, 0])
}
nonisolated class AVAudioNode {}
nonisolated final class AVAudioUnitEQ: AVAudioNode {
    nonisolated final class Band {
        nonisolated enum FilterType { case parametric }
        var filterType = FilterType.parametric
        var frequency: Float = 0
        var bandwidth: Float = 0
        var bypass = false
        var gain: Float = 0
    }
    let bands: [Band]
    var bypass = false
    var globalGain: Float = 0
    init(numberOfBands: Int) {
        precondition(!Thread.isMainThread, "EQ construction ran on main")
        bands = (0..<numberOfBands).map { _ in Band() }
    }
}
nonisolated struct PlaybackAudioSpectrumSnapshot {}
nonisolated final class SharedPlaybackAudioSpectrum: Sendable {
    func snapshot() -> PlaybackAudioSpectrumSnapshot { .init() }
}
nonisolated final class PlaybackAudioSpectrumAnalyzer {
    init(sharedSpectrum: SharedPlaybackAudioSpectrum) {
        precondition(!Thread.isMainThread, "spectrum preparation ran on main")
    }
    func process(buffer: Int) {}
}
nonisolated protocol AudioPlayerDelegate: AnyObject {
    func audioPlayerDidStartPlaying(player: AudioStreaming.AudioPlayer, with entryId: AudioEntryId)
    func audioPlayerStateChanged(player: AudioStreaming.AudioPlayer, with newState: AudioPlayerState, previous: AudioPlayerState)
}
nonisolated enum AudioStreaming {
    nonisolated final class AudioPlayer: @unchecked Sendable {
        nonisolated enum RenderingAlgorithm { case auto, equalPowerPanning }
        nonisolated final class FrameFiltering {
            func add(entry: String, filter: @escaping (Int, Int) -> Void) {
                precondition(!Thread.isMainThread, "spectrum tap installation ran on main")
            }
        }
        let name: String
        weak var delegate: (any AudioPlayerDelegate)?
        var state = AudioPlayerState.ready
        var isSeeking = false
        var progress = 0.0
        var duration = 200.0
        var rate: Float = 1
        var volume: Float = 1
        var renderingAlgorithm = RenderingAlgorithm.auto
        var nodes: [AVAudioNode] = []
        let frameFiltering = FrameFiltering()
        init(configuration: AudioPlayerConfiguration, outputFormat: AVAudioFormat?) {
            name = outputFormat!.name
            Harness.shared.beginBuild(name)
            Harness.shared.endBuild(self)
        }
        deinit {
            precondition(!Thread.isMainThread, "audio graph deinit ran on main: \(name)")
            Harness.shared.record("deinit:\(name)")
        }
        func attach(nodes: [AVAudioNode]) {
            precondition(!Thread.isMainThread, "EQ graph attachment ran on main")
            self.nodes = nodes
        }
        @MainActor func play(url: URL) {
            precondition(delegate != nil, "first play before delegate installation")
            state = .playing
            Harness.shared.record("play:\(name)")
            Task { @MainActor [weak self] in
                guard let self else { return }
                delegate?.audioPlayerDidStartPlaying(player: self, with: .init(id: name))
                delegate?.audioPlayerStateChanged(player: self, with: .playing, previous: .ready)
            }
        }
        func stop() {
            precondition(!Thread.isMainThread, "hardware stop ran on main")
            Harness.shared.arrive("stop:\(name)")
            state = .stopped
            Harness.shared.record("stopped:\(name)")
        }
        func resume() {}
        func pause() { state = .paused }
        func seek(to position: Double) { progress = position; isSeeking = false }
    }
}

extension AudioPlaybackDeck {
    // A test-only gate keeps MainActor occupied while the detached build returns.
    // This deterministically covers "result complete, load not resumed yet".
    func completePreparationThenClear(releasing release: () -> Void) {
        let completed = DispatchSemaphore(value: 0)
        let preparation = pendingPreparation!
        Task.detached {
            _ = await preparation.value
            completed.signal()
        }
        release()
        precondition(completed.wait(timeout: .now() + 5) == .success)
        clear()
    }
}

@main struct Checks {
    @MainActor static func until(_ condition: () -> Bool) async {
        let deadline = Date().addingTimeInterval(5)
        while !condition() {
            precondition(Date() < deadline, "timed out: \(Harness.shared.history())")
            try? await Task.sleep(for: .milliseconds(2))
        }
    }
    @MainActor static func begin(_ deck: AudioPlaybackDeck, _ name: String, _ id: Int) -> Task<Bool, Never> {
        Task { @MainActor in
            await deck.load(PlaybackSource(url: URL(fileURLWithPath: "/\(name)")), identifier: id, autoplay: true)
        }
    }
    @MainActor static func main() async {
        let h = Harness.shared
        h.reset()
        h.hold("build:settings")
        let settings = AudioPlaybackDeck(equalizerConfiguration: .disabled)
        let settingsTask = begin(settings, "settings", 1)
        await until { h.contains("build:settings") }
        settings.setEqualizerConfiguration(.init(isEnabled: true, preamp: 4, bandGains: [2, -3]))
        h.release("build:settings")
        let settingsReady = await settingsTask.value
        precondition(settingsReady)
        do {
            let eq = h.player("settings")!.nodes.first as! AVAudioUnitEQ
            precondition(!eq.bypass && eq.globalGain == 4 && eq.bands.map(\.gain) == [2, -3])
        }
        settings.clear()
        await until { h.contains("deinit:settings") }
        print("PASS: construction/EQ/tap stay off main; settings changed during preparation are adopted")

        h.reset(); h.hold("build:first-A")
        let rapid = AudioPlaybackDeck(equalizerConfiguration: .disabled)
        let first = begin(rapid, "first-A", 1)
        await until { h.contains("build:first-A") }
        let middle = begin(rapid, "B", 2)
        await until { rapid.itemIdentifier == 2 }
        let last = begin(rapid, "last-A", 1)
        await until { rapid.itemIdentifier == 1 }
        h.release("build:first-A")
        let firstResult = await first.value
        let middleResult = await middle.value
        let lastResult = await last.value
        let rapidResults = [firstResult, middleResult, lastResult]
        precondition(rapidResults == [false, false, true])
        precondition(h.history().filter { $0.hasPrefix("play:") } == ["play:last-A"])
        precondition(!h.contains("build:B") && h.maxBuilds() == 1)
        await until { h.contains("deinit:first-A") }
        rapid.clear()
        await until { h.contains("deinit:last-A") }
        print("PASS: A -> B -> A skips queued obsolete work and never installs or plays stale audio")

        h.reset(); h.hold("build:cleared")
        let cleared = AudioPlaybackDeck(equalizerConfiguration: .disabled)
        let clearedTask = begin(cleared, "cleared", 1)
        await until { h.contains("build:cleared") }
        cleared.clear(); h.release("build:cleared")
        let clearedReady = await clearedTask.value
        precondition(!clearedReady)
        precondition(!cleared.hasCurrentItem && cleared.state == .idle && !h.contains("play:cleared"))
        await until { h.contains("deinit:cleared") }
        print("PASS: clearing an in-flight build discards all unpublished audio resources off main")

        h.reset(); h.hold("build:cancelled")
        let cancelled = AudioPlaybackDeck(equalizerConfiguration: .disabled)
        let cancelledTask = begin(cancelled, "cancelled", 1)
        await until { h.contains("build:cancelled") }
        cancelledTask.cancel(); h.release("build:cancelled")
        let cancelledReady = await cancelledTask.value
        precondition(!cancelledReady)
        precondition(!h.contains("play:cancelled"))
        await until { h.contains("deinit:cancelled") }
        cancelled.clear()
        print("PASS: a cancelled load disposes a completed preparation result without main-thread deinit")

        h.reset(); h.hold("build:unclaimed"); h.hold("stop:unclaimed")
        let unclaimed = AudioPlaybackDeck(equalizerConfiguration: .disabled)
        let unclaimedTask = begin(unclaimed, "unclaimed", 1)
        await until { h.contains("build:unclaimed") }
        unclaimed.completePreparationThenClear { h.release("build:unclaimed") }
        let claimedTask = begin(unclaimed, "claimed", 2)
        await until { h.contains("stop:unclaimed") }
        precondition(!h.contains("build:claimed"))
        h.release("stop:unclaimed")
        let unclaimedReady = await unclaimedTask.value
        let claimedReady = await claimedTask.value
        precondition(!unclaimedReady && claimedReady && !h.contains("play:unclaimed"))
        let preparationEvents = h.history()
        precondition(preparationEvents.firstIndex(of: "stopped:unclaimed")!
            < preparationEvents.firstIndex(of: "build:claimed")!)
        unclaimed.clear()
        await until { h.contains("deinit:unclaimed") && h.contains("deinit:claimed") }
        print("PASS: a completed but unadopted graph stops before the following graph is built")

        h.reset()
        let replacement = AudioPlaybackDeck(equalizerConfiguration: .disabled)
        let original = begin(replacement, "outgoing", 1)
        let originalReady = await original.value
        precondition(originalReady)
        h.hold("stop:outgoing")
        let incoming = begin(replacement, "incoming", 2)
        await until { h.contains("stop:outgoing") }
        precondition(!h.contains("build:incoming"))
        h.release("stop:outgoing")
        let incomingReady = await incoming.value
        precondition(incomingReady)
        let events = h.history()
        precondition(events.firstIndex(of: "stopped:outgoing")! < events.firstIndex(of: "build:incoming")!)
        replacement.clear()
        await until { h.contains("deinit:outgoing") && h.contains("deinit:incoming") }
        print("PASS: incoming preparation waits asynchronously for the outgoing hardware stop")
    }
}
'''


class AudioGraphPreparationTests(unittest.TestCase):
    @unittest.skipUnless(shutil.which("swiftc"), "Swift compiler is unavailable")
    def test_real_deck_preparation_and_cancellation(self):
        base = ROOT / "MeloX/Core/Playback"
        source = STUBS
        for relative in ("Equalizer/AudioEqualizerProcessor.swift", "Engine/AudioPlaybackDeck.swift"):
            text = (base / relative).read_text()
            text = "\n".join(line for line in text.splitlines() if "import " not in line)
            # Include the iOS spectrum path in a macOS command-line test binary.
            source += "\n" + text.replace("#if os(iOS)", "#if AUDIO_GRAPH_TEST")
        with tempfile.TemporaryDirectory(prefix="melox-audio-graph-") as directory:
            swift = Path(directory) / "Checks.swift"
            executable = Path(directory) / "checks"
            swift.write_text(source)
            result = subprocess.run(
                ["swiftc", "-parse-as-library", "-swift-version", "5",
                 "-default-isolation", "MainActor",
                 "-enable-upcoming-feature", "NonisolatedNonsendingByDefault",
                 "-D", "AUDIO_GRAPH_TEST", str(swift), "-o", str(executable)],
                capture_output=True, text=True,
            )
            self.assertEqual(result.returncode, 0, result.stderr)
            result = subprocess.run([str(executable)], capture_output=True, text=True, timeout=30)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            print(result.stdout.strip())


if __name__ == "__main__":
    unittest.main()
