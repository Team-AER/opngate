import Foundation
import OpnGateKit

enum LeaseOrder: String, CaseIterable {
    case address = "IP address"
    case expiry = "Soonest expiration"
    case name = "Hostname"

    func ordered(_ rows: [DeviceObservation]) -> [DeviceObservation] {
        rows.sorted { lhs, rhs in
            if self == .expiry {
                let a = lhs.expiry ?? .distantFuture
                let b = rhs.expiry ?? .distantFuture
                if a != b { return a < b }
            } else if self == .name {
                let result = lhs.title.localizedStandardCompare(rhs.title)
                if result != .orderedSame { return result == .orderedAscending }
            }
            switch (DHCPAddress(lhs.address), DHCPAddress(rhs.address)) {
            case (let a?, let b?) where a != b:
                return a.bytes.count == b.bytes.count ? a < b : a.bytes.count < b.bytes.count
            case (_?, nil): return true
            case (nil, _?): return false
            default: return lhs.id < rhs.id
            }
        }
    }
}

extension KeaReservation {
    static func identifier(_ raw: String) -> String {
        raw.lowercased().replacingOccurrences(of: "-", with: ":")
    }

    static func matchesClient(_ record: JSON, lease: DeviceObservation) -> Bool {
        let keys =
            lease.source.family == .v6
            ? [("duid", lease.duid), ("hw_address", lease.mac)]
            : [("client_id", lease.clientID), ("hw_address", lease.mac)]
        return keys.contains { key, value in
            !value.isEmpty && identifier(record[key].text) == identifier(value)
        }
    }

    /// The grid can display a subnet label. Confirm the actual selected UUID on
    /// candidate records before offering an edit, even when the IP has changed.
    @MainActor static func editor(for lease: DeviceObservation, workspace: Workspace) async throws -> KeaEditorInput {
        guard let family = lease.source.family else { throw DHCPFailure.changed }
        let scopes = try await KeaRead.grid(KeaCollection.subnet.endpoint("search", family), workspace: workspace)
        let seed = try prefill(lease, subnets: scopes)
        let rows = try await KeaRead.grid(KeaCollection.reservation.endpoint("search", family), workspace: workspace)
        let candidates = rows.filter { matchesClient($0, lease: lease) }
        var selected: String?
        for row in candidates {
            guard let record = KeaRecord(row) else { throw DHCPFailure.unreadable }
            let path = KeaCollection.reservation.endpoint("get", family, id: record.id)
            let object = try await workspace.read(path)["reservation"]
            guard matchesClient(object, lease: lease), !object["subnet"].dhcpSelection.isEmpty else {
                throw DHCPFailure.changed
            }
            guard object["subnet"].dhcpSelection == seed["subnet"] else { continue }
            guard selected == nil else {
                throw DHCPFailure.invalid("Multiple reservations match this client. Check the reservation list.")
            }
            selected = record.id
        }
        if selected == nil {
            guard !lease.reserved, lease.status == "Active", workspace.canWrite else {
                throw DHCPFailure.invalid("No matching reservation found. Check the subnet and reservation list.")
            }
        }
        return KeaEditorInput(family: family, collection: .reservation, recordID: selected, seed: lease)
    }

    static func checkOccupancy(_ draft: JSON, leases: [DeviceObservation], seed: DeviceObservation?) throws {
        if let seed {
            let current = leases.filter { $0.sameLease(as: seed) }
            guard current.count == 1, current.first?.reserved == seed.reserved,
                seed.reserved || seed.status == "Active"
            else { throw DHCPFailure.changed }
        }
        let target = DHCPAddress(draft["ip_address"].text)
        let prefix = DHCPAddress.bounds(draft["prefix"].text)
        for other in leases where other.status != "Expired" && !["Released", "Reclaimed"].contains(other.status) {
            let conflict: Bool
            if other.kind == "IA_PD" {
                guard let prefix, let range = DHCPAddress.bounds(other.displayAddress) else { continue }
                conflict = prefix.0 <= range.1 && range.0 <= prefix.1
            } else {
                conflict = target != nil && DHCPAddress(other.address) == target
            }
            guard conflict else { continue }
            let sameScope = other.subnet.isEmpty || other.subnet == draft["subnet"].text
            let samePrefix =
                other.kind != "IA_PD"
                || DHCPAddress.bounds(other.displayAddress).map {
                    $0.0 == prefix?.0 && $0.1 == prefix?.1
                } == true
            guard sameScope, samePrefix, other.status == "Active", matchesClient(draft, lease: other) else {
                throw DHCPFailure.invalid(
                    "Another lease uses \(other.displayAddress). Choose a different address or prefix.")
            }
        }
    }
}

extension DeviceObservation {
    var hostSearch: String { mac.isEmpty ? clientID : mac }

    var hostDraft: [String: String] {
        guard source == .dnsmasq, !hostSearch.isEmpty else { return [:] }
        var result = ["host.ip": address, mac.isEmpty ? "host.client_id" : "host.hwaddr": hostSearch]
        let parts = hostname.split(separator: ".", maxSplits: 1)
        if let name = parts.first { result["host.host"] = String(name) }
        if parts.count == 2 { result["host.domain"] = String(parts[1]) }
        return result
    }
}
