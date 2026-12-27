import AuthenticationServices
import CryptoKit
import Foundation
import UIKit

enum DropboxAuthError: LocalizedError {
    case missingAppKey
    case invalidCallback
    case denied(String)
    case tokenExchangeFailed(String)
    case notAuthenticated

    var errorDescription: String? {
        switch self {
        case .missingAppKey:
            return "Enter your Dropbox App Key first."
        case .invalidCallback:
            return "Dropbox sign-in did not return an authorization code."
        case .denied(let reason):
            return "Dropbox sign-in failed: \(reason)"
        case .tokenExchangeFailed(let details):
            return "Could not complete Dropbox login: \(details)"
        case .notAuthenticated:
            return "Connect your Dropbox account first."
        }
    }
}

@MainActor
final class DropboxAuthClient: NSObject, ObservableObject, ASWebAuthenticationPresentationContextProviding {
    static let redirectScheme = "goodvibrations-listening"
    static let redirectURI = "goodvibrations-listening://auth"

    private static let appKeyStorage = "dropbox_app_key"
    private static let accessTokenStorage = "dropbox_access_token"
    private static let refreshTokenStorage = "dropbox_refresh_token"
    private static let expiryStorage = "dropbox_access_expiry"

    @Published var appKey: String {
        didSet {
            let trimmed = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
            KeychainStore.set(trimmed.isEmpty ? nil : trimmed, for: Self.appKeyStorage)
        }
    }
    @Published private(set) var isConnected: Bool
    @Published private(set) var isAuthenticating = false

    private var activeSession: ASWebAuthenticationSession?

    override init() {
        let bundledKey = (Bundle.main.object(forInfoDictionaryKey: "DropboxAppKey") as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let storedKey = KeychainStore.string(for: Self.appKeyStorage)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.appKey = storedKey.isEmpty ? bundledKey : storedKey
        self.isConnected = KeychainStore.string(for: Self.refreshTokenStorage) != nil
            || KeychainStore.string(for: Self.accessTokenStorage) != nil
        super.init()
    }

    func signIn() async throws {
        let key = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DropboxAuthError.missingAppKey }

        let codeVerifier = Self.generateCodeVerifier()
        let codeChallenge = Self.codeChallenge(for: codeVerifier)
        let state = UUID().uuidString

        var components = URLComponents(string: "https://www.dropbox.com/oauth2/authorize")!
        components.queryItems = [
            URLQueryItem(name: "client_id", value: key),
            URLQueryItem(name: "response_type", value: "code"),
            URLQueryItem(name: "code_challenge", value: codeChallenge),
            URLQueryItem(name: "code_challenge_method", value: "S256"),
            URLQueryItem(name: "token_access_type", value: "offline"),
            URLQueryItem(name: "redirect_uri", value: Self.redirectURI),
            URLQueryItem(name: "state", value: state)
        ]

        guard let authURL = components.url else {
            throw DropboxAuthError.invalidCallback
        }

        isAuthenticating = true
        defer { isAuthenticating = false }

        let callbackURL = try await startWebAuth(url: authURL)
        guard let callbackComponents = URLComponents(url: callbackURL, resolvingAgainstBaseURL: false) else {
            throw DropboxAuthError.invalidCallback
        }

        let queryItems = callbackComponents.queryItems ?? []
        if let error = queryItems.first(where: { $0.name == "error_description" || $0.name == "error" })?.value {
            throw DropboxAuthError.denied(error)
        }
        guard queryItems.first(where: { $0.name == "state" })?.value == state,
              let code = queryItems.first(where: { $0.name == "code" })?.value,
              !code.isEmpty else {
            throw DropboxAuthError.invalidCallback
        }

        try await exchangeCode(code, verifier: codeVerifier, appKey: key)
        isConnected = true
    }

    func signOut() {
        KeychainStore.delete(Self.accessTokenStorage)
        KeychainStore.delete(Self.refreshTokenStorage)
        KeychainStore.delete(Self.expiryStorage)
        isConnected = false
    }

    func validAccessToken() async throws -> String {
        if let token = KeychainStore.string(for: Self.accessTokenStorage),
           let expiryRaw = KeychainStore.string(for: Self.expiryStorage),
           let expiryInterval = TimeInterval(expiryRaw),
           Date(timeIntervalSince1970: expiryInterval).timeIntervalSinceNow > 120 {
            return token
        }

        guard let refreshToken = KeychainStore.string(for: Self.refreshTokenStorage) else {
            if let token = KeychainStore.string(for: Self.accessTokenStorage) {
                return token
            }
            isConnected = false
            throw DropboxAuthError.notAuthenticated
        }

        let key = appKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { throw DropboxAuthError.missingAppKey }

        return try await refreshAccessToken(refreshToken: refreshToken, appKey: key)
    }

    private func startWebAuth(url: URL) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(
                url: url,
                callbackURLScheme: Self.redirectScheme
            ) { [weak self] callbackURL, error in
                self?.activeSession = nil
                if let error {
                    continuation.resume(throwing: error)
                } else if let callbackURL {
                    continuation.resume(returning: callbackURL)
                } else {
                    continuation.resume(throwing: DropboxAuthError.invalidCallback)
                }
            }
            session.presentationContextProvider = self
            session.prefersEphemeralWebBrowserSession = false
            self.activeSession = session
            session.start()
        }
    }

    private func exchangeCode(_ code: String, verifier: String, appKey: String) async throws {
        var request = URLRequest(url: URL(string: "https://api.dropboxapi.com/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode([
            ("code", code),
            ("grant_type", "authorization_code"),
            ("code_verifier", verifier),
            ("client_id", appKey),
            ("redirect_uri", Self.redirectURI)
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "HTTP error"
            throw DropboxAuthError.tokenExchangeFailed(body)
        }

        try persistTokenResponse(data)
    }

    private func refreshAccessToken(refreshToken: String, appKey: String) async throws -> String {
        var request = URLRequest(url: URL(string: "https://api.dropboxapi.com/oauth2/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = Self.formEncode([
            ("grant_type", "refresh_token"),
            ("refresh_token", refreshToken),
            ("client_id", appKey)
        ])

        let (data, response) = try await URLSession.shared.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            let body = String(data: data, encoding: .utf8) ?? "HTTP error"
            throw DropboxAuthError.tokenExchangeFailed(body)
        }

        try persistTokenResponse(data)
        guard let token = KeychainStore.string(for: Self.accessTokenStorage) else {
            throw DropboxAuthError.notAuthenticated
        }
        return token
    }

    private func persistTokenResponse(_ data: Data) throws {
        struct TokenResponse: Decodable {
            let access_token: String
            let refresh_token: String?
            let expires_in: TimeInterval?
        }

        let decoded = try JSONDecoder().decode(TokenResponse.self, from: data)
        KeychainStore.set(decoded.access_token, for: Self.accessTokenStorage)
        if let refresh = decoded.refresh_token, !refresh.isEmpty {
            KeychainStore.set(refresh, for: Self.refreshTokenStorage)
        }
        let expiry = Date().addingTimeInterval(decoded.expires_in ?? 14_400)
        KeychainStore.set(String(expiry.timeIntervalSince1970), for: Self.expiryStorage)
        isConnected = true
    }

    private static func formEncode(_ pairs: [(String, String)]) -> Data {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "+&=?/")
        let encoded = pairs.map { key, value in
            let k = key.addingPercentEncoding(withAllowedCharacters: allowed) ?? key
            let v = value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
            return "\(k)=\(v)"
        }.joined(separator: "&")
        return Data(encoded.utf8)
    }

    private static func generateCodeVerifier() -> String {
        var bytes = [UInt8](repeating: 0, count: 48)
        _ = SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes)
        return base64URLEncode(Data(bytes))
    }

    private static func codeChallenge(for verifier: String) -> String {
        let digest = SHA256.hash(data: Data(verifier.utf8))
        return base64URLEncode(Data(digest))
    }

    private static func base64URLEncode(_ data: Data) -> String {
        data.base64EncodedString()
            .replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }

    // MARK: - ASWebAuthenticationPresentationContextProviding

    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .flatMap(\.windows)
            .first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}
