import SwiftUI

/// Library tab (v0.3): ALL user playlists from GET /me/playlists (limit 50),
/// decoded lossily in the service (collaborative playlists have nullable
/// fields). Refreshable; a 403 means the stored token predates the v0.3
/// scopes, so we tell the user to re-auth instead of showing a raw error.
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
                if playlists.isEmpty && !loading && error == nil {
                    Text("No playlists found")
                        .foregroundStyle(.secondary)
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
        } catch SpotifyError.http(403, _) {
            // Old token lacks the scopes added in v0.3 (playlist-modify-*).
            error = "Sign out and in again to grant new permissions."
        } catch SpotifyError.unauthorized {
            error = "Spotify session expired — sign in again."
        } catch {
            self.error = error.localizedDescription
        }
        loading = false
    }
}
