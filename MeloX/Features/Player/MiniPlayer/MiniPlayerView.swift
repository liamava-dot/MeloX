import SwiftUI

struct MiniPlayerView: View {
    @Environment(\.accessibilityReduceMotion) private var accessibilityReduceMotion
    @Environment(\.tabViewBottomAccessoryPlacement) private var placement
    @Environment(PlayerStore.self) private var player

    let artworkTransitionID: String
    let artworkTransitionNamespace: Namespace.ID
    let onExpand: () -> Void

    private static let swipeActivationDistance: CGFloat = 6

    @GestureState private var gestureActive = false
    @State private var trackWidth: CGFloat = 0
    @State private var dragAnchor: DragAnchor?
    @State private var dragOffset: CGFloat = 0
    @State private var motion: CardMotion?

    var body: some View {
        if let song = player.currentSong {
            HStack(spacing: isInline ? 8 : 10) {
                trackButton(song: song)

                if player.isLoading {
                    ProgressView()
                        .controlSize(.small)
                        .frame(width: 36, height: 36)
                } else {
                    Button {
                        player.togglePlayback()
                    } label: {
                        Image(systemName: player.isPlaying ? "pause.fill" : "play.fill")
                            .font(.title3.weight(.semibold))
                            .contentTransition(
                                accessibilityReduceMotion
                                    ? .identity
                                    : .symbolEffect(
                                        .replace.downUp.wholeSymbol,
                                        options: .speed(1.6)
                                    )
                            )
                            .animation(
                                accessibilityReduceMotion
                                    ? nil
                                    : .snappy(duration: 0.2, extraBounce: 0),
                                value: player.isPlaying
                            )
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(
                        player.isPlaying
                            ? L10n.string("ui.player.pause")
                            : L10n.string("ui.common.play")
                    )
                }

                if !isInline {
                    Button {
                        Task { await player.next() }
                    } label: {
                        Image(systemName: "forward.fill")
                            .font(.title3.weight(.semibold))
                            .frame(width: 36, height: 36)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("ui.player.next")
                }
            }
            .padding(.horizontal, isInline ? 8 : 12)
            .padding(.vertical, isInline ? 3 : 6)
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
            // Prioritize horizontal swipes over the expand button's tap.
            .highPriorityGesture(trackSwipeGesture)
            .onChange(of: gestureActive) { _, active in
                if !active, dragAnchor != nil { returnToCenter() }
            }
            .task(id: motion?.id) {
                guard let active = motion else { return }
                try? await Task.sleep(for: .seconds(active.duration))
                guard !Task.isCancelled, motion?.id == active.id else { return }
                motion = nil
            }
            .accessibilityAction(named: L10n.string("ui.player.previous")) {
                Task { await player.previous() }
            }
            .accessibilityAction(named: L10n.string("ui.player.next")) {
                Task { await player.next() }
            }
        }
    }

    private var isInline: Bool {
        placement == .inline
    }

    private var artworkSize: CGFloat {
        isInline ? 30 : 40
    }

    private func trackButton(song: Song) -> some View {
        let cards = motion?.cards ?? trackCards(song: song, offset: dragOffset)
        let strip = ZStack {
            ForEach(cards) { card in
                trackContent(card)
                    .offset(x: CGFloat(card.slot) * trackWidth)
                    .opacity(card.slot == 0 || trackWidth > 0 ? 1 : 0)
            }
        }
        return Button {
            guard dragAnchor == nil, motion == nil else { return }
            onExpand()
        } label: {
            strip
                .animation(motion?.animation) { content in
                    content.offset(x: motion?.end ?? dragOffset)
                }
                .clipped()
                .contentShape(.rect)
                .onGeometryChange(for: CGFloat.self) { proxy in
                    proxy.size.width
                } action: { width in
                    trackWidth = width
                }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(Text(verbatim: song.name))
        .accessibilityValue(Text(verbatim: song.artistText))
    }

    private func trackContent(_ card: TrackCard) -> some View {
        HStack(spacing: isInline ? 8 : 10) {
            ArtworkImage(url: card.song.album?.artworkURL, cornerRadius: 6)
                .frame(width: artworkSize, height: artworkSize)
                .matchedTransitionSource(
                    id: card.slot == 0 ? artworkTransitionID : "\(artworkTransitionID)-preview-\(card.id)",
                    in: artworkTransitionNamespace
                )

            VStack(alignment: .leading, spacing: 1) {
                Text(card.song.name)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)

                if !isInline {
                    Text(card.song.artistText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .accessibilityHidden(true)
    }

    private func trackCards(song: Song, offset: CGFloat) -> [TrackCard] {
        let current = TrackCard(id: player.currentIndex, song: song, slot: 0)
        let previous = previewCard(by: -1)
        let next = previewCard(by: 1)
        if let previous, let next, previous.id == next.id {
            // Keep the shared neighbor on the same side while a canceled swipe settles.
            return [current, offset > 0 ? previous : next]
        }
        return [current] + [previous, next].compactMap { $0 }
    }

    private func previewCard(by direction: Int) -> TrackCard? {
        guard let index = player.adjacentQueueIndex(by: direction),
              index != player.currentIndex else { return nil }
        return TrackCard(id: index, song: player.queue[index], slot: direction)
    }

    private var trackSwipeGesture: some Gesture {
        DragGesture(minimumDistance: Self.swipeActivationDistance)
            .updating($gestureActive) { _, active, _ in active = true }
            .onChanged { value in
                let distance = value.translation.width
                if dragAnchor == nil {
                    guard abs(distance) > abs(value.translation.height) else { return }
                    dragAnchor = DragAnchor(offset: visibleOffset(), finger: distance)
                    motion = nil
                }
                guard !accessibilityReduceMotion, let dragAnchor else { return }
                dragOffset = displayedTranslation(anchor: dragAnchor, distance: distance)
            }
            .onEnded { value in
                let distance = value.translation.width
                guard dragAnchor != nil || abs(distance) > abs(value.translation.height) else { return }
                let anchor = dragAnchor ?? DragAnchor(offset: visibleOffset(), finger: distance)
                dragAnchor = nil
                dragOffset = accessibilityReduceMotion ? 0 : displayedTranslation(anchor: anchor, distance: distance)
                let threshold = min(max(trackWidth * 0.27, 35), 88)
                let projected = value.predictedEndTranslation.width
                let velocity = value.velocity.width
                let isFlick = abs(distance) >= 18 && distance.sign == projected.sign
                    && abs(projected) >= max(trackWidth * 0.6, 65)
                let reverses = distance.sign != velocity.sign && abs(velocity) >= 150
                    && abs(projected - distance) >= 12
                guard !reverses, abs(distance) >= threshold || isFlick else {
                    returnToCenter(velocity: velocity)
                    return
                }
                let direction = distance < 0 ? 1 : -1
                guard let song = player.currentSong else {
                    returnToCenter()
                    return
                }
                let sourceIndex = player.currentIndex
                if let incoming = previewCard(by: direction), !accessibilityReduceMotion, trackWidth > 0 {
                    settle(song: song, targetSlot: direction, velocity: velocity, incoming: incoming)
                } else {
                    returnToCenter(velocity: velocity)
                }
                Task {
                    guard player.currentIndex == sourceIndex, player.currentSong?.id == song.id else { return }
                    if direction > 0 {
                        await player.next()
                    } else {
                        await player.previous()
                    }
                }
            }
    }

    // Translate the frozen cards' coordinates into the current song's coordinates.
    private func visibleOffset() -> CGFloat {
        guard let motion else { return dragOffset }
        guard let current = motion.cards.first(where: {
            $0.id == player.currentIndex && $0.song.id == player.currentSong?.id
        }) else { return 0 }
        return motion.offset(at: .now) + CGFloat(current.slot) * trackWidth
    }

    private struct DragAnchor {
        let offset: CGFloat
        let finger: CGFloat
    }

    private func displayedTranslation(anchor: DragAnchor, distance: CGFloat) -> CGFloat {
        let origin = anchor.offset
        let position = origin + (distance - anchor.finger)
        let direction = position < 0 ? 1 : -1
        if previewCard(by: direction) == nil {
            let baseline = origin.sign == position.sign ? abs(origin) : 0
            let extra = max(0, abs(position) - baseline)
            let resistance = max(0, 24 - baseline) * extra / (extra + 96)
            let amount = min(abs(position), baseline) + resistance
            return position < 0 ? -amount : amount
        }
        return min(max(position, -trackWidth), trackWidth)
    }

    private func returnToCenter(velocity: CGFloat = 0) {
        dragAnchor = nil
        guard let song = player.currentSong, !accessibilityReduceMotion, abs(dragOffset) > 0.1 else {
            motion = nil
            dragOffset = 0
            return
        }
        settle(song: song, targetSlot: 0, velocity: velocity, incoming: nil)
    }

    private func settle(song: Song, targetSlot: Int, velocity: CGFloat, incoming: TrackCard?) {
        let target = -CGFloat(targetSlot) * trackWidth
        let distance = target - dragOffset
        let speed = distance * velocity > 0 ? abs(velocity) : 0
        let remaining = abs(distance)
        let fraction = min(1, remaining / max(trackWidth, 1))
        let duration: CGFloat
        if targetSlot == 0 {
            let base = 0.10 + 0.18 * fraction
            duration = max(0.001, min(base, 2 * remaining / max(speed, 1)))
        } else {
            // A fast flick shapes the easing without rushing through the incoming title.
            // Taper the duration over the last 24 points when the drag is almost complete.
            duration = max(0.001, (0.28 + 0.16 * fraction) * min(1, remaining / 24))
        }
        var cards = trackCards(song: song, offset: dragOffset)
        if let incoming, !cards.contains(where: { $0.slot == targetSlot }) {
            cards.removeAll { $0.id == incoming.id }
            cards.append(incoming)
        }
        motion = CardMotion(cards: cards, start: dragOffset, end: target, duration: Double(duration),
                            initialSlope: min(2, speed * duration / max(abs(distance), 1)))
        dragOffset = 0
    }

    private struct CardMotion {
        let id = UUID()
        let began = ContinuousClock.Instant.now
        let cards: [TrackCard]
        let start: CGFloat
        let end: CGFloat
        let duration: Double
        let initialSlope: CGFloat

        // Match the interruption calculation below while SwiftUI animates the offset.
        var animation: Animation {
            .timingCurve(1.0 / 3, Double(initialSlope) / 3, 2.0 / 3, 1, duration: duration)
        }

        func offset(at now: ContinuousClock.Instant) -> CGFloat {
            let elapsed = began.duration(to: now).components
            let seconds = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            let t = CGFloat(min(1, max(0, seconds / duration)))
            // Cubic Hermite interpolation preserves release speed and ends at rest.
            let progress = t * t * (3 - 2 * t) + initialSlope * t * (1 - t) * (1 - t)
            return start + (end - start) * progress
        }
    }

    private struct TrackCard: Identifiable {
        let id: Int
        let song: Song
        let slot: Int
    }
}
