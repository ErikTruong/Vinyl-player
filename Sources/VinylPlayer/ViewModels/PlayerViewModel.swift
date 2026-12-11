import Foundation
import SwiftUI
import UIKit

@MainActor
final class PlayerViewModel: ObservableObject {
    // Published playback state
    @Published var track: Track?
    @Published var isPlaying = false
    @Published var hasSession = false
    @Published var deviceName: String?
    @Published var statusMessage: String?

    /// Upcoming tracks from GET /me/player/queue (v0.2 queue feature).
    /// NOTE: on free accounts this is often EMPTY during playback — use
    /// `upNextItems`, which falls back to the playing context (v0.3).
    @Published var queueItems: [Track] = []

    /// The /me/player context (playlist/album that is currently playing).
    @Published var context: PlayerContext?

    /// Tracks of the playing context, fetched as the Up Next fallback when the
    /// queue endpoint comes back empty (free accounts).
    @Published var contextItems: [Track] = []

    // Progress
    @Published var progressMs: Int = 0
    @Published var durationMs: Int = 1
    var scrubPreviewMs: Int?          // set while the user drags the needle
    private var lastSample = Date()

    // Vinyl spin accumulator (degrees, monotonic while playing)
    private var spinBaseAngle: Double = 0
    private var spinBaseDate = Date()

    private var pollTask: Task<Void, Never>?
    private var pollPauseUntil = Date()      // 429 backoff gate
    private var lastQueueFetch = Date.distantPast
    private var lastLiveSession = Date.distantPast   // last non-204 /me/player
    private var lastContextFetch: String?    // context URI we last pulled tracks for
    private var lastContextFetchAt = Date.distantPast
    private var statusSetAt = Date.distantPast
    private let auth = AuthManager.shared

    /// Spin direction from Settings (v0.2 customization).
    private var spinSign: Double {
        UserDefaults.standard.string(forKey: "spinDirection") == SpinDirection.reverseKey ? -1 : 1
    }

    var fraction: Double {
        let target = scrubPreviewMs ?? progressMs
        return min(max(Double(target) / Double(max(durationMs, 1)), 0), 1)
    }

    func spinAngle(at date: Date) -> Double {
        guard isPlaying else { return spinBaseAngle }
        return spinBaseAngle + date.timeIntervalSince(spinBaseDate) * 200.0 * spinSign // 33⅓ RPM ≈ 200°/s
    }

    // MARK: - Up Next (v0.3: queue with context fallback)

    /// True when the queue actually contains the current track (i.e. it is a
    /// usable Up Next source, not stale leftovers).
    private var queueHasCurrent: Bool {
        guard let id = track?.id else { return false }
        return queueItems.contains { $0.id == id }
    }

    /// v0.3.2: tracks the user queued from Search/long-press. Free accounts
    /// often don't reflect queueAdd in GET /me/player/queue, so we track them
    /// locally and show them immediately; entries drop when they become the
    /// current track.
    @Published var locallyQueued: [Track] = []

    /// Adds that couldn't be POSTed yet (device asleep) — flushed on the next
    /// live sample (v0.3.5).
    private var pendingQueueAdds: [Track] = []

    /// The single Up Next source consumed by QueueView, UpNextPanel and
    /// MiniQueueStrip: locally-queued songs first (Spotify plays those
    /// before the context's next track), then the real queue when it knows
    /// the current track, else the playing playlist/album's tracks.
    var upNextItems: [Track] {
        let base = rotateToCurrent(upNextSource)
        let curID = track?.id
        let pending = locallyQueued.filter { $0.id != curID }
        let pendingIDs = Set(pending.map(\.id))
        var out: [Track] = []
        if let head = base.first, head.id == curID { out.append(head) }
        out.append(contentsOf: pending)
        out.append(contentsOf: base.filter { $0.id != curID && !pendingIDs.contains($0.id) })
        return out
    }

    /// Same source WITHOUT rotation (UpNextPanel "Playlist" mode).
    var upNextSource: [Track] {
        if !queueItems.isEmpty && queueHasCurrent { return queueItems }
        if !contextItems.isEmpty { return contextItems }
        return queueItems
    }

    private func rotateToCurrent(_ items: [Track]) -> [Track] {
        guard let id = track?.id,
              let idx = items.firstIndex(where: { $0.id == id })
        else { return items }
        return Array(items[idx...])
    }

    // MARK: - Lifecycle

    func startPolling() {
        pollTask?.cancel()
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.sample()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stopPolling() { pollTask?.cancel(); pollTask = nil }

    private func sample() async {
        guard Date() >= pollPauseUntil else { return }   // honoring Retry-After
        do {
            let token = try await auth.currentToken()
            let state = try await SpotifyService(token: token).playerState()
            guard !Task.isCancelled else { return }

            let wasPlaying = isPlaying
            let angleNow = spinAngle(at: Date())   // capture BEFORE isPlaying mutates
            var trackChanged = false
            if let s = state {
                hasSession = true
                lastLiveSession = Date()
                isPlaying = s.isPlaying
                deviceName = s.device?.name
                context = s.context
                if let item = s.item, item.id != track?.id {
                    track = item
                    durationMs = max(item.durationMs, 1)
                    trackChanged = true
                    // A locally-queued song just started — it is no longer pending.
                    locallyQueued.removeAll { $0.id == item.id }
                }
                if let p = s.progressMs { progressMs = p }
                lastSample = Date()
            } else if hasSession, Date().timeIntervalSince(lastLiveSession) < 90 {
                // v0.3.2: free mobile Spotify returns 204 a few seconds after
                // PAUSE even though the app is still open. Keep the last track
                // on screen (paused) instead of dropping to the dead panel;
                // the play button escalates to context-restart if needed.
                isPlaying = false
            } else {
                hasSession = false
                isPlaying = false
                track = nil
                queueItems = []
                context = nil
                contextItems = []
                lastContextFetch = nil
                locallyQueued = []
                pendingQueueAdds = []
            }
            if wasPlaying != isPlaying {
                spinBaseAngle = angleNow
                spinBaseDate = Date()
            }
            // Queue: refresh on track change, otherwise at most every 10 s.
            if hasSession, trackChanged || Date().timeIntervalSince(lastQueueFetch) > 10 {
                await refreshQueue()
            }
            // v0.3: free accounts get an empty queue — fill Up Next from the
            // playing playlist/album context instead.
            if hasSession {
                await refreshContextTracksIfNeeded()
            }
            if trackChanged {
                // Warm the artwork cache for the next few tracks so the vinyl
                // label swaps instantly (v0.3.1: covers appeared slowly).
                for t in upNextItems.prefix(3) {
                    if let u = t.artworkURL { ImageLoader.shared.load(u) }
                }
            }
            // v0.3.5: device woke up — flush queue adds parked while asleep.
            if hasSession, isPlaying, !pendingQueueAdds.isEmpty {
                let parked = pendingQueueAdds
                pendingQueueAdds = []
                let svc = SpotifyService(token: token)
                for t in parked {
                    do { try await svc.queueAdd(uri: t.uri) }
                    catch {
                        locallyQueued.removeAll { $0.id == t.id }
                        setStatus("Couldn't queue “\(t.name)” — try again")
                    }
                }
            }
            // Friendly errors stay visible ~8 s, then clear themselves.
            if statusMessage != nil, Date().timeIntervalSince(statusSetAt) > 8 {
                statusMessage = nil
            }
        } catch SpotifyError.unauthorized {
            setStatus("Spotify session expired — sign in again.")
            auth.signOut()   // dead token: return to login instead of polling forever
        } catch SpotifyError.rateLimited(let retry) {
            pollPauseUntil = Date().addingTimeInterval(retry)
        } catch {
            // transient network/API hiccup — keep last state, don't spam the UI
        }
    }

    /// Fetch the playing context's tracks when the queue can't describe Up
    /// Next. Re-fetches only when the context URI changes or the list is empty.
    private func refreshContextTracksIfNeeded() async {
        guard let ctx = context,
              let id = ctx.spotifyID,
              ctx.isPlaylist || ctx.isAlbum,
              queueItems.isEmpty || !queueHasCurrent
        else { return }
        // Same context: retry at most every 30 s (covers empty/failing lists).
        if id == lastContextFetch, Date().timeIntervalSince(lastContextFetchAt) < 30 { return }
        lastContextFetch = id
        lastContextFetchAt = Date()
        do {
            let svc = SpotifyService(token: try await auth.currentToken())
            let items = ctx.isPlaylist
                ? try await svc.playlistItems(id)
                : try await svc.albumItems(id)
            guard !Task.isCancelled else { return }
            contextItems = items
        } catch {
            // transient — the 30 s gate above allows a retry later
        }
    }

    // MARK: - Derived progress

    /// Smoothed progress for the needle between polls.
    func liveProgressMs(at date: Date) -> Int {
        if let s = scrubPreviewMs { return s }
        guard isPlaying else { return progressMs }
        return min(progressMs + Int(date.timeIntervalSince(lastSample) * 1000), durationMs)
    }

    // MARK: - Actions

    func togglePlay() {
        let wasPlaying = isPlaying
        spinBaseAngle = spinAngle(at: Date()); spinBaseDate = Date()
        isPlaying.toggle()
        if wasPlaying {
            Task { await run { try await $0.pause() } }
            return
        }
        // Resume ladder (v0.3.4):
        // 1) plain resume — works while the device lease lives (~10 s after pause)
        // 2) context restart — device registered but session gone
        // 3) deep-link into Spotify with the last context URI: no API can wake
        //    a deregistered device, but spotify:playlist:… makes Spotify
        //    LAUNCH AND PLAY it; polling re-attaches within seconds.
        Task {
            await run { svc in
                do {
                    try await svc.play(uri: nil)
                    return
                } catch SpotifyError.noActiveDevice, SpotifyError.restrictionViolated {}
                if let ctx = self.context?.uri {
                    do {
                        try await svc.play(contextURI: ctx)
                        return
                    } catch SpotifyError.noActiveDevice, SpotifyError.restrictionViolated {}
                }
                self.setStatus("Waking Spotify…")
                self.wakeSpotify()
            }
        }
    }

    /// Deep-link into the Spotify app at the paused track (starts that song,
    /// not the playlist's first track); falls back to the context, the web
    /// player, then a bare app launch.
    private func wakeSpotify() {
        if let uri = track?.uri ?? context?.uri, let link = URL(string: uri) {
            UIApplication.shared.open(link) { opened in
                if !opened, let web = Self.webFallback(for: uri) {
                    UIApplication.shared.open(web)
                }
            }
        } else if let app = URL(string: "spotify-open://") {
            UIApplication.shared.open(app)
        }
    }

    private static func webFallback(for uri: String) -> URL? {
        let parts = uri.split(separator: ":")
        guard parts.count >= 3 else { return nil }
        return URL(string: "https://open.spotify.com/\(parts[1])/\(parts[2])")
    }

    func next() { Task { await run { try await $0.next() } } }
    func previous() { Task { await run { try await $0.previous() } } }

    func play(uri: String) {
        Task { await run { try await $0.play(uri: uri) } }
    }

    /// Tap-to-play from the queue / Up Next panels.
    func playFromQueue(uri: String) { play(uri: uri) }

    /// POST /me/player/queue — the free-account-friendly way to add a song.
    /// v0.3.5: optimistic — the song appears in Up Next immediately; if the
    /// API rejects it we roll back. If the device lease is dead (no session),
    /// the add is parked and flushed automatically once playback returns.
    func queueAdd(track: Track) {
        if !locallyQueued.contains(where: { $0.id == track.id }) {
            locallyQueued.append(track)
            if locallyQueued.count > 30 { locallyQueued.removeFirst() }
        }
        Task {
            do {
                let token = try await auth.currentToken()
                try await SpotifyService(token: token).queueAdd(uri: track.uri)
            } catch SpotifyError.noActiveDevice {
                if !pendingQueueAdds.contains(where: { $0.id == track.id }) {
                    pendingQueueAdds.append(track)
                }
                setStatus("Spotify is asleep — “\(track.name)” will be queued when it wakes")
            } catch {
                locallyQueued.removeAll { $0.id == track.id }
                setStatus(error.localizedDescription)
            }
        }
    }

    /// Start a playlist/album context on the active device (no device_id —
    /// Spotify routes it). Works on free accounts, unlike single-track play.
    func play(contextUri: String) {
        Task { await run { try await $0.play(contextURI: contextUri) } }
    }

    /// Pull GET /me/player/queue; keeps the previous list on transient errors.
    func refreshQueue() async {
        lastQueueFetch = Date()
        guard hasSession else { queueItems = []; return }
        do {
            let token = try await auth.currentToken()
            let items = try await SpotifyService(token: token).playerQueue()
            guard !Task.isCancelled else { return }
            queueItems = items
        } catch {
            // transient — keep last known queue
        }
    }

    func play(playlist: Playlist, startingAt trackURI: String?) {
        Task { await run { try await $0.play(contextURI: playlist.uri, offsetTrackURI: trackURI) } }
    }

    var scrubbing: Bool { scrubPreviewMs != nil }

    func beginScrub(atMs ms: Int) { scrubPreviewMs = ms; objectWillChange.send() }
    func updateScrub(atMs ms: Int) { scrubPreviewMs = ms; objectWillChange.send() }

    func endScrub() {
        let target = scrubPreviewMs
        scrubPreviewMs = nil
        guard let target else { return }
        progressMs = target          // optimistic needle position
        lastSample = Date()
        Task { await run { try await $0.seek(toMs: target) } }
    }

    // MARK: - Plumbing

    private func setStatus(_ message: String?) {
        statusMessage = message
        statusSetAt = Date()
    }

    private func run(_ action: @escaping (SpotifyService) async throws -> Void) async {
        do {
            let token = try await auth.currentToken()
            try await action(SpotifyService(token: token))
            try? await Task.sleep(nanoseconds: 350_000_000)
            await sample()
        } catch SpotifyError.noActiveDevice {
            setStatus(SpotifyError.noActiveDevice.errorDescription)
        } catch SpotifyError.premiumRequired {
            setStatus(SpotifyError.premiumRequired.errorDescription)
        } catch SpotifyError.restrictionViolated {
            setStatus(SpotifyError.restrictionViolated.errorDescription)
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            await sample()   // device may have woken up in the meantime
        } catch SpotifyError.unauthorized {
            setStatus(SpotifyError.unauthorized.errorDescription)
            auth.signOut()
        } catch {
            setStatus(error.localizedDescription)
        }
    }
}
