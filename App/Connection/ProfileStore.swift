import Foundation
import OpnGateKit
import Security

struct FirewallIdentity: Sendable, Equatable {
    let name: String
    let version: String

    init(response: JSON) throws {
        guard case .string(let name) = response["name"], !name.isEmpty, name.utf8.count <= 255,
            case .string(let version)? = response["versions"].list.first, !version.isEmpty, version.utf8.count <= 255,
            !name.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
            !version.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains),
            version.localizedCaseInsensitiveContains("OPNsense")
        else {
            throw ConnectionError.unrecognizedAPI
        }
        self.name = name
        self.version = version
    }
}

struct SavedConnection: Codable, Identifiable, Equatable, Sendable {
    var profile: Profile
    let verifiedName: String
    var id: UUID { profile.id }

    func verify(_ identity: FirewallIdentity) throws {
        guard identity.name.caseInsensitiveCompare(verifiedName) == .orderedSame else {
            throw ConnectionError.identityChanged
        }
    }
}

/// Stores metadata as an attribute so listing profiles never reads credential values.
/// Adding and removing the single Keychain record also updates the metadata atomically.
struct ProfileStore {
    let service: String

    init(service: String = (Bundle.main.bundleIdentifier ?? "opngate") + ".firewall-profiles") {
        self.service = service
    }

    func list() throws -> [SavedConnection] {
        var query = baseQuery()
        query[kSecReturnAttributes as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitAll
        var result: CFTypeRef?
        let status = SecItemCopyMatching(query as CFDictionary, &result)
        if status == errSecItemNotFound { return [] }
        try check(status)
        guard let attributes = result as? [[String: Any]] else { throw ConnectionError.storage }
        return try attributes.map { item in
            guard let data = item[kSecAttrGeneric as String] as? Data,
                let record = try? JSONDecoder().decode(SavedConnection.self, from: data),
                record.id.uuidString == item[kSecAttrAccount as String] as? String,
                (try? HTTPSOrigin(record.profile.origin)) != nil
            else { throw ConnectionError.storage }
            return record
        }.sorted { $0.profile.name.localizedStandardCompare($1.profile.name) == .orderedAscending }
    }

    func add(_ record: SavedConnection, credentials: APICredentials) throws {
        var query = baseQuery(record.id)
        query[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
        query[kSecAttrGeneric as String] = try JSONEncoder().encode(record)
        query[kSecValueData as String] = try JSONEncoder().encode(credentials)
        try check(SecItemAdd(query as CFDictionary, nil))
    }

    func credentials(for id: UUID) throws -> APICredentials {
        var query = baseQuery(id)
        query[kSecReturnData as String] = true
        query[kSecMatchLimit as String] = kSecMatchLimitOne
        var result: CFTypeRef?
        try check(SecItemCopyMatching(query as CFDictionary, &result))
        guard let data = result as? Data,
            let decoded = try? JSONDecoder().decode(APICredentials.self, from: data)
        else { throw ConnectionError.storage }
        return try APICredentials(key: decoded.key, secret: decoded.secret)
    }

    func rotate(_ id: UUID, credentials: APICredentials) throws {
        let attributes = [kSecValueData as String: try JSONEncoder().encode(credentials)]
        try check(SecItemUpdate(baseQuery(id) as CFDictionary, attributes as CFDictionary))
    }

    func update(_ record: SavedConnection) throws {
        let attributes = [kSecAttrGeneric as String: try JSONEncoder().encode(record)]
        try check(SecItemUpdate(baseQuery(record.id) as CFDictionary, attributes as CFDictionary))
    }

    func remove(_ id: UUID) throws {
        let status = SecItemDelete(baseQuery(id) as CFDictionary)
        if status != errSecItemNotFound { try check(status) }
    }

    private func baseQuery(_ id: UUID? = nil) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: service,
            kSecAttrSynchronizable as String: false,
        ]
        if let id { query[kSecAttrAccount as String] = id.uuidString }
        return query
    }

    private func check(_ status: OSStatus) throws {
        switch status {
        case errSecSuccess: return
        case errSecItemNotFound, errSecInteractionNotAllowed: throw ConnectionError.unavailableKey
        default: throw ConnectionError.storage
        }
    }
}
