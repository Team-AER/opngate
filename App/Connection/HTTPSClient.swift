import Darwin
import Foundation
import OpnGateKit
import Security

struct HTTPSOrigin: Equatable, Sendable {
    let url: URL
    private let host: String
    private let port: Int

    init(_ input: String) throws {
        let value = input.trimmingCharacters(in: .whitespacesAndNewlines)
        let address = value.contains("://") ? value : "https://" + value
        let authority = address.dropFirst(8).prefix(while: { $0 != "/" })
        guard !value.isEmpty, value.utf8.count <= 512,
            !value.contains("%"), !value.contains("\\"),
            !value.unicodeScalars.contains(
                where: CharacterSet.whitespacesAndNewlines.union(.controlCharacters).contains),
            let source = URLComponents(string: address, encodingInvalidCharacters: false),
            source.scheme?.lowercased() == "https", source.user == nil, source.password == nil,
            source.query == nil, source.fragment == nil,
            source.path.isEmpty || source.path == "/", !authority.hasSuffix(":")
        else {
            throw ConnectionError.invalidOrigin
        }
        guard let rawHost = source.host?.lowercased(), !rawHost.isEmpty else {
            throw ConnectionError.invalidOrigin
        }
        let normalizedHost = rawHost.hasSuffix(".") ? String(rawHost.dropLast()) : rawHost
        let hostLiteral = normalizedHost.trimmingCharacters(in: CharacterSet(charactersIn: "[]"))
        var ipv6 = in6_addr()
        if normalizedHost.contains(":") {
            guard inet_pton(AF_INET6, hostLiteral, &ipv6) == 1 else { throw ConnectionError.invalidOrigin }
        } else {
            let labels = normalizedHost.split(separator: ".", omittingEmptySubsequences: false)
            guard normalizedHost.utf8.count <= 253, labels.allSatisfy(Self.isDNSLabel) else {
                throw ConnectionError.invalidOrigin
            }
        }
        let port = source.port ?? 443
        guard (1...65_535).contains(port) else { throw ConnectionError.invalidOrigin }
        var components = URLComponents()
        components.scheme = "https"
        components.host = normalizedHost
        components.port = source.port
        guard let url = components.url else { throw ConnectionError.invalidOrigin }
        self.url = url
        self.host = normalizedHost
        self.port = port
    }

    init(_ url: URL) throws {
        try self.init(url.absoluteString)
    }

    func contains(_ url: URL?) -> Bool {
        guard let url, let candidate = URLComponents(url: url, resolvingAgainstBaseURL: false) else { return false }
        return candidate.scheme?.lowercased() == "https" && candidate.host?.lowercased() == host
            && (candidate.port ?? 443) == port && candidate.user == nil && candidate.password == nil
    }

    func apiURL(for route: String) throws -> URL {
        let segments = route.split(separator: "/", omittingEmptySubsequences: false)
        guard route.utf8.count <= 2_048, segments.count >= 3, segments.first?.lowercased() != "api" else {
            throw ConnectionError.invalidRoute
        }
        let allowed = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        let encoded = try segments.map { segment in
            guard !segment.isEmpty, segment != ".", segment != "..",
                segment.rangeOfCharacter(from: CharacterSet(charactersIn: "?#%\\").union(.controlCharacters)) == nil,
                let value = segment.addingPercentEncoding(withAllowedCharacters: allowed)
            else {
                throw ConnectionError.invalidRoute
            }
            return value
        }
        var target = URLComponents(url: url, resolvingAgainstBaseURL: false)
        target?.percentEncodedPath = "/api/" + encoded.joined(separator: "/")
        guard let url = target?.url, contains(url) else { throw ConnectionError.invalidRoute }
        return url
    }

    private static func isDNSLabel(_ label: Substring) -> Bool {
        !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
            && label.utf8.allSatisfy { (97...122).contains($0) || (48...57).contains($0) || $0 == 45 }
    }
}

struct APICredentials: Codable, Equatable, Sendable {
    let key: String
    let secret: String

    init(key: String, secret: String) throws {
        guard Self.valid(key), Self.valid(secret), !key.contains(":") else {
            throw ConnectionError.invalidKey
        }
        self.key = key
        self.secret = secret
    }

    init(contents: Data) throws {
        guard contents.count <= 8_192, let source = String(data: contents, encoding: .utf8) else {
            throw ConnectionError.invalidKeyFile
        }
        var fields: [String: String] = [:]
        for line in source.drop(while: { $0 == "\u{FEFF}" }).split(whereSeparator: \.isNewline) {
            let pieces = line.split(separator: "=", maxSplits: 1, omittingEmptySubsequences: false)
            guard pieces.count == 2, ["key", "secret"].contains(pieces[0]), fields[String(pieces[0])] == nil else {
                throw ConnectionError.invalidKeyFile
            }
            fields[String(pieces[0])] = String(pieces[1])
        }
        guard let key = fields["key"], let secret = fields["secret"] else {
            throw ConnectionError.invalidKeyFile
        }
        try self.init(key: key, secret: secret)
    }

    private static func valid(_ value: String) -> Bool {
        !value.isEmpty && value.utf8.count <= 2_048 && value.utf8.allSatisfy { (33...126).contains($0) }
    }

    var authorization: String {
        "Basic " + Data("\(key):\(secret)".utf8).base64EncodedString()
    }
}

enum ConnectionError: Error, LocalizedError, Equatable {
    case invalidOrigin, invalidRoute, invalidPayload, invalidKey, invalidKeyFile, unavailableKey, storage
    case expiredCertificate, certificateName, untrustedCertificate, tls, redirect
    case credentialsRejected, denied, unknownRoute, unavailableProvider, rateLimited, server, network, timeout
    case invalidResponse, oversizedResponse, unrecognizedAPI, identityChanged, authenticationRequired

    var errorDescription: String? {
        switch self {
        case .invalidOrigin:
            "Enter an HTTPS host or IP address with an optional port from 1 through 65535. Use brackets for IPv6."
        case .invalidRoute: "The requested API route is invalid."
        case .invalidPayload: "The request contains unsupported data."
        case .invalidKey: "Enter a valid API key and secret."
        case .invalidKeyFile: "Choose the OPNsense key file containing a key and secret."
        case .unavailableKey: "Unlock this device to access the saved profile. If the key is missing, replace it."
        case .storage: "The profile could not be read or saved in Keychain."
        case .expiredCertificate: "The HTTPS certificate is expired or its validity period has yet to begin."
        case .certificateName: "The HTTPS certificate does not match the selected host."
        case .untrustedCertificate:
            "iOS could not establish trust for the HTTPS certificate. Check its chain and the trusted root on this device."
        case .tls: "The secure HTTPS connection failed. Check the server’s TLS and certificate settings."
        case .redirect: "The firewall redirected this request. Enter its final management HTTPS address."
        case .credentialsRejected: "The firewall rejected the API key or secret."
        case .denied: "This API key does not have permission for the requested operation."
        case .unknownRoute: "The API route is unavailable on this firewall."
        case .unavailableProvider: "The API provider is currently unavailable."
        case .rateLimited: "The firewall requested a pause. Try again shortly."
        case .server: "The firewall returned a server error."
        case .network:
            "The firewall could not be reached. Check your network, VPN and Local Network access in Settings."
        case .timeout: "The request timed out."
        case .invalidResponse: "The firewall returned an unexpected response."
        case .oversizedResponse: "The firewall response exceeded the size limit."
        case .unrecognizedAPI: "The firewall responded, but its system information did not match the OPNsense API."
        case .identityChanged:
            "The reported firewall name changed. Verify the target independently before creating a new profile."
        case .authenticationRequired: "Device authentication is required to enable changes."
        }
    }
}

private final class HTTPSPolicy: NSObject, URLSessionTaskDelegate {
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
        let disposition: URLSession.AuthChallengeDisposition =
            challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust
            ? .performDefaultHandling : .rejectProtectionSpace
        completionHandler(disposition, nil)
    }
}

actor HTTPSClient: AdministrationTransport {
    private let origin: HTTPSOrigin
    private var credentials: APICredentials?
    private var session: URLSession?
    private static let responseLimit = 16 * 1_024 * 1_024
    static let identityRoute = "diagnostics/system/system_information"

    init(origin: HTTPSOrigin, credentials: APICredentials? = nil) {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.urlCache = nil
        configuration.httpCookieStorage = nil
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.requestCachePolicy = .reloadIgnoringLocalCacheData
        configuration.timeoutIntervalForRequest = 15
        configuration.timeoutIntervalForResource = 30
        self.origin = origin
        self.credentials = credentials
        self.session = URLSession(configuration: configuration, delegate: HTTPSPolicy(), delegateQueue: nil)
    }

    deinit { session?.invalidateAndCancel() }

    func invalidate() {
        session?.invalidateAndCancel()
        session = nil
        credentials = nil
    }

    func verifyTrust() async throws {
        // The unauthenticated request establishes TLS trust without exposing an API key.
        _ = try await load(Self.identityRoute, body: nil, trustOnly: true)
    }

    func request(_ path: String, body: JSON?) async throws -> JSON {
        guard ReadPolicy.allows(path, body: body) else { throw OperationError.restricted }
        return try await perform(path, body: body)
    }

    func send(_ change: ReviewedChange) async throws -> JSON {
        return try await perform(change.path, body: change.body)
    }

    private func perform(_ path: String, body: JSON?) async throws -> JSON {
        let data = try await load(path, body: body)
        do {
            return try JSONDecoder().decode(JSON.self, from: data)
        } catch {
            throw ConnectionError.invalidResponse
        }
    }

    private func load(_ path: String, body: JSON?, trustOnly: Bool = false) async throws -> Data {
        guard let session else { throw CancellationError() }
        var request = URLRequest(url: trustOnly ? origin.url : try origin.apiURL(for: path))
        request.httpShouldHandleCookies = false
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.httpMethod = "POST"
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            do {
                request.httpBody = try JSONEncoder().encode(body)
            } catch {
                throw ConnectionError.invalidPayload
            }
        } else {
            request.httpMethod = "GET"
        }
        if !trustOnly, let credentials {
            request.setValue(credentials.authorization, forHTTPHeaderField: "Authorization")
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            defer { bytes.task.cancel() }
            guard let http = response as? HTTPURLResponse, origin.contains(http.url) else {
                throw ConnectionError.invalidResponse
            }
            try Task.checkCancellation()
            if trustOnly, http.statusCode != 407 { return Data() }
            try Self.check(http.statusCode)
            guard response.expectedContentLength <= Self.responseLimit else { throw ConnectionError.oversizedResponse }
            var data = Data()
            for try await byte in bytes {
                guard data.count < Self.responseLimit else { throw ConnectionError.oversizedResponse }
                data.append(byte)
            }
            try Task.checkCancellation()
            return data
        } catch let error as ConnectionError {
            throw error
        } catch let error as URLError {
            if error.code == .cancelled { throw CancellationError() }
            throw Self.classify(error)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw ConnectionError.network
        }
    }

    static func check(_ status: Int) throws {
        switch status {
        case 200...299: return
        case 300...399: throw ConnectionError.redirect
        case 401: throw ConnectionError.credentialsRejected
        case 403: throw ConnectionError.denied
        case 404, 405: throw ConnectionError.unknownRoute
        case 429: throw ConnectionError.rateLimited
        case 503: throw ConnectionError.unavailableProvider
        case 500...599: throw ConnectionError.server
        default: throw ConnectionError.invalidResponse
        }
    }

    private static func classify(_ error: URLError) -> ConnectionError {
        var cause: NSError? = error as NSError
        for _ in 0..<4 {
            guard let current = cause else { break }
            if current.code == Int(errSecHostNameMismatch) || current.code == Int(errSSLHostNameMismatch) {
                return .certificateName
            }
            cause = current.userInfo[NSUnderlyingErrorKey] as? NSError
        }
        switch error.code {
        case .serverCertificateHasBadDate, .serverCertificateNotYetValid: return .expiredCertificate
        case .serverCertificateUntrusted, .serverCertificateHasUnknownRoot: return .untrustedCertificate
        case .secureConnectionFailed, .clientCertificateRejected, .clientCertificateRequired: return .tls
        case .userAuthenticationRequired: return .credentialsRejected
        case .timedOut: return .timeout
        default: return .network
        }
    }
}
