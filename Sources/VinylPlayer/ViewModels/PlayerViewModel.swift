import Foundation
import SwiftUI

@MainActor
final class PlayerViewModel: ObservableObject {
    // Published playback state
    @Published var track: Track?
    @Published var isPlaying = false
    @Published var hasSession = false
    @Published var deviceName: String?
    @Published var statusMessage: String?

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
    private let auth = AuthManager.shared

    var fraction: Double {
        let target = scrubPreviewMs ?? progressMs
        return min(max(Double(target) / Double(max(durationMs, 1)), 0), 1)
    }

    func spinAngle(at date: Date) -> Double {
        guard isPlaying else { return spinBaseAngle }
        return spinBaseAngle + date.timeIntervalSince(spinBaseDate) * 200.0 // 33⅓ RPM ≈ 200°/s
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
            if let s = state {
                hasSession = true
                isPlaying = s.isPlaying
                deviceName = s.device?.name
                if let item = s.item, item.id != track?.id {
                    track = item
                    durationMs = max(item.durationMs, 1)
                }
                if let p = s.progressMs { progressMs = p }
                lastSample = Date()
            } else {
                hasSession = false
                isPlaying = false
                track = nil
            }
            if wasPlaying != isPlaying {
                spinBaseAngle = angleNow
                spinBaseDate = Date()
            }
            statusMessage = nil
        } catch SpotifyError.unauthorized {
            statusMessage = "Spotify session expired — sign in again."
            auth.signOut()   // dead token: return to login instead of polling forever
        } catch SpotifyError.rateLimited(let retry) {
            pollPauseUntil = Date().addingTimeInterval(retry)
        } catch {
            // transient network/API hiccup — keep last state, don't spam the UI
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
        Task { await run { if wasPlaying { try await $0.pause() } else { try await $0.play(uri: nil) } } }
    }

    func next() { Task { await run { try await $0.next() } } }
    func previous() { Task { await run { try await $0.previous() } } }

    func play(uri: String) {
        Task { await run { try await $0.play(uri: uri) } }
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

    private func run(_ action: @escaping (SpotifyService) async throws -> Void) async {
        do {
            let token = try await auth.currentToken()
            try await action(SpotifyService(token: token))
            try? await Task.sleep(nanoseconds: 350_000_000)
            await sample()
        } catch SpotifyError.noActiveDevice {
            statusMessage = SpotifyError.noActiveDevice.errorDescription
        } catch SpotifyError.unauthorized {
            statusMessage = SpotifyError.unauthorized.errorDescription
            auth.signOut()
        } catch {
            statusMessage = error.localizedDescription
        }
    }
}
