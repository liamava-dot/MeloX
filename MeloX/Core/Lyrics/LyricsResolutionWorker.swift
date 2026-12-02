import Foundation

/// Pure parsing runs on this actor, independently of the UI actor. The explicit
/// nonisolated parser/model types keep the target's default MainActor isolation
/// from silently moving XML, regex, or lyric alignment work back onto the UI.
actor LyricsResolutionWorker {
    func resolve(
        _ sources: LyricSourceCollection,
        preference: LyricSourcePreference
    ) throws -> ResolvedLyrics? {
        try Task.checkCancellation()
        let resolved = LyricSourceMerger.resolve(sources, preference: preference)
        try Task.checkCancellation()
        return resolved
    }

    func acceptsAMLL(_ ttml: String, for song: LyricsSongMetadata) throws -> Bool {
        try Task.checkCancellation()
        let matching = PlaybackPerformanceTrace.begin("LyricsMetadataMatch", songID: song.id)
        defer { PlaybackPerformanceTrace.end("LyricsMetadataMatch", matching) }
        // Preserve the existing fallback for documents without parseable metadata.
        let accepted = AMLLLyricMetadata(ttml: ttml)?.matches(song: song) ?? true
        try Task.checkCancellation()
        return accepted
    }
}
