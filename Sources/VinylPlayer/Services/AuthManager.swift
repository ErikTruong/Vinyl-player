import Foundation
import Security
import CryptoKit
import AuthenticationServices
import UIKit

/// Token storage + PKCE OAuth against the Spotify accounts endpoint.
/// Public client (no secret) — required for sideloaded apps and correct for PKCE.
@MainActor
final class AuthManager: ObservableObject {
    static let shared = AuthManager()

    @Published var isSignedIn: Bool = false

    private var accessToken: String?
    private var refreshToken: String?
    private var expiry: Date = .distantPast

    private init() {
        loadFromKeychain()
        isSignedIn = refreshToken != nil || (accessToken != nil && expiry > Date())
    }

    // MARK: - Public

    /// Returns a valid access token, refreshing when within 90s of expiry.
    /// Concurrent callers coalesce into a single in-flight refresh.
    private var refreshTask: Task<String, Error>?

    func currentToken() async throws -> String {
        if let t = accessToken, Date().addingTimeInterval(90) < expiry { return t }
        guard refreshToken != nil else { throw SpotifyError.notSignedIn }
        if let running = refreshTask { return try await running.value }
        let task = Task { [self] in try await renew(refreshToken: refreshToken!) }
        refreshTask = task
        defer { refreshTask = nil }
        return try await task.value
    }

    func signIn() async throws {
        let verifier = Self.randomString(length: 64)
        let challenge = Self.pkceChallenge(from: verifier)
        let state = Self.randomString(length: 16)

        guard var comps = URLComponents(string: "https://accounts.spotify.com/authorize") else {
            throw SpotifyError.network("bad authorize URL")
        }
        comps.queryItems = [
            .init(name: "client_id", value: Config.clientID),
            .init(name: "response_type", value: "code"),
            .init(name: "redirect_uri", value: Config.redirectURI),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "code_challenge", value: challenge),
            .init(name: "state", value: state),
            .init(name: "scope", value: Config.scopes),
            .init(name: "show_dialog", value: "true"),
        ]
        guard let url = comps.url else { throw SpotifyError.network("bad authorize URL") }

        let callback = try await WebAuthSession.present(url: url, scheme: Config.callbackScheme)
        guard
            let comps = URLComponents(url: callback, resolvingAgainstBaseURL: false),
            let items = comps.queryItems,
            let code = items.first(where: { $0.name == "code" })?.value,
            let gotState = items.first(where: { $0.name == "state" })?.value,
            gotState == state
        else {
            if let e = URLComponents(url: callback, resolvingAgainstBaseURL: false)?
                .queryItems?.first(where: { $0.name == "error" })?.value {
                throw SpotifyError.network("auth denied: \(e)")
            }
            throw SpotifyError.network("bad callback")
        }

        let form: [String: String] = [
            "grant_type": "authorization_code",
            "code": code,
            "redirect_uri": Config.redirectURI,
            "client_id": Config.clientID,
            "code_verifier": verifier,
        ]
        try await store(tokenResponse: try await post(form: form))
    }

    func signOut() {
        accessToken = nil; refreshToken = nil; expiry = .distantPast
        isSignedIn = false
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: Config.keychainService]
        SecItemDelete(q as CFDictionary)
    }

    // MARK: - Token plumbing

    private func renew(refreshToken r: String) async throws -> String {
        let form: [String: String] = [
            "grant_type": "refresh_token",
            "refresh_token": r,
            "client_id": Config.clientID,
        ]
        return try await store(tokenResponse: try await post(form: form))
    }

    @discardableResult
    private func store(tokenResponse resp: [String: Any]) throws -> String {
        guard let access = resp["access_token"] as? String else {
            throw SpotifyError.network("no access_token in response")
        }
        accessToken = access
        if let r = resp["refresh_token"] as? String { refreshToken = r }
        let expiresIn = (resp["expires_in"] as? Int) ?? 3600
        expiry = Date().addingTimeInterval(TimeInterval(expiresIn))
        isSignedIn = true
        saveToKeychain()
        return access
    }

    private func post(form: [String: String]) async throws -> [String: Any] {
        let url = URL(string: "https://accounts.spotify.com/api/token")!
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        req.httpBody = form
            .map { "\(encode($0.key))=\(encode($0.value))" }
            .joined(separator: "&")
            .data(using: .utf8)
        let (data, resp) = try await URLSession.shared.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200...299).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? ""
            if (resp as? HTTPURLResponse)?.statusCode == 401 || body.contains("invalid_grant") {
                throw SpotifyError.unauthorized
            }
            throw SpotifyError.http((resp as? HTTPURLResponse)?.statusCode ?? -1, body)
        }
        guard let json = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SpotifyError.network("bad token JSON")
        }
        return json
    }

    private func encode(_ s: String) -> String {
        s.addingPercentEncoding(withAllowedCharacters: .alphanumerics) ?? s
    }

    static func randomString(length: Int) -> String {
        let chars = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789._-")
        var out = ""
        var bytes = [UInt8](repeating: 0, count: length)
        _ = SecRandomCopyBytes(kSecRandomDefault, length, &bytes)
        for b in bytes { out.append(chars[Int(b) % chars.count]) }
        return out
    }

    static func pkceChallenge(from verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return Data(digest).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - Keychain

    private func saveToKeychain() {
        let blob: [String: String] = [
            "access": accessToken ?? "",
            "refresh": refreshToken ?? "",
            "expiry": String(expiry.timeIntervalSince1970),
        ]
        guard let data = try? JSONSerialization.data(withJSONObject: blob) else { return }
        let base: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                   kSecAttrService as String: Config.keychainService]
        SecItemDelete(base as CFDictionary)
        var add = base
        add[kSecValueData as String] = data
        // v0.6.25 audit S1: was AfterFirstUnlock — a stolen, powered-on
        // device (or one rebooted + unlocked by forensic tooling) exposed
        // the refresh token until the next reboot. ThisDeviceOnly also
        // blocks Keychain restore onto another device.
        add[kSecAttrAccessible as String] = kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly
        // Review #110 F1: passcode-LESS devices cannot store anything in
        // that class (SecItemAdd → errSecInteractionNotAllowed) — with the
        // delete above already done, ignoring the status would strand the
        // user in a permanent login loop. Fall back to
        // AfterFirstUnlockThisDeviceOnly: still device-bound (no iCloud
        // restore migration), just the weaker lock.
        if SecItemAdd(add as CFDictionary, nil) == errSecInteractionNotAllowed {
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    private func loadFromKeychain() {
        let q: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                kSecAttrService as String: Config.keychainService,
                                kSecReturnData as String: true,
                                kSecMatchLimit as String: kSecMatchLimitOne]
        var out: CFTypeRef?
        guard SecItemCopyMatching(q as CFDictionary, &out) == errSecSuccess,
              let data = out as? Data,
              let blob = try? JSONSerialization.jsonObject(with: data) as? [String: String]
        else { return }
        accessToken = blob["access"]?.isEmpty == false ? blob["access"] : nil
        refreshToken = blob["refresh"]?.isEmpty == false ? blob["refresh"] : nil
        if let e = Double(blob["expiry"] ?? "") { expiry = Date(timeIntervalSince1970: e) }
    }
}

/// Continuation wrapper around ASWebAuthenticationSession.
enum WebAuthSession {
    private static var keepAlive: [Presenter] = []

    @MainActor
    static func present(url: URL, scheme: String) async throws -> URL {
        try await withCheckedThrowingContinuation { cont in
            let holder = Presenter()
            holder.continuation = cont
            let session = ASWebAuthenticationSessionWrapper(url: url, scheme: scheme, holder: holder)
            holder.session = session
            keepAlive.append(holder)   // retain until the flow completes
            if !session.start() {
                holder.continuation = nil
                retire(holder)
                cont.resume(throwing: SpotifyError.network("auth session failed to start"))
            }
        }
    }

    static func retire(_ holder: Presenter) {
        keepAlive.removeAll { $0 === holder }
    }
}

final class Presenter {
    var continuation: CheckedContinuation<URL, Error>?
    var session: ASWebAuthenticationSessionWrapper?
}

final class ASWebAuthenticationSessionWrapper: NSObject, ASWebAuthenticationPresentationContextProviding {
    private let session: ASWebAuthenticationSession
    private let holder: Presenter

    init(url: URL, scheme: String, holder: Presenter) {
        self.holder = holder
        self.session = ASWebAuthenticationSession(url: url, callbackURLScheme: scheme) { url, error in
            if let url { holder.continuation?.resume(returning: url) }
            else { holder.continuation?.resume(throwing: error ?? SpotifyError.network("auth cancelled")) }
            holder.continuation = nil
            holder.session = nil
            WebAuthSession.retire(holder)
        }
        super.init()
        session.presentationContextProvider = self
        session.prefersEphemeralWebBrowserSession = false
    }

    @discardableResult
    func start() -> Bool { session.start() }

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { ($0 as? UIWindowScene)?.keyWindow }
            .last ?? UIWindow()
    }
}
