import OSLog

/// Opt-in Instruments spans. No timers, file writes, or per-frame work are added.
/// A "PlaybackReady" event is the engine state callback, not measured speaker output.
nonisolated enum PlaybackPerformanceTrace {
    private static let signposter = OSSignposter(
        subsystem: "MeloX.Playback",
        category: "TrackSwitch"
    )

    static func begin(
        _ name: StaticString, songID: Int = 0
    ) -> OSSignpostIntervalState? {
        guard signposter.isEnabled else { return nil }
        return signposter.beginInterval(
            name, id: signposter.makeSignpostID(), "song=\(songID)"
        )
    }

    static func end(_ name: StaticString, _ interval: OSSignpostIntervalState?) {
        guard let interval else { return }
        signposter.endInterval(name, interval)
    }

    static func event(_ name: StaticString, songID: Int = 0) {
        guard signposter.isEnabled else { return }
        signposter.emitEvent(name, "song=\(songID)")
    }
}
