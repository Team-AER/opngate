import Foundation
import LocalAuthentication
import OpnGateKit
import Security

struct WebLogin: Codable, Sendable, Equatable {
    let profile: Profile
    let username: String
    let password: String
    let pin: Data?
    let verifiedName: String

    func validated() throws -> Self {
        guard profile.id != Profile.disconnected.id,
            Self.validLabel(profile.name, maximum: 255), Self.validLabel(profile.environment, maximum: 96),
            Self.validLabel(username, maximum: 255), Self.validLabel(verifiedName, maximum: 255),
            !password.isEmpty, password.utf8.count <= 8_192, !password.utf8.contains(0)
        else { throw WebVaultError.invalidLogin }
        if let pin, pin.count != 32 { throw WebVaultError.invalidPin }
        let origin = try Self.canonicalOrigin(profile.origin)
        let normalized = Profile(
            id: profile.id, name: profile.name, origin: origin, environment: profile.environment,
            allowsChanges: false)
        return Self(profile: normalized, username: username, password: password, pin: pin, verifiedName: verifiedName)
    }

    /// Selector attributes retain only the connection origin and an optional presentation label.
    var selector: Profile {
        let label = profile.name
        let isIdentity = label.localizedCaseInsensitiveContains(verifiedName)
        let isLogin = label.localizedCaseInsensitiveContains(username)
        let resemblesSecret = label.contains(password)
        return Profile(
            id: profile.id,
            name: isIdentity || isLogin || resemblesSecret ? profile.origin.absoluteString : label,
            origin: profile.origin, environment: "Web login")
    }

    private static func canonicalOrigin(_ input: URL) throws -> URL {
        let validated = try HTTPSOrigin(input).url
        guard var target = URLComponents(url: validated, resolvingAgainstBaseURL: false), target.port == 443 else {
            return validated
        }
        target.port = nil
        return target.url ?? validated
    }

    private static func validLabel(_ value: String, maximum: Int) -> Bool {
        !value.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && value.utf8.count <= maximum
            && !value.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
    }
}

enum WebVaultError: LocalizedError, Equatable {
    case invalidLogin, invalidPin, originChanged, missing, passcodeRequired, authenticationRequired, storage

    var errorDescription: String? {
        switch self {
        case .invalidLogin: "Enter a valid username and password, and verify the firewall before saving."
        case .invalidPin: "The confirmed certificate fingerprint must be a SHA-256 digest."
        case .originChanged: "This saved login belongs to a different HTTPS address."
        case .missing: "This saved login is no longer available."
        case .passcodeRequired: "Set a device passcode to save this login in Keychain."
        case .authenticationRequired: "Device authentication is required to access this saved login."
        case .storage: "Keychain could not complete the saved login operation."
        }
    }
}

struct WebVault: Sendable {
    private let service: String

    init(service: String = (Bundle.main.bundleIdentifier ?? "opngate") + ".web-logins") {
        self.service = service
    }

    func list() throws -> [Profile] {
        var query = nonInteractiveQuery()
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try Self.check(status)
        guard let items = result as? [[String: Any]] else { throw WebVaultError.storage }
        return try items.map(Self.selector).sorted { lhs, rhs in
            let order = lhs.name.localizedStandardCompare(rhs.name)
            if order == .orderedSame { return lhs.id.uuidString < rhs.id.uuidString }
            return order == .orderedAscending
        }
    }

    func save(_ login: WebLogin) throws {
        let login = try login.validated()
        let context = LAContext()
        var evaluationError: NSError?
        guard context.canEvaluatePolicy(.deviceOwnerAuthentication, error: &evaluationError) else {
            if evaluationError?.domain == LAError.errorDomain,
                evaluationError?.code == LAError.passcodeNotSet.rawValue
            {
                throw WebVaultError.passcodeRequired
            }
            throw WebVaultError.authenticationRequired
        }
        guard
            let accessControl = SecAccessControlCreateWithFlags(
                nil, kSecAttrAccessibleWhenPasscodeSetThisDeviceOnly, .userPresence, nil)
        else { throw WebVaultError.storage }

        let id = login.profile.id
        let metadata = login.selector
        let origin = Data(metadata.origin.absoluteString.utf8)
        let attributes: [String: Any] = [
            kSecAttrLabel as String: metadata.name,
            kSecAttrGeneric as String: origin,
            kSecAttrAccessControl as String: accessControl,
            kSecValueData as String: try JSONEncoder().encode(login),
        ]
        var insertion = nonInteractiveQuery(id)
        insertion.merge(attributes) { _, new in new }
        let status = SecItemAdd(insertion as CFDictionary, nil)
        if status == errSecDuplicateItem {
            var existing = baseQuery(id)
            context.localizedReason = "Replace this firewall’s saved password"
            existing[kSecUseAuthenticationContext as String] = context
            existing[kSecAttrGeneric as String] = origin
            let values = attributes.filter { $0.key != kSecAttrAccessControl as String }
            let update = SecItemUpdate(existing as CFDictionary, values as CFDictionary)
            if update == errSecItemNotFound { throw WebVaultError.originChanged }
            try Self.check(update)
        } else {
            try Self.check(status)
        }
    }

    func remove(_ id: UUID) throws {
        let query = nonInteractiveQuery(id)
        let status = SecItemDelete(query as CFDictionary)
        if status != errSecItemNotFound { try Self.check(status) }
    }

    func unlock(_ id: UUID) async throws -> WebLogin {
        try Task.checkCancellation()
        let authentication = WebVaultAuthentication()
        let worker = Task.detached(priority: .userInitiated) {
            try Task.checkCancellation()
            return try self.read(id, context: authentication.context)
        }
        return try await withTaskCancellationHandler {
            defer { authentication.context.invalidate() }
            do {
                try Task.checkCancellation()
                let login = try await worker.value
                try Task.checkCancellation()
                return login
            } catch {
                try Task.checkCancellation()
                throw error
            }
        } onCancel: {
            authentication.context.invalidate()
            worker.cancel()
        }
    }

    private func read(_ id: UUID, context: LAContext) throws -> WebLogin {
        var query = baseQuery(id)
        query[kSecReturnAttributes as String] = true
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        query[kSecUseAuthenticationContext as String] = context
        var result: CFTypeRef?
        try Self.check(SecItemCopyMatching(query as CFDictionary, &result))
        guard let item = result as? [String: Any],
            let data = item[kSecValueData as String] as? Data,
            let decoded = try? JSONDecoder().decode(WebLogin.self, from: data),
            let login = try? decoded.validated(), login.profile.id == id
        else { throw WebVaultError.storage }
        guard try Self.selector(item) == login.selector else { throw WebVaultError.storage }
        return login
    }

    private func baseQuery(_ id: UUID? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
            kSecUseDataProtectionKeychain as String: true,
        ]
        if let id { query[kSecAttrAccount as String] = id.uuidString }
        return query
    }

    private func nonInteractiveQuery(_ id: UUID? = nil) -> [String: Any] {
        let context = LAContext()
        context.interactionNotAllowed = true
        var query = baseQuery(id)
        query[kSecUseAuthenticationContext as String] = context
        return query
    }

    private static func selector(_ item: [String: Any]) throws -> Profile {
        guard let account = item[kSecAttrAccount as String] as? String, let id = UUID(uuidString: account),
            id != Profile.disconnected.id, let label = item[kSecAttrLabel as String] as? String,
            let data = item[kSecAttrGeneric as String] as? Data,
            let rawOrigin = String(data: data, encoding: .utf8), let origin = try? HTTPSOrigin(rawOrigin)
        else { throw WebVaultError.storage }
        return Profile(id: id, name: label, origin: origin.url, environment: "Web login")
    }

    private static func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecItemNotFound: throw WebVaultError.missing
        case errSecUserCanceled: throw CancellationError()
        case errSecAuthFailed, errSecInteractionNotAllowed: throw WebVaultError.authenticationRequired
        default: throw WebVaultError.storage
        }
    }
}

/// Configures one context before the worker starts. Cancellation only calls LAContext.invalidate(),
/// which cancels any authentication currently presented on that context.
private final class WebVaultAuthentication: @unchecked Sendable {
    let context = LAContext()

    init() {
        context.localizedReason = "Unlock your saved firewall login"
        context.touchIDAuthenticationAllowableReuseDuration = 0
    }
}
