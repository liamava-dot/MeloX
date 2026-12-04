# iPhone MiniPlayer swipe performance investigation

## Scope and verified baseline

Preserve the original `personal/ios` interaction: cards follow the finger, continue from the release position to the endpoint, and reconnect naturally when a new drag interrupts or reverses a settling animation. Keep the animation implementation, duration formula, velocity handling, and interpolation curve. Do not delay the track change until the animation ends.

| Reference | Verified value |
| --- | --- |
| Original implementation | [`0eb8df3c16b8b3784b72327f01e4ad327252d391`](https://github.com/liamava-dot/MeloX/commit/0eb8df3c16b8b3784b72327f01e4ad327252d391) |
| PR #2 head when investigation began | [`d44d6a1df5b322156a60e971d18c281b27a1308b`](https://github.com/liamava-dot/MeloX/commit/d44d6a1df5b322156a60e971d18c281b27a1308b) |
| User-tested build | [Workflow run 46818861518](https://github.com/liamava-dot/MeloX/actions/runs/46818861518), successful |
| Actual source checked out by that build | `d44d6a1df5b322156a60e971d18c281b27a1308b`, confirmed in the checkout job's `git log -1 --format=%H` output |
| Original animation comparison | `MiniPlayerView.swift` is byte-identical between `0eb8df3` and `d44d6a1` |

The baseline already moves playback snapshot encoding/storage and outgoing player teardown off the main actor, and removes the redundant pause immediately before teardown. The user's device testing reports partial improvement, with remaining hitches. This investigation does not establish that the remaining cause is network latency, and no on-device performance trace was available when the source audit began. [PR #2](https://github.com/liamava-dot/MeloX/pull/2) remains the review boundary; merging is outside this task.

## Release-to-settle timeline

The following describes the audited baseline. Main-actor placement and synchronous calls can be established from source; their actual cost and overlap with dropped frames require a device trace.

| Phase | Work | Executor / relevance |
| --- | --- | --- |
| Release | `onEnded` calculates the target and calls `settle`, freezing the cards and the current offset. | Main actor. This is the original interaction logic. |
| Animation starts | `TimelineView` evaluates `CardMotion.offset(at:)` using elapsed time. | UI updates must be delivered in time. Blocking the main thread can skip visible intermediate positions while the clock continues. |
| Track switch begins | `next` / `previous` records outgoing playback, advances the queue, cancels preparation, unloads the engine, assigns `currentSong`, publishes Now Playing state, and schedules persistence. | `PlayerStore` is `@MainActor`. An `async` function or `Task {}` does not make this synchronous prefix background work. |
| Source resolution | Local-source checks or asynchronous playback-URL requests/retries. | Network suspension primarily affects readiness latency. Synchronous work before/after suspension can still affect frames. |
| Incoming engine setup | Activate the audio session; inspect the audio format; construct `AudioPlayer`; construct/attach EQ nodes; install the spectrum filter; request playback. | Audio session activation and incoming graph construction remain synchronous on the main actor in the baseline. Local `AVAudioFile` inspection also occurs there under the target's default actor isolation. |
| Parallel callbacks | Load/parse lyrics; prepare/publish system artwork; publish loading/playing state; record play count when playback begins. | Several callbacks resume on the main actor and may overlap the settling animation. Their arrival times depend on cache/network state. |
| Ready / playing | The deck receives playback state and completes its loading continuation. | A readiness or playing callback is not a measurement of the first audible sample at the speaker. |

Source: [MiniPlayerView](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Features/Player/MiniPlayer/MiniPlayerView.swift), [PlayerStore](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Playback/Session/PlayerStore.swift), [AudioPlaybackDeck](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Playback/Engine/AudioPlaybackDeck.swift), [AudioPlaybackFormat](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Playback/Engine/AudioPlaybackFormat.swift).

## Ranked investigation targets

Ranking reflects code location and relevance to the animation window, not measured milliseconds or proven causation.

1. **Incoming audio graph construction.** After format loading, `AudioPlaybackDeck.load` creates `AudioStreaming.AudioPlayer`, then `AudioEqualizerProcessor.attach` creates two `AVAudioUnitEQ` instances and attaches them. These are main-actor synchronous calls in the tested baseline. This is the candidate patch's focused target. [Deck](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Playback/Engine/AudioPlaybackDeck.swift), [EQ](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Playback/Equalizer/AudioEqualizerProcessor.swift).

2. **Audio session activation and system metadata publication.** `AudioPlaybackSessionConfigurator.activate` calls `AVAudioSession.setActive(true)`. `NowPlayingSession.setSong` and `updatePlayback` publish system media metadata/state. These operations can involve framework/system work; a trace must show whether they consume or block significant main-thread time. They remain separate targets rather than being bundled into the graph-construction change. [Session configurator](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Playback/Engine/AudioPlaybackSessionConfigurator.swift), [NowPlayingSession](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Playback/Session/NowPlayingSession.swift).

3. **Lyrics parsing when replies arrive.** `ContentView` starts lyrics loading for each `currentSong.id`. `LyricsService` is `@MainActor` and synchronously calls `LyricSourceMerger.resolve`, including regex/string processing and TTML parsing. Automatic selection resolves the initial NetEase result, then resolves the combined collection again. AMLL metadata validation also parses TTML before the lyric parser parses it again. This is confirmed main-thread CPU work, with unmeasured cost. It can make a hitch appear related to networking because the expensive work starts when a reply arrives. [ContentView](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/App/ContentView.swift), [LyricsService](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Lyrics/LyricsService.swift), [LyricSourceMerger](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Lyrics/LyricSourceMerger.swift).

4. **System artwork processing.** The `@MainActor` Now Playing task resumes after downloading artwork, constructs `UIImage(data:)` and `MPMediaItemArtwork`, then publishes metadata. This uses the full downloaded artwork, separately from the MiniPlayer's thumbnail. Image construction is main-thread work; do not assume `UIImage(data:)` always performs the entire bitmap decode eagerly. [NowPlayingSession](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Playback/Session/NowPlayingSession.swift).

5. **Synchronous play-count transaction.** `recordCurrentPlaybackStartIfNeeded` calls `DownloadStore.recordPlayback`, which calls `DownloadDatabase.recordPlayback`: a synchronous GRDB `write`, SQL upsert, and count query. The main caller waits for completion. This runs when downloads/content availability permits, even before the automatic-cache preference guard; disabling automatic caching alone does not bypass the transaction. [DownloadStore](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Downloads/DownloadStore.swift), [DownloadDatabase](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Core/Downloads/DownloadDatabase.swift).

6. **Unnecessary view updates or rendering work.** `currentSong`, `isLoading`, and `isPlaying` are dependencies of the MiniPlayer parent. ContentView also reads the song for lyrics loading and accessory presence. These dependencies permit updates; they do not establish excessive rendering cost. Use SwiftUI's update graph before changing the hierarchy.

## What the UI already does correctly

`trackButton` builds the card strip outside the `TimelineView` tick closure. A tick applies an offset to that strip. During settlement, `motion.cards` freezes content and stable queue-index identities; changing `currentSong` does not directly replace the visible cards. No song-ID modifier resets the MiniPlayer or tab view.

Progress is an indirect dependency while live neighbor previews are built, through the "previous restarts current song after five seconds" setting. During settlement, the frozen-card path short-circuits that preview calculation. It is not justified to claim that every progress update rebuilds the full release animation.

`ArtworkImage` uses Nuke thumbnails with rounded request sizes, and translation does not change the artwork's fixed dimensions. Its completion can update/crossfade artwork, but there is no evidence yet that this is the principal hitch source. [ArtworkImage](https://github.com/liamava-dot/MeloX/blob/d44d6a1/MeloX/Shared/Media/ArtworkImage.swift).

If profiling later identifies excessive view work, consider moving transport state into a small child view while preserving identical controls/layout. Do not replace the animation or freeze all UI changes as a speculative workaround.

## Integrated candidate and instrumentation

The user requested one integrated candidate rather than separate installation rounds for individual hotspots. The candidate addresses these confirmed code paths together:

| Area | Change and correctness boundary |
| --- | --- |
| Incoming audio | Inspect the format and prepare the player/engine, EQ and spectrum tap off MainActor. Keep live deck state and delegate installation on MainActor. Chain each deck's preparation and prior stop; dispose unclaimed graphs in the background. Unique load IDs, cancellation and one-shot ownership prevent an obsolete graph from being installed. Reapply EQ settings if they changed during preparation. |
| Lyrics | Parse, merge and validate lyric metadata on a separate actor. Explicitly nonisolated pure parser/model types avoid accidentally returning to MainActor. Keep source ranking and cache/publication semantics; check cancellation after worker awaits and retain the store's load-generation check. |
| Play-count database | Use GRDB's asynchronous write API. Capture each real playback start's song independently of later swipes. Check a reset revision inside the writer transaction, and recheck download preferences/account before initiating automatic caching. Cancelling a download must not cancel a valid play count or later restart the removed download. |
| System artwork | Construct and prepare the full-resolution image on a serial decoder actor. Check cancellation before and after decoding as well as the represented song ID, including A → B → A. Publish MediaPlayer metadata on MainActor. |
| System playback state | Skip identical playback position/duration/state publications and avoid resetting unchanged play/pause command state. Reset deduplication for each new song and on clear. Keep artwork and lyrics changes independently publishable. |
| Request encryption | Snapshot request JSON/header/cookies on MainActor, then run the unchanged EAPI/WEAPI MD5, AES, RSA and hex operations in explicitly concurrent pure functions. Preserve random-key generation and encrypted bytes; check cancellation before sending. Generic response decoding remains on MainActor. |

The animation, playback-start request timing, source selection, buffering thresholds, and original release/reversal calculations stay unchanged. The candidate must not wait for the animation to finish before beginning audio work.

**Remaining measured boundaries:** audio-session activation, the first ordered `player.play` enqueue, final system metadata publication and generic API response decoding still execute on MainActor. Moving only one audio-session caller would race the existing play/resume/mix/route paths; those calls need a common sequencing design before changing their executor. No claim is made that all main-thread work has been removed, or that source inspection proves the device hitch is fixed. Rendering/GPU cost also requires device measurement.

`PlaybackPerformanceTrace.swift` emits `os_signpost` markers with subsystem `MeloX.Playback`, category `TrackSwitch`:

| Marker | Interpretation |
| --- | --- |
| `NextRequested`, `PreviousRequested` | Event at the PlayerStore entry point. This is **not** the physical finger-release timestamp; use Instruments' user events to inspect any delay before this task runs. |
| `TrackLoad` | Wall-time interval spanning source resolution and engine loading; includes suspension/waiting. |
| `TrackChangeMainWork` | Synchronous main-actor work before the first source-resolution await. |
| `SourceResolution` | Wall-time interval that can include network waits/retries. A long interval does not by itself indicate main-thread blocking. |
| `PlaybackReady` | Engine `.playing` callback, not first audible output. |
| `AudioSessionActivation` | Synchronous session activation scope. |
| `AudioFormatProbe` | Background format inspection; remote asset inspection can include waiting. |
| `AudioGraphPreparation`, `AudioPlayerInit`, `AudioEqualizerAttach` | Background graph preparation and its nested construction scopes. |
| `AudioPlayerEnqueue` | The initial ordered play command on MainActor, after adopting the current graph. |
| `LyricsResolve`, `LyricsMetadataMatch` | Parsing and metadata matching on the lyrics worker actor. |
| `APIResponseDecode` | Generic API response decoding still on MainActor; its cost remains to be measured. |
| `EAPIRequestEncoding`, `WEAPIRequestEncoding` | Pure request-encryption work on the concurrent executor. |
| `PlaybackCountWrite` | Asynchronous play-count write wall time, including writer-queue/transaction waiting. It is no longer a main-thread blocking interval. |
| `NowPlayingArtworkDecode` | Image construction and display preparation on the decoder actor. |
| `NowPlayingSetSong`, `NowPlayingUpdate`, `NowPlayingArtwork` | Final system media-state/artwork publication on MainActor. Identical playback updates are skipped. |

Markers report the scope they wrap: do not sum overlapping intervals as if they were separate blocking time, or label an asynchronous interval's duration as main-thread CPU time. There is no per-frame monitor or UI overlay in this candidate.

## Device comparison

Compare original `0eb8df3`, tested baseline `d44d6a1`, and the candidate. Use the same device, display refresh mode, audio route, songs/queue order, EQ and AutoMix settings, and similar thermal state. Keep source/cache conditions explicit; repeat representative gestures rather than judging a single swipe.

| Scenario | What to compare across all three builds |
| --- | --- |
| Downloaded/local songs, warmed artwork and lyrics | Frame continuity with minimal network dependency; local format inspection and engine setup. |
| Network songs, warmed artwork/lyrics | Release frames versus source-resolution/readiness delay. Record whether audio data was already cached. |
| Network songs, first-time artwork/lyrics | Whether hitches coincide with image/lyric processing callbacks. Do not label all cache misses as network blocking. |
| Partial drag then cancel, in both directions | Finger tracking and smooth return from the current position, using the original duration/curve. |
| Commit a swipe, then reverse before settlement | No snap, frozen/incorrect artwork, or reset to a center position. |
| Rapid A → B → A, including while B is loading | Continuous interaction; final song/metadata match the last intent; no stale playback or overlapping audio. |

Record separately: visual hitches/frame intervals; release-to-source-resolved elapsed time; release-to-engine-ready elapsed time; and perceived/externally measured first audible output. A slow first sound with continuous motion is an audio-latency observation, not an animation failure. A ready callback must not be labeled "first sound."

Use a development-signed device build with Instruments' SwiftUI, Time Profiler, Animation Hitches, and Points of Interest / `os_signpost` tracks where available. Inspect the release window and align long main-thread intervals with missed frames. The SwiftUI cause-and-effect graph can establish which state change triggered an expensive update. Signposts alone do not measure GPU/render-server work or actual audible output. Device video is useful for interaction comparison, but does not identify the main-thread stack responsible.

Apple references: [Understanding and improving SwiftUI performance](https://developer.apple.com/documentation/xcode/understanding-and-improving-swiftui-performance), [Improving app responsiveness](https://developer.apple.com/documentation/xcode/improving-app-responsiveness), [Understanding user interface responsiveness](https://developer.apple.com/documentation/xcode/understanding-user-interface-responsiveness).

## Validation status

- Baseline PR/build SHA agreement and actual checkout SHA verified.
- Baseline MiniPlayer file matches the original byte for byte.
- Main-actor call locations above verified by source inspection.
- Candidate animation still matches `0eb8df3` byte for byte. The dedicated CI step also checks SHA-256 `3ec4b9d0ed95f272a04d1d72f0ad9ca6b8b2c7dc8e3d2dbd1e8cb45e64724ac2` before building.
- Regression harnesses cover actual song-switch, audio-deck, lyric-service and play-count methods with deterministic stubs, plus request-crypto byte equivalence; they do not reproduce real audio hardware, SQLite performance, UIKit rendering or network timing.
- The editing host has no Swift compiler/Xcode. Swift harness execution and the iOS Release build are delegated to the existing Xcode 27.1 workflow; final results will be recorded after that run.
- On-device frame-time improvement and audible-output timing: not yet measured. No claim that the hitch is fixed.
