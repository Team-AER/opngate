import CryptoKit
import Foundation
import OpnGateKit
import Security

enum WebLoginError: LocalizedError {
    case form, denied, expired, mismatch, unknown, rejected
    var errorDescription: String? {
        switch self {
        case .form: "The server did not provide an OPNsense sign-in form. Verify the address and HTTPS port."
        case .denied: "This account cannot access system information. Check its read permissions."
        case .expired: "Your session ended. Sign in again."
        case .mismatch: "The router certificate changed. Verify its fingerprint independently."
        case .unknown: "Could not verify the login. No automatic retry was made."
        case .rejected: "Sign-in was not accepted. Check your username, password and any required one-time code."
        }
    }
}

struct LoginForm: Sendable {
    private let name: String
    let token: String
    init(_ data: Data) throws {
        guard let html = String(data: data, encoding: .utf8),
            html.contains("name=\"usernamefld\""), html.contains("name=\"passwordfld\""),
            html.contains("name=\"login\""),
            let match = html.firstMatch(
                of: /<input\s+type="hidden"\s+name="([A-Za-z0-9_-]{16,128})"\s+value="([A-Za-z0-9_-]{16,128})"/)
        else { throw WebLoginError.form }
        name = String(match.1)
        token = String(match.2)
    }
    func submission(username: String, password: String) -> Data {
        func encode(_ value: String) -> String {
            value.addingPercentEncoding(
                withAllowedCharacters: CharacterSet(
                    charactersIn:
                        "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")) ?? ""
        }
        return Data("\(name)=\(token)&usernamefld=\(encode(username))&passwordfld=\(encode(password))&login=1".utf8)
    }
}

/// The exception is an exact leaf certificate match for one origin. A changed
/// leaf is rejected even when it would otherwise pass system trust.
private final class RouterPolicy: NSObject, URLSessionTaskDelegate {
    let origin: HTTPSOrigin
    let expected: Data?
    init(origin: HTTPSOrigin, expected: Data?) {
        self.origin = origin
        self.expected = expected
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
        newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void
    ) {
        completionHandler(nil)
    }
    func urlSession(
        _ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
        completionHandler: @escaping @Sendable (URLSession.AuthChallengeDisposition, URLCredential?) -> Void
    ) {
        let protection = challenge.protectionSpace
        guard protection.authenticationMethod == NSURLAuthenticationMethodServerTrust,
            origin.contains(task.originalRequest?.url),
            protection.host.lowercased() == origin.url.host()?.lowercased(),
            protection.port == (origin.url.port ?? 443), let trust = protection.serverTrust
        else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        guard let expected else {
            completionHandler(.performDefaultHandling, nil)
            return
        }
        guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate], let leaf = chain.first,
            Data(SHA256.hash(data: SecCertificateCopyData(leaf) as Data)) == expected
        else {
            completionHandler(.cancelAuthenticationChallenge, nil)
            return
        }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }
}

actor RouterSession: AdministrationTransport {
    let origin: HTTPSOrigin
    private let pinned: Bool
    private var session: URLSession?
    private var form: LoginForm?
    private var authenticated = false
    private var attempted = false

    init(origin: HTTPSOrigin, expected: Data?) {
        self.origin = origin
        self.pinned = expected != nil
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.urlCredentialStorage = nil
        config.httpCookieAcceptPolicy = .always
        config.httpShouldSetCookies = true
        config.requestCachePolicy = .reloadIgnoringLocalCacheData
        config.timeoutIntervalForRequest = 14
        config.timeoutIntervalForResource = 30
        self.session = URLSession(
            configuration: config, delegate: RouterPolicy(origin: origin, expected: expected), delegateQueue: nil)
    }
    deinit { session?.invalidateAndCancel() }
    func invalidate() {
        authenticated = false
        form = nil
        session?.invalidateAndCancel()
        session = nil
    }
    private func load(_ request: URLRequest, limit: Int) async throws -> (HTTPURLResponse, Data) {
        guard let session, origin.contains(request.url) else { throw WebLoginError.expired }
        try Task.checkCancellation()
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, origin.contains(http.url) else {
                throw ConnectionError.redirect
            }
            guard http.expectedContentLength <= limit else { throw ConnectionError.oversizedResponse }
            var data = Data()
            for try await byte in bytes {
                guard data.count < limit else { throw ConnectionError.oversizedResponse }
                data.append(byte)
            }
            try Task.checkCancellation()
            guard self.session === session else { throw WebLoginError.expired }
            return (http, data)
        } catch let err as URLError {
            if err.code == .cancelled && pinned && !Task.isCancelled { throw WebLoginError.mismatch }
            if [
                .serverCertificateHasBadDate, .serverCertificateUntrusted, .serverCertificateNotYetValid,
                .serverCertificateHasUnknownRoot, .secureConnectionFailed,
            ].contains(err.code) {
                if pinned { throw WebLoginError.mismatch }
                throw ConnectionError.untrustedCertificate
            }
            throw err.code == .timedOut ? ConnectionError.timeout : ConnectionError.network
        }
    }
    func prepare() async throws {
        guard !attempted, !authenticated else { throw WebLoginError.expired }
        let (http, html) = try await load(URLRequest(url: origin.url), limit: 1_048_576)
        try HTTPSClient.check(http.statusCode)
        form = try LoginForm(html)
    }

    func signIn(username: String, password: String, certificateConfirmed: Bool) async throws -> FirewallIdentity {
        guard !pinned || certificateConfirmed else { throw WebLoginError.mismatch }
        guard let form, !attempted, !username.isEmpty, !password.isEmpty else { throw WebLoginError.form }
        attempted = true
        var request = URLRequest(url: origin.url)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.setValue(origin.url.absoluteString + "/", forHTTPHeaderField: "Referer")
        request.setValue(origin.url.absoluteString, forHTTPHeaderField: "Origin")
        request.setValue(form.token, forHTTPHeaderField: "X-CSRFToken")
        request.httpBody = form.submission(username: username, password: password)
        let (http, html) = try await load(request, limit: 1_048_576)
        if http.statusCode == 200 && (try? LoginForm(html)) != nil { throw WebLoginError.rejected }
        guard [302, 303].contains(http.statusCode), let location = http.value(forHTTPHeaderField: "Location"),
            let target = URL(string: location, relativeTo: origin.url)?.absoluteURL, origin.contains(target),
            !target.path.hasPrefix("/ui/user_portal")
        else { throw WebLoginError.unknown }
        // Never load a landing URL or execute web UI scripts. Verify identity with a single read.
        authenticated = true
        do { return try FirewallIdentity(response: await self.request(HTTPSClient.identityRoute, body: nil)) } catch {
            invalidate()
            throw error
        }
    }

    func request(_ path: String, body: JSON?) async throws -> JSON {
        guard ReadPolicy.allows(path, body: body) else { throw OperationError.restricted }
        return try await perform(path, body: body)
    }

    func send(_ change: ReviewedChange) async throws -> JSON {
        return try await perform(change.path, body: change.body)
    }

    private func perform(_ path: String, body: JSON?) async throws -> JSON {
        guard authenticated, let form else { throw WebLoginError.expired }
        var req = URLRequest(url: try origin.apiURL(for: path))
        req.setValue("application/json", forHTTPHeaderField: "Accept")
        req.setValue("XMLHttpRequest", forHTTPHeaderField: "X-Requested-With")
        req.setValue(form.token, forHTTPHeaderField: "X-CSRFToken")
        req.setValue(origin.url.absoluteString + "/", forHTTPHeaderField: "Referer")
        if let body {
            req.httpMethod = "POST"
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            req.httpBody = try JSONEncoder().encode(body)
        }
        let (http, data) = try await load(req, limit: 16 * 1_024 * 1_024)
        if http.statusCode == 401 || (300..<400).contains(http.statusCode) || http.mimeType == "text/html" {
            throw WebLoginError.expired
        }
        if http.statusCode == 403 { throw WebLoginError.denied }
        try HTTPSClient.check(http.statusCode)
        guard let json = try? JSONDecoder().decode(JSON.self, from: data) else { throw ConnectionError.invalidResponse }
        return json
    }
}

extension RouterSession {
    func legacy(_ page: LegacyPage) async throws -> LegacySnapshot {
        guard authenticated else { throw WebLoginError.expired }
        let url = origin.url.appendingPathComponent(String(page.rawValue.dropFirst()))
        guard url.path == page.rawValue, url.query == nil else { throw OperationError.restricted }
        let (http, data) = try await load(URLRequest(url: url), limit: 2_097_152)
        if http.statusCode == 401 || (300..<400).contains(http.statusCode) || (try? LoginForm(data)) != nil {
            throw WebLoginError.expired
        }
        if http.statusCode == 403 { throw WebLoginError.denied }
        try HTTPSClient.check(http.statusCode)
        guard http.mimeType == "text/html" else { throw OperationError.invalid }
        return try LegacySnapshot.parse(data, for: page)
    }
}
