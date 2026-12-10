import SwiftUI

@main
struct VinylPlayerApp: App {
    @StateObject private var auth = AuthManager.shared
    @StateObject private var vm = PlayerViewModel()

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(auth)
                .environmentObject(vm)
                .preferredColorScheme(.dark)
        }
    }
}
