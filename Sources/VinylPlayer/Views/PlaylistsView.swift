import SwiftUI

/// Library tab (v0.7): mockup-v22 "crate fan" shelf. ALL user playlists
/// from GET /me/playlists (limit 50), decoded lossily in the service
/// (collaborative playlists have nullable fields). Refreshable; a 403 means
/// the stored token predates the v0.3 scopes, so we tell the user to
/// re-auth instead of showing a raw error.
///
/// Playlists stand as record sleeves hinged at a uniform tight pitch
/// (0.043·sleeveH), each leaning toward screen center — edge sleeves go
/// nearly edge-on, center ones open toward the viewer, and the mirrored
/// left half opens a natural gap at center. The fan angle is recomputed
/// from each sleeve's LIVE global x while scrolling (SleeveFrameKey →
/// `shelfFrames` → `RecordSleeve.hingeX`). Tapping a sleeve flies it to
/// center and slides the record out (Play / Back); the long-press menu
/// keeps the old detail navigation.
struct PlaylistsView: View {
    @EnvironmentObject var auth: AuthManager
    @EnvironmentObject var vm: PlayerViewModel
    @Environment(\.horizontalSizeClass) private var hSize

    @State private var playlists: [Playlist] = []
    @State private var loading = false
    @State private var error: String?

    @StateObject private var gyro = GyroTiltModel()
    @State private var path = NavigationPath()
    /// Live hinge-slot frames in the shelf coordinate space (updated on
    /// every scroll frame via SleeveFrameKey) — drives the fan angles AND
    /// the fly-out seat.
    @State private var shelfFrames: [String: CGRect] = [:]
    @State private var selected: Playlist?
    /// One-shot: center the row on first load so the fan gap lands at
    /// screen center (mockup: scroll = total/2 - half + pitch).
    @State private var didCenterRow = false

    var body: some View {
        NavigationStack(path: $path) {
            GeometryReader { geo in
                // Folded portrait ≈ 236pt sleeve height (mockup); unfolded bigger.
                let sleeveH = min(max(geo.size.height * 0.46, 180), 340)
                let pitch = ShelfGeometry.pitch(height: sleeveH)
                let centerX = geo.size.width / 2
                let halfWidth = geo.size.width / 2
                // Center the row when it's narrower than the screen; when
                // wider, the ScrollViewReader jump below centers it.
                let rowWidth = CGFloat(playlists.count) * pitch
                let sidePad = max(24, (geo.size.width - rowWidth) / 2)

                ZStack {
                    VStack(spacing: 0) {
                        Text("← scroll · tilt the phone · tap a sleeve to open →")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                            .padding(.top, 6)

                        ScrollViewReader { proxy in
                            ScrollView(.horizontal, showsIndicators: false) {
                                LazyHStack(spacing: 0) {
                                    ForEach(playlists) { pl in
                                        RecordSleeve(playlist: pl,
                                                     height: sleeveH,
                                                     tilt: gyro.tilt,
                                                     hingeX: shelfFrames[pl.id]?.minX,
                                                     screenCenterX: centerX,
                                                     halfWidth: halfWidth) {
                                            // Tap = fly-to-center animation (taps
                                            // during an open overlay are ignored).
                                            guard self.selected == nil else { return }
                                            self.selected = pl
                                        } onOpenDetail: {
                                            self.path.append(pl)
                                        } onPlayNow: {
                                            self.vm.play(playlist: pl, startingAt: nil)
                                        }
                                        .id(pl.id)
                                    }
                                }
                                .padding(.horizontal, sidePad)
                            }
                            .onChange(of: playlists.count) { count in
                                // v0.7: land mid-row on first load so the
                                // natural center gap sits at screen center.
                                // Async so LazyHStack has realized the mid
                                // item before scrollTo targets it.
                                guard !didCenterRow, count > 1 else { return }
                                didCenterRow = true
                                let mid = playlists[count / 2].id
                                DispatchQueue.main.async {
                                    proxy.scrollTo(mid, anchor: .center)
                                }
                            }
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
                            sourceFrame: shelfFrames[sel.id]
                                ?? CGRect(x: centerX,
                                          y: geo.size.height / 2 - sleeveH / 2,
                                          width: ShelfGeometry.pitch(height: sleeveH),
                                          height: sleeveH),
                            tilt: gyro.tilt,
                            targetSide: hSize == .regular ? 360 : 300,
                            screenCenterX: centerX,
                            onPlay: { self.vm.play(playlist: sel, startingAt: nil) },
                            onFinished: { self.selected = nil })
                    }
                }
                .coordinateSpace(name: kShelfSpace)
                .onPreferenceChange(SleeveFrameKey.self) { frames in
                    shelfFrames = frames
                }
            }
            .navigationTitle("Your Playlists")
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
