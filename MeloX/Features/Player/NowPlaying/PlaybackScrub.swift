import SwiftUI

@MainActor
@Observable
final class PlaybackScrub {
    private var isEditing = false
    private var songID: Song.ID?
    private var preview: TimeInterval?

    func position(for player: PlayerStore) -> TimeInterval {
        if let songID, songID == player.currentSong?.id, let preview {
            return preview
        }
        return player.progress
    }

    func binding(for player: PlayerStore, maximum: TimeInterval) -> Binding<TimeInterval> {
        Binding(
            get: { min(max(self.position(for: player), 0), maximum) },
            set: { value in
                if self.isEditing {
                    self.preview = value
                } else {
                    // VoiceOver and keyboard adjustments can arrive outside a drag.
                    player.seek(to: value)
                }
            }
        )
    }

    func editing(_ isEditing: Bool, player: PlayerStore) {
        guard self.isEditing != isEditing else { return }
        self.isEditing = isEditing

        if isEditing {
            songID = player.currentSong?.id
            preview = nil
            return
        }

        if let songID, songID == player.currentSong?.id, let preview {
            player.seek(to: preview)
        }
        songID = nil
        preview = nil
    }
}
