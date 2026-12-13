import Darwin
import Foundation
import Observation
import OpnGateKit

enum DHCPFamily: String, CaseIterable, Identifiable, Sendable {
    case v4 = "IPv4"
    case v6 = "IPv6"

    var id: Self { self }
    var suffix: String { self == .v4 ? "4" : "6" }
    var model: String { "dhcpv" + suffix }
    var leases: String { "kea/leases" + suffix }
    var serviceID: String { "kea-dhcp/v" + suffix }
}

enum DeviceSource: String, CaseIterable, Identifiable, Sendable {
    case kea4 = "Kea DHCPv4"
    case kea6 = "Kea DHCPv6"
    case dnsmasq = "Dnsmasq"
    case arp = "ARP"
    case ndp = "NDP"
    case hostwatch = "Hostwatch"
    case openVPN = "OpenVPN"
    case wireGuard = "WireGuard"

    var id: Self { self }
    var path: String {
        switch self {
        case .kea4: "kea/leases4/search"
        case .kea6: "kea/leases6/search"
        case .dnsmasq: "dnsmasq/leases/search"
        case .arp: "diagnostics/interface/search_arp"
        case .ndp: "diagnostics/interface/search_ndp"
        case .hostwatch: "hostdiscovery/service/search"
        case .openVPN: "openvpn/service/search_sessions"
        case .wireGuard: "wireguard/service/show"
        }
    }

    var family: DHCPFamily? { self == .kea4 ? .v4 : self == .kea6 ? .v6 : nil }
    var isLease: Bool { family != nil || self == .dnsmasq }
}

struct DeviceObservation: Identifiable, Equatable, Sendable {
    let source: DeviceSource
    let address: String
    let network: String
    let interfaceID: String
    let hostname: String
    let mac: String
    let vendor: String
    let clientID: String
    let duid: String
    let iaid: String
    let subnet: String
    let state: String
    let kind: String
    let prefixLength: String
    let expiry: Date?
    let lifetime: Int?
    let lastSeen: String
    let reserved: Bool

    init?(_ row: JSON, source: DeviceSource) {
        self.source = source
        switch source {
        case .hostwatch:
            address = row["ip_address"].text
            network = row["interface_name"].text
            interfaceID = ""
            mac = row["ether_address"].text
            vendor = row["organization_name"].text
            hostname = ""
        case .arp, .ndp:
            address = row["ip"].text
            network = row.firstText("intf_description", "intf")
            interfaceID = row["intf"].text
            mac = row["mac"].text
            vendor = row["manufacturer"].text
            hostname = row["hostname"].text
        case .openVPN:
            guard row["is_client"].flag else { return nil }
            address = row.firstText("virtual_address", "virtual_ipv6_address")
            network = row.firstText("description", "service_id")
            interfaceID = row["service_id"].text
            mac = ""
            vendor = ""
            hostname = row.firstText("common_name", "username")
        case .wireGuard:
            guard row["type"].text == "peer" else { return nil }
            address = row["device_allowed_ip"].text
            network = row.firstText("ifname", "if")
            interfaceID = row["if"].text
            mac = ""
            vendor = ""
            hostname = row["name"].text
        default:
            address = row["address"].text
            network = row.firstText("if_descr", "if_name", "if")
            interfaceID = row["if"].text
            mac = row["hwaddr"].text
            vendor = row["mac_info"].text
            hostname = row["hostname"].text == "*" ? "" : row["hostname"].text
        }
        guard !address.isEmpty else { return nil }
        clientID = row["client_id"].text == "*" ? "" : row["client_id"].text
        duid = row["duid"].text
        iaid = row["iaid"].text
        subnet = row["subnet_uuid"].text
        state = row.firstText("state", "peer-status")
        kind = source.family == .v6 ? row["type"].text : ""
        prefixLength = row["prefix_len"].text
        expiry = Double(row["expire"].text).flatMap { $0.isFinite && $0 > 0 ? Date(timeIntervalSince1970: $0) : nil }
        lifetime = Int(row["valid_lifetime"].text)
        lastSeen = row.firstText("last_seen", "connected_since", "latest-handshake-epoch")
        reserved = row["lease_type"].text == "static"
    }

    static func decode(_ rows: [JSON], source: DeviceSource) -> [Self] {
        guard source == .wireGuard else { return rows.compactMap { Self($0, source: source) } }
        return rows.flatMap { row in
            row["allowed-ips"].text.split(separator: ",").compactMap { item -> Self? in
                let cidr = item.trimmingCharacters(in: .whitespaces)
                guard DHCPAddress.bounds(cidr) != nil else { return nil }
                var peer = row
                peer["device_allowed_ip"] = .string(cidr)
                return Self(peer, source: source)
            }
        }
    }

    var id: String {
        [source.rawValue, interfaceID, network, address, prefixLength, kind, mac, duid, hostname].joined(separator: "|")
    }

    var title: String { hostname.isEmpty ? displayAddress : hostname }
    var displayAddress: String { kind == "IA_PD" ? "\(address)/\(prefixLength)" : address }
    var family: DHCPFamily { source.family ?? (address.contains(":") ? .v6 : .v4) }
    var status: String {
        if source == .wireGuard {
            switch state {
            case "online": return "Recent handshake"
            case "stale": return "Stale handshake"
            default: return "No handshake"
            }
        }
        if !source.isLease { return source == .openVPN ? "Session" : "Observed" }
        if let expiry, expiry <= Date.now { return "Expired" }
        if source == .dnsmasq { return expiry == nil ? "Lease" : "Active" }
        switch state {
        case "0": return "Active"
        case "1": return "Declined"
        case "2": return "Reclaimed"
        case "3": return "Released"
        case "4": return "Registered"
        default: return "Unknown state"
        }
    }

    var positive: Bool { ["Active", "Observed", "Session", "Recent handshake"].contains(status) }
    var leaseIdentity: String {
        let values = source.family == .v6 ? [duid, iaid, mac] : [mac, clientID]
        return values.joined(separator: "|").lowercased()
    }

    func sameLease(as other: Self) -> Bool {
        source == other.source && address == other.address && kind == other.kind
            && prefixLength == other.prefixLength && subnet == other.subnet
            && leaseIdentity == other.leaseIdentity && expiry == other.expiry && state == other.state
    }
}

struct DeviceGroup: Identifiable {
    let primary: DeviceObservation
    var evidence: [DeviceObservation] = []
    var id: String { primary.id }

    static func collect(_ observations: [DeviceObservation]) -> [Self] {
        var groups: [Self] = []
        var indexed: [String: [Int]] = [:]
        var seen: Set<String> = []
        for observation in observations where seen.insert(observation.id).inserted {
            let key = observation.address.lowercased() + "|" + observation.mac.lowercased()
            let matching =
                observation.mac.isEmpty || observation.kind == "IA_PD"
                ? []
                : (indexed[key] ?? []).filter {
                    let primary = groups[$0].primary
                    guard primary.source != observation.source, primary.source != .openVPN,
                        observation.source != .openVPN
                    else { return false }
                    if !primary.interfaceID.isEmpty, !observation.interfaceID.isEmpty {
                        return primary.interfaceID == observation.interfaceID
                    }
                    return !primary.network.isEmpty && primary.network == observation.network
                }
            if matching.count == 1, let match = matching.first {
                groups[match].evidence.append(observation)
            } else {
                indexed[key, default: []].append(groups.count)
                groups.append(Self(primary: observation))
            }
        }
        return groups
    }

    func matches(_ query: String) -> Bool {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let text = ([primary] + evidence).map { candidate in
            [
                candidate.hostname, candidate.displayAddress, candidate.mac, candidate.network, candidate.duid,
                candidate.clientID, candidate.iaid, candidate.kind, candidate.subnet, candidate.vendor,
                candidate.source.rawValue,
            ].joined(separator: " ")
        }.joined(separator: " ")
        return terms.allSatisfy { term in
            if let address = DHCPAddress(String(term)) {
                return ([primary] + evidence).contains { DHCPAddress($0.address) == address }
            }
            return text.localizedCaseInsensitiveContains(term)
        }
    }
}

struct DHCPAddress: Comparable, Sendable {
    let bytes: [UInt8]

    init?(_ input: String) {
        var v4 = in_addr()
        if inet_pton(AF_INET, input, &v4) == 1 {
            bytes = withUnsafeBytes(of: v4) { Array($0) }
            return
        }
        var v6 = in6_addr()
        guard inet_pton(AF_INET6, input, &v6) == 1 else { return nil }
        bytes = withUnsafeBytes(of: v6) { Array($0) }
    }

    private init(bytes: [UInt8]) { self.bytes = bytes }

    static func < (lhs: Self, rhs: Self) -> Bool { lhs.bytes.lexicographicallyPrecedes(rhs.bytes) }

    static func bounds(_ cidr: String) -> (Self, Self)? {
        let parts = cidr.split(separator: "/", omittingEmptySubsequences: false)
        guard parts.count == 2, let address = Self(String(parts[0])), let prefix = Int(parts[1]),
            (0...address.bytes.count * 8).contains(prefix)
        else { return nil }
        let masks = address.bytes.indices.map { index in
            UInt8(truncatingIfNeeded: 255 << (8 - min(8, max(0, prefix - index * 8))))
        }
        let low = zip(address.bytes, masks).map { $0 & $1 }
        let high = zip(address.bytes, masks).map { $0 | ~$1 }
        return (Self(bytes: low), Self(bytes: high))
    }

    var v4Number: UInt64? {
        bytes.count == 4 ? bytes.reduce(UInt64.zero) { ($0 << 8) | UInt64($1) } : nil
    }

    func belongs(to cidr: String) -> Bool {
        guard let (first, last) = Self.bounds(cidr), first.bytes.count == bytes.count else { return false }
        return first <= self && self <= last
    }
}

struct DHCPPool: Identifiable {
    let label: String
    let start: DHCPAddress
    let end: DHCPAddress
    var id: String { label }

    init?(_ value: String) {
        label = value.trimmingCharacters(in: .whitespacesAndNewlines)
        if let (low, high) = DHCPAddress.bounds(label) {
            start = low
            end = high
            return
        }
        let endpoints = label.split(separator: "-").map { $0.trimmingCharacters(in: .whitespaces) }
        guard endpoints.count == 2, let low = DHCPAddress(endpoints[0]), let high = DHCPAddress(endpoints[1]),
            low.bytes.count == high.bytes.count, low <= high
        else { return nil }
        start = low
        end = high
    }

    var capacity: UInt64? {
        guard let lower = start.v4Number, let upper = end.v4Number else { return nil }
        return upper - lower + 1
    }

    func contains(_ address: String) -> Bool {
        guard let address = DHCPAddress(address), address.bytes.count == start.bytes.count else { return false }
        return start <= address && address <= end
    }

    static func parse(_ raw: String) -> [Self] {
        var seen: Set<String> = []
        return raw.split(whereSeparator: { $0.isNewline || $0 == "," })
            .compactMap { Self(String($0)) }
            .filter { seen.insert($0.id).inserted }
    }
}

enum DHCPFailure: LocalizedError {
    case unreadable, capped, manual, changed, duplicate
    case invalid(String)
    case rejected, verification
    case runtime(String)

    var errorDescription: String? {
        switch self {
        case .unreadable: "The appliance response could not be read. Check your profile and API permissions."
        case .capped: "The appliance returned a partial list. Narrow the scope in OPNsense before making changes."
        case .manual: "Manual configuration is enabled. The running Kea file must be managed on the appliance."
        case .changed: "This record changed on the appliance. Reload it and review the current values."
        case .duplicate: "The address, prefix or client identifier already belongs to another reservation."
        case .invalid(let message): message
        case .rejected: "The appliance did not accept the change. Check the form and API permissions."
        case .verification: "The write was acknowledged. Read-back could not confirm the expected state."
        case .runtime(let message): message
        }
    }
}

extension JSON {
    fileprivate func firstText(_ keys: String...) -> String {
        keys.lazy.map { self[$0].text }.first { !$0.isEmpty } ?? ""
    }

    func dhcpValue(_ path: String) -> JSON {
        path.split(separator: ".").reduce(self) { $0[String($1)] }
    }

    mutating func setDHCPValue(_ value: JSON, at path: String) {
        let parts = path.split(separator: ".", maxSplits: 1).map(String.init)
        if parts.count == 2 {
            var child = self[parts[0]]
            if child == .null { child = [:] }
            child.setDHCPValue(value, at: parts[1])
            self[parts[0]] = child
        } else if let key = parts.first {
            self[key] = value
        }
    }

    var dhcpSelection: String {
        guard !fields.isEmpty else { return text }
        return fields.keys.filter { self[$0]["selected"].flag }.sorted().joined(separator: ",")
    }

    var dhcpSanitized: JSON {
        guard case .object(let values) = self else { return self }
        return .object(values.filter { !$0.key.lowercased().contains("secret") }.mapValues(\.dhcpSanitized))
    }
}

func checkedDHCPRows(_ response: JSON, complete: Bool = false) throws -> [JSON] {
    guard case .array = response["rows"] else { throw DHCPFailure.unreadable }
    if complete, let total = Int(response["total"].text), total > response.rows.count {
        throw DHCPFailure.capped
    }
    return response.rows
}
