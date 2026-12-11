import SwiftUI
import UIKit

/// Home empty state (hasSession == false, v0.3): instead of a dead screen,
/// offer the user's playlists — tapping one starts its context on the active
/// Spotify device via PUT /me/player/play {"context_uri": ...} (no device_id;
/// Spotify routes it). Free-account / no-device errors land in
/// vm.statusMessage (shown by ControlsView) and self-clear after ~8 s.
struct StartMusicPanel: View {
    @EnvironmentObject var vm: PlayerViewModel
    @EnvironmentObject var auth: AuthManager

    @State private var playlists: [Playlist] = []
    @State private var loading = false
    @State private var error: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Start the music")
                .font(.headline)
            Text("Pick a playlist to start it on your active Spotify device. Free accounts: open Spotify once first, then tap here.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let error {
                Text(error)
                    .font(.footnote)
                    .foregroundStyle(.red)
            }

            if loading && playlists.isEmpty {
                HStack { Spacer(); ProgressView(); Spacer() }
                    .padding(.vertical, 8)
            }

            ForEach(playlists.prefix(6)) { pl in
                Button { vm.play(contextUri: pl.uri) } label: {
                    PlaylistRow(playlist: pl)
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            HStack {
                Button {
                    // Prefer the Spotify app deep link; fall back to the web.
                    if let app = URL(string: "spotify-open://") {
                        UIApplication.shared.open(app) { opened in
                            if !opened, let web = URL(string: "https://open.spotify.com") {
                                UIApplication.shared.open(web)
                            }
                        }
                    }
                } label: {
                    Label("Open Spotify", systemImage: "arrow.up.forward.app")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                Spacer()
                if !playlists.isEmpty {
                    Button {
                        error = nil
                        Task { await load() }
                    } label: {
                        Label("Refresh", systemImage: "arrow.clockwise")
                            .font(.subheadline)
                    }
                }
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(white: 0.10).opacity(0.9))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color(white: 0.22), lineWidth: 1)
        )
        .task { await load() }
    }

    private func load() async {
        loading = true
        defer { loading = false }
        do {
            playlists = try await auth.makeService().myPlaylists()
        } catch SpotifyError.http(403, _) {
            error = "Sign out and in again to grant new permissions."
        } catch {
            self.error = error.localizedDescription
        }
    }
}
