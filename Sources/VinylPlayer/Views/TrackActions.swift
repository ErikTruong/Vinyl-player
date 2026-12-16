import SwiftUI

// MARK: - Long-press track actions (v0.3)

/// Shared contextMenu for every track row (Search, Queue, Up Next, playlist
/// detail): Play Now / Add to Queue / Add to Playlist….
///
/// "Play Now" can fail on free accounts (403 PREMIUM_REQUIRED for single
/// tracks on mobile) — the VM surfaces a friendly statusMessage in that case;
/// "Add to Queue" is the free-account path that always works.
struct TrackActionsMenu: ViewModifier {
    // v0.6.11: vm used only in the three context-menu buttons. This modifier
    // is applied PER ROW — as an @EnvironmentObject every row's modifier
    // invalidated on every playback publish. Shared reference instead.
    private var vm: PlayerViewModel { PlayerViewModel.shared }
    let track: Track
    var onAddToPlaylist: (Track) -> Void

    func body(content: Content) -> some View {
        content.contextMenu {
            Button {
                vm.play(uri: track.uri)
            } label: {
                Label("Play Now", systemImage: "play.fill")
            }
            Button {
                vm.queueAdd(track: track)
            } label: {
                Label("Add to Queue", systemImage: "text.append")
            }
            Button {
                onAddToPlaylist(track)
            } label: {
                Label("Add to Playlist…", systemImage: "plus.circle")
            }
        }
    }
}

extension View {
    func trackActions(_ track: Track, onAddToPlaylist: @escaping (Track) -> Void) -> some View {
        modifier(TrackActionsMenu(track: track, onAddToPlaylist: onAddToPlaylist))
    }
}

// MARK: - Add-to-Playlist sheet

/// Lists the user's playlists; tapping one POSTs the track to it. Handles the
/// "already in playlist" 409/400 gracefully and the missing-scope 403 (users
/// must sign out/in once after v0.3 added playlist-modify-private).
struct AddToPlaylistSheet: View {
    @EnvironmentObject var auth: AuthManager
    @Environment(\.dismiss) private var dismiss
    let track: Track

    @State private var playlists: [Playlist] = []
    @State private var loading = false
    @State private var status: String?

    var body: some View {
        NavigationStack {
            List {
                if let status {
                    Text(status)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                if loading && playlists.isEmpty {
                    HStack { Spacer(); ProgressView(); Spacer() }
                }
                ForEach(playlists) { pl in
                    Button { add(to: pl) } label: {
                        HStack(spacing: 12) {
                            ArtworkView(url: pl.bestImage, targetPx: 128)
                                .frame(width: 38, height: 38)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            Text(pl.name).lineLimit(1)
                            Spacer()
                            Image(systemName: "plus.circle")
                                .foregroundStyle(.orange)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle("Add to Playlist")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("Done") { dismiss() }
                }
            }
            .task { await load() }
        }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            playlists = try await auth.makeService().myPlaylists()
        } catch SpotifyError.http(403, _) {
            status = "Can't see your playlists — sign out and in again to grant new permissions."
        } catch {
            status = error.localizedDescription
        }
    }

    private func add(to pl: Playlist) {
        status = nil
        Task {
            do {
                try await auth.makeService().addToPlaylist(playlistId: pl.id, uri: track.uri)
                status = "Added “\(track.name)” to \(pl.name)"
            } catch let error as SpotifyError where error.isAlreadyInPlaylist {
                status = "“\(track.name)” is already in \(pl.name)"
            } catch SpotifyError.http(403, _) {
                status = "Sign out and in again to grant playlist permissions."
            } catch {
                status = error.localizedDescription
            }
        }
    }
}
