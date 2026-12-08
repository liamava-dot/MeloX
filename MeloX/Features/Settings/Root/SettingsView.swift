import SwiftUI

struct SettingsNavigationStack: View {
    @State private var path = NavigationPath()

    var body: some View {
        NavigationStack(path: $path) {
            SettingsView()
                .musicDestinations()
        }
        .environment(\.musicNavigationNamespace, nil)
        .environment(
            \.openMusicRoute,
            OpenMusicRouteAction { route in path.append(route) }
        )
    }
}

struct SettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(LibraryStore.self) private var library

    @State private var searchText = ""

    private var visibleGroups: [[SettingsCatalogItem]] {
        SettingsCatalog.filteredGroups(matching: searchText)
    }

    private var showsAccount: Bool {
        SettingsCatalog.matchesAccount(searchText)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 22) {
                settingsContent
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 22)
        }
        .background(
            Color(uiColor: .systemGroupedBackground)
                .ignoresSafeArea()
        )
        .scrollDismissesKeyboard(.interactively)
        .navigationTitle("ui.settings.personal.title")
        .navigationBarTitleDisplayMode(.inline)
        .searchable(text: $searchText, prompt: "ui.settings.search.prompt")
        .toolbar(.visible, for: .navigationBar)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark")
                }
                .accessibilityLabel("ui.common.close")
                .accessibilityHint("ui.settings.close.hint")
            }
        }
        .navigationDestination(for: SettingsRoute.self) { route in
            destination(for: route)
                .toolbar(.visible, for: .navigationBar)
        }
    }

    @ViewBuilder
    private var settingsContent: some View {
        Group {
            if showsAccount {
                SettingsAccountSection()
            }

            ForEach(visibleGroups.indices, id: \.self) { index in
                SettingsHomeSectionCard(items: visibleGroups[index])
            }

            if !showsAccount && visibleGroups.isEmpty {
                ContentUnavailableView(
                    "ui.settings.search.empty.title",
                    systemImage: "magnifyingglass",
                    description: Text("ui.settings.search.empty.description")
                )
                .frame(maxWidth: .infinity)
                .padding(.vertical, 48)
            }
        }
    }

    @ViewBuilder
    private func destination(
        for route: SettingsRoute
    ) -> some View {
        switch route {
        case .accountHome:
            if let profile = library.profile {
                AccountHomeView(
                    initialProfile: profile,
                    initialDetail: library.accountDetail,
                    initialPlaylists: library.favoritePlaylists
                )
            } else {
                ContentUnavailableView(
                    "ui.settings.account.unavailable",
                    systemImage:
                        "person.crop.circle.badge.exclamationmark"
                )
            }
        case .playback:
            PlaybackSettingsView()
        case .general:
            GeneralSettingsView()
        case .content:
            ContentSettingsView()
        case .storage:
            StorageManagementView()
        case .more:
            MoreSettingsView()
        case .developer:
            DeveloperSettingsView()
        case .about:
            AboutView()
        }
    }
}

private struct MoreSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(PlayerStore.self) private var player
    @State private var showsResetConfirmation = false
    @State private var isResettingSettings = false

    var body: some View {
        Form {
            Section {
                NavigationLink(value: SettingsRoute.about) {
                    Label("ui.settings.catalog.about.title", systemImage: "info.circle")
                }
                NavigationLink(value: SettingsRoute.developer) {
                    Label("ui.settings.catalog.developer.title", systemImage: "hammer")
                }
            }
            Section {
                Button("ui.settings.reset.card.title", role: .destructive) {
                    showsResetConfirmation = true
                }
                .disabled(isResettingSettings)
            }
        }
        .navigationTitle("ui.common.more")
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog(
            "ui.settings.reset.confirmation.title",
            isPresented: $showsResetConfirmation,
            titleVisibility: .visible
        ) {
            Button("ui.settings.reset.action", role: .destructive) {
                resetPlayerSettings()
            }
            Button("ui.common.cancel", role: .cancel) {}
        } message: {
            Text(
                AppFeatureAvailability.downloads
                    ? L10n.string("ui.settings.reset.message.downloads")
                    : L10n.string("ui.settings.reset.message")
            )
        }
    }

    private func resetPlayerSettings() {
        guard !isResettingSettings else { return }
        isResettingSettings = true

        Task { @MainActor in
            await PlayerSettingsResetter.reset(
                settings: settings,
                player: player
            )
            isResettingSettings = false
        }
    }
}
