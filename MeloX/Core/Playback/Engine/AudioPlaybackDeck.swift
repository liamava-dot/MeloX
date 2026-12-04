@preconcurrency import AVFoundation
@preconcurrency import AudioStreaming

@MainActor
final class AudioPlaybackDeck: NSObject, @preconcurrency AudioPlayerDelegate {
    var onStateChanged: (() -> Void)?
    var onSeekCompleted: (() -> Void)?
    var onEnded: (() -> Void)?
    var onFailure: ((Error) -> Void)?

    private(set) var state: AudioPlaybackState = .idle
    private(set) var itemIdentifier: Int?
    private(set) var itemID: UUID?
    private(set) var error: Error?
    private(set) var channelCount: AVAudioChannelCount = 2
    private var player: AudioStreaming.AudioPlayer?
    private var pendingStop: Task<Void, Never>?
    private var pendingPreparation: Task<PreparedAudioPlaybackGraph?, Never>?
    private var loadContinuation: CheckedContinuation<Bool, Never>?
    private var source: PlaybackSource?
    private var finishedPosition: TimeInterval?
    private var currentEntryID: AudioEntryId?
    private var initialSeek: TimeInterval?
    private var isSeeking = false
    private var wantsPlayback = false
    private var playbackRate: Float = 1
    private var outputVolume: Float = 1
    private let equalizer: AudioEqualizerProcessor

    #if os(iOS)
    private let spectrum = SharedPlaybackAudioSpectrum()
    var spectrumSnapshot: PlaybackAudioSpectrumSnapshot { spectrum.snapshot() }
    #endif

    init(equalizerConfiguration: AudioEqualizerConfiguration) {
        equalizer = AudioEqualizerProcessor(configuration: equalizerConfiguration)
    }

    var hasCurrentItem: Bool { itemID != nil }
    var isReady: Bool { state == .playing || state == .paused }
    var currentPlaybackTime: TimeInterval? {
        guard let player, !isSeeking, initialSeek == nil else { return nil }
        return finishedPosition ?? max(player.progress, 0)
    }
    var playbackDuration: TimeInterval? {
        guard let duration = player?.duration, duration > 0 else { return nil }
        return duration
    }
    var rate: Float {
        get { state == .playing ? playbackRate : 0 }
        set {
            if newValue == 0 { pause() }
            else {
                playbackRate = newValue
                player?.rate = newValue
                play()
            }
        }
    }
    var volume: Float {
        get { outputVolume }
        set {
            outputVolume = newValue
            if isReady { player?.volume = newValue }
        }
    }

    func load(_ source: PlaybackSource, identifier: Int? = nil,
              startAt: TimeInterval = 0, autoplay: Bool = false) async -> Bool {
        clear()
        let id = UUID()
        itemID = id
        itemIdentifier = identifier
        self.source = source
        wantsPlayback = autoplay
        initialSeek = max(startAt, 0)
        isSeeking = true
        transition(to: .loading)
        let url = source.url
        let bufferDuration = max(source.preferredForwardBufferDuration, 8)
        let configuration = equalizer.configuration
        let precedingPreparation = pendingPreparation
        let precedingStop = pendingStop
        #if os(iOS)
        let spectrum = spectrum
        #endif
        let preparation = Task.detached(priority: .userInitiated) {
            // Rapid A -> B -> A swipes must not build several abandoned graphs
            // at once, or start a replacement before its old hardware has stopped.
            let precedingGraph = await precedingPreparation?.value
            // A completed build can still be waiting to resume on MainActor.
            // clear() has invalidated that load, so dispose its unclaimed graph
            // before constructing this replacement (discard is one-shot).
            precedingGraph?.discard()
            await precedingStop?.value
            guard !Task.isCancelled else { return nil as PreparedAudioPlaybackGraph? }
            let formatInterval = PlaybackPerformanceTrace.begin("AudioFormatProbe")
            let format = await AudioPlaybackFormat.load(from: url)
            PlaybackPerformanceTrace.end("AudioFormatProbe", formatInterval)
            guard !Task.isCancelled else { return nil }
            let graphInterval = PlaybackPerformanceTrace.begin("AudioGraphPreparation")
            let playerInterval = PlaybackPerformanceTrace.begin("AudioPlayerInit")
            let player = AudioStreaming.AudioPlayer(
                configuration: AudioPlayerConfiguration(
                    bufferSizeInSeconds: bufferDuration,
                    secondsRequiredToStartPlaying: 0.3, gracePeriodAfterSeekInSeconds: 0.1),
                outputFormat: format)
            PlaybackPerformanceTrace.end("AudioPlayerInit", playerInterval)
            player.volume = 0
            let equalizerInterval = PlaybackPerformanceTrace.begin("AudioEqualizerAttach")
            let nodes = AudioEqualizerProcessor.prepareNodes(
                attachedTo: player, configuration: configuration)
            PlaybackPerformanceTrace.end("AudioEqualizerAttach", equalizerInterval)
            #if os(iOS)
            let analyzer = PlaybackAudioSpectrumAnalyzer(sharedSpectrum: spectrum)
            player.frameFiltering.add(entry: "melox.spectrum") { buffer, _ in
                analyzer.process(buffer: buffer)
            }
            #endif
            let graph = PreparedAudioPlaybackGraph(
                player: player, nodes: nodes, channelCount: format?.channelCount ?? 2)
            PlaybackPerformanceTrace.end("AudioGraphPreparation", graphInterval)
            guard !Task.isCancelled else {
                graph.discard()
                return nil
            }
            return graph
        }
        pendingPreparation = preparation
        let preparedGraph = await withTaskCancellationHandler {
            await preparation.value
        } onCancel: {
            preparation.cancel()
        }
        guard let graph = preparedGraph else {
            if itemID == id { pendingPreparation = nil }
            return false
        }
        guard itemID == id, !Task.isCancelled else {
            // Empty the ownership box off-main as well as stopping the player.
            // Copies of the task result must not release the graph on MainActor.
            await Task.detached(priority: .userInitiated) { graph.discard() }.value
            return false
        }
        pendingPreparation = nil
        pendingStop = nil
        do {
            // Finish ownership transfer before suspending on the load continuation.
            // The load task must not retain a second copy of a later-retired graph.
            guard let prepared = graph.take() else { return false }
            player = prepared.player
            channelCount = prepared.channelCount
            equalizer.adopt(prepared.nodes, preparedConfiguration: configuration)
            prepared.player.delegate = self
        }
        return await withCheckedContinuation { continuation in
            loadContinuation = continuation
            // Keep installation and the first play command ordered on MainActor.
            // A detached play could otherwise run after a rapid clear()/stop().
            let interval = PlaybackPerformanceTrace.begin("AudioPlayerEnqueue")
            player?.play(url: source.url)
            PlaybackPerformanceTrace.end("AudioPlayerEnqueue", interval)
        }
    }

    func play() {
        wantsPlayback = true
        if player?.state == .stopped { seek(to: 0) }
        player?.resume()
        if isReady { transition(to: .playing) }
    }

    func resumeInPlace() {
        wantsPlayback = true
        player?.resume()
        if isReady { transition(to: .playing) }
    }

    func play(atRate rate: Float) { self.rate = rate }

    func pause() {
        wantsPlayback = false
        // A muted seek keeps decoding until it can settle at the requested sample.
        if !isSeeking {
            player?.pause()
            if hasCurrentItem { transition(to: .paused) }
        }
    }

    func seek(to seconds: TimeInterval) {
        guard let player else { initialSeek = max(seconds, 0); return }
        isSeeking = true
        finishedPosition = nil
        player.volume = 0
        transition(to: .loading)
        if player.state == .stopped, let source {
            initialSeek = max(seconds, 0)
            currentEntryID = nil
            player.play(url: source.url)
            return
        }
        player.seek(to: max(seconds, 0))
        player.resume()
    }

    func setEqualizerConfiguration(_ configuration: AudioEqualizerConfiguration) {
        equalizer.update(configuration: configuration)
    }
    func setAutoMixEqualizer(lowGain: Float, midGain: Float, highGain: Float) {
        equalizer.setAutoMixGains(low: lowGain, mid: midGain, high: highGain)
    }
    func resetAutoMixEqualizer() { setAutoMixEqualizer(lowGain: 0, midGain: 0, highGain: 0) }
    func setSpatializationEnabled(_ isEnabled: Bool) {
        player?.renderingAlgorithm = isEnabled ? .auto : .equalPowerPanning
    }

    func clear() {
        pendingPreparation?.cancel()
        itemID = nil
        itemIdentifier = nil
        source = nil
        finishedPosition = nil
        currentEntryID = nil
        if let retiringPlayer = player {
            retiringPlayer.volume = 0
            retiringPlayer.delegate = nil
            player = nil
            equalizer.releaseNodes()
            // stop() synchronously stops the hardware and resets its buffers.
            pendingStop = Task.detached(priority: .userInitiated) {
                retiringPlayer.stop()
            }
        }
        initialSeek = nil
        isSeeking = false
        wantsPlayback = false
        playbackRate = 1
        error = nil
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
        transition(to: .idle)
    }

    private func transition(to newState: AudioPlaybackState) {
        guard state != newState else { return }
        state = newState
        onStateChanged?()
    }

    func audioPlayerDidStartPlaying(player: AudioStreaming.AudioPlayer, with entryId: AudioEntryId) {
        guard player === self.player else { return }
        currentEntryID = entryId
        guard let target = initialSeek else { return }
        initialSeek = nil
        player.seek(to: target)
    }

    func audioPlayerStateChanged(player: AudioStreaming.AudioPlayer,
                                 with newState: AudioPlayerState, previous: AudioPlayerState) {
        guard player === self.player else { return }
        switch newState {
        case .playing:
            guard initialSeek == nil, !player.isSeeking, player.state == .playing else { return }
            let completedSeek = isSeeking
            isSeeking = false
            if !wantsPlayback { player.pause() }
            player.volume = outputVolume
            transition(to: wantsPlayback ? .playing : .paused)
            loadContinuation?.resume(returning: true)
            loadContinuation = nil
            if completedSeek { onSeekCompleted?() }
        case .bufferring, .running:
            transition(to: .loading)
        case .paused:
            if !isSeeking { transition(to: .paused) }
        case .ready, .stopped, .error, .disposed:
            break
        }
    }

    func audioPlayerDidFinishPlaying(player: AudioStreaming.AudioPlayer, entryId: AudioEntryId,
                                     stopReason: AudioPlayerStopReason, progress: Double, duration: Double) {
        guard player === self.player, currentEntryID == entryId, stopReason == .eof else { return }
        finishedPosition = progress
        isSeeking = false
        wantsPlayback = false
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
        transition(to: .paused)
        onEnded?()
    }
    func audioPlayerUnexpectedError(player: AudioStreaming.AudioPlayer, error: AudioPlayerError) {
        guard player === self.player else { return }
        self.error = error
        isSeeking = false
        wantsPlayback = false
        transition(to: .paused)
        loadContinuation?.resume(returning: false)
        loadContinuation = nil
        onFailure?(error)
    }
    func audioPlayerDidFinishBuffering(player: AudioStreaming.AudioPlayer, with entryId: AudioEntryId) {}
    func audioPlayerDidCancel(player: AudioStreaming.AudioPlayer, queuedItems: [AudioEntryId]) {}
    func audioPlayerDidReadMetadata(player: AudioStreaming.AudioPlayer, metadata: [String: String]) {}
}

// AudioStreaming and AVAudioNode are not Sendable. This locked, one-shot box
// transfers an unpublished graph from its builder to exactly one load call.
// After take()/discard(), completed task results retain no audio resources.
private nonisolated final class PreparedAudioPlaybackGraph: @unchecked Sendable {
    nonisolated struct Components {
        let player: AudioStreaming.AudioPlayer
        let nodes: AudioEqualizerProcessor.PreparedNodes
        let channelCount: AVAudioChannelCount
    }

    private let lock = NSLock()
    private var components: Components?

    init(player: AudioStreaming.AudioPlayer,
         nodes: AudioEqualizerProcessor.PreparedNodes,
         channelCount: AVAudioChannelCount) {
        components = Components(player: player, nodes: nodes, channelCount: channelCount)
    }

    func take() -> Components? {
        lock.lock()
        defer { lock.unlock() }
        let result = components
        components = nil
        return result
    }

    func discard() {
        lock.lock()
        defer { lock.unlock() }
        guard let components else { return }
        self.components = nil
        // Both obsolete-load cleanup and the following builder may discard the
        // same box. Serialize the entire stop, not just taking its references.
        // Only background paths discard; a valid main-actor adoption never races it.
        components.player.stop()
    }
}
