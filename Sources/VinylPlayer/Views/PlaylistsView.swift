import SwiftUI

/// Library tab (v0.5): mockup-v21 record-sleeve shelf. ALL user playlists
/// from GET /me/playlists (limit 50), decoded lossily in the service
/// (collaborative playlists have nullable fields). Refreshable; a 403 means
/// the stored token predates the v0.3 scopes, so we tell the user to
/// re-auth instead of showing a raw error.
///
/// The vertical list is gone: playlists stand as angled record sleeves on a
/// horizontal shelf (spine + receding cover), the whole shelf leans with
/// device roll (±14°), and tapping a sleeve flies it to center and slides
/// the record out (Play / Back). The old detail navigation is preserved
/// via the long-press menu ("Open Track List").
struct PlaylistsView: View {
    @EnvironmentObject var auth: AuthManager
    // v0.6.11: vm used only in the sleeves' onPlayNow/onPlay closures —
    // shared reference, no subscription (the 50-sleeve shelf no longer
    // re-evaluates on every playback publish).
    private var vm: PlayerViewModel { PlayerViewModel.shared }
    @Environment(\.horizontalSizeClass) private var hSize

    @State private var playlists: [Playlist] = []
    @State private var loading = false
    @State private var error: String?

    @StateObject private var gyro = GyroTiltModel()
    @State private var path = NavigationPath()
    @State private var sleeveFrames: [String: CGRect] = [:]
    @State private var selected: Playlist?

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geo in
                // Folded portrait ≈ 236pt sleeve height (mockup); unfolded bigger.
                let sleeveH = min(max(geo.size.height * 0.46, 180), 340)
                // v0.5.8: the sleeve frame now INCLUDES the projected cover
                // (ShelfGeometry.hitWidth), so the layout spacing is just the
                // 3pt dead margin between one sleeve's hit edge and the next
                // spine — same visual pitch as before, whole cover tappable.
                // v0.6.2: owner wanted the gap halved — the 3pt dead margin
                // inside hitWidth remains, the stack spacing goes to 0
                // (visible cover-to-spine gap 6pt -> 3pt).
                let gap: CGFloat = 0

                ZStack {
                    VStack(spacing: 0) {
                        Text("← scroll · tilt the phone · tap a sleeve to open →")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 6)

                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(spacing: gap) {
                                ForEach(playlists) { pl in
                                    RecordSleeve(playlist: pl,
                                                 height: sleeveH,
                                                 tilt: gyro.tilt) {
                                        // Tap = fly-to-center animation (taps
                                        // during an open overlay are ignored).
                                        guard self.selected == nil else { return }
                                        self.selected = pl
                                    } onOpenDetail: {
                                        self.path.append(pl)
                                    } onPlayNow: {
                                        self.vm.play(playlist: pl, startingAt: nil)
                                    }
                                }
                            }
                            .padding(.horizontal, 46)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity)

                        if loading { ProgressView().padding(.bottom, 12) }
                    }

                    if playlists.isEmpty && !loading && error == nil {
                        Text("No playlists found")
                            .foregroundStyle(.secondary)
                    }
                    if let error {
                        Text(error).foregroundStyle(.red).font(.footnote)
                            .padding(.horizontal)
                    }

                    // v0.5 detail animation (covers the tab content).
                    if let sel = selected {
                        SleeveDetailOverlay(
                            playlist: sel,
                            sourceFrame: sleeveFrames[sel.id]
                                ?? CGRect(x: geo.size.width / 2 - 75,
                                          y: geo.size.height / 2 - sleeveH / 2,
                                          width: 16, height: sleeveH),
                            tilt: gyro.tilt,
                            targetSide: hSize == .regular ? 360 : 300,
                            onPlay: { self.vm.play(playlist: sel, startingAt: nil) },
                            onFinished: { self.selected = nil })
                    }
                }
                .coordinateSpace(name: kShelfSpace)
                .onPreferenceChange(SleeveFrameKey.self) { frames in
                    sleeveFrames = frames
                }
            }
            .navigationTitle("Your Playlists")
            .tintedBackground()             // v0.6.2: same background as the player
            .toolbar {
                // Pull-to-refresh can't fire on a horizontal-only shelf, so
                // offer an explicit refresh.
                ToolbarItem(placement: .navigationBarTrailing) {
                    Button {
                        Task { await load() }
                    } label: { Image(systemName: "arrow.clockwise") }
                }
            }
            .task { await load() }
            .onAppear { gyro.start() }
            .onDisappear { gyro.stop() }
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
