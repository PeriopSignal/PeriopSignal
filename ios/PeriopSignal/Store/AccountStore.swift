import AuthenticationServices
import CryptoKit
import Foundation
import Observation
import Security
import UIKit

/// The optional account (1.14). Apple's or Google's sign-in gives a token that Firebase's web service exchanges for one of its
/// own; one Firestore document per reader holds the lists (AccountSync). Plain requests: no Firebase code is in the app.
/// Apple is asked for no name or email address; Google's token carries the email address.
@MainActor
@Observable
final class AccountStore {
    enum Provider: String, Codable { case apple = "apple.com", google = "google.com"
        var name: String { self == .apple ? "Apple" : "Google" }
    }
    private struct Session: Codable { var uid: String; var refresh: String; var provider: Provider }
    private struct Known: Codable { var uid: String; var items: AccountSync.Items }
    enum Failure: Error { case cancelled, http(Int, String), bad }

    private(set) var provider: Provider?
    private(set) var busy = false
    private(set) var status = ""
    var config: AccountConfig?

    @ObservationIgnored private var session: Session? { didSet { provider = session?.provider } }
    @ObservationIgnored private var token: (value: String, until: Date)?
    @ObservationIgnored private var again = false
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private let web = WebSignIn()
    @ObservationIgnored private let saved: SavedStore
    @ObservationIgnored private let read: ReadStore
    @ObservationIgnored private let favorites: FavoritesStore
    @ObservationIgnored private let notes: PaperNotes
    private static let knownKey = "ps.sync.known"

    init(saved: SavedStore, read: ReadStore, favorites: FavoritesStore, notes: PaperNotes) {
        self.saved = saved; self.read = read; self.favorites = favorites; self.notes = notes
        if let d = Keychain.read(), let s = try? JSONDecoder().decode(Session.self, from: d) { session = s; provider = s.provider }
    }

    // MARK: The phone's lists

    var here: AccountSync.Here {
        var o: AccountSync.Here = [:]
        for i in saved.ids { o["s:" + i] = .flag(1) }
        for i in read.ids { o["r:" + i] = .flag(1) }
        for i in favorites.keys { o["f:" + i] = .flag(1) }
        for (i, t) in notes.notes { o["n:" + i] = .text(t) }
        return o
    }

    private func put(_ items: AccountSync.Items) {
        let p = items.filter { $0.value.value.isSet }
        func ids(_ kind: String) -> [String] { p.keys.filter { $0.hasPrefix(kind) }.map { String($0.dropFirst(2)) } }
        saved.replace(Set(ids("s:")))
        read.replace(Set(ids("r:")))
        let starred = p.filter { $0.key.hasPrefix("f:") }.sorted { a, b in
            a.value.time == b.value.time ? a.key < b.key : a.value.time < b.value.time
        }.map { String($0.key.dropFirst(2)) }
        // The order on this phone stays; a tool starred elsewhere goes to the end.
        favorites.replace(favorites.keys.filter(starred.contains) + starred.filter { !favorites.keys.contains($0) })
        var n: [String: String] = [:]
        for i in ids("n:") { if case .text(let t)? = p["n:" + i]?.value { n[i] = t } }
        notes.replace(n)
    }

    // MARK: Sync

    /// After a change, once the reader has paused.
    func changed() {
        guard session != nil, config?.usable == true else { return }
        waiting?.cancel()
        waiting = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled { await self?.sync() }
        }
    }

    func sync() async {
        guard session != nil, config?.usable == true else { return }
        if busy { again = true; return }
        busy = true
        do {
            var tries = 0
            while true {
                do { try await pass(); break } catch Failure.http(let code, _) where [400, 409, 412].contains(code) && tries < 2 { tries += 1 }
            }
            status = "Up to date"
        } catch Failure.http(let code, let why) where code == 400 && (why.contains("USER_NOT_FOUND") || why.contains("TOKEN_EXPIRED") || why.contains("USER_DISABLED")) {
            forget(); status = "You were signed out. Sign in again to sync."
        } catch { status = "Could not sync just now. It will try again." }
        busy = false
        if again { again = false; await sync() }
    }

    private func pass() async throws {
        guard let s = session else { return }
        let now = Int64(Date().timeIntervalSince1970 * 1000), before = here
        let doc = try await document("GET")
        let remote = (doc?.items.data(using: .utf8)).map(AccountSync.clean) ?? [:]
        let known = UserDefaults.standard.data(forKey: Self.knownKey).flatMap { try? JSONDecoder().decode(Known.self, from: $0) }
        var mine = known?.uid == s.uid ? AccountSync.merge(AccountSync.stamp(known?.items ?? [:], before, now: now), remote, now: now)
                                       : AccountSync.join(remote, before, now: now)
        if mine != remote {
            let text = String(decoding: try JSONEncoder().encode(mine), as: UTF8.self)
            _ = try await document("PATCH", query: doc.map { [URLQueryItem(name: "currentDocument.updateTime", value: $0.updated)] } ?? [URLQueryItem(name: "currentDocument.exists", value: "false")],
                                   body: ["fields": ["items": ["stringValue": text]]])
        }
        // Signed out, or as someone else, while the request was under way: nothing of it is used.
        guard session?.uid == s.uid else { return }
        UserDefaults.standard.set(try JSONEncoder().encode(Known(uid: s.uid, items: mine)), forKey: Self.knownKey)
        let after = here
        if after != before { mine = AccountSync.during(mine, before: before, after: after, now: Int64(Date().timeIntervalSince1970 * 1000)); again = true }
        put(mine)
    }

    // MARK: Sign in and out

    func signIn(_ p: Provider) async {
        guard let c = config, c.usable, !busy else { return }
        status = ""
        do {
            let t = try await credential(p, c)
            try await exchange(t.body, provider: p, c)
            await sync()
        } catch Failure.cancelled { } catch Failure.http(_, let why) where why.contains("needConfirmation") {
            status = "You first signed in with the other button. Use that one."
        } catch { status = "That did not work. Try again in a moment." }
    }

    func signOut() { forget(); status = "" }

    /// Removes the document and the account. What is on this phone stays. Signing in once more proves who is asking, and gives
    /// the code Apple needs to end the app's access.
    func deleteAccount() async {
        guard let c = config, let p = session?.provider, let uid = session?.uid, !busy else { return }
        do {
            let t = try await credential(p, c)
            try await exchange(t.body, provider: p, c)
            guard session?.uid == uid else { status = "That is a different account. Nothing was deleted."; return }
            _ = try await document("DELETE")
            let id = try await idToken()
            if let code = t.appleCode {
                // Not a reason to keep the account if it fails.
                _ = try? await post("https://identitytoolkit.googleapis.com/v2/accounts:revokeToken?key=" + c.apiKey,
                                    ["providerId": "apple.com", "tokenType": "3", "token": code, "idToken": id])
            }
            _ = try await post("https://identitytoolkit.googleapis.com/v1/accounts:delete?key=" + c.apiKey, ["idToken": id])
            forget(); status = "Account deleted."
        } catch Failure.cancelled { } catch { status = "The account could not be deleted. Try again in a moment." }
    }

    private func forget() {
        waiting?.cancel()
        session = nil; token = nil
        Keychain.write(nil)
        UserDefaults.standard.removeObject(forKey: Self.knownKey)
    }

    private func credential(_ p: Provider, _ c: AccountConfig) async throws -> (body: String, appleCode: String?) {
        switch p {
        case .apple:
            let nonce = WebSignIn.random()
            let a = try await web.apple(nonceHash: SHA256.hash(data: Data(nonce.utf8)).map { String(format: "%02x", $0) }.joined())
            return ("id_token=" + WebSignIn.escape(a.token) + "&nonce=" + nonce + "&providerId=apple.com", a.code)
        case .google:
            guard let client = c.googleClientID, !client.isEmpty else { throw Failure.bad }
            return ("id_token=" + WebSignIn.escape(try await web.google(client: client)) + "&providerId=google.com", nil)
        }
    }

    private func exchange(_ body: String, provider p: Provider, _ c: AccountConfig) async throws {
        let r = try await post("https://identitytoolkit.googleapis.com/v1/accounts:signInWithIdp?key=" + c.apiKey,
                               ["postBody": body, "requestUri": "http://localhost", "returnSecureToken": true, "returnIdpCredential": false])
        if r["needConfirmation"] as? Bool == true { throw Failure.http(200, "needConfirmation") }
        guard let id = r["idToken"] as? String, let refresh = r["refreshToken"] as? String, let uid = r["localId"] as? String else { throw Failure.bad }
        keep(Session(uid: uid, refresh: refresh, provider: p))
        token = (id, Date().addingTimeInterval((Double(r["expiresIn"] as? String ?? "") ?? 3600) - 120))
    }

    private func keep(_ s: Session) { session = s; Keychain.write(try? JSONEncoder().encode(s)) }

    private func idToken() async throws -> String {
        if let t = token, t.until > Date() { return t.value }
        guard let c = config, var s = session else { throw Failure.bad }
        let r = try await post("https://securetoken.googleapis.com/v1/token?key=" + c.apiKey, ["grant_type": "refresh_token", "refresh_token": s.refresh])
        guard let id = r["id_token"] as? String else { throw Failure.bad }
        if let n = r["refresh_token"] as? String, n != s.refresh, session?.uid == s.uid { s.refresh = n; keep(s) }
        token = (id, Date().addingTimeInterval((Double(r["expires_in"] as? String ?? "") ?? 3600) - 120))
        return id
    }

    // MARK: Requests

    private func document(_ method: String, query: [URLQueryItem] = [], body: [String: Any]? = nil) async throws -> (items: String, updated: String)? {
        guard let c = config, let s = session else { throw Failure.bad }
        guard var u = URLComponents(string: "https://firestore.googleapis.com/v1/projects/" + c.projectId + "/databases/(default)/documents/users/" + s.uid) else { throw Failure.bad }
        if !query.isEmpty { u.queryItems = query }
        guard let url = u.url else { throw Failure.bad }
        var q = URLRequest(url: url, timeoutInterval: 20)
        q.httpMethod = method
        q.setValue("Bearer " + (try await idToken()), forHTTPHeaderField: "Authorization")
        if let body { q.httpBody = try JSONSerialization.data(withJSONObject: body); q.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        let r: [String: Any]
        do { r = try await send(q) } catch Failure.http(404, _) where method == "GET" { return nil }
        guard let updated = r["updateTime"] as? String else { return nil }
        let fields = r["fields"] as? [String: Any]
        return ((fields?["items"] as? [String: Any])?["stringValue"] as? String ?? "", updated)
    }

    private func post(_ url: String, _ body: [String: Any]) async throws -> [String: Any] {
        guard let u = URL(string: url) else { throw Failure.bad }
        var q = URLRequest(url: u, timeoutInterval: 20)
        q.httpMethod = "POST"
        q.setValue("application/json", forHTTPHeaderField: "Content-Type")
        q.httpBody = try JSONSerialization.data(withJSONObject: body)
        return try await send(q)
    }

    private func send(_ q: URLRequest) async throws -> [String: Any] {
        let (d, resp) = try await URLSession.shared.data(for: q)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw Failure.http(code, String(decoding: d.prefix(600), as: UTF8.self)) }
        return (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] ?? [:]
    }
}

/// Apple's sheet and Google's page, each as one awaited call.
@MainActor
final class WebSignIn: NSObject, ASAuthorizationControllerDelegate, ASAuthorizationControllerPresentationContextProviding, ASWebAuthenticationPresentationContextProviding {
    private var appleDone: CheckedContinuation<(token: String, code: String?), Error>?
    private var controller: ASAuthorizationController?
    private var page: ASWebAuthenticationSession?

    static func random() -> String {
        var b = [UInt8](repeating: 0, count: 32)
        // Without random bytes there is no safe sign-in.
        precondition(SecRandomCopyBytes(kSecRandomDefault, b.count, &b) == errSecSuccess)
        return base64URL(Data(b))
    }
    static func base64URL(_ d: Data) -> String {
        d.base64EncodedString().replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }
    static func escape(_ s: String) -> String { s.addingPercentEncoding(withAllowedCharacters: .alphanumerics.union(CharacterSet(charactersIn: "-._~"))) ?? s }
    /// "123-abc.apps.googleusercontent.com" → "com.googleusercontent.apps.123-abc", the address Google sends an iOS app back to.
    static func scheme(_ client: String) -> String { client.split(separator: ".").reversed().joined(separator: ".") }

    func apple(nonceHash: String) async throws -> (token: String, code: String?) {
        try await withCheckedThrowingContinuation { done in
            appleDone?.resume(throwing: AccountStore.Failure.cancelled)
            appleDone = done
            let r = ASAuthorizationAppleIDProvider().createRequest()
            r.requestedScopes = []
            r.nonce = nonceHash
            let c = ASAuthorizationController(authorizationRequests: [r])
            c.delegate = self; c.presentationContextProvider = self
            controller = c
            c.performRequests()
        }
    }

    func google(client: String) async throws -> String {
        let verifier = Self.random(), state = Self.random(), back = Self.scheme(client) + ":/oauth2redirect"
        var u = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        u.queryItems = [URLQueryItem(name: "client_id", value: client), URLQueryItem(name: "redirect_uri", value: back), URLQueryItem(name: "response_type", value: "code"),
                        URLQueryItem(name: "scope", value: "openid email"), URLQueryItem(name: "state", value: state), URLQueryItem(name: "code_challenge_method", value: "S256"),
                        URLQueryItem(name: "code_challenge", value: Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8)))))]
        guard let start = u.url else { throw AccountStore.Failure.bad }
        let answer: URL = try await withCheckedThrowingContinuation { done in
            let s = ASWebAuthenticationSession(url: start, callbackURLScheme: Self.scheme(client)) { url, error in
                if let url { done.resume(returning: url) }
                else { done.resume(throwing: (error as? ASWebAuthenticationSessionError)?.code == .canceledLogin ? AccountStore.Failure.cancelled : AccountStore.Failure.bad) }
            }
            s.presentationContextProvider = self
            page = s
            s.start()
        }
        let got = URLComponents(url: answer, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard got.first(where: { $0.name == "state" })?.value == state, let code = got.first(where: { $0.name == "code" })?.value else { throw AccountStore.Failure.bad }
        var q = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!, timeoutInterval: 20)
        q.httpMethod = "POST"
        q.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        q.httpBody = Data([("client_id", client), ("code", code), ("code_verifier", verifier), ("grant_type", "authorization_code"), ("redirect_uri", back)]
            .map { $0.0 + "=" + Self.escape($0.1) }.joined(separator: "&").utf8)
        let (d, _) = try await URLSession.shared.data(for: q)
        guard let id = ((try? JSONSerialization.jsonObject(with: d)) as? [String: Any])?["id_token"] as? String else { throw AccountStore.Failure.bad }
        return id
    }

    func authorizationController(controller: ASAuthorizationController, didCompleteWithAuthorization a: ASAuthorization) {
        let c = a.credential as? ASAuthorizationAppleIDCredential
        if let t = c?.identityToken.flatMap({ String(data: $0, encoding: .utf8) }) {
            appleDone?.resume(returning: (t, c?.authorizationCode.flatMap { String(data: $0, encoding: .utf8) }))
        } else { appleDone?.resume(throwing: AccountStore.Failure.bad) }
        appleDone = nil
    }
    func authorizationController(controller: ASAuthorizationController, didCompleteWithError error: Error) {
        appleDone?.resume(throwing: (error as? ASAuthorizationError)?.code == .canceled ? AccountStore.Failure.cancelled : AccountStore.Failure.bad)
        appleDone = nil
    }
    func presentationAnchor(for controller: ASAuthorizationController) -> ASPresentationAnchor { window }
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor { window }
    private var window: ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first(where: \.isKeyWindow) ?? ASPresentationAnchor()
    }
}

/// The sign-in's refresh token, in this phone's keychain only.
private enum Keychain {
    private static var base: [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "org.periopsignal.account", kSecAttrAccount as String: "session"] }
    static func read() -> Data? {
        var q = base; q[kSecReturnData as String] = true
        var r: AnyObject?
        return SecItemCopyMatching(q as CFDictionary, &r) == errSecSuccess ? r as? Data : nil
    }
    static func write(_ d: Data?) {
        SecItemDelete(base as CFDictionary)
        guard let d else { return }
        var q = base
        q[kSecValueData as String] = d
        q[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
        SecItemAdd(q as CFDictionary, nil)
    }
}
