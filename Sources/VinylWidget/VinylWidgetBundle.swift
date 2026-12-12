import SwiftUI
import WidgetKit
import AppIntents   // v0.6.0 CI fix: transportButton references `some AppIntent`

// v0.6.0: Home Screen widget. Static record player (widgets cannot animate)
// with real play/pause + skip buttons (iOS 17 AppIntents). Tapping the art
// opens the app.

struct VinylEntry: TimelineEntry {
    let date: Date
    let state: WidgetState?
}

private let placeholderState = WidgetState(
    title: "Vinyl Player", artist: "Spotify", artworkURL: nil,
    isPlaying: false, hasSession: false, updatedAt: Date())

struct VinylProvider: TimelineProvider {
    private func entry() -> VinylEntry {
        VinylEntry(date: Date(), state: WidgetShared.readState())
    }
    func placeholder(in context: Context) -> VinylEntry {
        VinylEntry(date: Date(), state: placeholderState)
    }
    func getSnapshot(in context: Context, completion: @escaping (VinylEntry) -> Void) {
        completion(entry())
    }
    func getTimeline(in context: Context,
                     completion: @escaping (Timeline<VinylEntry>) -> Void) {
        // App reloads the timeline on every track/play-state change; this is
        // only the fallback cadence for when the app is not running.
        completion(Timeline(entries: [entry()],
                            policy: .after(Date().addingTimeInterval(15 * 60))))
    }
}

/// Static vinyl: black disc, groove rings, album art as the label,
/// warm amber underglow (matches the app icon the owner picked).
struct RecordArt: View {
    let artworkURL: String?

    var body: some View {
        ZStack {
            Circle()
                .fill(Color.black)
            ForEach([0.94, 0.86, 0.78, 0.70], id: \.self) { f in
                Circle()
                    .stroke(Color.white.opacity(0.09), lineWidth: 1)
                    .scaleEffect(f)
            }
            label
                .scaleEffect(0.44)
            Circle()
                .fill(Color.black)
                .frame(width: 6, height: 6)
        }
    }

    @ViewBuilder private var label: some View {
        Group {
            if let s = artworkURL, let url = URL(string: s) {
                AsyncImage(url: url) { img in
                    img.resizable().scaledToFill()
                } placeholder: {
                    Circle().fill(Color(red: 0.48, green: 0.17, blue: 0.82))
                }
            } else {
                Circle().fill(Color(red: 0.48, green: 0.17, blue: 0.82))
            }
        }
        .clipShape(Circle())
    }
}

private let openAppURL = URL(string: "vinylplayer://widget-open")!

private func transportButton(_ system: String, _ intent: some AppIntent, _ label: String) -> some View {
    Button(intent: intent) {
        Image(systemName: system)
            .font(.system(size: 17, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 34, height: 34)
            .background(Circle().fill(Color.white.opacity(0.16)))
    }
    .buttonStyle(.plain)
    .accessibilityLabel(label)
}

struct SmallView: View {
    let entry: VinylEntry
    var body: some View {
        let s = entry.state
        ZStack(alignment: .bottomTrailing) {
            RecordArt(artworkURL: s?.artworkURL)
                .padding(6)
            transportButton(s?.isPlaying == true ? "pause.fill" : "play.fill",
                            PlayPauseIntent(), "Play or pause")
                .padding(4)
        }
        .widgetURL(openAppURL)
    }
}

struct MediumView: View {
    let entry: VinylEntry
    var body: some View {
        let s = entry.state
        HStack(spacing: 12) {
            RecordArt(artworkURL: s?.artworkURL)
                .frame(width: 68, height: 68)
            VStack(alignment: .leading, spacing: 3) {
                Text(s?.title ?? "Vinyl Player")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text(s?.artist ?? (s?.hasSession == true ? "Spotify" : "Open the app to start"))
                    .font(.system(size: 11))
                    .foregroundStyle(.white.opacity(0.65))
                    .lineLimit(1)
                Spacer(minLength: 4)
                HStack(spacing: 10) {
                    transportButton("backward.fill", SkipPreviousIntent(), "Previous")
                    transportButton(s?.isPlaying == true ? "pause.fill" : "play.fill",
                                    PlayPauseIntent(), "Play or pause")
                    transportButton("forward.fill", SkipNextIntent(), "Next")
                }
            }
            Spacer(minLength: 0)
        }
        .widgetURL(openAppURL)
    }
}

struct VinylWidgetView: View {
    let entry: VinylEntry
    var body: some View {
        GeometryReader { geo in
            if geo.size.width > geo.size.height * 1.6 {
                MediumView(entry: entry)
            } else {
                SmallView(entry: entry)
            }
        }
        .containerBackground(for: .widget) {
            ZStack {
                LinearGradient(colors: [Color(red: 0.14, green: 0.14, blue: 0.17),
                                        Color(red: 0.08, green: 0.08, blue: 0.10)],
                               startPoint: .top, endPoint: .bottom)
                RadialGradient(colors: [Color.orange.opacity(0.22), Color.clear],
                               center: .center, startRadius: 2, endRadius: 150)
            }
        }
    }
}

struct VinylWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetShared.widgetKind, provider: VinylProvider()) { entry in
            VinylWidgetView(entry: entry)
        }
        .configurationDisplayName("Vinyl Player")
        .description("Your record on the Home Screen, with playback controls.")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

@main
struct VinylWidgetBundle: WidgetBundle {
    var body: some Widget {
        VinylWidget()
    }
}
