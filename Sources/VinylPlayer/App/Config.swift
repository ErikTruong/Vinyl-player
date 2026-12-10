import Foundation

enum Config {
    /// Public client ID — safe to embed (PKCE flow, no secret).
    static let clientID = "0b23644d04d141f291711d566704d067"
    static let redirectURI = "vinylplayer://callback"
    static let callbackScheme = "vinylplayer"
    static let scopes = "user-read-playback-state user-modify-playback-state user-read-currently-playing playlist-read-private user-library-read"
    static let keychainService = "com.eriktruong.vinylplayer"
}
