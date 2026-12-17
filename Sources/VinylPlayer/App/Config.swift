import Foundation

enum Config {
    /// Public client ID — safe to embed (PKCE flow, no secret).
    static let clientID = "0b23644d04d141f291711d566704d067"
    static let redirectURI = "vinylplayer://callback"
    static let callbackScheme = "vinylplayer"
    // v0.3 added playlist-modify scopes (Add to Playlist…). Spotify's Feb-2026
    // /items endpoint needs BOTH modify scopes (community-confirmed). v0.3.2
    // added user-read-private (search market=from_token). Users who signed in
    // before must sign out and back in ONCE — Spotify never widens scopes on a
    // refresh token.
    static let scopes = "user-read-playback-state user-modify-playback-state user-read-currently-playing user-read-private playlist-read-private playlist-modify-private playlist-modify-public user-library-read"
    static let keychainService = "com.eriktruong.vinylplayer"
    // v0.6.25 audit R10: single source for the About-screen version —
    // bump HERE with each release (was a literal in RootView, drift-prone).
    static let appVersion = "0.6.26"
}
