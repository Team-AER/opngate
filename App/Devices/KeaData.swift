import Foundation
import Observation
import OpnGateKit

enum KeaCollection: String, Sendable {
    case settings, subnet, reservation, option, peer
    case pdPool = "pd_pool"
    case agent, ddns

    var title: String {
        switch self {
        case .settings: "Service settings"
        case .subnet: "Subnets & options"
        case .reservation: "Reservations"
        case .option: "Custom options"
        case .peer: "HA peers"
        case .pdPool: "Delegated pools"
        case .agent: "Control Agent"
        case .ddns: "DDNS Agent"
        }
    }

    var singular: String {
        switch self {
        case .subnet: "Subnet"
        case .reservation: "Reservation"
        case .option: "Custom option"
        case .peer: "HA peer"
        case .pdPool: "Delegated pool"
        default: title
        }
    }

    var singleton: Bool { self == .settings || self == .agent || self == .ddns }
    func controller(_ family: DHCPFamily) -> String {
        switch self {
        case .agent: "kea/ctrl_agent"
        case .ddns: "kea/ddns"
        default: "kea/" + family.model
        }
    }

    func key(_ family: DHCPFamily) -> String {
        switch self {
        case .settings: family.model
        case .subnet: "subnet" + family.suffix
        case .agent: "ctrlagent"
        case .ddns: "ddns"
        default: rawValue
        }
    }

    func endpoint(_ action: String, _ family: DHCPFamily, id: String? = nil) -> String {
        [controller(family), singleton ? action : "\(action)_\(rawValue)", id].compactMap { $0 }.joined(separator: "/")
    }

    func fields(_ family: DHCPFamily) -> [KeaField] {
        switch self {
        case .settings: family == .v4 ? KeaFields.general4 : KeaFields.general6
        case .subnet: family == .v4 ? KeaFields.subnet4 : KeaFields.subnet6
        case .reservation: family == .v4 ? KeaFields.reservation4 : KeaFields.reservation6
        case .option: family == .v4 ? KeaFields.option4 : KeaFields.option6
        case .peer: KeaFields.peer
        case .pdPool: KeaFields.pdPool
        case .agent: KeaFields.agent
        case .ddns: KeaFields.ddns
        }
    }

    func mainLabel(_ row: JSON) -> String {
        let keys: [String] =
            switch self {
            case .subnet: ["description", "subnet"]
            case .reservation: ["hostname", "ip_address", "prefix", "hw_address", "duid"]
            case .option: ["description", "code"]
            case .peer: ["name"]
            case .pdPool: ["description", "prefix"]
            default: []
            }
        return keys.map { row[$0].text }.first { !$0.isEmpty } ?? singular
    }

    func secondaryLabel(_ row: JSON) -> String {
        let keys: [String] =
            switch self {
            case .subnet: ["subnet", "interface"]
            case .reservation: ["ip_address", "prefix", "hw_address", "duid"]
            case .option: ["code", "data"]
            case .peer: ["role", "url"]
            case .pdPool: ["prefix", "delegated_len"]
            default: []
            }
        return keys.map { row[$0].text }.filter { !$0.isEmpty && $0 != mainLabel(row) }.joined(separator: " · ")
    }
}

struct KeaRecord: Identifiable {
    let id: String
    let values: JSON

    init?(_ row: JSON) {
        let id = row["uuid"].text
        guard UUID(uuidString: id) != nil else { return nil }
        self.id = id
        self.values = row.dhcpSanitized
    }
}

struct KeaEditorInput: Identifiable {
    let family: DHCPFamily
    let collection: KeaCollection
    var recordID: String?
    var seed: DeviceObservation?
    var id: String { family.suffix + "|" + collection.rawValue + "|" + (recordID ?? seed?.id ?? "new") }
}

struct KeaRenewal: Equatable {
    let family: DHCPFamily
    let address: String
    let prefix: String
    let clientID: String
    let mac: String
    let duid: String
    let subnet: String
    var previous: DeviceObservation?

    init(family: DHCPFamily, reservation: JSON, previous: DeviceObservation?) {
        self.family = family
        address = reservation["ip_address"].text
        prefix = reservation["prefix"].text
        clientID = reservation["client_id"].text.lowercased()
        mac = reservation["hw_address"].text.lowercased()
        duid = reservation["duid"].text.lowercased()
        subnet = reservation["subnet"].text
        self.previous = previous
    }

    func matches(_ lease: DeviceObservation, after applied: Date) -> Bool {
        guard lease.status == "Active", lease.reserved, matchesTarget(lease),
            let expiry = lease.expiry, let lifetime = lease.lifetime, lifetime > 0,
            expiry.addingTimeInterval(-Double(lifetime)) > applied
        else { return false }
        return priorLeaseAdvanced(expiry)
    }

    func matchesTarget(_ lease: DeviceObservation) -> Bool {
        guard lease.source.family == family, subnet.isEmpty || lease.subnet == subnet else { return false }
        if !clientID.isEmpty && lease.clientID.lowercased() != clientID { return false }
        if !mac.isEmpty && KeaReservation.identifier(lease.mac) != KeaReservation.identifier(mac) { return false }
        if !duid.isEmpty && lease.duid.lowercased() != duid { return false }
        if clientID.isEmpty && mac.isEmpty && duid.isEmpty { return false }
        if lease.kind == "IA_PD" {
            let parts = prefix.split(separator: "/").map(String.init)
            guard parts.count == 2, let expected = DHCPAddress(parts[0]), let actual = DHCPAddress(lease.address) else {
                return false
            }
            return expected == actual && parts[1] == lease.prefixLength
        }
        guard let expected = DHCPAddress(address), let actual = DHCPAddress(lease.address) else { return false }
        return expected == actual
    }

    private func priorLeaseAdvanced(_ expiry: Date) -> Bool {
        guard let baseline = previous?.expiry else { return true }
        return expiry > baseline
    }
}

enum KeaReservation {
    static func prefill(_ lease: DeviceObservation, subnets: [JSON]) throws -> [String: String] {
        guard let family = lease.source.family else { throw DHCPFailure.changed }
        let matching = subnets.filter { row in
            if !lease.subnet.isEmpty { return row["uuid"].text == lease.subnet }
            guard lease.kind != "IA_PD" else { return false }
            return DHCPAddress(lease.address)?.belongs(to: row["subnet"].text) == true
        }
        guard matching.count == 1, let subnet = matching.first, !subnet["uuid"].text.isEmpty else {
            throw DHCPFailure.invalid("The lease could not be matched to a single configured subnet.")
        }
        var fields = [
            "subnet": subnet["uuid"].text,
            "hostname": lease.hostname,
        ]
        if family == .v6 && !lease.duid.isEmpty {
            fields["duid"] = lease.duid
        } else if !lease.mac.isEmpty {
            fields["hw_address"] = lease.mac
        } else if family == .v4 && !lease.clientID.isEmpty {
            fields["client_id"] = lease.clientID
        } else {
            throw DHCPFailure.invalid("The lease has no usable client identifier.")
        }
        fields[lease.kind == "IA_PD" ? "prefix" : "ip_address"] = lease.displayAddress
        return fields
    }

    static func validate(_ reservation: JSON, family: DHCPFamily, records: [JSON], subnets: [JSON], recordID: String?)
        throws
    {
        let subnetID = reservation["subnet"].text
        guard let scope = subnets.first(where: { $0["uuid"].text == subnetID }) else {
            throw DHCPFailure.invalid("Select a configured subnet.")
        }
        let identifierFields = family == .v4 ? ["hw_address", "client_id"] : ["hw_address", "duid"]
        guard identifierFields.filter({ !reservation[$0].text.isEmpty }).count == 1 else {
            throw DHCPFailure.invalid("Choose exactly one client identifier.")
        }
        let address = reservation["ip_address"].text
        let prefix = reservation["prefix"].text
        if !address.isEmpty {
            guard let parsed = DHCPAddress(address), (parsed.bytes.count == 4) == (family == .v4) else {
                throw DHCPFailure.invalid("Enter a valid \(family.rawValue) address.")
            }
            let network = scope["subnet"].text
            if DHCPAddress.bounds(network) != nil, !parsed.belongs(to: network) {
                throw DHCPFailure.invalid("The address must be inside the selected subnet.")
            }
        }
        if family == .v6 {
            guard scope["dynamic_prefix"].text.isEmpty else {
                throw DHCPFailure.invalid("Choose a subnet without a dynamic prefix.")
            }
            guard !address.isEmpty || !prefix.isEmpty else {
                throw DHCPFailure.invalid("Enter an IPv6 address or delegated prefix.")
            }
            if !prefix.isEmpty {
                guard let range = DHCPAddress.bounds(prefix), range.0.bytes.count == 16,
                    range.0.belongs(to: scope["subnet"].text), range.1.belongs(to: scope["subnet"].text)
                else { throw DHCPFailure.invalid("Enter an IPv6 prefix inside the selected subnet.") }
            }
        }
        for row in records where row["uuid"].text != recordID {
            let sameAddress = DHCPAddress(address).map { $0 == DHCPAddress(row["ip_address"].text) } ?? false
            let samePrefix =
                DHCPAddress.bounds(prefix).map { target in
                    DHCPAddress.bounds(row["prefix"].text).map { target.0 <= $0.1 && $0.0 <= target.1 } ?? false
                } ?? false
            let sameClient =
                (row["subnet"].text == subnetID || row["subnet"].text == scope["subnet"].text)
                && identifierFields.contains { key in
                    !reservation[key].text.isEmpty
                        && identifier(reservation[key].text) == identifier(row[key].text)
                }
            if sameAddress || samePrefix || sameClient { throw DHCPFailure.duplicate }
        }
    }
}

enum KeaRead {
    @MainActor static func grid(_ path: String, workspace: Workspace, complete: Bool = true) async throws -> [JSON] {
        let result = try await workspace.read(path)
        return try checkedDHCPRows(result, complete: complete)
    }

    @MainActor static func settings(_ family: DHCPFamily, workspace: Workspace) async throws -> JSON {
        let result = try await workspace.read(KeaCollection.settings.endpoint("get", family))
        let settings = result[family.model]
        guard !settings["general"].fields.isEmpty else { throw DHCPFailure.unreadable }
        return settings.dhcpSanitized
    }

    @MainActor static func requireManaged(_ family: DHCPFamily, workspace: Workspace) async throws {
        let settings = try await settings(family, workspace: workspace)
        guard !settings.dhcpValue("general.manual_config").flag else { throw DHCPFailure.manual }
    }

    @MainActor static func runtime(_ family: DHCPFamily, workspace: Workspace) async throws -> Bool? {
        let rows = try await grid("core/service/search", workspace: workspace)
        return rows.first { $0["id"].text == family.serviceID }?["running"].flag
    }

    @MainActor static func apply(
        workspace: Workspace, family: DHCPFamily?, agent: KeaCollection? = nil
    ) async throws -> Date {
        guard workspace.canWrite else { throw OperationError.restricted }
        let generation = workspace.generation
        let response = try await workspace.mutate("kea/service/reconfigure", title: "Apply Kea configuration") {
            if let family { try await requireManaged(family, workspace: workspace) }
        }
        guard response["status"].text == "ok" else { throw DHCPFailure.rejected }
        let applied = Date.now
        if let family {
            do {
                let settings = try await settings(family, workspace: workspace)
                let enabled = settings.dhcpValue("general.enabled").flag
                let running = try await runtime(family, workspace: workspace)
                guard generation == workspace.generation, running == true || (!enabled && running != true) else {
                    throw DHCPFailure.verification
                }
            } catch {
                throw DHCPFailure.runtime(
                    "Kea accepted the apply request. The selected family’s runtime could not be verified.")
            }
        } else if let agent, agent == .agent || agent == .ddns {
            do {
                let settings = try await workspace.read(agent.endpoint("get", .v4))[agent.key(.v4)]["general"]
                guard !settings.fields.isEmpty else { throw DHCPFailure.unreadable }
                let enabled = settings["enabled"].flag
                let serviceID = agent == .agent ? "kea-dhcp/ca" : "kea-dhcp/ddns"
                let services = try await grid("core/service/search", workspace: workspace)
                let running = services.first { $0["id"].text == serviceID }?["running"].flag ?? false
                guard generation == workspace.generation, running == enabled else { throw DHCPFailure.verification }
            } catch {
                throw DHCPFailure.runtime("Kea accepted the apply request. This agent’s runtime could not be verified.")
            }
        } else {
            do {
                let status = try await workspace.read("kea/service/status")["status"].text
                guard generation == workspace.generation, ["running", "disabled"].contains(status) else {
                    throw DHCPFailure.verification
                }
            } catch {
                throw DHCPFailure.runtime(
                    "Kea accepted the apply request. The shared service status could not be verified.")
            }
        }
        return applied
    }
}
