import SwiftUI

struct LibraryView: View {
    @Environment(LibraryStore.self) private var library
    @Environment(AppSettings.self) private var settings
    @Environment(CloudMusicStore.self) private var cloud
    @Environment(DownloadStore.self) private var downloads

    private let fixedPage: LibraryPage?
    private let showsNavigationTitle: Bool

    @State private var selectedPage: LibraryPage?
    @State private var showsCloudManager = false
    @State private var hasRequestedAccountContent = false
    @State private var showsLogin = false
    @State private var searchQuery = ""

    init(
        fixedPage: LibraryPage? = nil,
        showsNavigationTitle: Bool = true
    ) {
        let resolvedFixedPage = fixedPage.flatMap { page in
            LibraryPage.availableCases.contains(page) ? page : nil
        }
        self.fixedPage = resolvedFixedPage
        self.showsNavigationTitle = showsNavigationTitle
    }

    private var availablePages: [LibraryPage] {
        if let fixedPage { return [fixedPage] }

        return LibraryPage.availableCases.filter { page in
            guard settings.isNavigationTabEnabled(AppTab(libraryPage: page)) else { return false }
            switch page {
            case .downloads:
                return !downloads.downloads.isEmpty || !downloads.activeDownloads.isEmpty
            case .songs:
                return library.hasCurrentAccountContent && library.favoriteSongTotalCount > 0
            case .playlists:
                return library.hasCurrentAccountContent && !library.favoritePlaylists.isEmpty
            case .artists:
                return library.hasCurrentAccountContent && !library.favoriteArtists.isEmpty
            case .albums:
                return library.hasCurrentAccountContent && !library.favoriteAlbums.isEmpty
            case .podcasts:
                return library.hasCurrentAccountContent && library.subscribedPodcastTotalCount > 0
            case .cloud:
                return cloud.hasCurrentAccountSongs
            case .history:
                return library.hasCurrentAccountContent && !library.recentSongs.isEmpty
            }
        }
    }

    private var section: LibraryPage {
        let preferredPage = selectedPage
            ?? (settings.restoresLastLibraryPage ? settings.lastLibraryPage : .songs)
        return availablePages.contains(preferredPage) ? preferredPage : availablePages.first ?? .songs
    }

    private var scrollingCategoryHeader: AnyView? {
        guard fixedPage == nil, availablePages.count > 1 else { return nil }
        return AnyView(categoryTabs)
    }

    var body: some View {
        Group {
            if availablePages.isEmpty {
                emptyLibrary
            } else if section == .downloads {
                LibraryDownloadsView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            } else if !library.isLoggedIn {
                loggedOutContent
            } else if section == .cloud {
                CloudMusicView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            } else {
                libraryContent
            }
        }
        .libraryNavigationTitle(
            fixedPage.map { AppTab(libraryPage: $0).title }
                ?? L10n.string("ui.navigation.library"),
            isPresented: showsNavigationTitle,
            usesLargeTitle: fixedPage == nil
        )
        .librarySearchable(
            text: $searchQuery,
            prompt: searchPrompt,
            isEnabled: canSearchCurrentPage
        )
        .toolbar {
            if fixedPage == nil && canManageCloudMusic {
                ToolbarItem(placement: .topBarTrailing) {
                    Menu("ui.settings.personal.manage_library", systemImage: "ellipsis.circle") {
                        Button("ui.navigation.cloud", systemImage: "icloud") {
                            showsCloudManager = true
                        }
                    }
                }
            }
        }
        .navigationDestination(isPresented: $showsCloudManager) {
            CloudMusicView(searchQuery: "")
                .navigationTitle("ui.navigation.cloud")
        }
        .sheet(isPresented: $showsLogin) {
            NavigationStack {
                NeteaseLoginView()
            }
        }
        .task(id: settings.cookie) {
            hasRequestedAccountContent = false
            await library.refresh()
            if !Task.isCancelled {
                hasRequestedAccountContent = true
            }
        }
        .task(id: canManageCloudMusic ? settings.cookie : nil) {
            guard canManageCloudMusic else { return }
            await cloud.refresh()
        }
        .alert(
            "ui.library.error.title",
            isPresented: Binding(
                get: { library.errorMessage != nil },
                set: { presented in
                    if !presented {
                        library.clearError()
                    }
                }
            )
        ) {
            Button("ui.common.ok", role: .cancel) {
                library.clearError()
            }
        } message: {
            Text(library.errorMessage ?? L10n.string("ui.common.unknown_error"))
        }
    }

    private var categoryTabs: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(availablePages) { page in
                    Button {
                        selectedPage = page
                        settings.lastLibraryPage = page
                    } label: {
                        Text(page.title)
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(section == page ? .white : .primary)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(
                                section == page ? Color.accentColor : Color(uiColor: .secondarySystemFill),
                                in: Capsule()
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(section == page ? .isSelected : [])
                }
            }
            .padding(.horizontal, 16)
        }
        .scrollIndicators(.hidden)
        .padding(.vertical, 8)
    }

    private var canManageCloudMusic: Bool {
        library.isLoggedIn && settings.isContentFeatureEnabled(.cloudMusic)
    }

    @ViewBuilder
    private var emptyLibrary: some View {
        if (library.isLoggedIn && (!hasRequestedAccountContent || library.phase == .loading))
            || (canManageCloudMusic && cloud.phase == .loading) {
            ProgressView("ui.library.loading")
        } else if case .failed(let message) = library.phase, library.isLoggedIn {
            ConnectionUnavailableView(message: message) {
                Task { await library.refresh(force: true) }
            }
        } else if canManageCloudMusic, case .failed(let message) = cloud.phase {
            ConnectionUnavailableView(message: message) {
                Task { await cloud.refresh(force: true) }
            }
        } else if !library.isLoggedIn {
            loginUnavailableView
        } else {
            ContentUnavailableView(
                "ui.settings.personal.empty_library",
                systemImage: "music.note.list",
                description: Text("ui.settings.personal.empty_library_message")
            )
        }
    }

    private var loggedOutContent: some View {
        ScrollView {
            if let scrollingCategoryHeader {
                scrollingCategoryHeader
            }
            loginUnavailableView
                .frame(maxWidth: .infinity, minHeight: 420)
        }
    }

    private var loginUnavailableView: some View {
        ContentUnavailableView {
            Label("ui.account.login_required", systemImage: "person.crop.circle.badge.exclamationmark")
        } description: {
            Text(
                AppFeatureAvailability.downloads
                    ? L10n.string("ui.library.login_message.downloads")
                    : L10n.string("ui.library.login_message")
            )
        } actions: {
            Button("ui.account.login_netease") {
                showsLogin = true
            }
            .buttonStyle(.borderedProminent)
        }
    }

    @ViewBuilder
    private var libraryContent: some View {
        switch library.phase {
        case .loading where library.profile == nil:
            ProgressView("ui.library.loading")
        case .failed(let message) where library.profile == nil:
            ConnectionUnavailableView(message: message) {
                Task { await library.refresh(force: true) }
            }
        default:
            switch section {
            case .songs:
                LibrarySongsView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            case .playlists:
                LibraryPlaylistsView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            case .artists:
                LibraryArtistsView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            case .albums:
                LibraryAlbumsView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            case .podcasts:
                SubscribedPodcastsView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            case .downloads:
                LibraryDownloadsView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            case .cloud:
                CloudMusicView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            case .history:
                LibraryHistoryView(searchQuery: searchQuery, categoryHeader: scrollingCategoryHeader)
            }
        }
    }

    private var canSearchCurrentPage: Bool {
        !availablePages.isEmpty
            && (section == .downloads || library.isLoggedIn)
    }

    private var searchPrompt: String {
        switch section {
        case .songs:
            L10n.string("ui.library.search.favorite_songs")
        case .playlists:
            L10n.string("ui.library.search.favorite_playlists")
        case .artists:
            L10n.string("ui.library.artists.search")
        case .albums:
            L10n.string("ui.library.search.favorite_albums")
        case .podcasts:
            L10n.string("ui.library.search.subscribed_podcasts")
        case .downloads:
            AppFeatureAvailability.downloads
                ? L10n.string("ui.library.search.downloads")
                : L10n.string("ui.library.search.songs")
        case .cloud:
            L10n.string("ui.library.search.cloud")
        case .history:
            L10n.string("ui.library.search.history")
        }
    }
}

private extension View {
    @ViewBuilder
    func libraryNavigationTitle(
        _ title: String,
        isPresented: Bool,
        usesLargeTitle: Bool
    ) -> some View {
        if isPresented {
            if usesLargeTitle {
                navigationTitle(title)
                    .navigationBarTitleDisplayMode(.large)
            } else {
                navigationTitle(title)
                    .navigationBarTitleDisplayMode(.automatic)
            }
        } else {
            self
        }
    }

    @ViewBuilder
    func librarySearchable(
        text: Binding<String>,
        prompt: String,
        isEnabled: Bool
    ) -> some View {
        if isEnabled {
            searchable(
                text: text,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: Text(prompt)
            )
        } else {
            self
        }
    }
}
