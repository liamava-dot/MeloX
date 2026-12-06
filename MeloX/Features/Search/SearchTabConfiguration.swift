import SwiftUI

@MainActor
@Observable
final class SearchTabState {
    var query = ""
    var submittedQuery: String?
    var sourceID = ""
    var scope: SearchKind = .songs
    var suggestions: [String] = []
    var isPresented = false

    func submit(_ value: String) {
        let keywords = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !keywords.isEmpty else { return }
        submittedQuery = keywords
        query = keywords
        suggestions = []
    }
}

struct SearchTabConfiguration: ViewModifier {
    @Environment(AppSettings.self) private var settings
    @Bindable var search: SearchTabState

    func body(content: Content) -> some View {
        content
            .searchable(
                text: $search.query,
                isPresented: $search.isPresented,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: "ui.search.prompt"
            )
            .onSubmit(of: .search) {
                search.submit(search.query)
            }
            .searchSuggestions {
                if search.sourceID.isEmpty, settings.searchSuggestionsEnabled {
                    ForEach(search.suggestions, id: \.self) { suggestion in
                        Button {
                            search.submit(suggestion)
                        } label: {
                            Label {
                                Text(verbatim: suggestion)
                            } icon: {
                                Image(systemName: "magnifyingglass")
                            }
                        }
                    }
                }
            }
            .searchScopes($search.scope) {
                if search.sourceID.isEmpty {
                    ForEach(SearchKind.allCases.filter {
                        $0 != .podcasts || settings.isContentFeatureEnabled(.podcasts)
                    }) { kind in
                        Text(kind.title).tag(kind)
                    }
                }
            }
    }
}
