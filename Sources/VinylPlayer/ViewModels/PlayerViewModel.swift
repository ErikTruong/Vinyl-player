import Foundation
import SwiftUI
import UIKit
import Combine

/// v0.6.5 (mockup v23): phases of the song-change choreography driven by
/// PlayerViewModel.intermission. VinylStage maps each phase to a visual:
/// armLift = arm parks (0.35 s), rolling = both records roll (0.7 s),
/// armDrop = arm returns (0.4 s), idle = single record as before.
enum SwapPhase: Equatable {
    case idle
    case armLift
    case rolling
    case armDrop
}

@MainActor
final class PlayerViewModel: ObservableObject {
    /// v0.6.11: single app-wide instance (VinylPlayerApp injects THIS into
    /// the environment). Action-only views reference it directly without
    /// @EnvironmentObject so playback publishes don't re-render them.
    static let shared = PlayerViewModel()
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

    /// v0.5.7: shuffle state from /me/player — drives the new shuffle button
    /// and is echoed back in every context play so queue taps stop silently
    /// resetting it.
    @Published var shuffle = false
    /// v0.5.9: Smart Shuffle (shuffle_mode=smart). NOT reported by
    /// /me/player — app-local state, re-applied after every context play.
    @Published var shuffleSmart = false

    /// v0.6.5 (mockup v23): song-change choreography phase. VinylStage
    /// renders the two-record wheel roll whenever this is not .idle.
    @Published var swapPhase: SwapPhase = .idle
    /// true = next (old record rolls off toward the LEFT), false = previous.
    @Published var swapForward = true
    /// Snapshot of the OUTGOING track taken when the swap starts, so the
    /// rolling-off record keeps the OLD artwork even after the poller
    /// advances `track` mid-roll.
    @Published var swapOutgoing: Track?
    /// v0.6.7: PREDICTED incoming track, snapshotted with swapOutgoing. The
    /// poller only notices the skip after the roll ends, so binding the
    /// incoming record to live `track` showed the OLD cover (owner report).
    /// Same sources skip() consumes: Up Next successor (forward), play
    /// history (backward). VinylStage prefers the live track once the
    /// poller has actually advanced past swapOutgoing.
    @Published var swapIncoming: Track?

    /// Tracks of the playing context, fetched as the Up Next fallback when the
    /// queue endpoint comes back empty (free accounts).
    @Published var contextItems: [Track] = []

    // Progress
    // v0.6.25 audit R1: was @Published — NO view reads it raw (every
    // consumer goes through liveProgressMs inside a TimelineView), so the
    // 1 Hz publish was a pure invalidation storm: every observing view incl.
    // the hidden 244-row queue re-rendered every second. Plain var +
    // explicit objectWillChange.send() at the writes that need an immediate
    // redraw (endScrub, sign-out wipe) — same pattern as scrubPreviewMs.
    var progressMs: Int = 0
    @Published var durationMs: Int = 1
    var scrubPreviewMs: Int?          // set while the user drags the needle
    private var lastSample = Date()

    // Vinyl spin accumulator (degrees, monotonic while playing)
    private var spinBaseAngle: Double = 0
    private var spinBaseDate = Date()

    private var pollTask: Task<Void, Never>?
    private var pollPauseUntil = Date()      // 429 backoff gate
    /// v0.5.5: one playback command at a time. Rapid skip/queue taps used to
    /// pile up PUT/POSTs; Spotify then stalls playback for a moment ("pauses
    /// the command like an ad"). Taps arriving mid-command are dropped.
    private var commandInFlight = false
    /// v0.5.6: recently played tracks (oldest first) — powers the previous()
    /// fallback when Spotify's previous no-ops on a context-less player.
    private var playHistory: [Track] = []
    /// v0.5.6 review #20 m1: the backward fallback's track change must not
    /// re-append the displaced track, or repeated "previous" ping-pongs
    /// A↔B instead of walking back through history.
    private var suppressHistoryAppend = false
    /// v0.5.7 continuation watchdog: a track that ENDED (paused at ~end) on a
    /// context-less player never advances (owner: "the song is the only song
    /// that plays after finishing"). We watch for it and skip ourselves.
    private var endedWatchStart: Date?
    private var endedHandledFor: String?
    /// v0.5.8: when playback was last live — a stop at ~0:00 right after
    /// playing means the track ENDED with its progress reset (context-less
    /// players report progress_ms ≈ 0 at the end, owner's "stuck on that
    /// song, play restarts it" case).
    private var lastWasPlayingAt = Date.distantPast
    /// v0.5.8 review #27 F2: last progress seen while playback was live —
    /// a TRUE end-reset passes through the end region while playing; a
    /// pause-at-0:00 never does. Discriminates the two for endedByReset.
    private var lastProgressWhilePlaying = 0
    private var lastQueueFetch = Date.distantPast
    private var lastLiveSession = Date.distantPast   // last non-204 /me/player
    private var lastContextFetch: String?    // context URI we last pulled tracks for
    private var lastContextFetchAt = Date.distantPast
    /// The context URI the current `contextItems` actually belong to
    /// (review 8 minor 1) — guards playFromQueue against pairing a new
    /// context with a stale track list after a switch to mix/radio.
    private var contextItemsURI: String?
    private var statusSetAt = Date.distantPast
    private let auth = AuthManager.shared
    private var cancellables = Set<AnyCancellable>()

    /// v0.6.20: with the 90 s session-death reset gone (a 204 no longer means
    /// "dead"), sign-out is the ONLY event that must wipe the display —
    /// otherwise the previous user's track/queue would sit on screen after
    /// signing out and back in (the VM is a singleton).
    private init() {
        auth.$isSignedIn
            .receive(on: RunLoop.main)
            .sink { [weak self] signedIn in
                // Hop through the main actor: the sink closure is not
                // MainActor-isolated and the VM is @MainActor.
                Task { @MainActor [weak self] in
                    guard let self, !signedIn,
                          self.hasSession || self.track != nil
                            || !self.contextItems.isEmpty
                            // review #100 F1: queue adds can exist with no
                            // session (queueAdd parks while device is dead)
                            || !self.locallyQueued.isEmpty
                            || !self.pendingQueueAdds.isEmpty
                            || self.contextItemsURI != nil
                            || self.playOrderKeyFull != nil else { return }
                    self.hasSession = false
                    self.isPlaying = false
                    self.track = nil
                    self.queueItems = []
                    self.context = nil
                    self.contextItems = []
                    self.contextItemsURI = nil
                    self.lastContextFetch = nil
                    self.locallyQueued = []
                    self.pendingQueueAdds = []
                    self.primedAhead = []
                    self.playOrder = []
                    self.playOrderKeyFull = nil
                    self.playOrderBase = nil
                    // v0.6.24 (review #103 follow-up): the Up Next memo must
                    // die with the account too — a stale memo could otherwise
                    // flash the previous user's list before the first sample.
                    self.upNextKey = nil
                    self.upNextValue = []
                    // review #100 F2/F6: previous user's history must not
                    // survive into the next account (skip-back would replay
                    // it), and the status line must not linger on login.
                    self.playHistory = []
                    self.progressMs = 0
                    self.objectWillChange.send()   // v0.6.25 R1: plain var now
                    self.durationMs = 1
                    self.statusMessage = nil
                }
            }
            .store(in: &cancellables)
    }

    /// Spin direction from Settings (v0.2 customization).
    /// v0.6.10 efficiency: spinAngle() runs 1–4× per animation frame inside
    /// the TimelineView clock — reading UserDefaults per frame was pure waste.
    /// Cached here and refreshed once per poll tick (sample() top); a spin-
    /// direction change in Settings takes effect within 1 s, imperceptible.
    private var cachedSpinSign: Double = SettingsStore.shared.spinSign

    // v0.6.25 audit R9: dead code removed — `var fraction` had zero callers
    // (VinylStage computes its own progress fraction locally).

    func spinAngle(at date: Date) -> Double {
        guard isPlaying else { return spinBaseAngle }
        return spinBaseAngle + date.timeIntervalSince(spinBaseDate) * 200.0 * cachedSpinSign // 33⅓ RPM ≈ 200°/s
    }

    // MARK: - Up Next (v0.3: queue with context fallback)

    /// v0.3.2: tracks the user queued from Search/long-press. The queue API
    /// doesn't always reflect adds promptly, so we track them locally and show
    /// them immediately; entries drop when they become the current track.
    @Published var locallyQueued: [Track] = []

    /// Adds that couldn't be POSTed yet (device asleep) — flushed on the next
    /// live sample (v0.3.5).
    private var pendingQueueAdds: [Track] = []

    // MARK: v0.6.16 — app-owned shuffle order (owner: "queue shows 1,2,3 but
    // plays song N"). Spotify's server-side shuffle order is unknowable via
    // the API, so a displayed Up Next could never match reality. The APP now
    // owns the order: a stable per-context shuffle (playOrder) drives the
    // display AND playback — /next consumes the primed queue head, and the
    // queue endpoint is kept primed with the next tracks so NATURAL ENDS land
    // on the displayed successor too (queued items play FIFO before context
    // continuation; Premium-only endpoint, silently skipped on failure).
    private var playOrder: [Track] = []
    private var playOrderBase: String?     // context URI the order was built for
    private var playOrderKeyFull: String?  // ctx|count — rebuild trigger
    private var playOrderSalt = ""         // fresh per context → new order per session
    /// Tracks we POSTed to /me/player/queue that have not played yet (FIFO).
    private var primedAhead: [Track] = []
    /// Review #90 nit: two primeQueue calls (track-change sample + shuffle
    /// toggle success) can interleave at their awaits and both snapshot an
    /// empty window → same track queued TWICE → plays twice, and there is
    /// no queue-remove API. Serialize priming.
    private var primeInFlight = false

    /// Build (or rebuild) the stable shuffle order for the current context.
    /// Deterministic per (context, salt, count) so the memoized upNextItems
    /// key (ctxURI + ctxCount) fully covers it.
    private func ensurePlayOrder() {
        guard shuffle, let ctx = context?.uri,
              contextItemsURI == ctx, !contextItems.isEmpty else { return }
        let key = ctx + "|\(contextItems.count)"
        if key == playOrderKeyFull { return }
        if playOrderBase != ctx {
            playOrderSalt = String(UUID().uuidString.prefix(8))
            playOrderBase = ctx
        }
        var list = contextItems
        var rng = SeededRNG(seed: ctx + ":" + playOrderSalt)
        list.shuffle(using: &rng)
        playOrder = list
        playOrderKeyFull = key
    }

    /// Keep exactly 2 playOrder successors queued in Spotify so both skip
    /// (/next → queue head) and natural end (queue head plays) follow the
    /// displayed order. Anchor AFTER the last primed track so interleaved
    /// user adds don't cause double-queues. No queue-remove API exists, so
    /// the window stays small; failures (asleep/429) retry on next change.
    private func primeQueue() async {
        guard shuffle, hasSession, isPlaying, !playOrder.isEmpty,
              let curID = track?.id, !primeInFlight else { return }
        primeInFlight = true
        defer { primeInFlight = false }
        let anchorID = primedAhead.last?.id ?? curID
        guard let ai = playOrder.firstIndex(where: { $0.id == anchorID })
            ?? playOrder.firstIndex(where: { $0.id == curID }) else { return }
        var pos = (ai + 1) % playOrder.count
        let queued = Set(queueItems.map(\.id))
        // v0.6.24 (review #102/#103 follow-up): the prime window wrapped the
        // display cyclically in v0.6.22 but primeQueue still dead-ended at
        // the last index — after the anchor wrapped, Spotify's real queue
        // got no fresh successors and display/playback mismatched by one
        // track until the next change. Prime cyclically too, bounded by one
        // full lap so a fully-queued playlist cannot spin.
        var lap = 0
        while primedAhead.count < 2, lap < playOrder.count {
            let t = playOrder[pos]
            pos = (pos + 1) % playOrder.count
            lap += 1
            if primedAhead.contains(where: { $0.id == t.id })
                || locallyQueued.contains(where: { $0.id == t.id })
                || queued.contains(t.id) { continue }
            do {
                let token = try await auth.currentToken()
                try await SpotifyService(token: token).queueAdd(uri: t.uri)
                primedAhead.append(t)
            } catch { return }   // asleep / rate-limited — retry on next change
        }
    }

    /// The single Up Next source consumed by QueueView, UpNextPanel and the
    /// folded queue strip/column: the REAL queue whenever it says anything
    /// about the FUTURE (v0.3.6 — it often omits the current track, which
    /// used to get the whole list thrown away in favor of playlist order,
    /// mismatching actual skip order), else the playing playlist/album's
    /// tracks as a best guess.
    /// v0.6.18 (owner: "queue disappears ~4 s after the first song starts"):
    /// right after playback begins the endpoint echoes the CURRENT track as
    /// the queue's only entry — no future information.
    /// v0.6.19 (owner: "works longer now, then collapses again"): after the
    /// first track change the array can hold PAST tracks plus the current
    /// one with nothing after it — [prev, current] — still zero future
    /// information, but v0.6.18's "anything beyond current" test was fooled
    /// by the stale prev. The queue is only real when it holds a track
    /// AFTER the current one; when the current track is absent entirely,
    /// the non-empty queue is the v0.3.6 successors-only shape and wins.
    var upNextSource: [Track] {
        if let idx = queueItems.firstIndex(where: { $0.id == track?.id }) {
            if idx + 1 < queueItems.count { return queueItems }
        } else if !queueItems.isEmpty {
            return queueItems
        }
        if !contextItems.isEmpty { return contextItems }
        return queueItems
    }

    /// Up Next list: current track first (if any), then locally-queued adds
    /// (Spotify plays those before the queue's next track), then the real
    /// queue / playlist continuation, deduped.
    /// v0.6.10 efficiency: memoized. This runs a full filter + Set + seeded
    /// shuffle over up to 1000 context tracks, and views re-access it on
    /// every publish (1/s idle, 6.7/s during the truth-wait). The key below
    /// captures EVERY input the computation reads; a hit returns the exact
    /// same array (the seeded shuffle is deterministic). queueIDs is exact
    /// (≤30 items) and queueArt counts how many queue items HAVE artwork —
    /// review #65 F1: the v0.5.5 queue-artwork backfill replaces queueItems
    /// with same-id, art-enriched copies, so ids alone would keep a stale
    /// artless array cached. ctxCount is the contextItems discriminator:
    /// content only changes via full replace (a same-count external playlist
    /// edit is the known, self-healing-on-next-change residual, #65 F2).
    private struct UpNextKey: Equatable {
        let curID: String?
        let shuffle: Bool
        let ctxURI: String?
        let ctxLoaded: String?
        let ctxCount: Int
        let queueIDs: String
        let queueArt: Int
        let pendingIDs: String
        // v0.6.22: realHead reads primedAhead (knownIDs) — a key that omits
        // it can serve a stale value (e.g. a 1-row list computed before the
        // first prime) forever, because priming alone changes no keyed input.
        let primedIDs: String
    }
    private var upNextKey: UpNextKey?
    private var upNextValue: [Track] = []

    var upNextItems: [Track] {
        ensurePlayOrder()   // v0.6.16: order must be fresh BEFORE the memo key
        let key = UpNextKey(
            curID: track?.id,
            shuffle: shuffle,
            ctxURI: context?.uri,
            ctxLoaded: contextItemsURI,
            ctxCount: contextItems.count,
            queueIDs: queueItems.map(\.id).joined(separator: "|"),
            queueArt: queueItems.reduce(0) { $0 &+ ($1.artworkURL == nil ? 0 : 1) },
            pendingIDs: locallyQueued.map(\.id).joined(separator: "|"),
            primedIDs: primedAhead.map(\.id).joined(separator: "|")
        )
        if key == upNextKey { return upNextValue }
        let curID = track?.id
        let pending = locallyQueued.filter { $0.id != curID }
        let pendingIDs = Set(pending.map(\.id))
        var out: [Track] = []
        if let t = track { out.append(t) }
        var rest: [Track]
        // v0.6.16 (owner: "queue shows 1,2,3 but plays song N"): with shuffle
        // ON the app OWNS the order — playOrder is a stable per-context
        // shuffle that also drives playback (skip via /next consuming the
        // primed queue head; natural end via the primed queue). The old
        // per-curID re-seeded guess is gone: it re-shuffled every track
        // change and matched Spotify's hidden server-side order by luck only.
        // Head of the list = the REAL queue as far as the endpoint knows
        // (primed + user adds interleaved in true FIFO), then fresh local
        // adds the endpoint hasn't reported yet, then the playOrder tail.
        if shuffle, !playOrder.isEmpty {
            let knownIDs = Set(primedAhead.map(\.id)).union(pendingIDs)
            let realHead = queueItems.filter { $0.id != curID && knownIDs.contains($0.id) }
            let endpointIDs = Set(queueItems.map(\.id))
            let freshAdds = pending.filter { !endpointIDs.contains($0.id) }
            var tail: [Track]
            let anchorID = realHead.last?.id ?? curID
            // v0.6.22 (owner diagnostics: pool=81 order=81 primed=2 yet
            // upNext=1): the after-anchor slice DEAD-ENDS at the end of
            // playOrder — anchor at/near the last index → tail=[] → the
            // queue collapses to the current row, and primeQueue cannot
            // prime past the end either, so Spotify plays its own order
            // and the collapse persists across changes. A shuffled
            // playlist is a rotation: wrap the tail cyclically
            // (everything except the anchor itself).
            func cyclicTail(after index: Int) -> [Track] {
                Array(playOrder[(index + 1)...]) + Array(playOrder[0..<index])
            }
            if let ai = playOrder.firstIndex(where: { $0.id == anchorID }) {
                // v0.6.16 review #88 M2: a user-queued track can sit BEFORE
                // curID in playOrder (anchor behind us) — its tail would
                // re-introduce the current track. Filter it defensively.
                tail = cyclicTail(after: ai).filter { $0.id != curID }
            } else if let ai = playOrder.firstIndex(where: { $0.id == curID }) {
                tail = cyclicTail(after: ai).filter { $0.id != curID }
            } else {
                tail = playOrder.filter { $0.id != curID }
            }
            rest = realHead + freshAdds + tail
            // v0.6.23 THE ROOT CAUSE (owner diagnostics: order=244, all
            // inputs healthy, upNext=1 — impossible unless rest is thrown
            // away after being built). The old code pre-populated the
            // first-wins dedup set with EVERY id already in rest
            // (Set(rest.map(\.id))), so seen.insert(...) returned
            // inserted=false for every element and the filter dropped ALL
            // of rest — the queue was ALWAYS [current] whenever shuffle
            // was on, present since v0.6.16. The dedup set must start
            // EMPTY: first occurrence inserts (kept), later duplicates
            // fail (dropped).
            var seen = Set<String>()
            rest = rest.filter { seen.insert($0.id).inserted }
            out.append(contentsOf: rest)   // pending already folded in above
        } else {
            rest = rotateToCurrent(upNextSource).filter { $0.id != curID }
            out.append(contentsOf: pending)
            out.append(contentsOf: rest.filter { !pendingIDs.contains($0.id) })
        }
        upNextKey = key
        upNextValue = out
        return out
    }

    /// v0.6.10 efficiency: cheap emptiness test for layout gating
    /// (RootView folded-landscape) — building the full list just to check
    /// `.isEmpty` wasted the whole filter+shuffle. Equivalent because the
    /// filters only ever remove the CURRENT track: with track == nil and
    /// no local adds, every branch of upNextItems reduces to upNextSource.
    var upNextIsEmpty: Bool {
        track == nil && locallyQueued.isEmpty && upNextSource.isEmpty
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
                // v0.6.11 (#68 F1): check WITHOUT binding — `guard let self`
                // would hold a STRONG reference for the whole body incl.
                // the 1 s sleep, pinning the VM and making the exit path
                // unreachable. A bare weak check keeps "exit when the VM is
                // gone" real.
                guard self != nil else { break }
                await self?.sample()
                try? await Task.sleep(nanoseconds: 1_000_000_000)
            }
        }
    }

    func stopPolling() { pollTask?.cancel(); pollTask = nil }

    // v0.6.25 audit C1: coalescing handle. A skip fires sample() from the
    // poller, the intermission truth-wait (150 ms loop) and run()'s delayed
    // follow-up at once — 3–4 concurrent GET /me/player per skip, and two
    // in-flight responses could land out of order and mis-file playHistory.
    // Concurrent callers now await the in-flight fetch instead of starting
    // their own (fresh result either way — it has not been fetched yet).
    private var sampleInFlight: Task<Void, Never>?

    private func sample() async {
        if let existing = sampleInFlight { await existing; return }
        let body = Task { await self.sampleInner() }
        sampleInFlight = body
        defer { sampleInFlight = nil }
        await body.value
    }

    private func sampleInner() async {
        // v0.6.10: spin direction refresh — once per tick instead of once
        // per animation frame (see cachedSpinSign). Before the rate-limit
        // guard so it still tracks Settings while polling is paused.
        cachedSpinSign = SettingsStore.shared.spinSign
        guard Date() >= pollPauseUntil else { return }   // honoring Retry-After
        do {
            let token = try await auth.currentToken()
            let state = try await SpotifyService(token: token).playerState()
            // review #100 F3: a sign-out can land between the await above and
            // this line (stopPolling runs via onChange); a response that
            // arrives in that gap must not resurrect the wiped display.
            guard !Task.isCancelled, auth.isSignedIn else { return }

            let wasPlaying = isPlaying
            let angleNow = spinAngle(at: Date())   // capture BEFORE isPlaying mutates
            var trackChanged = false
            // v0.6.16: natural-end pair for the scratch animation — set when
            // the player advanced on its own (song ended), NOT while our own
            // intermission/skip is driving the change.
            var naturalEndPair: (old: Track, new: Track)? = nil
            if let s = state {
                // v0.6.10 efficiency: @Published fires objectWillChange on
                // EVERY assignment, even of an equal value — so the old
                // unconditional writes re-rendered every subscribing view
                // ~1/s (6.7/s during the truth-wait) while nothing changed.
                // Guarding each write makes a no-change tick publish nothing.
                // lastSample stays unconditional (plain var, no publish;
                // liveProgressMs interpolation depends on it).
                lastLiveSession = Date()
                if !hasSession { hasSession = true }
                if isPlaying != s.isPlaying { isPlaying = s.isPlaying }
                if deviceName != s.device?.name { deviceName = s.device?.name }
                if context != s.context { context = s.context }
                if let item = s.item, item.id != track?.id {
                    if let old = track, !suppressHistoryAppend {
                        playHistory.append(old)
                        if playHistory.count > 50 { playHistory.removeFirst() }
                    }
                    if let old = track, wasPlaying,
                       !intermissionInFlight, !commandInFlight {
                        naturalEndPair = (old, item)
                    }
                    suppressHistoryAppend = false
                    track = item
                    durationMs = max(item.durationMs, 1)
                    trackChanged = true
                    // A locally-queued song just started — it is no longer pending.
                    locallyQueued.removeAll { $0.id == item.id }
                    // v0.6.16: a primed queue track just played (natural end
                    // or /next consuming the queue head) — retire it.
                    if primedAhead.first?.id == item.id { primedAhead.removeFirst() }
                }
                if let p = s.progressMs, p != progressMs { progressMs = p }
                if let sh = s.shuffleState {
                    if sh != shuffle { shuffle = sh }
                    if !sh, shuffleSmart { shuffleSmart = false }   // smart implies shuffle on
                }
                lastSample = Date()
            } else if hasSession {
                // v0.6.20 (owner: "queue collapses mid-song — and music kept
                // playing"; live probe: /me/player 204 for 10+ MINUTES while
                // audio played): a 204 means the CONNECT DEVICE record
                // desynced, not that the session died. The v0.3.2 90 s grace
                // followed by the full reset is exactly the collapse the
                // owner sees — it wiped track, pool and playOrder while the
                // phone was still playing. A persistent 204 is now PAUSED:
                // display, context pool and shuffle order survive until the
                // user resumes (the play button's resume ladder,
                // v0.3.4/v0.5.7, re-registers the device) or signs out.
                // Once the desync is confirmed (>10 s without a live read)
                // the device-queue bookkeeping is genuinely gone — a device
                // re-registration wipes Spotify's queue — so local adds and
                // the primed window are dropped; queueItems is left to
                // refreshQueue (a quick blip that leaves the queue intact
                // keeps the display). pendingQueueAdds survive: v0.3.5
                // retries them on the next live sample.
                if isPlaying { isPlaying = false }
                if Date().timeIntervalSince(lastLiveSession) > 10 {
                    // review #100 F4: entries still in pendingQueueAdds never
                    // reached Spotify and flush on resume — keep them visible
                    // in Up Next; only POSTed adds are genuinely gone (a
                    // device re-registration wipes Spotify's queue).
                    if !locallyQueued.isEmpty {
                        locallyQueued.removeAll { t in
                            !pendingQueueAdds.contains { $0.id == t.id }
                        }
                    }
                    if !primedAhead.isEmpty { primedAhead = [] }
                }
            }
            // v0.6.17 (owner: "cover shows the next song, then goes back to
            // the original, THEN the records roll"): arm the swap overlay in
            // the SAME publish turn as `track = item` above. The intermission
            // Task below starts after several awaits (token/queue/prime), so
            // SwiftUI used to render one frame of the NEW cover on the bare
            // stage before the overlay appeared with the OLD record — the
            // flash. Arming here means the first frame after the change is
            // already the overlay holding the old record; the Task only
            // drives the choreography from here on. Review #93 F1: mirror
            // intermission's guard-1 condition — with scratch disabled or
            // the app backgrounded nothing will animate, and pre-arming
            // anyway would freeze the OLD cover on stage for the duration
            // of the awaits (a regression vs the instant clean swap).
            if let (oldT, newT) = naturalEndPair,
               SettingsStore.shared.scratchEnabled,
               UIApplication.shared.applicationState == .active {
                swapForward = true
                swapOutgoing = oldT
                swapIncoming = newT
                swapPhase = .armLift
                if let art = newT.artworkURL { ImageLoader.shared.load(art) }
            }
            if wasPlaying != isPlaying {
                spinBaseAngle = angleNow
                spinBaseDate = Date()
            }
            // v0.5.7 continuation watchdog: a track that ENDED (paused within
            // 1.5 s of its end) and did not advance within 3 s gets advanced
            // manually — a context-less player (bare-URI plays) sits at the
            // end forever and "play" just replays the same song (owner report).
            // v0.5.8: also treat "stopped at ~0:00 within 10 s of playing" as
            // ended — Spotify resets progress_ms to 0 when a context-less
            // track finishes.
            if isPlaying {
                lastWasPlayingAt = Date()
                lastProgressWhilePlaying = progressMs
            }
            let endedByPosition = progressMs >= durationMs - 1500
            // v0.6.20 review #100 F5: during a persistent-204 desync progress
            // freezes, so a desync that began in the track's last 1.5 s costs
            // one intermission + a silently-failed skip (noActiveDevice,
            // v0.6.14) — deduped by endedHandledFor. Accepted.
            let endedByReset = progressMs < 1000
                && Date().timeIntervalSince(lastWasPlayingAt) < 10
                && lastProgressWhilePlaying >= durationMs - 3000
            if !hasSession || isPlaying || scrubbing || track == nil
                || durationMs <= 3000 || !(endedByPosition || endedByReset) {
                endedWatchStart = nil
                if isPlaying { endedHandledFor = nil }
            } else if let id = track?.id, id != endedHandledFor {
                if let t0 = endedWatchStart, Date().timeIntervalSince(t0) > 3 {
                    endedHandledFor = id
                    endedWatchStart = nil
                    // v0.6.3: natural end routes through the scratch
                    // intermission. Insertion point rationale: this single
                    // skip(forward:) call is where BOTH end flavors
                    // (paused-at-end, progress-reset-at-0) already funnel,
                    // and skip() owns all advance bookkeeping (next() API,
                    // Up Next / playFromQueue fallback, history) — wrapping
                    // HERE duplicates zero logic. The intermission's
                    // pause→scratch→skip→resume covers the "seek 0 of the
                    // advanced track + play" step because skip() starts the
                    // new track itself; resume is a harmless no-op if it
                    // already auto-advanced and is playing.
                    Task { await self.intermission(forward: true) { await self.skip(forward: true) } }
                } else if endedWatchStart == nil {
                    endedWatchStart = Date()
                }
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
                // v0.6.16: keep Spotify's queue primed with the playOrder
                // successors so the NEXT natural end/skip also follows the
                // displayed order.
                if shuffle { await primeQueue() }
            }
            // v0.6.16 (owner: "animation does not play when the song naturally
            // ends"): a track change we did NOT cause routes through the SAME
            // needle-scratch intermission as skip/previous — the incoming
            // track already started, so the action is a no-op and the
            // choreography is pure visuals (lift → roll old→new → drop →
            // resume). External skips (Spotify app, headphones) animate too.
            if let (outgoing, incoming) = naturalEndPair {
                Task { await self.intermission(forward: true, incoming: incoming,
                                               outgoing: outgoing) {} }
            }
            // v0.3.5: device woke up — flush queue adds parked while asleep.
            if hasSession, isPlaying, !pendingQueueAdds.isEmpty {
                let parked = pendingQueueAdds
                pendingQueueAdds = []
                let svc = SpotifyService(token: token)
                // v0.6.25 audit C3: stop at the FIRST failure and re-park
                // the remainder — a dead device or a mid-flush 429 made
                // every remaining POST fail in sequence, silently losing
                // each rollback and spamming the status line.
                for (idx, t) in parked.enumerated() {
                    do { try await svc.queueAdd(uri: t.uri) }
                    catch {
                        locallyQueued.removeAll { $0.id == t.id }
                        setStatus("Couldn’t queue “\(t.name)” — try again")
                        pendingQueueAdds.append(contentsOf: parked.dropFirst(idx + 1))
                        break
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

    /// Fetch the playing context's tracks (playlist/album list — used by the
    /// Playlist panel and as Up Next fallback). Re-fetches when the context
    /// URI changes; throttled to 30 s per URI. v0.3.8: NOT gated on the
    /// queue being empty anymore — that made the Playlist panel show a stale
    /// playlist after switching.
    private func refreshContextTracksIfNeeded() async {
        guard let ctx = context,
              let id = ctx.spotifyID,
              ctx.isPlaylist || ctx.isAlbum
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
            // v0.6.17 review #93 F2: a SUCCESSFUL-BUT-EMPTY fetch must not
            // mark the pool as loaded — contextItemsURI is the "loaded for
            // this context" flag (ensurePlayOrder + Up Next key read it), so
            // claiming it on an empty result starved Up Next to one row with
            // no further retry intent. Empty now keeps the 30 s gate retrying.
            contextItemsURI = items.isEmpty ? nil : ctx.uri
        } catch SpotifyError.rateLimited(let retry) {
            // v0.6.11: same policy as refreshQueue/sample/run — honor
            // Retry-After instead of retrying into a 429.
            pollPauseUntil = Date().addingTimeInterval(retry)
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
                        // v0.5.7: restart AT THE CURRENT TRACK (offset) and
                        // keep shuffle — plain context restart jumped to
                        // track 1 and silently turned shuffle off.
                        try await self.contextPlay(svc, contextURI: ctx,
                                                   offsetTrackURI: self.track?.uri)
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

    func next() { Task { await intermission(forward: true) { await self.skip(forward: true) } } }
    func previous() { Task { await intermission(forward: false) { await self.skip(forward: false) } } }

    // MARK: - v0.6.3 needle-scratch intermission

    private let scratch = ScratchPlayer.shared
    /// One intermission at a time — taps arriving mid-scratch are dropped
    /// (no stacked scratches).
    private var intermissionInFlight = false

    /// v0.6.3 needle-scratch intermission, v0.6.5 restructured into the
    /// mockup-v23 choreography timeline (all v0.6.3 guards kept):
    ///
    ///   t=0      pause Spotify, snapshot the outgoing track, arm lifts off
    ///            the record (0.35 s) and the scratch sound starts — the
    ///            scratch is FIRE-AND-FORGET now (bundled files are 0.7/1.2 s,
    ///            they end inside the window; we no longer await them).
    ///   t=0.35   `action` (the existing skip/advance logic — NOT duplicated
    ///            here) fires: Spotify advances while paused. v0.6.8: the
    ///            ROLL now WAITS FOR THE TRUTH — sample() is polled every
    ///            150 ms (cap 1.2 s) until the player reports the new track,
    ///            so the incoming record always carries the REAL cover from
    ///            its first visible frame (the Up Next guess can be wrong
    ///            under shuffle; the 1 s poller used to land the truth only
    ///            after the roll — owner report). On timeout the v0.6.7
    ///            prediction still covers the visuals.
    ///            then: both records roll simultaneously (0.7 s).
    ///   +0.7     arm drops onto the new record (0.4 s).
    ///   done     swap done → resume play (after `action` completes, so play
    ///            can never race ahead of a slow skip fallback).
    ///
    /// Total pause ≈ 1.45–2.65 s + API latency — a quarter of the ~10 s
    /// device-deregister window. Skips straight to `action` (instant swap,
    /// no animation) when the setting is off or the app is backgrounded.
    /// A scratch failure never blocks the transition — playScratch() just
    /// returns false and the visuals keep rolling.
    func intermission(forward: Bool, incoming: Track? = nil, outgoing: Track? = nil,
                      then action: @escaping () async -> Void) async {
        guard SettingsStore.shared.scratchEnabled,
              UIApplication.shared.applicationState == .active   // main actor: safe here
        else {
            // v0.6.17: sample() pre-arms the overlay the same turn it learns
            // of a natural end; a skipped choreography must release it or the
            // stage stays frozen on the old record. Review #93 note: only
            // when no intermission is in flight — a concurrent one OWNS the
            // swap state (its defer clears it) and must not be blanked here.
            if !intermissionInFlight {
                swapPhase = .idle
                swapOutgoing = nil
                swapIncoming = nil
            }
            await action()
            return
        }
        guard !intermissionInFlight else { return }
        intermissionInFlight = true
        defer {
            intermissionInFlight = false
            swapPhase = .idle          // belt-and-braces: never strand the stage mid-swap
            swapOutgoing = nil
            swapIncoming = nil
        }
        // Freeze the spin NOW (before the pause API round-trip): same
        // optimistic capture togglePlay uses. spinAngle() is constant while
        // isPlaying is false, so both swapping records hold still on the roll.
        spinBaseAngle = spinAngle(at: Date()); spinBaseDate = Date()
        isPlaying = false
        await run { try await $0.pause() }
        swapForward = forward
        // v0.6.16: natural-end callers pass the OUTGOING track explicitly —
        // live `track` already advanced to the new song by the time sample()
        // notices, so the old cover must come from the caller.
        swapOutgoing = outgoing ?? track           // outgoing record keeps the OLD art
        // v0.6.7: predict the INCOMING track so the new record rolls in with
        // the NEW cover from the start — live `track` only advances after the
        // skip round-trip + poll, which lands after the roll is over. Same
        // sources skip() consumes: Up Next successor (forward), play history
        // (backward, history-first). Nil prediction = fall back to live art.
        // v0.6.11.2-diag: queue taps pass the tapped track EXPLICITLY — no
        // guesswork needed, the target is known.
        if let incoming {
            swapIncoming = incoming
        } else if forward {
            let list = upNextItems
            if let idx = list.firstIndex(where: { $0.id == track?.id }),
               idx + 1 < list.count {
                swapIncoming = list[idx + 1]
            }
        } else if let prev = playHistory.last, prev.id != track?.id {
            swapIncoming = prev
        }
        // Warm the artwork cache NOW so the cover is ready when it lands.
        if let art = swapIncoming?.artworkURL { ImageLoader.shared.load(art) }
        swapPhase = .armLift
        let sound = ScratchSounds.lookup(SettingsStore.shared.scratchSound)
        Task { _ = await self.scratch.playScratch(resource: sound.file, volume: sound.volume) }
        try? await Task.sleep(nanoseconds: 350_000_000)   // arm lift
        let actionTask = Task { await action() }         // skip fires while paused
        // v0.6.8: wait for the TRUTH before the roll starts. The Up Next
        // prediction can be wrong (shuffle decides the successor at next()
        // time), and the 1 s poller usually lands the real track only AFTER
        // the roll — owner: the incoming record wore the wrong cover until
        // the song actually started. So: fire the skip, then poll fast
        // (sample every 150 ms, cap 1.2 s) until the player reports a
        // different track, and only THEN start the roll — the incoming
        // record carries the REAL cover from its first visible frame. On
        // timeout the v0.6.7 prediction still covers the visuals.
        let outgoingID = swapOutgoing?.id
        if outgoingID != nil {
            var truthWaited: UInt64 = 0
            while track?.id == outgoingID, truthWaited < 1_200_000_000 {
                try? await Task.sleep(nanoseconds: 150_000_000)
                truthWaited += 150_000_000
                await sample()
            }
            if let live = track, live.id != outgoingID {
                swapIncoming = live                       // truth beats guess
                if let art = live.artworkURL { ImageLoader.shared.load(art) }
            }
        }
        swapPhase = .rolling
        try? await Task.sleep(nanoseconds: 700_000_000)   // both records roll
        swapPhase = .armDrop
        try? await Task.sleep(nanoseconds: 400_000_000)   // arm drop
        swapPhase = .idle
        swapOutgoing = nil
        swapIncoming = nil
        await actionTask.value         // never resume before the advance landed
        await run { try await $0.play(uri: nil) }
    }

    /// v0.5.6: when Spotify's next/previous no-ops (bare-URI plays leave a
    /// context-less player — the owner's "it just pauses the song" report),
    /// advance manually from our own Up Next list / play history so the
    /// buttons always do something. The extra 600 ms re-check guards against
    /// double-skipping when Spotify is merely slow.
    private func skip(forward: Bool) async {
        let before = track?.id
        // v0.5.7: BACKWARD is history-FIRST. Spotify's previous walks the
        // CONTEXT and steps right over queue detours (owner: can't get back
        // to a queued song once passed). "Previous" now means "what was
        // playing just before" — playHistory is exactly that, and
        // playFromQueue keeps the context alive for what follows.
        if !forward, let prev = playHistory.last, prev.id != before {
            playHistory.removeLast()
            suppressHistoryAppend = true
            playFromQueue(uri: prev.uri)
            return
        }
        await run { try await (forward ? $0.next() : $0.previous()) }
        guard let before else { return }
        if track?.id == before {
            try? await Task.sleep(nanoseconds: 600_000_000)
            await sample()
        }
        guard track?.id == before else { return }
        if forward {
            let list = upNextItems
            if let idx = list.firstIndex(where: { $0.id == before }), idx + 1 < list.count {
                playFromQueue(uri: list[idx + 1].uri)
            }
        } else if let prev = playHistory.popLast() {
            suppressHistoryAppend = true
            playFromQueue(uri: prev.uri)
        }
    }

    func play(uri: String) {
        Task { await run { try await $0.play(uri: uri) } }
    }

    /// Tap-to-play from the queue / Up Next panels.
    /// v0.5.6: context membership now WINS over queue membership. The
    /// v0.5.3 assumption (bare-URI play pops the track from Spotify's queue
    /// and the continuation survives) is false on the current queue shape —
    /// bare-URI plays leave next/previous dead ("it just pauses"). Playing
    /// an in-context track as context+offset keeps skip/rewind alive; a
    /// leftover queue copy replaying later is the lesser evil.
    func playFromQueue(uri: String) {
        Task { await playFromQueueInner(uri: uri) }
    }

    /// v0.6.11.2-diag (owner request): queue taps get the SAME needle-scratch
    /// intermission as skip/previous — the tapped track is passed as the
    /// explicit incoming prediction, so the new record carries its real
    /// cover from the first visible frame. Direction is visual only:
    /// forward when the tapped row sits below the current track in Up Next,
    /// backward when above (defaults forward when either is off-list).
    /// Tapping the CURRENT row restarts it silently (no scratch) — same as
    /// tapping the playing song in Spotify.
    func playFromQueueAnimated(_ target: Track) {
        guard target.id != track?.id else { playFromQueue(uri: target.uri); return }
        let list = upNextItems
        let curIdx = list.firstIndex { $0.id == track?.id } ?? -1
        let tgtIdx = list.firstIndex { $0.id == target.id } ?? curIdx + 1
        let forward = tgtIdx > curIdx
        Task { await intermission(forward: forward, incoming: target) {
            await self.playFromQueueInner(uri: target.uri)
        } }
    }

    /// Awaitable core of playFromQueue — the intermission's `action` needs
    /// to await the command so the resume can't race a slow context play.
    private func playFromQueueInner(uri: String) async {
        // v0.6.16: a tapped track that was also queue-primed plays now via
        // direct play; retire it from our primed bookkeeping so display and
        // re-priming stay honest.
        primedAhead.removeAll { $0.uri == uri }
        if let ctx = context?.uri,
           contextItemsURI == ctx,
           contextItems.contains(where: { $0.uri == uri }) {
            await run { try await self.contextPlay($0, contextURI: ctx,
                                                   offsetTrackURI: uri) }
        } else {
            await run { try await $0.play(uri: uri) }
        }
    }

    /// v0.5.9: three-state cycle like tapping Spotify's shuffle through its
    /// menu — off → shuffle → SMART shuffle → off. Optimistic, but reverts
    /// on ANY command failure (v0.5.7's silent-stale-green bug: with the
    /// device asleep the toggle stayed green while nothing changed).
    /// v0.5.9 review #30: the cycle invites fast multi-taps, and each tap
    /// fires an independent PUT — out-of-order landing could strand the UI
    /// on smart while the device settled on plain shuffle (shuffleSmart is
    /// NOT reported by /me/player, so sample() can never correct it).
    /// Newest-request-wins guard: only the latest tap may revert the UI.
    private var shuffleToggleGen = 0

    func toggleShuffle() {
        let prevOn = shuffle, prevSmart = shuffleSmart
        if !shuffle {
            shuffle = true; shuffleSmart = false
        } else if !shuffleSmart {
            shuffleSmart = true
        } else {
            shuffle = false; shuffleSmart = false
        }
        let on = shuffle, smart = shuffleSmart
        shuffleToggleGen += 1
        let myGen = shuffleToggleGen
        Task {
            do {
                let token = try await auth.currentToken()
                try await SpotifyService(token: token).setShuffle(on, smart: smart)
                // v0.6.16: shuffle just came ON (or the app re-attached to a
                // shuffled session) — seed the primed queue immediately so
                // the very next end/skip already follows playOrder.
                if on { await self.primeQueue() }
            } catch let error {
                // v0.5.9 review #30: a stale tap's failure must not revert a
                // newer tap's state.
                guard myGen == shuffleToggleGen else { return }
                shuffle = prevOn
                shuffleSmart = prevSmart
                switch error {
                case SpotifyError.rateLimited(let retry):
                    pollPauseUntil = Date().addingTimeInterval(retry)
                    setStatus(error.localizedDescription)
                case SpotifyError.noActiveDevice, SpotifyError.restrictionViolated where on:
                    break // v0.6.14: silent — the reverted toggle IS the feedback
                default:
                    setStatus(error.localizedDescription)
                }
            }
        }
    }

    /// v0.5.9: context plays go through here so Smart Shuffle survives them —
    /// state_info carries plain shuffle, and smart is re-applied right after
    /// (the play endpoint has no shuffle_mode).
    private func contextPlay(_ svc: SpotifyService, contextURI: String,
                             offsetTrackURI: String?) async throws {
        try await svc.play(contextURI: contextURI, offsetTrackURI: offsetTrackURI,
                           shuffle: shuffle)
        if shuffle && shuffleSmart {   // F7: belt-and-braces on the smart⇒on invariant
            // v0.5.9 review #30/#31 F1: on failure, clear smart too — the
            // message says "playing plain shuffle", so the sparkle must go
            // out with it (sample() can never correct smart while shuffle
            // stays on).
            do { try await svc.setShuffle(true, smart: true) }
            catch {
                shuffleSmart = false
                setStatus("Smart Shuffle didn't stick — playing plain shuffle.")
            }
        }
    }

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
                    // v0.6.25 audit C8: cap like locallyQueued (30) — entries
                    // for evicted tracks must not accumulate unboundedly.
                    if pendingQueueAdds.count > 30 { pendingQueueAdds.removeFirst() }
                }
                // v0.6.14: silent — the track already appeared in Up Next
                // optimistically and flushes when the device wakes.
            } catch {
                locallyQueued.removeAll { $0.id == track.id }
                setStatus(error.localizedDescription)
            }
        }
    }

    // v0.5.9 review #30: removed dead play(contextUri:) — it bypassed
    // contextPlay() and would silently reset shuffle if anyone used it.
    // All context plays go through contextPlay() now.

    /// Pull GET /me/player/queue; keeps the previous list on transient errors.
    func refreshQueue() async {
        // v0.6.25 audit C2: this entry point (pull-to-refresh, Queue tab
        // .task) bypassed the shared 429 backoff gate every other caller
        // honors — during a Retry-After window it dug the rate-limit hole.
        guard Date() >= pollPauseUntil else { return }
        lastQueueFetch = Date()
        guard hasSession else { queueItems = []; return }
        do {
            let token = try await auth.currentToken()
            var items = try await SpotifyService(token: token).playerQueue()
            guard !Task.isCancelled else { return }
            // v0.5.5: queue entries can arrive as trimmed track objects with
            // no album images — the panel then shows a wall of identical
            // placeholders. Backfill art from the context track list by id.
            // v0.6.10: id→album dictionary instead of a linear first(where:)
            // per queue item (was O(queue × contextItems) ≈ 30k compares).
            if !contextItems.isEmpty, items.contains(where: { $0.artworkURL == nil }) {
                var artByID: [String: Album] = [:]
                for t in contextItems where t.album?.bestImage != nil {
                    artByID[t.id] = t.album
                }
                items = items.map { t in
                    guard t.artworkURL == nil, let album = artByID[t.id] else { return t }
                    var copy = t
                    copy.album = album
                    return copy
                }
            }
            queueItems = items
        } catch SpotifyError.rateLimited(let retry) {
            // v0.6.11: a 429 here must pause polling too — the old swallow-
            // everything catch let the poller keep hammering the queue
            // endpoint every tick while rate-limited (digging the hole).
            pollPauseUntil = Date().addingTimeInterval(retry)
        } catch {
            // transient — keep last known queue
        }
    }

    func play(playlist: Playlist, startingAt trackURI: String?) {
        Task { await run { try await self.contextPlay($0, contextURI: playlist.uri,
                                                     offsetTrackURI: trackURI) } }
    }

    var scrubbing: Bool { scrubPreviewMs != nil }

    func beginScrub(atMs ms: Int) { scrubPreviewMs = ms; objectWillChange.send() }
    func updateScrub(atMs ms: Int) { scrubPreviewMs = ms; objectWillChange.send() }

    func endScrub() {
        let target = scrubPreviewMs
        scrubPreviewMs = nil
        guard let target else { return }
        progressMs = target          // optimistic needle position
        // v0.6.25 audit R1: progressMs is no longer @Published — a seek
        // while PAUSED must still move the needle immediately.
        objectWillChange.send()
        lastSample = Date()
        Task { await run { try await $0.seek(toMs: target) } }
    }

    // MARK: - Plumbing

    private func setStatus(_ message: String?) {
        statusMessage = message
        statusSetAt = Date()
    }

    private func run(_ action: @escaping (SpotifyService) async throws -> Void) async {
        guard !commandInFlight else { return }
        // Set before any await so same-tick double taps can't both pass the
        // guard (review #14 m3); cleared right after the do/catch so the
        // flag is NOT held through the post-command sample delay.
        commandInFlight = true
        var shouldSample = false
        var sampleDelay: UInt64 = 350_000_000
        do {
            let token = try await auth.currentToken()
            try await action(SpotifyService(token: token))
            shouldSample = true
        } catch SpotifyError.noActiveDevice {
            // v0.6.14 (owner request): the device-asleep "open Spotify"
            // nags are silent now — the command just no-ops until the
            // device wakes; polling resumes playback state anyway.
        } catch SpotifyError.premiumRequired {
            setStatus(SpotifyError.premiumRequired.errorDescription)
        } catch SpotifyError.restrictionViolated {
            // v0.6.14: silent too, but KEEP the recovery — the device may
            // have woken in the meantime, so still sample after a delay.
            sampleDelay = 1_500_000_000
            shouldSample = true   // device may have woken up in the meantime
        } catch SpotifyError.rateLimited(let retry) {
            // v0.5.5: a 429 on a command must also pause polling — hammering
            // after a rate-limit response digs the hole deeper.
            pollPauseUntil = Date().addingTimeInterval(retry)
            setStatus("Rate limited — pausing \(Int(retry))s.")
        } catch SpotifyError.unauthorized {
            setStatus(SpotifyError.unauthorized.errorDescription)
            auth.signOut()
        } catch {
            setStatus(error.localizedDescription)
        }
        commandInFlight = false
        if shouldSample {
            try? await Task.sleep(nanoseconds: sampleDelay)
            await sample()
        }
    }
}

/// v0.5.8: splitmix64 — deterministic RNG so the shuffled Up Next view is
/// STABLE across samples and redraws (Array.shuffled() would re-scramble
/// every second with the poll). Seeded from context URI + current track id,
/// so the order visibly changes when the song changes but never jitters.
struct SeededRNG: RandomNumberGenerator {
    private var state: UInt64
    init(seed: String) {
        var h: UInt64 = 0xcbf29ce484222325   // FNV-1a
        for b in seed.utf8 { h = (h ^ UInt64(b)) &* 0x100000001b3 }
        state = h
    }
    mutating func next() -> UInt64 {
        state &+= 0x9E3779B97F4A7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9
        z = (z ^ (z >> 27)) &* 0x94D049BB133111EB
        return z ^ (z >> 31)
    }
}
