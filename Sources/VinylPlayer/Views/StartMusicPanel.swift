import SwiftUI
import UIKit

/// Home empty state (hasSession == false, v0.3.2). Spotify's Web API can only
/// command a device that is already active — there is no API to wake one, so
/// "open Spotify once" is unavoidable (MD Vinyl has the same wall). Per owner
/// request the playlist launcher is gone; this is just the direct route.
struct StartMusicPanel: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Start the music")
                .font(.headline)
            Text("Spotify only takes commands from a device that is already awake. Open Spotify once, press play on anything, and the turntable takes over from there.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack {
                Button {
                    // Prefer the Spotify app deep link; fall back to the web.
                    if let app = URL(string: "spotify-open://") {
                        UIApplication.shared.open(app) { opened in
                            if !opened, let web = URL(string: "https://open.spotify.com") {
                                UIApplication.shared.open(web)
                            }
                        }
                    }
                } label: {
                    Label("Open Spotify", systemImage: "arrow.up.forward.app")
                        .font(.subheadline.weight(.semibold))
                }
                .buttonStyle(.borderedProminent)
                Spacer()
            }
        }
        .padding(14)
        .background(
            RoundedRectangle(cornerRadius: 16)
                .fill(Color(white: 0.10).opacity(0.9))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16)
                .stroke(Color(white: 0.22), lineWidth: 1)
        )
    }
}
