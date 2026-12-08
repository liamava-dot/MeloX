import SwiftUI

struct LibraryPlaylistsView: View {
    let searchQuery: String
    var categoryHeader: AnyView? = nil

    @Environment(NeteaseAPI.self) private var api
    @Environment(LibraryStore.self) private var library

    @State private var showsCreation = false
    @State private var pendingPlaylistOrder: [Playlist]?
    @State private var pendingDeletion: Playlist?
    @State private var isDeletingPlaylist = false
    @State private var playlistError: String?

    var body: some View {
        List {
            if let categoryHeader {
                categoryHeader
                    .listRowInsets(EdgeInsets())
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
            }

            if !isSearching, let userID = library.profile?.id {
                Section("ui.library.section.mine") {
                    NavigationLink {
                        UserListeningRankView(userID: userID)
                    } label: {
                        Label(
                            "ui.library.my_listening_rank",
                            systemImage: "chart.bar.xaxis"
                        )
                    }
                    .accessibilityHint("ui.library.my_listening_rank.hint")
                }
            }

            Section(playlistSectionTitle) {
                playlistRows
            }
        }
        .listStyle(.plain)
        .disabled(isDeletingPlaylist)
        .confirmationDialog(
            "ui.playlists.delete.title",
            isPresented: Binding(
                get: { pendingDeletion != nil },
                set: { if !$0 { pendingDeletion = nil } }
            ),
            titleVisibility: .visible,
            presenting: pendingDeletion
        ) { playlist in
            Button("ui.playlists.delete.action", role: .destructive) {
                Task { await deletePlaylist(playlist) }
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: { playlist in
            Text(L10n.format("ui.playlists.delete.message", playlist.name))
        }
        .alert("ui.library.error.title", isPresented: Binding(
            get: { playlistError != nil },
            set: { if !$0 { playlistError = nil } }
        )) {
            Button("ui.common.ok", role: .cancel) { playlistError = nil }
        } message: {
            Text(playlistError ?? "")
        }

        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button("ui.playlists.create.title", systemImage: "plus") { showsCreation = true }
                    .disabled(!library.isLoggedIn)
            }
        }
        .sheet(isPresented: $showsCreation) {
            PlaylistCreationSheet { name, isPrivate in
                try await library.createPlaylist(name: name, isPrivate: isPrivate)
            }
            .presentationDetents([.medium])
        }
        .refreshable {
            guard pendingPlaylistOrder == nil else { return }
            await library.refresh(force: true)
        }
        .overlay {
            Group {
                if displayedPlaylists.isEmpty {
                    if isSearching {
                        ContentUnavailableView.search(
                            text: normalizedSearchQuery
                        )
                    } else {
                        ContentUnavailableView(
                            "ui.library.no_favorite_playlists",
                            systemImage: "music.note.list",
                            description: Text(
                                "ui.library.no_favorite_playlists.message"
                            )
                        )
                    }
                }
            }
            .allowsHitTesting(false)
        }
    }

    private var playlistSectionTitle: String {
        L10n.string(isSearching ? "ui.common.search_results" : "ui.common.playlists")
    }

    private var playlistRows: some View {
        ForEach(displayedPlaylists) { playlist in
            playlistRow(for: playlist)
        }
        .onMove(perform: playlistMoveAction)
    }

    private func playlistRow(for playlist: Playlist) -> some View {
        let route = MusicRoute.playlist(playlist)
        return NavigationLink(value: route) {
            LibraryPlaylistRow(playlist: playlist)
        }
        .musicMatchedTransitionSource(for: route)
        .swipeActions(edge: .trailing) {
            playlistSwipeActions(for: playlist)
        }
    }

    @ViewBuilder
    private func playlistSwipeActions(for playlist: Playlist) -> some View {
        if pendingPlaylistOrder == nil {
            if library.canDelete(playlist) {
                Button(role: .destructive) {
                    pendingDeletion = playlist
                } label: {
                    Label("ui.playlists.delete.action", systemImage: "trash")
                }
            } else if library.canUnsubscribe(playlist) {
                Button(role: .destructive) {
                    library.toggle(playlist: playlist)
                } label: {
                    Label(L10n.string("ui.common.unfavorite"), systemImage: "heart.slash")
                }
            }
        }
    }

    private var playlistMoveAction: ((IndexSet, Int) -> Void)? {
        guard canReorderPlaylists else { return nil }
        return { indices, destination in
            movePlaylists(from: indices, to: destination)
        }
    }

    private var canReorderPlaylists: Bool {
        !isSearching
            && !isDeletingPlaylist
            && pendingPlaylistOrder == nil
            && library.phase != .loading
            && library.playlistOrderUserID != nil
            && library.likedPlaylistID != nil
            && library.favoritePlaylists.count > 1
    }

    private func movePlaylists(from indices: IndexSet, to destination: Int) {
        guard canReorderPlaylists else { return }
        let original = library.favoritePlaylists
        var reordered = original
        reordered.move(fromOffsets: indices, toOffset: destination)
        let originalIDs = original.map(\.id)
        guard reordered.map(\.id) != originalIDs else { return }

        let ordering = PlaylistOrdering(api: api, library: library)
        pendingPlaylistOrder = reordered

        Task {
            defer { pendingPlaylistOrder = nil }
            do {
                try await ordering.savePlaylists(
                    originalIDs: originalIDs,
                    ordered: reordered,
                    preservingUnlistedSuffix: true
                )
            } catch {
                playlistError = error.localizedDescription
            }
        }
    }

    private func deletePlaylist(_ playlist: Playlist) async {
        isDeletingPlaylist = true
        defer { isDeletingPlaylist = false }
        do {
            try await library.deletePlaylist(playlist)
        } catch {
            playlistError = error.localizedDescription
        }
    }

    private var normalizedSearchQuery: String {
        normalizedLibrarySearchQuery(searchQuery)
    }

    private var isSearching: Bool {
        !normalizedSearchQuery.isEmpty
    }

    private var displayedPlaylists: [Playlist] {
        filterLibraryPlaylists(
            pendingPlaylistOrder ?? library.favoritePlaylists,
            query: normalizedSearchQuery
        )
    }
}

private struct LibraryPlaylistRow: View {
    let playlist: Playlist

    var body: some View {
        HStack(spacing: 12) {
            ArtworkImage(url: playlist.artworkURL, cornerRadius: 7)
                .frame(width: 54, height: 54)
            VStack(alignment: .leading, spacing: 4) {
                Text(playlist.name)
                    .lineLimit(1)
                Text(L10n.format("ui.common.song_count", playlist.trackCount))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }
}
