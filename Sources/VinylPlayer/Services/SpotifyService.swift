import Foundation

/// Thin async client over the Spotify Web API (dev-mode endpoints verified Dec 2026).
struct SpotifyService {
    let token: String

    // MARK: - Player

    func playerState() async throws -> PlayerState? {
        try await request(.GET, "/me/player")
    }

    func play(uri: String? = nil) async throws {
        var body: [String: Any] = [:]
        if let uri { body["uris"] = [uri] }
        try await requestVoid(.PUT, "/me/player/play", body: body)
    }

    func play(contextURI: String, offsetTrackURI: String? = nil) async throws {
        var body: [String: Any] = ["context_uri": contextURI]
        if let t = offsetTrackURI { body["offset"] = ["uri": t] }
        try await requestVoid(.PUT, "/me/player/play", body: body)
    }

    func pause() async throws { try await requestVoid(.PUT, "/me/player/pause") }
    func next() async throws { try await requestVoid(.POST, "/me/player/next") }
    func previous() async throws { try await requestVoid(.POST, "/me/player/previous") }

    func seek(toMs ms: Int) async throws {
        try await requestVoid(.PUT, "/me/player/seek", query: ["position_ms": String(max(0, ms))])
    }

    /// GET /me/player/queue — upcoming tracks ({"items": [track, ...]}).
    /// Queue items may carry `"id": null`; Track.id falls back to uri.
    func playerQueue(limit: Int = 30) async throws -> [Track] {
        let r: Paging<Track>? = try await request(
            .GET, "/me/player/queue", query: ["limit": String(limit)])
        return r?.items ?? []
    }

    // MARK: - Browse

    func search(_ query: String) async throws -> SearchResults {
        let r: SearchResults? = try await request(
            .GET, "/search",
            query: ["q": query, "type": "track,playlist", "limit": "20", "market": "from_token"])
        return r ?? SearchResults(tracks: .init(items: []), playlists: .init(items: []))
    }

    func myPlaylists() async throws -> [Playlist] {
        let r: Paging<Playlist>? = try await request(.GET, "/me/playlists", query: ["limit": "50"])
        return r?.items ?? []
    }

    func playlistItems(_ playlistID: String) async throws -> [Track] {
        let r: Paging<PlaylistItem>? = try await request(
            .GET, "/playlists/\(playlistID)/tracks", query: ["limit": "100"])
        return (r?.items ?? []).compactMap(\.track)
    }

    private struct PlaylistItem: Codable { let track: Track? }

    // MARK: - Plumbing

    private enum Method: String { case GET, POST, PUT }

    private func request<T: Decodable>(_ method: Method, _ path: String,
                                       query: [String: String] = [:],
                                       body: [String: Any]? = nil) async throws -> T? {
        guard var comps = URLComponents(string: "https://api.spotify.com/v1" + path) else {
            throw SpotifyError.network("bad URL")
        }
        if !query.isEmpty { comps.queryItems = query.map { URLQueryItem(name: $0.key, value: $0.value) } }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method.rawValue
        req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
        if let body {
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONSerialization.data(withJSONObject: body)
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let http = resp as? HTTPURLResponse
        switch http?.statusCode ?? -1 {
        case 200...299:
            if http?.statusCode == 204 || data.isEmpty { return nil }
            return try JSONDecoder().decode(T.self, from: data)
        case 401: throw SpotifyError.unauthorized
        case 429:
            let ra = http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 5
            throw SpotifyError.rateLimited(retryAfter: ra)
        case 403: throw SpotifyError.http(403, String(data: data, encoding: .utf8) ?? "forbidden")
        case 404:
            let bodyStr = String(data: data, encoding: .utf8) ?? ""
            if bodyStr.contains("NO_ACTIVE_DEVICE") || bodyStr.contains("404") { throw SpotifyError.noActiveDevice }
            throw SpotifyError.http(404, bodyStr)
        default:
            let code = http?.statusCode ?? -1
            if code == -1 { throw SpotifyError.network("no response") }
            throw SpotifyError.http(code, String(data: data, encoding: .utf8) ?? "")
        }
    }

    private func requestVoid(_ method: Method, _ path: String,
                             query: [String: String] = [:],
                             body: [String: Any]? = nil) async throws {
        let _: EmptyResponse? = try await request(method, path, query: query, body: body)
    }

    private struct EmptyResponse: Codable {}
}
