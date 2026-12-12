import AppIntents
import WidgetKit

// v0.6.0: iOS 17 interactive widget buttons. Each fires in the widget
// process, mints its own access token from the shared refresh token, and
// pokes Spotify directly. Failures are swallowed (the widget can't show
// alerts); the app remains the source of truth and will re-sync state.

struct PlayPauseIntent: AppIntent {
    static var title: LocalizedStringResource = "Play or Pause"

    func perform() async throws -> some IntentResult {
        try? await WidgetSpotify.togglePlayback()
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.widgetKind)
        return .result()
    }
}

struct SkipNextIntent: AppIntent {
    static var title: LocalizedStringResource = "Next Track"

    func perform() async throws -> some IntentResult {
        try? await WidgetSpotify.skip(forward: true)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.widgetKind)
        return .result()
    }
}

struct SkipPreviousIntent: AppIntent {
    static var title: LocalizedStringResource = "Previous Track"

    func perform() async throws -> some IntentResult {
        try? await WidgetSpotify.skip(forward: false)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.widgetKind)
        return .result()
    }
}
