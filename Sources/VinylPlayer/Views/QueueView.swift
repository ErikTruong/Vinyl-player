import SwiftUI

// MARK: - Full-screen queue (Queue tab)

struct QueueView: View {
    @EnvironmentObject var vm: PlayerViewModel
    @State private var addToPlaylistTrack: Track?

    var body: some View {
        // v0.6.25 audit R3: read the memoized list ONCE per body — the
        // ForEach and the empty-state overlay each accessed vm.upNextItems,
        // rebuilding the memo key (string joins over 244 ids) twice.
        let items = vm.upNextItems
        NavigationStack {
            List {
                // v0.3: upNextItems falls back to the playing playlist/album
                // when /me/player/queue is empty (common on free accounts).
                ForEach(items) { track in
                    let isCurrent = track.id == vm.track?.id
                    Button { vm.playFromQueueAnimated(track) } label: {
                        HStack(spacing: 12) {
                            ArtworkView(url: track.artworkURL, targetPx: 160)
                                .frame(width: 46, height: 46)
                                .clipShape(RoundedRectangle(cornerRadius: 6))
                            VStack(alignment: .leading, spacing: 2) {
                                Text((isCurrent ? "▶ " : "") + track.name)
                                    .lineLimit(1)
                                    .foregroundStyle(isCurrent ? Color.orange : Color.primary)
                                Text(track.artistNames)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Text(mmss(track.durationMs))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .monospacedDigit()
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .trackActions(track) { addToPlaylistTrack = $0 }
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(isCurrent ? Color.orange.opacity(0.14) : Color.clear)
                    )
                }
            }
            .overlay {
                if items.isEmpty {
                    Text("Nothing queued — start a playlist from the Playlists tab")
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal)
                }
            }
            .navigationTitle("Queue")
            .scrollContentBackground(.hidden)   // v0.6.2: show the shared tint
            .tintedBackground()                 // v0.6.2: same background as the player
            .refreshable { await vm.refreshQueue() }
            .task { await vm.refreshQueue() }
            .sheet(item: $addToPlaylistTrack) { track in
                AddToPlaylistSheet(track: track)
            }
        }
    }
}

// MARK: - Up Next side panel (unfolded player, right ¼ column)

struct UpNextPanel: View {
    @ObservedObject var vm: PlayerViewModel
    @State private var mode = 0   // 0 = Queue, 1 = Playlist (default Queue)
    @State private var addToPlaylistTrack: Track?

    /// Queue mode: upcoming order starting at the current track (real queue
    /// + local adds via vm.upNextItems). Playlist mode: the playing
    /// playlist/album's own track list, unrotated (v0.3.8 — no longer mirrors
    /// the queue).
    private var displayItems: [Track] {
        mode == 0 ? vm.upNextItems : vm.contextItems
    }

    var body: some View {
        VStack(spacing: 8) {
            Picker("", selection: $mode) {
                Text("Queue").tag(0)
                Text("Playlist").tag(1)
            }
            .pickerStyle(.segmented)
            .labelsHidden()

            Text("Up Next")
                .font(.system(size: 11, weight: .bold))
                .tracking(1.4)
                .foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)

            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(displayItems) { track in
                        let isCurrent = track.id == vm.track?.id
                        Button { vm.playFromQueueAnimated(track) } label: {
                            HStack(spacing: 8) {
                                ArtworkView(url: track.artworkURL, targetPx: 128)
                                    .frame(width: 38, height: 38)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 2) {
                                    Text((isCurrent ? "▶ " : "") + track.name)
                                        .font(.system(size: 12, weight: .semibold))
                                        .lineLimit(1)
                                        .foregroundStyle(isCurrent ? Color.orange : Color.primary)
                                    Text(track.artistNames)
                                        .font(.system(size: 10))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 4)
                                Text(mmss(track.durationMs))
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .monospacedDigit()
                            }
                            .padding(6)
                            .background(
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(isCurrent ? Color.orange.opacity(0.14) : Color.clear)
                            )
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .trackActions(track) { addToPlaylistTrack = $0 }
                    }
                }
            }

            TimelineView(.periodic(from: .now, by: 1)) { _ in
                Text(mmss(vm.liveProgressMs(at: Date())) + " / " + mmss(vm.durationMs))
                    .font(.system(size: 11))
                    .foregroundStyle(.secondary)
                    .monospacedDigit()
                    .frame(maxWidth: .infinity, alignment: .center)
            }
            .sheet(item: $addToPlaylistTrack) { track in
                AddToPlaylistSheet(track: track)
            }
        }
    }
}

// MARK: - Folded queue strip (v0.4 folded portrait: horizontal, above the vinyl — mockup v18 .qstrip/.qcard)

struct QueueStrip: View {
    @ObservedObject var vm: PlayerViewModel

    /// upNextItems starts at the current track; cap the strip at ~20 cards.
    private var items: [Track] { Array(vm.upNextItems.prefix(20)) }

    var body: some View {
        // v0.6.25 audit R5: bind the computed list once per body (was read
        // twice: empty-check + ForEach).
        let visible = items
        // v0.4 review (M1): collapse entirely when there's nothing queued —
        // no floating "UP NEXT" caption above the vinyl with no session.
        if visible.isEmpty {
            EmptyView()
        } else {
        VStack(alignment: .leading, spacing: 2) {
            Text("UP NEXT")
                .font(.system(size: 10, weight: .bold))
                .tracking(1.6)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(visible) { track in
                        let isCurrent = track.id == vm.track?.id
                        Button { vm.playFromQueueAnimated(track) } label: {
                            VStack(spacing: 3) {
                                ArtworkView(url: track.artworkURL, targetPx: 192)
                                    .frame(width: 56, height: 56)
                                    .clipShape(RoundedRectangle(cornerRadius: 10))
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10)
                                            .stroke(isCurrent ? Color.orange : Color.white.opacity(0.14),
                                                    lineWidth: isCurrent ? 2 : 1)
                                    )
                                Text((isCurrent ? "▶ " : "") + track.name)
                                    .font(.system(size: 9))
                                    .foregroundStyle(isCurrent ? Color.orange : Color.secondary)
                                    .lineLimit(1)
                            }
                            .frame(width: 64)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
            }
        }
        }
    }
}

// MARK: - Folded queue column (v0.4 folded landscape: vertical, right of the vinyl — mockup v18 .qcol/.qrow)

struct QueueColumn: View {
    @ObservedObject var vm: PlayerViewModel

    private var items: [Track] { Array(vm.upNextItems.prefix(20)) }

    var body: some View {
        // v0.6.25 audit R5: bind once per body (was read twice).
        let visible = items
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                ForEach(visible) { track in
                    let isCurrent = track.id == vm.track?.id
                    Button { vm.playFromQueueAnimated(track) } label: {
                        HStack(spacing: 8) {
                            ArtworkView(url: track.artworkURL, targetPx: 128)
                                .frame(width: 36, height: 36)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(track.name)
                                    .font(.system(size: 11, weight: .bold))
                                    .foregroundStyle(isCurrent ? Color.orange : Color.primary)
                                    .lineLimit(1)
                                Text(track.artistNames)
                                    .font(.system(size: 9))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 0)
                        }
                        .padding(5)
                        .background(
                            RoundedRectangle(cornerRadius: 10)
                                .fill(isCurrent ? Color.orange.opacity(0.16) : Color.clear)
                        )
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(8)
        }
    }
}
