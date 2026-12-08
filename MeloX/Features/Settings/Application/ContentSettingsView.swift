import SwiftUI

struct ContentSettingsView: View {
    @Environment(AppSettings.self) private var settings
    @Environment(LibraryStore.self) private var library

    var body: some View {
        @Bindable var settings = settings

        Form {
            Section {
                ForEach(ContentFeature.availableCases.filter { $0 != .downloads }) { feature in
                    Toggle(isOn: binding(for: feature)) {
                        Label {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(feature.title)
                                Text(feature.detail)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        } icon: {
                            Image(systemName: feature.systemImage)
                        }
                    }
                }
            } header: {
                Text("ui.settings.content_features.section")
            } footer: {
                Text("ui.settings.content_features.footer")
            }

            Section("ui.settings.content.section.discovery") {
                Picker("ui.settings.content.album_region", selection: $settings.musicArea) {
                    Text("ui.region.all").tag("ALL")
                    Text("ui.region.china").tag("ZH")
                    Text("ui.region.europe_america").tag("EA")
                    Text("ui.region.korea").tag("KR")
                    Text("ui.region.japan").tag("JP")
                }

                Toggle("ui.settings.content.show_play_count", isOn: $settings.showPlayCount)
            }
        }
        .navigationTitle("ui.settings.personal.content")
        .navigationBarTitleDisplayMode(.inline)
    }

    private func binding(for feature: ContentFeature) -> Binding<Bool> {
        Binding(
            get: { settings.isContentFeatureEnabled(feature) },
            set: { isEnabled in
                settings.setContentFeature(feature, isEnabled: isEnabled)
                if isEnabled, feature == .podcasts || feature == .listeningHistory {
                    Task { await library.refresh(force: true) }
                }
            }
        )
    }
}
