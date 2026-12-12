import SwiftUI
import UIKit

struct ControlsView: View {
    @ObservedObject var vm: PlayerViewModel

    var body: some View {
        VStack(spacing: 14) {
            VStack(spacing: 2) {
                Text(vm.track?.name ?? "Nothing playing")
                    .font(.title3.bold()).lineLimit(1)
                Text(vm.track?.artistNames ?? (vm.hasSession ? (vm.deviceName ?? "Spotify") : "Open Spotify and play anything to start"))
                    .font(.subheadline).foregroundStyle(.secondary).lineLimit(1)
            }

            TimelineView(.periodic(from: .now, by: 0.25)) { _ in
                HStack {
                    Text(mmss(vm.liveProgressMs(at: Date()))).monospacedDigit()
                    Spacer()
                    Text("-" + mmss(vm.durationMs - vm.liveProgressMs(at: Date()))).monospacedDigit()
                }
                .font(.footnote).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 34)

            HStack(spacing: 30) {
                // v0.5.9: three-state cycle — off (grey) → shuffle (green)
                // → SMART shuffle (green + sparkle, Spotify's smart shuffle:
                // injects recommended tracks). Reverts with a message if the
                // player is asleep.
                Button { vm.toggleShuffle() } label: {
                    Image(systemName: "shuffle")
                        .font(.title3)
                        .foregroundStyle(vm.shuffle ? Color.green : Color.secondary)
                        .overlay(alignment: .topTrailing) {
                            if vm.shuffleSmart {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 9, weight: .bold))
                                    .foregroundStyle(Color.green)
                                    .offset(x: 6, y: -5)
                            }
                        }
                }
                Button { vm.previous() } label: {
                    Image(systemName: "backward.fill").font(.title2)
                }
                Button { vm.togglePlay() } label: {
                    Image(systemName: vm.isPlaying ? "pause.circle.fill" : "play.circle.fill")
                        .font(.system(size: 66))
                }
                Button { vm.next() } label: {
                    Image(systemName: "forward.fill").font(.title2)
                }
                // Repeat placeholder keeps the shuffle button optically
                // centered against the transport row.
                Color.clear.frame(width: 22, height: 22)
            }
            .buttonStyle(.plain)
            .disabled(!vm.hasSession)

            if let msg = vm.statusMessage {
                Text(msg)
                    .font(.footnote)
                    .foregroundStyle(.orange)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)
                if msg.contains("device") {
                    Button("Open Spotify") {
                        // Prefer the Spotify app deep link; fall back to the web.
                        if let app = URL(string: "spotify-open://") {
                            UIApplication.shared.open(app) { opened in
                                if !opened, let web = URL(string: "https://open.spotify.com") {
                                    UIApplication.shared.open(web)
                                }
                            }
                        }
                    }
                    .buttonStyle(.borderedProminent)
                }
            }
        }
        .foregroundStyle(.primary)
    }
}
