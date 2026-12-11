import SwiftUI

extension AuthManager {
    func makeService() async throws -> SpotifyService {
        SpotifyService(token: try await currentToken())
    }
}

struct SearchView: View {
    @EnvironmentObject var vm: PlayerViewModel
    @EnvironmentObject var auth: AuthManager

    @State private var query = ""
    @State private var results: SearchResults?
    @State private var scope = 0          // 0 tracks, 1 playlists
    @State private var loading = false
    @State private var errorText: String?
    @State private var searchTask: Task<Void, Never>?
    @State private var addToPlaylistTrack: Track?   // drives the sheet(item:)

    var body: some View {
        NavigationStack {
            VStack {
                Picker("", selection: $scope) {
                    Text("Tracks").tag(0)
                    Text("Playlists").tag(1)
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)

                List {
                    if let errorText {
                        Text(errorText)
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                    if scope == 0 {
                        ForEach(results?.tracks ?? []) { track in
                            Button { vm.play(uri: track.uri) } label: {
                                TrackRow(track: track)
                            }
                            .buttonStyle(.plain)
                            .trackActions(track) { addToPlaylistTrack = $0 }
                        }
                    } else {
                        ForEach(results?.playlists ?? []) { pl in
                            NavigationLink(value: pl) { PlaylistRow(playlist: pl) }
                        }
                    }
                    if loading { HStack { Spacer(); ProgressView(); Spacer() } }
                }
                .overlay {
                    if results == nil && !loading && errorText == nil {
                        Text("Search for songs, artists or albums")
                            .foregroundStyle(.secondary)
                    }
                }
                .navigationDestination(for: Playlist.self) { pl in
                    PlaylistDetailView(playlist: pl)
                }
            }
            .navigationTitle("Search")
            .searchable(text: $query, prompt: "Songs, artists, albums…")
            .onChange(of: query) { _ in
                searchTask?.cancel()
                let q = query.trimmingCharacters(in: .whitespaces)
                guard q.count >= 2 else { results = nil; loading = false; errorText = nil; return }
                searchTask = Task {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard !Task.isCancelled else { return }
                    loading = true
                    errorText = nil
                    // v0.3: the spinner must ALWAYS clear, even on cancel or
                    // error — a stuck spinner was the field-report complaint.
                    defer { loading = false }
                    do {
                        let svc = try await auth.makeService()
                        let r: SearchResults
                        do {
                            r = try await svc.search(q)
                        } catch {
                            // One silent retry — a transient token-refresh race
                            // was the field-reported "search failed" cause.
                            guard !Task.isCancelled else { return }
                            try await Task.sleep(nanoseconds: 350_000_000)
                            guard !Task.isCancelled else { return }
                            r = try await auth.makeService().search(q)
                        }
                        guard !Task.isCancelled else { return }
                        results = r
                    } catch is CancellationError {
                        // superseded by a newer query — stay quiet
                    } catch {
                        guard !Task.isCancelled else { return }
                        errorText = friendlySearchError(error)
                    }
                }
            }
            .sheet(item: $addToPlaylistTrack) { track in
                AddToPlaylistSheet(track: track)
                    .environmentObject(auth)
                    .environmentObject(vm)
            }
        }
    }

    /// Never show a raw decoding/API dump to the user.
    private func friendlySearchError(_ error: Error) -> String {
        switch error {
        case SpotifyError.premiumRequired:
            return SpotifyError.premiumRequired.errorDescription ?? "Playback is blocked."
        case SpotifyError.unauthorized:
            return "Spotify session expired — sign in again."
        case SpotifyError.noActiveDevice:
            return SpotifyError.noActiveDevice.errorDescription ?? "No active device."
        default:
            return "Search failed — check your connection and try again."
        }
    }
}

struct TrackRow: View {
    let track: Track
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: track.artworkURL)
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(track.name).lineLimit(1)
                Text(track.artistNames).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer()
            Text(mmss(track.durationMs)).font(.caption).foregroundStyle(.secondary)
        }
        .contentShape(Rectangle())
    }
}

struct PlaylistRow: View {
    let playlist: Playlist
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: playlist.bestImage)
                .frame(width: 46, height: 46)
                .clipShape(RoundedRectangle(cornerRadius: 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(playlist.name).lineLimit(1)
                if let d = playlist.description, !d.isEmpty {
                    Text(d).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
            }
        }
    }
}

struct PlaylistDetailView: View {
    @EnvironmentObject var vm: PlayerViewModel
    @EnvironmentObject var auth: AuthManager
    let playlist: Playlist
    @State private var tracks: [Track] = []
    @State private var loadError: String?
    @State private var addToPlaylistTrack: Track?

    var body: some View {
        List {
            Button {
                vm.play(playlist: playlist, startingAt: nil)
            } label: {
                Label("Play this playlist", systemImage: "play.circle.fill")
                    .font(.headline)
            }
            .buttonStyle(.plain)
            .disabled(tracks.isEmpty)

            if let loadError {
                Text(loadError).font(.footnote).foregroundStyle(.red)
            }

            ForEach(tracks) { track in
                Button { vm.play(playlist: playlist, startingAt: track.uri) } label: {
                    TrackRow(track: track)
                }
                .buttonStyle(.plain)
                .trackActions(track) { addToPlaylistTrack = $0 }
            }
        }
        .navigationTitle(playlist.name)
        .task {
            guard tracks.isEmpty else { return }
            do {
                let svc = try await auth.makeService()
                tracks = try await svc.playlistItems(playlist.id)
            } catch SpotifyError.http(403, _) {
                // Feb-2026 rule: Spotify only serves playlist items for
                // playlists the user owns or collaborates on.
                loadError = "Spotify only shares tracks for playlists you own or collaborate on."
            } catch {
                loadError = "Couldn't load this playlist — pull down and re-open to retry."
            }
        }
        .refreshable {
            do {
                let svc = try await auth.makeService()
                tracks = try await svc.playlistItems(playlist.id)
                loadError = nil
            } catch {
                loadError = "Couldn't load this playlist — try again."
            }
        }
        .sheet(item: $addToPlaylistTrack) { track in
            AddToPlaylistSheet(track: track)
                .environmentObject(auth)
                .environmentObject(vm)
        }
    }
}
