import Foundation

/// Thin async client over the Spotify Web API (dev-mode endpoints verified Dec 2026).
///
/// v0.3: every list endpoint decodes through `SpotifyJSON.items` (element-by-
/// element, skipping bad entries) so one odd queue item or nullable field can
/// never poison the whole response.
struct SpotifyService {
    let token: String

    /// v0.6.10: one shared JSONDecoder — instances are stateless once
    /// configured (these are unconfigured) and these decode sites run 1/s+.
    private static let decoder = JSONDecoder()

    // MARK: - Player

    func playerState() async throws -> PlayerState? {
        guard let data = try await requestData(.GET, "/me/player") else { return nil }
        return try Self.decoder.decode(PlayerState.self, from: data)
    }

    func play(uri: String? = nil) async throws {
        var body: [String: Any] = [:]
        if let uri { body["uris"] = [uri] }
        try await requestVoid(.PUT, "/me/player/play", body: body)
    }

    /// v0.5.7: `shuffle` is sent as state_info — a context play WITHOUT it
    /// silently RESETS shuffle to off (owner: playlist stopped shuffled after
    /// repeated queue taps). Always pass the user's current shuffle state.
    func play(contextURI: String, offsetTrackURI: String? = nil,
              shuffle: Bool? = nil) async throws {
        var body: [String: Any] = ["context_uri": contextURI]
        if let t = offsetTrackURI { body["offset"] = ["uri": t] }
        if let shuffle { body["state_info"] = ["shuffle": shuffle] }
        try await requestVoid(.PUT, "/me/player/play", body: body)
    }

    /// v0.5.9: smart:true sends shuffle_mode=smart (Spotify's Smart Shuffle —
    /// injects recommended tracks adjacent to the playlist). Live-verified
    /// the param is accepted by the dev-mode API (404 NO_ACTIVE_DEVICE, not
    /// 400, when no player is active). Only meaningful with state=true.
    func setShuffle(_ on: Bool, smart: Bool = false) async throws {
        var q = ["state": on ? "true" : "false"]
        if on && smart { q["shuffle_mode"] = "smart" }
        try await requestVoid(.PUT, "/me/player/shuffle", query: q)
    }

    func pause() async throws { try await requestVoid(.PUT, "/me/player/pause") }
    func next() async throws { try await requestVoid(.POST, "/me/player/next") }
    func previous() async throws { try await requestVoid(.POST, "/me/player/previous") }

    func seek(toMs ms: Int) async throws {
        try await requestVoid(.PUT, "/me/player/seek", query: ["position_ms": String(max(0, ms))])
    }

    /// GET /me/player/queue — upcoming tracks. v0.3.7 LIVE-VERIFIED: the
    /// Feb-2026 API reshaped this response from {items:[...]} to
    /// {currently_playing:{...}, queue:[...]} (plain track objects). Read
    /// `queue` first, fall back to `items` for old-shape safety.
    func playerQueue(limit: Int = 30) async throws -> [Track] {
        guard let data = try await requestData(
            .GET, "/me/player/queue", query: ["limit": String(limit)])
        else { return [] }
        let obj = SpotifyJSON.object(from: data)
        guard let array = (obj["queue"] ?? obj["items"]) as? [Any] else { return [] }
        var out: [Track] = []
        for element in array {
            // v0.6.10: dropped the isValidJSONObject pre-check — but see
            // LossyDecoding.lossyArray(fromArray:) v0.6.13-diag note:
            // .fragmentsAllowed is REQUIRED so queue entries that are bare
            // fragments (null/string) encode + fail decode + get skipped,
            // instead of raising an uncatchable NSInvalidArgumentException.
            guard let d = try? JSONSerialization.data(withJSONObject: element,
                                                      options: .fragmentsAllowed)
            else { continue }
            if let t = try? Self.decoder.decode(Track.self, from: d) {
                out.append(t)
            } else if let w = try? Self.decoder.decode(PlaylistItem.self, from: d),
                      let t = w.track {
                out.append(t)
            }
        }
        return out
    }

    /// POST /me/player/queue?uri=... — works on free accounts (unlike
    /// play-with-uri, which 403s PREMIUM_REQUIRED on mobile).
    func queueAdd(uri: String) async throws {
        try await requestVoid(.POST, "/me/player/queue", query: ["uri": uri])
    }

    // MARK: - Browse

    /// Search decodes tracks and playlists independently: a broken playlist
    /// entry can no longer wipe out the track results (v0.3 spinner fix).
    /// v0.3.2 field fix: dev-mode apps cap search at limit=10 (20 → 400
    /// "Invalid limit"), and market=from_token needs user-read-private —
    /// without it every search 403'd. Retry without market as a safety net.
    func search(_ query: String) async throws -> SearchResults {
        let base: [String: String] = ["q": query, "type": "track,playlist", "limit": "10"]
        var data: Data?
        do {
            var q = base
            q["market"] = "from_token"
            data = try await requestData(.GET, "/search", query: q)
        } catch SpotifyError.http(403, _) {
            data = try await requestData(.GET, "/search", query: base)
        }
        guard let data else { return .empty }
        let obj = SpotifyJSON.object(from: data)
        return SearchResults(
            tracks: SpotifyJSON.items(Track.self, in: dict(obj["tracks"])),
            playlists: SpotifyJSON.items(Playlist.self, in: dict(obj["playlists"]))
        )
    }

    func myPlaylists() async throws -> [Playlist] {
        guard let data = try await requestData(.GET, "/me/playlists", query: ["limit": "50"])
        else { return [] }
        return SpotifyJSON.items(Playlist.self, from: data)
    }

    /// Feb-2026 API migration: /playlists/{id}/tracks is gone for dev-mode
    /// apps (403). The replacement is /items, where each entry wraps the
    /// track under `item` (was `track`). Only works for playlists the user
    /// owns or collaborates on — Spotify's own words, no workaround exists.
    /// v0.5.4: paginates past the 100-track page cap so long playlists are
    /// fully in contextItems (playFromQueue's context+offset path covers
    /// every track, not just the first 100).
    // v0.6.25 audit S3: IDs are interpolated into URL PATHS. The host is
    // hardcoded and the token rides in a header, so a poisoned ID cannot
    // leak off-host — but a crafted ID containing / ? # could shift the
    // request path to another endpoint with the user's token. Spotify IDs
    // are alphanumeric by spec; reject anything else before interpolation.
    private static func safeID(_ id: String) throws -> String {
        guard !id.isEmpty,
              id.range(of: "\\A[A-Za-z0-9]+\\z", options: .regularExpression) != nil
        else { throw SpotifyError.network("Invalid Spotify ID") }
        return id
    }

    func playlistItems(_ playlistID: String) async throws -> [Track] {
        try await pagedTracks("/playlists/\(Self.safeID(playlistID))/items", pageSize: 100) { obj in
            SpotifyJSON.items(PlaylistItem.self, in: obj).compactMap(\.track)
        }
    }

    /// GET /albums/{id}/tracks — simplified track objects (no nested album);
    /// Track's lenient decoder fills the gaps. Album pages cap at 50.
    func albumItems(_ albumID: String) async throws -> [Track] {
        try await pagedTracks("/albums/\(Self.safeID(albumID))/tracks", pageSize: 50) { obj in
            SpotifyJSON.items(Track.self, in: obj)
        }
    }

    /// Walk a Spotify paging envelope to the end. Continuation prefers
    /// `has_more`, falls back to `next != null`, and stops on an empty page
    /// (loop-guard). Hard cap 100 pages — Spotify's playlist ceiling is
    /// 10 000 tracks.
    private func pagedTracks(_ path: String, pageSize: Int,
                             decode: ([String: Any]) -> [Track]) async throws -> [Track] {
        var out: [Track] = []
        var offset = 0
        for _ in 0..<100 {
            guard let data = try await requestData(.GET, path, query: [
                "limit": String(pageSize), "offset": String(offset)
            ]) else { break }
            let obj = SpotifyJSON.object(from: data)
            let page = decode(obj)
            out += page
            let hasMore: Bool
            if let hm = obj["has_more"] as? Bool { hasMore = hm }
            else { hasMore = (obj["next"] is String) }
            // Review 11 minor 1: loop on the RAW page size, not the decoded
            // one — the decode closure can filter every entry of a page
            // (local-file rows, decode failures) while has_more is still
            // true, and the server advances offsets by raw items anyway.
            let rawCount = (obj["items"] as? [Any])?.count ?? 0
            if !hasMore || rawCount == 0 { return out }
            // v0.6.25 audit C6: advance by the RAW page size actually
            // returned, not the requested pageSize — a short page with
            // has_more=true used to silently skip the gap.
            offset += rawCount
        }
        return out
    }

    /// POST /playlists/{id}/items (Feb-2026 migration; old /tracks 403s).
    /// Needs playlist-modify-private AND playlist-modify-public scopes —
    /// users must sign out/in once to grant them.
    func addToPlaylist(playlistId: String, uri: String) async throws {
        try await requestVoid(.POST, "/playlists/\(Self.safeID(playlistId))/items",
                              body: ["items": [["uri": uri]]])
    }

    private struct PlaylistItem: Decodable {
        let track: Track?

        private enum CodingKeys: String, CodingKey { case track, item }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            // New /items shape uses `item`; old shape used `track`. Accept both.
            track = c.lenientOptional(Track.self, .item) ?? c.lenientOptional(Track.self, .track)
        }
    }

    private func dict(_ value: Any?) -> [String: Any] {
        value as? [String: Any] ?? [:]
    }

    // MARK: - Plumbing

    private enum Method: String { case GET, POST, PUT }

    /// Single choke point for auth + status handling; returns raw body (nil on
    /// 204/empty) so callers can decode lossily when the payload is volatile.
    private func requestData(_ method: Method, _ path: String,
                             query: [String: String] = [:],
                             body: [String: Any]? = nil) async throws -> Data? {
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
            return data
        case 401: throw SpotifyError.unauthorized
        case 403:
            let bodyStr = String(data: data, encoding: .utf8) ?? "forbidden"
            // Free (ad-supported) accounts: on-demand single-track play is
            // blocked, but queue/playlist-context playback works.
            if bodyStr.contains("PREMIUM_REQUIRED") { throw SpotifyError.premiumRequired }
            // "Restriction violated" = the active device stopped accepting
            // commands (Spotify app backgrounded/sleeping, or an ad is
            // playing). Opening Spotify once clears it.
            if bodyStr.contains("Restriction violated") { throw SpotifyError.restrictionViolated }
            throw SpotifyError.http(403, bodyStr)
        case 409:
            // e.g. "Already added to playlist" — caller decides how to phrase.
            throw SpotifyError.http(409, String(data: data, encoding: .utf8) ?? "conflict")
        case 429:
            let ra = http?.value(forHTTPHeaderField: "Retry-After").flatMap(TimeInterval.init) ?? 5
            throw SpotifyError.rateLimited(retryAfter: ra)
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
        _ = try await requestData(method, path, query: query, body: body)
    }
}
