import SwiftUI

@main
struct VinylPlayerApp: App {
    @StateObject private var auth = AuthManager.shared
    // v0.6.11: single shared instance — action-only views (Search, Playlists,
    // TrackActionsMenu, RootView) reference PlayerViewModel.shared WITHOUT
    // subscribing, so per-second playback publishes no longer re-render them.
    @StateObject private var vm = PlayerViewModel.shared
    @StateObject private var settings = SettingsStore.shared

    // v0.6.11.1-diag: TEMPORARY — crash-reason catcher for the search-crash
    // hunt. Must run before anything else can trap. Remove after diagnosis.
    init() { CrashReporter.launch() }

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .environmentObject(vm)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
        }
    }
}
