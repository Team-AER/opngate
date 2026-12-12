import Foundation
import LocalAuthentication
import Observation
import OpnGateKit

enum OperationError: LocalizedError {
    case profile, busy, restricted, authentication, invalid, changed, storage, rejected
    var errorDescription: String? {
        switch self {
        case .profile: "The connection ended. Select the profile again."
        case .busy: "Another operation is in progress. Wait for it to finish."
        case .restricted: "This profile is in monitoring mode."
        case .authentication: "Device authentication was not completed."
        case .invalid: "Unsupported response. Check the firmware and effective privileges."
        case .changed: "The server record changed or disappeared. Reload before editing."
        case .storage: "Could not save a protected receipt. No request was sent."
        case .rejected: "The firewall rejected the change. Review the fields and permissions."
        }
    }
}

/// Created only after device authentication, preflight and durable receipt creation.
struct ReviewedChange: Sendable {
    let path: String
    let body: JSON
    fileprivate init(path: String, body: JSON) {
        self.path = path
        self.body = body
    }
}
protocol AdministrationTransport: Transport {
    func send(_ change: ReviewedChange) async throws -> JSON
}

protocol FixtureTransport: Transport {}

struct Receipt: Codable, Identifiable {
    let id: UUID
    let date: Date
    let target: UUID
    let title: String
    var status: String
}

@MainActor @Observable
final class Workspace {
    private(set) var profile = Profile.disconnected
    private(set) var generation = UUID()
    private(set) var busy = false
    private(set) var receipts: [Receipt] = []
    private var transport: (any Transport)?
    private let file: URL
    private let authenticate: @MainActor (String) async throws -> Void
    var isReview: Bool { transport is ReviewRouter }
    var isConnected: Bool { transport != nil }
    private(set) var locked = false
    private var lockID = UUID()
    var notice: String?
    var canWrite: Bool {
        !locked && profile.allowsChanges
            && (transport is any FixtureTransport || transport is any AdministrationTransport)
    }

    func lock() {
        guard isConnected, !isReview else { return }
        lockID = UUID()
        locked = true
    }

    func unlock() async throws {
        guard locked else { return }
        let stamp = lockID
        try await authenticate("Unlock OPNGate")
        try Task.checkCancellation()
        guard stamp == lockID, isConnected else { throw CancellationError() }
        locked = false
    }

    /// The app calls this only after verifying a fresh web login or API identity.
    /// Stored profile metadata alone never enables a network session.
    func connect(_ profile: Profile, transport: any AdministrationTransport, remembered: Bool = false) {
        select(profile, transport: transport)
        self.profile.allowsChanges = !AppRuntime.isAutomation
        if !AppRuntime.isAutomation {
            preferredLogin = remembered ? profile.id : nil
        }
    }

    var preferredLogin: UUID? {
        get { UserDefaults.standard.string(forKey: "preferredWebProfile").flatMap(UUID.init(uuidString:)) }
        set { UserDefaults.standard.set(newValue?.uuidString, forKey: "preferredWebProfile") }
    }
    func signOut() {
        if !AppRuntime.isAutomation { preferredLogin = nil }
        disconnect()
    }
    private var lastRestored: Date?
    func restored() { lastRestored = Date() }
    func expired() {
        if let lastRestored, Date().timeIntervalSince(lastRestored) < 60 {
            if !AppRuntime.isAutomation { preferredLogin = nil }
            notice = "The firewall ended the restored session. Sign in again."
        }
        disconnect()
    }
    func disconnect() { select(.disconnected, transport: nil) }
    var currentReceipts: [Receipt] {
        receipts.filter { $0.target == profile.id && $0.date > Date().addingTimeInterval(-604800) }
    }

    init(
        file: URL = URL.applicationSupportDirectory.appending(path: "Actions.json"),
        authenticate: @escaping @MainActor (String) async throws -> Void = Workspace.authorize
    ) {
        self.file = file
        self.authenticate = authenticate
        if let data = try? Data(contentsOf: file), let log = try? JSONDecoder().decode([Receipt].self, from: data) {
            receipts = log.filter { $0.date > Date().addingTimeInterval(-604800) }
            for i in receipts.indices where receipts[i].status == "Dispatching" {
                receipts[i].status = "Interrupted · check before retrying"
            }
            try? persist()
        }
    }

    private static func authorize(_ operation: String) async throws {
        let ctx = LAContext()
        do {
            guard try await ctx.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: operation) else {
                throw OperationError.authentication
            }
        } catch { throw OperationError.authentication }
    }

    func select(_ profile: Profile, transport: (any Transport)?) {
        let old = self.transport
        locked = false
        lockID = UUID()
        lastRestored = nil
        generation = UUID()
        self.profile = profile
        self.transport = transport
        if !(transport is any FixtureTransport) { self.profile.allowsChanges = false }
        Task { await old?.invalidate() }
    }

    func forget(_ id: UUID) {
        guard !busy else { return }
        if !AppRuntime.isAutomation && preferredLogin == id { preferredLogin = nil }
        FirmwareModel.shared.forgetJournal(for: id)
        if profile.id == id { disconnect() }
        receipts.removeAll { $0.target == id }
        try? persist()
    }

    private func persist() throws {
        receipts = Array(receipts.filter { $0.date > Date().addingTimeInterval(-604800) }.prefix(250))
        try FileManager.default.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(receipts).write(to: file, options: [.atomic, .completeFileProtection])
        var fileURL = file
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try fileURL.setResourceValues(values)
    }

    func clearHistory() {
        guard !busy else { return }
        receipts.removeAll { $0.target == profile.id }
        try? persist()
    }

    func read(_ path: String, body: JSON? = nil) async throws -> JSON {
        let stamp = generation
        try Task.checkCancellation()
        guard !locked, let transport else { throw OperationError.profile }
        guard ReadPolicy.allows(path, body: body) else { throw OperationError.restricted }
        let value: JSON
        do { value = try await transport.request(path, body: body) } catch WebLoginError.expired {
            if stamp == generation { expired() }
            throw WebLoginError.expired
        }
        try Task.checkCancellation()
        guard stamp == generation else { throw OperationError.profile }
        return value
    }

    func mutate(
        _ path: String, body: JSON = [:], title: String,
        preflight: @MainActor () async throws -> Void = {}
    ) async throws -> JSON {
        guard canWrite else { throw OperationError.restricted }
        guard !locked, let transport else { throw OperationError.profile }
        guard !busy else { throw OperationError.busy }
        let stamp = generation
        let authorizationSession = lockID
        busy = true
        defer { busy = false }
        try await authenticate("\(title) on \(profile.name) · \(profile.origin.host() ?? "")")
        try Task.checkCancellation()
        guard generation == stamp, lockID == authorizationSession, canWrite else { throw OperationError.profile }
        try await preflight()
        try Task.checkCancellation()
        guard generation == stamp, authorizationSession == lockID, canWrite else { throw OperationError.profile }
        let id = UUID()
        receipts.insert(Receipt(id: id, date: Date(), target: profile.id, title: title, status: "Dispatching"), at: 0)
        do { try persist() } catch {
            receipts.removeAll { $0.id == id }
            throw OperationError.storage
        }
        func finish(_ message: String) {
            guard let i = receipts.firstIndex(where: { $0.id == id }) else { return }
            receipts[i].status = message
            try? persist()
        }
        do {
            let answer: JSON
            if let client = transport as? any AdministrationTransport {
                answer = try await client.send(ReviewedChange(path: path, body: body))
            } else if transport is any FixtureTransport {
                answer = try await transport.request(path, body: body)
            } else {
                throw OperationError.restricted
            }
            guard generation == stamp else { throw OperationError.profile }
            let result = answer.first("result", "status").lowercased()
            let failed = ["failed", "failure", "error"].contains(result) || !answer["validations"].fields.isEmpty
            finish(failed ? "Rejected" : "Response received · verify outcome")
            return answer
        } catch {
            finish("Unconfirmed · check before retrying")
            if case WebLoginError.expired = error, generation == stamp { expired() }
            throw error
        }
    }
}

extension Workspace {
    enum SessionRequired: LocalizedError {
        case legacy
        var errorDescription: String? {
            "These settings require a username and password session. API profiles cannot read legacy pages."
        }
    }
    func legacy(_ page: LegacyPage) async throws -> LegacySnapshot {
        let stamp = generation
        guard !locked, let client = transport as? RouterSession else { throw SessionRequired.legacy }
        do {
            let snapshot = try await client.legacy(page)
            try Task.checkCancellation()
            guard generation == stamp else { throw OperationError.profile }
            return snapshot
        } catch WebLoginError.expired {
            if stamp == generation { expired() }
            throw WebLoginError.expired
        }
    }
}

enum AppRuntime {
    static let isAutomation =
        ProcessInfo.processInfo.arguments.contains("-NoLocalRouter")
        || ProcessInfo.processInfo.arguments.contains("-ReadOnlyAutomation")
        || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || NSClassFromString("XCTestCase") != nil
}
