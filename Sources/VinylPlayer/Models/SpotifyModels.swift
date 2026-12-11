import Foundation

/// Minimal Codable subset of Spotify Web API objects (only what Vinyl Player uses).

struct PlayerState: Codable {
    let isPlaying: Bool
    let progressMs: Int?
    let item: Track?
    let device: Device?
    let shuffleState: Bool?

    enum CodingKeys: String, CodingKey {
        case isPlaying = "is_playing"
        case progressMs = "progress_ms"
        case item
        case device
        case shuffleState = "shuffle_state"
    }
}

struct Device: Codable {
    let name: String?
    let id: String?
}

struct Track: Codable, Identifiable, Hashable {
    let spotifyId: String?
    let uri: String
    let name: String
    let artists: [Artist]
    let album: Album
    let durationMs: Int

    /// Local/offline and some queue items return `"id": null` — fall back to uri.
    var id: String { spotifyId ?? uri }

    enum CodingKeys: String, CodingKey {
        case spotifyId = "id"
        case uri, name, artists, album
        case durationMs = "duration_ms"
    }

    var artistNames: String { artists.map(\.name).joined(separator: ", ") }
}

struct Artist: Codable, Hashable { let name: String }

struct Album: Codable, Hashable {
    let name: String
    let images: [Artwork]

    var bestImage: String? { images.max(by: { ($0.width ?? 0) < ($1.width ?? 0) })?.url }
}

struct Artwork: Codable, Hashable {
    let url: String
    let width: Int?
    let height: Int?
}

struct Playlist: Codable, Identifiable, Hashable {
    let id: String
    let uri: String
    let name: String
    let images: [Artwork]?
    let description: String?

    var bestImage: String? { images?.first?.url }
}

struct Paging<T: Codable>: Codable { let items: [T] }

struct SearchResults: Codable {
    let tracks: Paging<Track>
    let playlists: Paging<Playlist>
}
