import Foundation

enum SpotifyError: LocalizedError {
    case notSignedIn
    case unauthorized
    case noActiveDevice
    case network(String)
    case http(Int, String)

    var errorDescription: String? {
        switch self {
        case .notSignedIn: return "Not signed in to Spotify."
        case .unauthorized: return "Spotify session expired — sign in again."
        case .noActiveDevice: return "No active Spotify device. Open Spotify and start playing anything, then come back."
        case .network(let m): return "Network error: \(m)"
        case .http(let code, let body): return "Spotify API error \(code): \(body.prefix(120))"
        }
    }
}
