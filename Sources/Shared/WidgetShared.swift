import Foundation
import WidgetKit

/// v0.6.0: everything the app and the widget extension share.
///
/// The widget runs in its own process and cannot see the app's Keychain, so
/// the app mirrors the Spotify refresh token into the App Group container
/// and the widget's AppIntents mint their own access tokens from it.
///
/// DEFENSIVE BY DESIGN: with the free-provisioning + iLoader re-signing flow
/// the app-group entitlement may not survive re-signing. Every access here
/// degrades to nil/no-op instead of crashing — the app and the widget both
/// keep working, the widget just shows placeholder art and its buttons
/// become no-ops.
enum WidgetShared {
    static let appGroup = "group.com.eriktruong.vinylplayer"
    static let widgetKind = "VinylWidget"
    /// Public by design (PKCE client id), same value as the app's Config.
    static let clientID = "0b23644d04d141f291711d566704d067"

    static var container: URL? {
        FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
    }
    private static var stateURL: URL? { container?.appendingPathComponent("widget_state.json") }
    private static var tokenURL: URL? { container?.appendingPathComponent("widget_token.json") }

    // MARK: state (app → widget)

    static func writeState(_ state: WidgetState) {
        guard let url = stateURL, let data = try? JSONEncoder().encode(state) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func readState() -> WidgetState? {
        guard let url = stateURL, let data = try? Data(contentsOf: url),
              let s = try? JSONDecoder().decode(WidgetState.self, from: data) else { return nil }
        return s
    }

    // MARK: refresh token (app → widget)

    static func writeToken(_ refresh: String) {
        guard let url = tokenURL, let data = try? JSONEncoder().encode(["refresh": refresh]) else { return }
        try? data.write(to: url, options: .atomic)
    }

    static func readToken() -> String? {
        guard let url = tokenURL, let data = try? Data(contentsOf: url),
              let blob = try? JSONDecoder().decode([String: String].self, from: data) else { return nil }
        return blob["refresh"]
    }

    static func clearToken() {
        if let url = tokenURL { try? FileManager.default.removeItem(at: url) }
    }

    // v0.6.0 review #34: sign-out must also drop the displayed state, or the
    // widget shows the last track (maybe "playing") forever on stale reloads.
    static func clearState() {
        if let url = stateURL { try? FileManager.default.removeItem(at: url) }
    }
}

struct WidgetState: Codable {
    var title: String?
    var artist: String?
    var artworkURL: String?
    var isPlaying: Bool
    var hasSession: Bool
    var updatedAt: Date
}

/// App-side convenience: write + ask WidgetKit for a fresh timeline.
enum WidgetBridge {
    static func publish(_ state: WidgetState) {
        WidgetShared.writeState(state)
        WidgetCenter.shared.reloadTimelines(ofKind: WidgetShared.widgetKind)
    }
}

/// Minimal Spotify client for the widget process (token refresh + transport
/// only — the full SpotifyService lives in the app target).
enum WidgetSpotify {
    enum WidgetError: Error { case noToken, http(Int) }

    static func accessToken() async throws -> String {
        guard let refresh = WidgetShared.readToken() else { throw WidgetError.noToken }
        let form = ["grant_type": "refresh_token",
                    "refresh_token": refresh,
                    "client_id": WidgetShared.clientID]
            .map { "\($0.key)=\(percent($0.value))" }
            .joined(separator: "&")
        var req = URLRequest(url: URL(string: "https://accounts.spotify.com/api/token")!)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form.data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200,
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let token = obj["access_token"] as? String else {
            throw WidgetError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return token
    }

    private static func api(_ method: String, _ path: String, token: String) async throws
        -> (status: Int, data: Data) {

        var req = URLRequest(url: URL(string: "https://api.spotify.com/v1" + path)!)
        req.httpMethod = method
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        let (data, resp) = try await URLSession.shared.data(for: req)
        return ((resp as? HTTPURLResponse)?.statusCode ?? -1, data)
    }

    /// Toggle play/pause: read state, then issue the opposite command.
    /// Anything but 200 (e.g. 204 = no active player) counts as "not
    /// playing" → try play (Spotify routes to the last active device when
    /// one wakes).
    static func togglePlayback() async throws {
        let token = try await accessToken()
        var playing = false
        let (code, data) = try await api("GET", "/me/player", token: token)
        if code == 200,
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            playing = (obj["is_playing"] as? Bool) ?? false
        }
        _ = try await api("PUT", playing ? "/me/player/pause" : "/me/player/play", token: token)
        if var s = WidgetShared.readState() {
            s.isPlaying = !playing
            s.updatedAt = Date()
            WidgetShared.writeState(s)
        }
    }

    static func skip(forward: Bool) async throws {
        let token = try await accessToken()
        _ = try await api("PUT", forward ? "/me/player/next" : "/me/player/previous", token: token)
    }

    private static func percent(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }
}
