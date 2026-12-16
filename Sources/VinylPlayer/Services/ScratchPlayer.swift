import AVFoundation
import Foundation

/// v0.6.3: needle-scratch intermission sounds (v0.6.4: two bundled
/// scratch_N_*.wav warm variants, synthesized in-house — no licensing).
/// Play FROM THIS APP while Spotify is paused between songs; the user picks
/// one in Settings.
///
/// Contract for callers (PlayerViewModel.intermission):
/// - `playScratch(resource:volume:)` resolves TRUE when the file played to
///   completion, FALSE immediately on ANY failure (missing file, session
///   error, play() failure, decode error, interruption, or the safety
///   timeout). A scratch failure must never block or delay a song
///   transition — the caller just proceeds silently.
/// - Re-entrancy guarded: a second call while one is in flight returns false.
///
/// Audio session: `.playback` WITHOUT `.mixWithOthers` (Spotify is paused
/// for the intermission anyway, so no mixing is needed), and the session is
/// deactivated with `.notifyOthersOnDeactivation` on finish so Spotify's
/// device resumes cleanly.
///
/// Threading: all mutable state is touched on the main queue only —
/// `playScratch` is @MainActor and the AVAudioPlayerDelegate callbacks
/// (which arrive on an internal audio thread) hop to main before touching
/// anything.
final class ScratchPlayer: NSObject, AVAudioPlayerDelegate {
    static let shared = ScratchPlayer()

    /// Safety-net margin: the caller waits on the file's REAL duration
    /// (AVAudioPlayer.duration — 0.7–1.2 s across the two bundled variants);
    /// if the delegate never fires (odd interruption edge cases) we still
    /// release the caller duration + this many seconds later, so a transition
    /// is never hung by the scratch.
    private static let safetyTimeoutMargin: TimeInterval = 2.0

    private var player: AVAudioPlayer?
    private var continuation: CheckedContinuation<Bool, Never>?
    private var isBusy = false
    /// Bumped on every start/finish so a stale safety timeout is a no-op.
    private var playGeneration = 0

    private override init() { super.init() }

    /// Plays one bundled scratch sound. `resource` is the bundle file name
    /// WITHOUT extension (see ScratchSounds in SettingsStore.swift);
    /// `volume` is the per-sound playback level (owner-tuned, 0...1).
    /// Returns true iff the sound played to completion. Never throws, never
    /// hangs beyond (file duration + safetyTimeoutMargin).
    @MainActor
    func playScratch(resource: String, volume: Float) async -> Bool {
        guard !isBusy,
              let url = Bundle.main.url(forResource: resource, withExtension: "wav")
        else { return false }
        isBusy = true
        let session = AVAudioSession.sharedInstance()
        do {
            try session.setCategory(.playback)   // deliberately NOT .mixWithOthers
            try session.setActive(true)
            let player = try AVAudioPlayer(contentsOf: url)
            player.volume = max(0, min(1, volume))
            player.delegate = self
            self.player = player
            playGeneration += 1
            let gen = playGeneration
            // Wait on THIS file's actual length — never hardcoded.
            let deadline = max(player.duration, 0) + Self.safetyTimeoutMargin
            return await withCheckedContinuation { (cont: CheckedContinuation<Bool, Never>) in
                continuation = cont
                if !player.play() {
                    finish(played: false)
                    return
                }
                DispatchQueue.main.asyncAfter(deadline: .now() + deadline) { [weak self] in
                    guard let self, gen == self.playGeneration else { return }
                    self.finish(played: false)
                }
            }
        } catch {
            // Missing/broken file or session failure — silent no-op.
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            player = nil
            isBusy = false
            return false
        }
    }

    /// Releases the continuation EXACTLY once. Must be called on the main queue.
    private func finish(played: Bool) {
        guard continuation != nil else { return }   // already finished (timeout/delegate race)
        playGeneration += 1                          // invalidate any pending safety timeout
        player?.stop()
        player = nil
        // Let Spotify's device know the audio session is free again.
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
        let cont = continuation
        continuation = nil
        isBusy = false
        cont?.resume(returning: played)
    }

    // MARK: - AVAudioPlayerDelegate (callbacks arrive off-main)

    func audioPlayerDidFinishPlaying(_ player: AVAudioPlayer, successfully flag: Bool) {
        // flag == false means it stopped early (e.g. interruption right at
        // the end) — report honestly; the caller only uses this for logging
        // semantics, the transition proceeds either way.
        // v0.6.25 audit C4: identity guard — a callback delayed on the main
        // queue (main-thread jank) from an ALREADY-finished play must not
        // terminate a new in-flight play. The safety-timeout path has the
        // generation guard; the delegate path needed the player guard.
        DispatchQueue.main.async { [weak self] in
            guard let self, player === self.player else { return }
            self.finish(played: flag)
        }
    }

    func audioPlayerDecodeErrorDidOccur(_ player: AVAudioPlayer, error: Error?) {
        DispatchQueue.main.async { [weak self] in
            guard let self, player === self.player else { return }
            self.finish(played: false)
        }
    }

    func audioPlayerBeginInterruption(_ player: AVAudioPlayer) {
        DispatchQueue.main.async { [weak self] in
            guard let self, player === self.player else { return }
            self.finish(played: false)
        }
    }
}
