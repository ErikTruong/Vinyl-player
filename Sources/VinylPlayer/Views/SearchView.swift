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
    @State private var searchTask: Task<Void, Never>?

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
                    if scope == 0 {
                        ForEach(results?.tracks.items ?? []) { track in
                            Button { vm.play(uri: track.uri) } label: {
                                TrackRow(track: track)
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        ForEach(results?.playlists.items ?? []) { pl in
                            NavigationLink(value: pl) { PlaylistRow(playlist: pl) }
                        }
                    }
                    if loading { HStack { Spacer(); ProgressView(); Spacer() } }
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
                guard q.count >= 2 else { results = nil; loading = false; return }
                searchTask = Task {
                    try? await Task.sleep(nanoseconds: 400_000_000)
                    guard !Task.isCancelled else { return }
                    loading = true
                    defer { if !Task.isCancelled { loading = false } }
                    do {
                        let svc = try await auth.makeService()
                        let r = try await svc.search(q)
                        if !Task.isCancelled { results = r }
                    } catch { }
                }
            }
        }
    }
}

struct TrackRow: View {
    let track: Track
    var body: some View {
        HStack(spacing: 12) {
            ArtworkView(url: track.album.bestImage)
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

            ForEach(tracks) { track in
                Button { vm.play(playlist: playlist, startingAt: track.uri) } label: {
                    TrackRow(track: track)
                }
                .buttonStyle(.plain)
            }
        }
        .navigationTitle(playlist.name)
        .task {
            guard tracks.isEmpty else { return }
            do {
                let svc = try await auth.makeService()
                tracks = try await svc.playlistItems(playlist.id)
            } catch {
                // leave list empty; pull-to-retry by re-navigating
            }
        }
    }
}
