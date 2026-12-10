import SwiftUI

struct RootView: View {
    @EnvironmentObject var auth: AuthManager
    @EnvironmentObject var vm: PlayerViewModel
    @Environment(\.scenePhase) private var scenePhase

    var body: some View {
        Group {
            if auth.isSignedIn {
                MainTabs()
            } else {
                LoginView()
            }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active: if auth.isSignedIn { vm.startPolling() }
            default: vm.stopPolling()
            }
        }
        .onChange(of: auth.isSignedIn) { signed in
            if signed { vm.startPolling() } else { vm.stopPolling() }
        }
    }
}

struct LoginView: View {
    @EnvironmentObject var auth: AuthManager
    @State private var errorText: String?
    @State private var working = false

    var body: some View {
        VStack(spacing: 28) {
            Spacer()
            Image(systemName: "music.note.list")
                .font(.system(size: 90))
                .foregroundStyle(.orange)
            Text("Vinyl Player")
                .font(.largeTitle.bold())
            Text("A record-player skin for Spotify.\nRequires Spotify running in the background.")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)

            if let errorText {
                Text(errorText).font(.footnote).foregroundStyle(.red)
            }

            Button {
                working = true; errorText = nil
                Task {
                    defer { working = false }
                    do { try await auth.signIn() }
                    catch { errorText = error.localizedDescription }
                }
            } label: {
                if working {
                    ProgressView().frame(maxWidth: .infinity).padding(.vertical, 6)
                } else {
                    Text("Sign in with Spotify")
                        .font(.headline)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 6)
                }
            }
            .buttonStyle(.borderedProminent)
            .tint(.green)
            .padding(.horizontal, 40)
            Spacer()
        }
        .padding()
    }
}

struct MainTabs: View {
    var body: some View {
        TabView {
            VinylScreen()
                .tabItem { Label("Player", systemImage: "music.note.list") }
            SearchView()
                .tabItem { Label("Search", systemImage: "magnifyingglass") }
            PlaylistsView()
                .tabItem { Label("Playlists", systemImage: "rectangle.stack") }
            SettingsView()
                .tabItem { Label("Settings", systemImage: "gearshape") }
        }
    }
}

struct VinylScreen: View {
    @EnvironmentObject var vm: PlayerViewModel

    var body: some View {
        VStack(spacing: 8) {
            TimelineView(.animation(minimumInterval: 1.0 / 30.0)) { tl in
                VinylStage(vm: vm, now: tl.date)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            ControlsView(vm: vm)
                .padding(.bottom, 12)
        }
        .padding(.horizontal, 8)
    }
}

struct SettingsView: View {
    @EnvironmentObject var auth: AuthManager

    var body: some View {
        NavigationStack {
            List {
                Section("Account") {
                    Button("Sign out of Spotify", role: .destructive) { auth.signOut() }
                }
                Section("About") {
                    LabeledContent("App", value: "Vinyl Player 0.1")
                    LabeledContent("Playback", value: "Spotify Web API (dev mode)")
                }
            }
            .navigationTitle("Settings")
        }
    }
}
