import CryptoKit
import Foundation
import OpnGateKit

struct FirmwarePackage: Identifiable, Equatable {
    let raw: JSON
    var id: String { raw["name"].text }
    var version: String { raw["version"].text }
    var repository: String { raw["repository"].text }
    var tier: String { raw["tier"].text }
    var installed: Bool { raw["installed"].flag }
    var provided: Bool { raw["provided"].flag }
    var configured: Bool { raw["configured"].flag }
    var locked: Bool { raw["locked"].flag }
    var trusted: Bool { ["OPNsense", "SunnyValley"].contains(repository) }
    var standard: Bool { id.hasPrefix("os-") && trusted && provided && ["1", "2"].contains(tier) }
    var knownStandard: Bool { Self.pinnedStandardPackages.contains(id) }
    var appearsInStandardInventory: Bool {
        standard || knownStandard && !provided && (installed && trusted || !installed && configured)
    }
    var state: String {
        if installed && !id.hasPrefix("os-") { return "Installed" }
        if installed && !configured { return "Installed · configuration missing" }
        if !installed && configured { return "Missing · configured" }
        if installed { return provided ? "Installed" : "Installed · repository unavailable" }
        return provided ? "Offered" : "Unavailable"
    }

    // Tier 2 in the pinned upstream Makefiles. This identifies known local records when the catalog is unavailable.
    private static let pinnedStandardPackages: Set<String> = [
        "os-debug", "os-dec-hw", "os-etpro-telemetry", "os-frr", "os-git-backup", "os-isc-dhcp",
        "os-q-feeds-connector", "os-relayd", "os-sftp-backup", "os-stunnel", "os-sunnyvalley", "os-vmware",
    ]
}

struct FirmwareChange: Identifiable, Equatable, Codable {
    let name: String
    let old: String
    let new: String
    let action: String
    let repository: String
    let size: String
    var id: String { name }
    var removed: Bool { action == "Remove" }
}

struct FirmwareOffer: Equatable, Codable {
    let kind: FirmwareOperation
    let target: String?
    let lastCheck: String
    let message: String
    let instructions: String
    let reboot: Bool
    let changes: [FirmwareChange]
    let fingerprint: String
    let targetProduct: String

    init?(_ status: JSON) {
        guard let kind = FirmwareOperation(rawValue: status["status"].text), [.update, .upgrade].contains(kind) else {
            return nil
        }
        self.kind = kind
        self.targetProduct = status["product_target"].text
        let sources =
            kind == .upgrade
            ? ["upgrade_sets"]
            : ["new_packages", "reinstall_packages", "upgrade_packages", "downgrade_packages", "remove_packages"]
        let labels = kind == .upgrade ? ["Upgrade set"] : ["Install", "Reinstall", "Upgrade", "Downgrade", "Remove"]
        var changes: [String: FirmwareChange] = [:]
        for (source, label) in zip(sources, labels) {
            for row in status[source].list {
                let name = row["name"].text
                guard firmwareSegment(name) else { continue }
                let next = label == "Remove" ? "" : firstFirmwareText(row["new_version"], row["version"])
                let current = label == "Install" ? "" : firstFirmwareText(row["current_version"], row["version"])
                changes[name] = .init(
                    name: name, old: current, new: next, action: label, repository: row["repository"].text,
                    size: row["size"].text)
            }
        }
        let directTarget =
            kind == .upgrade ? status["upgrade_major_version"].text : changes[status["product_target"].text]?.new ?? ""
        target = firmwareSegment(directTarget) ? directTarget : nil
        lastCheck = firmwareLastCheck(status: status)
        message = firmwarePlain(status["status_msg"].text)
        instructions = firmwarePlain(status["upgrade_major_message"].text)
        reboot = kind == .upgrade || status["status_reboot"].flag
        self.changes = changes.values.sorted { $0.name < $1.name }
        let product = status["product"]
        fingerprint = firmwareDigest(
            status.fields.filter { $0.key != "product" }.merging([
                "mirror": product["product_mirror"], "edition": product["product_id"],
                "build": product["product_version"],
                "repositories": product["product_repos"],
            ]) { _, new in new })
    }
}

enum FirmwareOperation: String, Codable, Identifiable {
    case check, update, upgrade, reboot, poweroff, install, remove, reinstall, lock, unlock, connection, health, audit,
        cleanup
    case syncPlugins = "sync_plugins"
    case resyncPlugins = "resync_plugins"
    var id: String { rawValue }
    var endpoint: String {
        switch self {
        case .syncPlugins: "syncPlugins"
        case .resyncPlugins: "resyncPlugins"
        default: rawValue
        }
    }
    var packageAction: Bool { [.install, .remove, .reinstall, .lock, .unlock].contains(self) }

    func supports(_ package: FirmwarePackage) -> Bool {
        switch self {
        case .install: package.standard && package.provided && !package.installed
        case .remove: package.standard && package.installed && !package.locked
        case .reinstall: package.trusted && package.installed && package.provided && !package.locked
        case .lock: package.trusted && package.installed && !package.locked
        case .unlock: package.trusted && package.installed && package.locked
        default: false
        }
    }
    var title: String {
        switch self {
        case .check: "Check for updates"
        case .update: "Install updates"
        case .upgrade: "Start major upgrade"
        case .reboot: "Reboot firewall"
        case .poweroff: "Power off firewall"
        case .install: "Install"
        case .remove: "Remove"
        case .reinstall: "Reinstall"
        case .lock: "Lock"
        case .unlock: "Unlock"
        case .connection: "Repository connectivity"
        case .health: "Health audit"
        case .audit: "Security audit"
        case .cleanup: "Cleanup"
        case .syncPlugins: "Install missing plugins"
        case .resyncPlugins: "Rebuild plugin registration"
        }
    }
    var marker: String {
        switch self {
        case .check: "CHECK FOR UPDATES"
        case .connection: "AUDIT CONNECTIVITY"
        case .health: "AUDIT HEALTH"
        case .audit: "AUDIT SECURITY"
        case .syncPlugins: "SYNC"
        case .resyncPlugins: "RESYNC"
        default: rawValue.uppercased()
        }
    }
    var offersFirmware: Bool { self == .update || self == .upgrade }
    var auditJob: Bool { [.connection, .health, .audit].contains(self) }
    var destructive: Bool { [.remove, .cleanup, .reboot, .poweroff, .resyncPlugins, .update, .upgrade].contains(self) }
    var synchronous: Bool { self == .syncPlugins || self == .resyncPlugins }
}

struct FirmwareRequest: Identifiable {
    let operation: FirmwareOperation
    let generation: UUID
    var package: FirmwarePackage?
    var offer: FirmwareOffer?
    var safety: FirmwareSafety?
    var id: String { operation.rawValue + (package?.id ?? "") }
    var title: String { [operation.title, package?.id].compactMap { $0 }.joined(separator: " ") }
    var requiresRecovery: Bool {
        operation.offersFirmware || [.reboot, .poweroff].contains(operation)
            || ["base", "kernel"].contains(package?.id ?? "") && operation == .reinstall
    }
    var mayReboot: Bool {
        [.reboot, .upgrade].contains(operation) || offer?.reboot == true
            || ["base", "kernel"].contains(package?.id ?? "") && operation == .reinstall
    }
}

struct FirmwareSafety: Equatable, Codable {
    let node: String
    let architecture: String
    let edition: String
    let build: String
    let boot: String
    let services: [String: String]?
    let gateways: [String: String]?
    let roles: [String: String]?
    let extensions: [String]
    let expectedPlugins: [String]
    let hardware: String
    var probes: [String: Int]? = nil
    var packageFingerprint: String? = nil

    func matchesReview(_ other: FirmwareSafety) -> Bool {
        var reviewed = self
        var current = other
        reviewed.probes = nil
        current.probes = nil
        return reviewed == current
    }
}

struct FirmwareJob: Codable, Identifiable {
    enum Phase: String, Codable {
        case submitting = "Submitting once"
        case acknowledgmentUnknown = "Acknowledgment unknown"
        case queued = "Request acknowledged"
        case running = "Activity reported"
        case rebootReported = "Reboot reported"
        case unreachable = "Management unreachable"
        case identityCheck = "Checking identity"
        case versionVerified = "Version verified"
        case verified = "Verified"
        case review = "Review findings"
        case manual = "Manual verification needed"
        case rejected = "Request rejected"
    }
    let id: UUID
    let profileID: UUID
    let started: Date
    let operation: FirmwareOperation
    let package: String?
    let expectedPackageVersion: String?
    let offer: FirmwareOffer?
    let baseline: FirmwareSafety
    let priorLog: String
    let priorCheck: String
    let mayReboot: Bool
    var phase: Phase
    var uuid: String?
    var versionWasVerified: Bool? = nil
    var observedMarker = false
    var observedReboot = false
    var sawOutage = false
    var lastContact: Date?
    var findings: [String] = []
    var resolved: Bool { [.verified, .review, .rejected].contains(phase) }
    var title: String { [operation.title, package].compactMap { $0 }.joined(separator: " ") }

    func recognizes(_ log: String) -> Bool {
        guard firmwareDigest(log) != priorLog,
            log.split(whereSeparator: \.isNewline).first?.trimmingCharacters(in: .whitespaces)
                == "***GOT REQUEST TO \(operation.marker)***"
        else { return false }
        if let package {
            return log.range(
                of: "(?<![A-Za-z0-9_.+\\-])\(NSRegularExpression.escapedPattern(for: package))(?![A-Za-z0-9_.+\\-])",
                options: .regularExpression) != nil
        }
        return true
    }
}

func firmwareDigest<Value: Encodable>(_ value: Value) -> String {
    let encoder = JSONEncoder()
    encoder.outputFormatting = .sortedKeys
    guard let data = try? encoder.encode(value) else { return "" }
    return SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
}

func firstFirmwareText(_ values: JSON...) -> String { values.lazy.map(\.text).first { !$0.isEmpty } ?? "" }

func firmwareKnownText(_ values: JSON...) -> String {
    values.lazy.map { $0.text.trimmingCharacters(in: .whitespacesAndNewlines) }.first {
        !["", "unknown", "n/a"].contains($0.lowercased())
    } ?? ""
}

func firmwareLastCheck(status: JSON, info: JSON = .null) -> String {
    firmwareKnownText(
        status["last_check"], status["product"]["product_check"]["last_check"],
        info["product"]["product_check"]["last_check"])
}

struct FirmwareFacts {
    var status: JSON
    var info: JSON
    var system: JSON
    var processorRecord: JSON

    private func product(_ field: String) -> String {
        firmwareKnownText(info["product"][field], status["product"][field])
    }

    var build: String { firmwareKnownText(info["product_version"], .string(product("product_version"))) }
    var edition: String { firmwareKnownText(info["product_id"], .string(product("product_id"))) }
    var architecture: String { product("product_arch") }
    var mirror: String { product("product_mirror") }
    var repositories: String { product("product_repos") }
    var installedOn: String { product("product_time") }
    var node: String { system["name"].text }
    var processor: String { firmwareKnownText(processorRecord.list.first ?? .null) }
    var operatingSystem: String {
        firmwareKnownText(
            system["versions"].list.dropFirst().first ?? .null, status["os_version"],
            info["product"]["product_check"]["os_version"])
    }
    var lastCheck: String { firmwareLastCheck(status: status, info: info) }
    var reportsNoCachedCheck: Bool {
        lastCheck.isEmpty && [status["product"], info["product"]].contains { $0.fields["product_check"] == JSON.null }
    }
}

func firmwareSegment(_ value: String) -> Bool {
    !value.isEmpty && value.utf8.count <= 120
        && value.range(of: #"^[A-Za-z0-9][A-Za-z0-9_.+-]*$"#, options: .regularExpression) != nil
}

func firmwarePlain(_ value: String) -> String {
    var text = String(value.suffix(48_000))
    text = text.replacingOccurrences(
        of: #"(?is)<(script|style)\b[^>]*>.*?</\1\s*>"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(
        of: #"(?i)<(?:br|/p|/li|/h[1-6])\b[^>]*>"#, with: "\n", options: .regularExpression)
    text = text.replacingOccurrences(of: #"<[^>]+>"#, with: "", options: .regularExpression)
    for (entity, character) in [
        ("&amp;", "&"), ("&lt;", "<"), ("&gt;", ">"), ("&quot;", "\""), ("&#39;", "'"), ("&nbsp;", " "),
    ] {
        text = text.replacingOccurrences(of: entity, with: character)
    }
    text = text.replacingOccurrences(of: #"\x1B\[[0-?]*[ -/]*[@-~]"#, with: "", options: .regularExpression)
    text = text.replacingOccurrences(
        of: #"(?i)(?:https?|pkg\+https?)://[^\s<>]+"#, with: "[repository URL]", options: .regularExpression)
    text = text.replacingOccurrences(
        of: #"(?i)\b[0-9a-f]{8}(?:-[0-9a-f]{4}){3}-[0-9a-f]{12}\b"#, with: "[identifier]", options: .regularExpression)
    text = text.replacingOccurrences(
        of: #"(?is)-----BEGIN [A-Z ]+KEY-----.*?-----END [A-Z ]+KEY-----"#, with: "[key]", options: .regularExpression)
    text = text.replacingOccurrences(
        of: #"(?im)(authorization\s*:\s*)[^\r\n]+"#, with: "$1[redacted]", options: .regularExpression)
    text = text.replacingOccurrences(
        of: #"(?i)((?:token|secret|password|subscription|authorization|api[_ -]?key)\s*[:=]\s*)[^\s,;]+"#,
        with: "$1[redacted]", options: .regularExpression)
    return String(
        text.unicodeScalars.filter {
            !CharacterSet.controlCharacters.contains($0) || "\n\r\t".unicodeScalars.contains($0)
        }
    ).trimmingCharacters(in: .whitespacesAndNewlines)
}

func firmwareMirror(_ value: String) -> String {
    let fixed = value.replacingOccurrences(of: "pkg+", with: "", options: [.anchored, .caseInsensitive])
    return URLComponents(string: fixed)?.host ?? (value.isEmpty ? "Unavailable" : "Configured mirror")
}

struct FirmwareIssue: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

func firmwareGatewayState(_ row: JSON) -> String {
    let status = row["status"].text
    guard status == "none" else { return status.isEmpty ? "unknown" : status }
    let values = [row["loss"].text, row["delay"].text, row["stddev"].text]
    if values.allSatisfy({ $0.isEmpty || $0 == "~" }) || row["monitor"].text.isEmpty || row["monitor"].text == "~" {
        return "none"
    }
    return "online"
}
