import SwiftUI

struct HomeView: View {
    var body: some View {
        homeContent
            .navigationTitle("ui.navigation.home")
            .navigationBarTitleDisplayMode(.large)
    }

    @ViewBuilder
    private var homeContent: some View {
        #if DEBUG && targetEnvironment(simulator)
        if MeloXDesignPreview.isEnabled,
           ProcessInfo.processInfo.environment["MELOX_UI_LIBRARY_HOME"] == "1" {
            LibraryView(fixedPage: .albums, showsNavigationTitle: false)
        } else {
            HomeRecommendedView()
        }
        #else
        HomeRecommendedView()
        #endif
    }
}
