import SwiftUI

@main
struct VinylPlayerApp: App {
    @StateObject private var auth = AuthManager.shared
    @StateObject private var vm = PlayerViewModel()
    @StateObject private var settings = SettingsStore.shared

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
