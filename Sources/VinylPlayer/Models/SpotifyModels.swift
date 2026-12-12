import Foundation

/// Minimal Codable subset of Spotify Web API objects (only what Vinyl Player uses).
///
/// v0.3: every field that is nullable or missing in practice gets a lenient
/// decode with a default (custom `init(from:)` below). A volatile payload
/// should degrade to a blank field, never blow up the whole response.

/// Lenient keyed-decode helpers: a field that is missing, null, or the wrong
/// type falls back to a default instead of throwing.
extension KeyedDecodingContainer {
    /// Decode `key` or fall back — never throws.
    /// (Explicit parens: `??` is right-associative, and `try?` yields a
    /// double-optional that must be flattened before the second `??`.)
    func lenient<T: Decodable>(_ type: T.Type, _ key: Key, fallback: T) -> T {
        ((try? decodeIfPresent(type, forKey: key)) ?? nil) ?? fallback
    }

    /// Decode an optional `key`; missing/null/garbage all become nil.
    func lenientOptional<T: Decodable>(_ type: T.Type, _ key: Key) -> T? {
        (try? decodeIfPresent(type, forKey: key)) ?? nil
    }
}

struct PlayerState: Codable {
    let isPlaying: Bool
    let progressMs: Int?
    let item: Track?
    let device: Device?
    let shuffleState: Bool?
    /// What is playing (playlist / album / mix). Free accounts often return an
    /// EMPTY /me/player/queue during playback, so the context is our fallback
    /// "Up Next" source.
    let context: PlayerContext?

    enum CodingKeys: String, CodingKey {
        case isPlaying = "is_playing"
        case progressMs = "progress_ms"
        case item
        case device
        case shuffleState = "shuffle_state"
        case context
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        isPlaying = c.lenient(Bool.self, .isPlaying, fallback: false)
        progressMs = c.lenientOptional(Int.self, .progressMs)
        item = c.lenientOptional(Track.self, .item)
        device = c.lenientOptional(Device.self, .device)
        shuffleState = c.lenientOptional(Bool.self, .shuffleState)
        context = c.lenientOptional(PlayerContext.self, .context)
    }
}

/// /me/player "context" object — only present for playlist/album/mix playback.
struct PlayerContext: Codable, Hashable {
    let uri: String?
    let type: String?

    /// "spotify:playlist:37i9..." → "37i9..." (last colon-separated fragment).
    var spotifyID: String? { uri?.split(separator: ":").last.map(String.init) }
    var isPlaylist: Bool { type == "playlist" }
    var isAlbum: Bool { type == "album" }
}

struct Device: Codable {
    let name: String?
    let id: String?
}

struct Track: Codable, Identifiable, Hashable {
    let spotifyId: String?
    let uri: String            // truly required — every play/queue call needs it
    let name: String
    let artists: [Artist]
    var album: Album?        // absent on episode / simplified album-track objects
                             // (var: v0.5.5 queue-art backfill mutates copies)
    let durationMs: Int

    /// Local/offline and some queue items return `"id": null` — fall back to uri.
    var id: String { spotifyId ?? uri }

    enum CodingKeys: String, CodingKey {
        case spotifyId = "id"
        case uri, name, artists, album
        case durationMs = "duration_ms"
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        uri = try c.decode(String.self, forKey: .uri)   // the one hard requirement
        spotifyId = c.lenientOptional(String.self, .spotifyId)
        name = c.lenient(String.self, .name, fallback: "Unknown track")
        artists = c.lenient([Artist].self, .artists, fallback: [])
        album = c.lenientOptional(Album.self, .album)
        durationMs = c.lenient(Int.self, .durationMs, fallback: 0)
    }

    var artistNames: String { artists.map(\.name).joined(separator: ", ") }
    var artworkURL: String? { album?.bestImage }
}

struct Artist: Codable, Hashable {
    let name: String

    private enum CodingKeys: String, CodingKey { case name }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(String.self, .name, fallback: "Unknown artist")
    }
}

struct Album: Codable, Hashable {
    let name: String
    let images: [Artwork]

    var bestImage: String? { images.max(by: { ($0.width ?? 0) < ($1.width ?? 0) })?.url }

    enum CodingKeys: String, CodingKey { case name, images }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = c.lenient(String.self, .name, fallback: "Unknown album")
        images = c.lenient([Artwork].self, .images, fallback: [])
    }
}

struct Artwork: Codable, Hashable {
    let url: String
    let width: Int?
    let height: Int?
}

/// User playlist. Collaborative / followable playlists have nullable fields
/// (owner, images, description) — all decoded leniently.
struct Playlist: Codable, Identifiable, Hashable {
    let id: String             // required — detail navigation needs it
    let uri: String            // required — context playback needs it
    let name: String
    let images: [Artwork]?
    let description: String?

    var bestImage: String? { images?.first?.url }

    enum CodingKeys: String, CodingKey {
        case id, uri, name, images, description
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        uri = try c.decode(String.self, forKey: .uri)
        name = c.lenient(String.self, .name, fallback: "Playlist")
        images = c.lenientOptional([Artwork].self, .images)
        description = c.lenientOptional(String.self, .description)
    }
}

struct Paging<T: Codable>: Codable { let items: [T] }

struct SearchResults {
    let tracks: [Track]
    let playlists: [Playlist]

    static let empty = SearchResults(tracks: [], playlists: [])
}
