import Foundation

enum SettingsRoute: Hashable {
    case accountHome
    case playback
    case general
    case content
    case storage
    case more
    case about
    case developer
}

struct SettingsCatalogItem: Identifiable {
    let route: SettingsRoute
    let title: String
    let systemImage: String
    let keywords: [String]

    var id: SettingsRoute { route }

    func matches(_ query: String) -> Bool {
        SettingsCatalog.matches(
            query,
            values: [title] + keywords
        )
    }
}

enum SettingsCatalog {
    private static var groups: [[SettingsCatalogItem]] {
        [
            [
                SettingsCatalogItem(
                    route: .general,
                    title: L10n.string("ui.settings.catalog.general.title"),
                    systemImage: "gearshape",
                    keywords: [
                        L10n.string("ui.settings.language.picker"),
                        L10n.string("ui.settings.general.theme.picker"),
                        L10n.string("ui.settings.general.compact_home_actions"),
                        L10n.string("ui.settings.general.clipboard_recognition"),
                        L10n.string("ui.settings.general.cache_page_content"),
                        L10n.string("ui.settings.general.library.restore_last_page"),
                    ]
                ),
                SettingsCatalogItem(
                    route: .playback,
                    title: L10n.string("ui.settings.catalog.playback.title"),
                    systemImage: "waveform",
                    keywords: L10n.keywords("ui.settings.background_mix.keywords") + [
                        L10n.string("ui.settings.playback.wifi_quality"),
                        L10n.string("ui.settings.playback.cellular_quality"),
                        L10n.string("ui.settings.playback.volume_control"),
                        L10n.string("ui.settings.equalizer.title"),
                        L10n.string("ui.settings.automix.title"),
                        L10n.string("ui.settings.playback.start_heart_mode"),
                        L10n.string("ui.settings.playback.previous_restarts"),
                        L10n.string("ui.settings.system_favorite.enabled"),
                        L10n.string("ui.settings.lock_screen_artwork.enabled"),
                    ]
                ),
                SettingsCatalogItem(
                    route: .content,
                    title: L10n.string("ui.settings.personal.content"),
                    systemImage: "rectangle.stack",
                    keywords: [
                        L10n.string("ui.settings.content.album_region"),
                        L10n.string("ui.settings.content.show_play_count"),
                    ] + ContentFeature.availableCases.filter { $0 != .downloads }.map(\.title)
                ),
            ],
            [
                SettingsCatalogItem(
                    route: .storage,
                    title: L10n.string(
                        AppFeatureAvailability.downloads
                            ? "ui.settings.personal.downloads_storage" : "ui.settings.catalog.storage.title"
                    ),
                    systemImage: "internaldrive",
                    keywords: L10n.keywords(
                        AppFeatureAvailability.downloads
                            ? "ui.settings.catalog.storage.keywords.downloads"
                            : "ui.settings.catalog.storage.keywords"
                    )
                ),
                SettingsCatalogItem(
                    route: .more,
                    title: L10n.string("ui.common.more"),
                    systemImage: "ellipsis.circle",
                    keywords: L10n.keywords("ui.settings.catalog.about.keywords")
                        + L10n.keywords("ui.settings.catalog.developer.keywords")
                        + [L10n.string("ui.settings.reset.card.title"), L10n.string("ui.common.restore")]
                ),
            ],
        ]
    }

    static func filteredGroups(matching query: String) -> [[SettingsCatalogItem]] {
        groups.map { $0.filter { $0.matches(query) } }.filter { !$0.isEmpty }
    }

    static func matchesAccount(_ query: String) -> Bool {
        matches(
            query,
            values: L10n.keywords("ui.settings.catalog.account.keywords")
        )
    }

    static func matches(
        _ query: String,
        values: [String]
    ) -> Bool {
        let normalizedQuery = normalized(query)
        guard !normalizedQuery.isEmpty else { return true }

        let searchableText = values
            .joined(separator: " ")
            .lowercased()

        return normalizedQuery
            .split(whereSeparator: \.isWhitespace)
            .allSatisfy { searchableText.contains($0) }
    }

    private static func normalized(_ query: String) -> String {
        query
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .lowercased()
    }
}
