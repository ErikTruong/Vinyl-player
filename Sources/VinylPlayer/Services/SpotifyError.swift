import Foundation

enum SpotifyError: LocalizedError {
    case notSignedIn
    case unauthorized
    case noActiveDevice
    case premiumRequired
    case restrictionViolated
    case network(String)
    case http(Int, String)
    case rateLimited(retryAfter: TimeInterval)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Not signed in to Spotify."
        case .unauthorized: return "Spotify session expired — sign in again."
        case .noActiveDevice: return "Open Spotify on your phone or a connected device once, then try again."
        case .premiumRequired: return "Free Spotify can't start that directly — tap a song's Add to Queue instead."
        case .restrictionViolated: return "Spotify paused command control (device asleep or an ad is playing) — open Spotify once, then try again."
        case .network(let m): return "Network error: \(m)"
        case .http(let code, let body): return "Spotify API error \(code): \(body.prefix(120))"
        case .rateLimited(let s): return "Rate limited — retrying in \(Int(s))s."
        }
    }

    /// True when the API said the track is already in the playlist
    /// (409 conflict, or a 400 whose body says "already").
    var isAlreadyInPlaylist: Bool {
        switch self {
        case .http(let code, let body):
            return code == 409 || (code == 400 && body.lowercased().contains("already"))
        default:
            return false
        }
    }
}
