import SwiftUI

struct PlaylistsView: View {
    @EnvironmentObject var auth: AuthManager
    @State private var playlists: [Playlist] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        NavigationStack {
            List {
                if let error { Text(error).foregroundStyle(.red).font(.footnote) }
                ForEach(playlists) { pl in
                    NavigationLink(value: pl) { PlaylistRow(playlist: pl) }
                }
                if loading { HStack { Spacer(); ProgressView(); Spacer() } }
            }
            .overlay {
                if playlists.isEmpty && !loading {
                    Text("No playlists found").foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Your Playlists")
            .refreshable { await load() }
            .task { await load() }
            .navigationDestination(for: Playlist.self) { pl in
                PlaylistDetailView(playlist: pl)
            }
        }
    }

    private func load() async {
        loading = true; error = nil
        do {
            let svc = try await auth.makeService()
            playlists = try await svc.myPlaylists()
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}
