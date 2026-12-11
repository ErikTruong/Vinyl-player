import SwiftUI

// MARK: - Full-screen queue (Queue tab)

struct QueueView: View {
    @EnvironmentObject var vm: PlayerViewModel

    var body: some View {
        NavigationStack {
            List {
                ForEach(vm.queueItems) { track in
                    let isCurrent = track.id == vm.track?.id
                    Button { vm.playFromQueue(uri: track.uri) } label: {
                        HStack(spacing: 12) {
                            ArtworkView(url: track.album.bestImage)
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
                    .listRowBackground(
                        RoundedRectangle(cornerRadius: 10)
                            .fill(isCurrent ? Color.orange.opacity(0.14) : Color.clear)
                    )
                }
            }
            .overlay {
                if vm.queueItems.isEmpty {
                    Text("Queue is empty — play something in Spotify first")
                        .foregroundStyle(.secondary)
                }
            }
            .navigationTitle("Queue")
            .refreshable { await vm.refreshQueue() }
            .task { await vm.refreshQueue() }
        }
    }
}

// MARK: - Up Next side panel (unfolded player, right ¼ column)

struct UpNextPanel: View {
    @ObservedObject var vm: PlayerViewModel
    @State private var mode = 0   // 0 = Queue, 1 = Playlist (default Queue)

    /// Queue mode: upcoming order starting at the current track.
    /// Playlist mode: full context list in original order — approximated with
    /// queueItems in original order while context tracks are unavailable.
    private var displayItems: [Track] {
        let items = vm.queueItems
        guard !items.isEmpty else { return [] }
        if mode == 0 {
            if let idx = items.firstIndex(where: { $0.id == vm.track?.id }) {
                return Array(items[idx...])
            }
            return items
        }
        return items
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
                        Button { vm.playFromQueue(uri: track.uri) } label: {
                            HStack(spacing: 8) {
                                ArtworkView(url: track.album.bestImage)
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
        }
    }
}

// MARK: - Mini-queue strip (folded player, trailing edge — mockup v16/v17)

struct MiniQueueStrip: View {
    @ObservedObject var vm: PlayerViewModel

    /// Next tracks after the current one (mockup shows ~6 upcoming).
    private var nextItems: [Track] {
        let items = vm.queueItems
        guard !items.isEmpty else { return [] }
        if let idx = items.firstIndex(where: { $0.id == vm.track?.id }) {
            return Array(items.dropFirst(idx + 1).prefix(8))
        }
        return Array(items.prefix(8))
    }

    var body: some View {
        ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 8) {
                ForEach(nextItems) { track in
                    Button { vm.playFromQueue(uri: track.uri) } label: {
                        VStack(spacing: 3) {
                            ArtworkView(url: track.album.bestImage)
                                .frame(width: 56, height: 56)
                                .clipShape(RoundedRectangle(cornerRadius: 10))
                            Text(track.name)
                                .font(.system(size: 9))
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                                .lineLimit(2)
                        }
                        .frame(width: 66)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 4)
        }
        .frame(width: 70)
        .frame(maxHeight: 216)
    }
}
