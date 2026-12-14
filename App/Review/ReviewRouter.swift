import Foundation
import OpnGateKit

/// An in-memory, read-only appliance for the guest tour. It has no network client or credential storage.
actor ReviewRouter: Transport {
    static let profile = Profile(
        id: UUID(uuidString: "23CBA9EA-59C2-4F6D-83D1-0AE982621A77")!,
        name: "Studio firewall", origin: URL(string: "https://studio-firewall.invalid")!,
        environment: "Offline demo")

    private let data: ReviewInventory
    private var traffic: ReviewTraffic
    private var invalidated = false

    init(now: Date = .now) {
        data = ReviewInventory(now: now)
        traffic = ReviewTraffic(now: now)
    }

    func request(_ path: String, body: JSON?) async throws -> JSON {
        try Task.checkCancellation()
        guard !invalidated else { throw ReviewError.disconnected }

        if let rows = data.grids[path] {
            return try Self.page(rows, body: body)
        }
        if let reply = data.gets[path], body == nil {
            return reply
        }
        if let reply = data.details[path], body == nil || body == .object([:]) {
            return reply
        }
        if path == "diagnostics/traffic/interface", body == nil {
            return traffic.poll()
        }
        throw ReviewError.unavailable
    }

    func invalidate() {
        invalidated = true
    }

    private static func page(_ rows: [JSON], body: JSON?) throws -> JSON {
        guard body == nil || body?.fields.isEmpty == false || body == .object([:]) else {
            throw ReviewError.unavailable
        }
        let options = body?.fields ?? [:]
        guard Set(options.keys).isSubset(of: ["current", "rowCount", "searchPhrase", "sort"]) else {
            throw ReviewError.unavailable
        }
        let page = options["current"].flatMap { Int($0.text) } ?? 1
        let size = options["rowCount"].flatMap { Int($0.text) } ?? 250
        guard (1...10_000).contains(page), size == -1 || (1...9_999).contains(size) else {
            throw ReviewError.unavailable
        }
        let terms = (options["searchPhrase"]?.text ?? "").split(whereSeparator: \.isWhitespace)
        var visible = rows.filter { row in
            let values = row.fields.values.map(\.text).joined(separator: " ")
            return terms.allSatisfy { values.localizedCaseInsensitiveContains($0) }
        }
        if let sort = options["sort"]?.fields, let key = sort.keys.sorted().first {
            let descending = sort[key]?.text == "desc"
            visible.sort {
                let comparison = $0[key].text.localizedStandardCompare($1[key].text)
                return comparison == (descending ? .orderedDescending : .orderedAscending)
            }
        }
        let window = size == -1 ? visible[...] : visible.dropFirst((page - 1) * size).prefix(size)
        return [
            "rows": .array(Array(window)),
            "total": .number(Double(visible.count)),
            "rowCount": .number(Double(window.count)),
            "current": .number(Double(page)),
        ]
    }

    private enum ReviewError: LocalizedError {
        case unavailable, disconnected

        var errorDescription: String? {
            switch self {
            case .unavailable: "No sample data for this view. Connect to a firewall to use it."
            case .disconnected: "The demo session ended."
            }
        }
    }
}

private struct ReviewTraffic: Sendable {
    private static let received: [Double] = [5, 7, 27, 26, 8, 11, 5, 17, 41, 28, 32, 24.8]
    private static let sent: [Double] = [1.1, 6, 3, 9, 1.4, 2, 12, 6, 4, 12, 5, 8.2]
    private var time: Double
    private var tick = 0
    private var inbound = 9_042_500_000.0
    private var outbound = 1_755_825_000.0
    private var history: [JSON] = []

    init(now: Date) {
        time = now.timeIntervalSince1970 - 70
        for _ in 0..<13 {
            let packet = advance()
            history.append(packet)
        }
    }

    mutating func poll() -> JSON {
        let packet = advance()
        var response = packet
        response["review_history"] = .array(history)
        history.append(packet)
        if history.count > 13 { history.removeFirst() }
        return response
    }

    private mutating func advance() -> JSON {
        let phase = tick % Self.received.count
        time += 5
        // Each rate contributes bytes over a five-second sample interval.
        inbound += Self.received[phase] * 625_000
        outbound += Self.sent[phase] * 625_000
        tick += 1
        return [
            "time": .number(time),
            "interfaces": [
                "wan": counters("WAN", 1, 1),
                "lan": counters("Studio", 1.14, 1.72),
                "opt1": counters("Lab", 0.31, 0.49),
            ],
        ]
    }

    private func counters(_ name: String, _ receiveScale: Double, _ sendScale: Double) -> JSON {
        [
            "name": .string(name),
            "bytes received": .number((inbound * receiveScale).rounded()),
            "bytes transmitted": .number((outbound * sendScale).rounded()),
        ]
    }
}

private struct ReviewInventory: Sendable {
    let gets: [String: JSON]
    let grids: [String: [JSON]]
    let details: [String: JSON]

    private static let studio = "89B9E815-A369-4D25-ACFA-944B4CDD0001"
    private static let lab = "89B9E815-A369-4D25-ACFA-944B4CDD0002"
    private static let studio6 = "89B9E815-A369-4D25-ACFA-944B4CDD0003"
    private static let webRule = "89B9E815-A369-4D25-ACFA-944B4CDD0101"
    private static let dnsRule = "89B9E815-A369-4D25-ACFA-944B4CDD0102"
    private static let alias = "89B9E815-A369-4D25-ACFA-944B4CDD0110"
    private static let version = "26.7.11"

    init(now: Date) {
        let time = now.timeIntervalSince1970
        let leases4 = Self.ipv4Leases(at: time)
        let leases6 = Self.ipv6Leases(at: time)
        let services = Self.runtimeServices
        let product: JSON = [
            "product_id": "opnsense", "product_arch": "amd64", "product_version": .string(Self.version),
            "product_repos": "OPNsense", "product_mirror": "https://packages.invalid/",
            "product_check": ["last_check": "Sat Dec 12 09:40:00 UTC 2026"],
        ]

        gets = [
            "diagnostics/system/system_information": [
                "name": "studio-firewall.invalid", "versions": [.string("OPNsense \(Self.version)-amd64"), "FreeBSD 14.3"],
            ],
            "diagnostics/system/system_time": ["uptime": "up 12 days, 7 hours, 42 minutes", "loadavg": "0.14, 0.29, 0.31"],
            "diagnostics/system/system_resources": ["memory": ["used": 3686, "total": 8192]],
            "diagnostics/system/system_disk": ["devices": [["mountpoint": "/", "used_pct": 12]]],
            "diagnostics/system/system_temperature": [["temperature": 54], ["temperature": 57]],
            "diagnostics/cpu_usage/getcputype": ["Intel N100 (4 cores, 4 threads)"],
            "diagnostics/firewall/pf_states": ["current": 1273],
            "diagnostics/firewall/log": .array(Self.firewallEvents(now)),
            "diagnostics/firewall/pf_statistics/info": ["info": ["state table": "1273 entries", "status": "Enabled"]],
            "diagnostics/firewall/pf_statistics/rules": ["rules": ["filter rules": ["active": 16]]],
            "diagnostics/firewall/pf_statistics/memory": ["memory": ["states": 100000, "table-entries": 1000000]],
            "diagnostics/firewall/pf_statistics/timeouts": ["timeouts": ["tcp.established": 86400, "udp.first": 60]],
            "diagnostics/firewall/pf_statistics/interfaces": ["interfaces": ["igc0": ["pass": 48692, "block": 137]]],
            "diagnostics/interface/get_routes": [
                ["destination": "default", "gateway": "198.51.100.1", "netif": "igc0"],
                ["destination": "192.0.2.0/25", "gateway": "link#2", "netif": "igc1"],
            ],
            "routes/gateway/status": [
                "status": "ok",
                "items": [
                    ["name": "WAN_DHCP", "delay": "19.6", "loss": "0", "status": "none", "monitor": "198.51.100.1"],
                    ["name": "WAN_DHCP6", "delay": "19.4", "loss": "0", "status": "none", "monitor": "2001:db8:1::1"],
                    ["name": "FAILOVER", "delay": "27.8", "loss": "0", "status": "none", "monitor": "203.0.113.1"],
                ],
            ],
            "core/firmware/info": [
                "product_version": .string(Self.version), "product_id": "opnsense", "product": product,
                "package": .array(Self.packages), "plugin": .array(Self.plugins),
            ],
            "core/firmware/status": ["status": "none", "status_msg": "No updates reported", "product": product],
            "core/firmware/running": ["status": "ready"],
            "core/firmware/upgradestatus": ["status": "done", "log": ""],
            "core/firmware/get": ["firmware": ["mirror": "https://packages.invalid/", "flavour": "openssl", "type": "community"]],
            "core/firmware/get_options": ["type": ["community": "Community"]],
            "kea/dhcpv4/get": Self.keaSettings(family: 4),
            "kea/dhcpv6/get": Self.keaSettings(family: 6),
            "kea/ctrl_agent/get": ["ctrlagent": ["general": ["enabled": "0", "http_host": "127.0.0.1", "http_port": 8000]]],
            "kea/ddns/get": ["ddns": ["general": ["enabled": "0", "manual_config": "0", "server_ip": "127.0.0.1", "server_port": 53001]]],
            "kea/service/status": ["status": "running"],
            "unbound/settings/get": ["unbound": ["general": ["enabled": "1", "port": 53, "dnssec": "1"]]],
            "unbound/overview/is_enabled": ["enabled": true],
            "unbound/overview/totals/10": [
                "total": 18402, "blocked": ["total": 93, "pcnt": .number(0.5)], "resolved": ["total": 18309, "pcnt": .number(99.5)],
                "start_time": .number(time - 3600),
                "top": [["domain": "studio.invalid", "count": 825], ["domain": "archive.invalid", "count": 402]],
                "top_blocked": [["domain": "tracker.invalid", "count": 93]],
            ],
            "unbound/overview/rolling/1": Self.dnsHistory(at: time, interval: 300),
            "unbound/overview/rolling/24": Self.dnsHistory(at: time, interval: 7200),
            "unbound/diagnostics/stats": ["total": ["num.queries": 18402, "num.cachehits": 17091, "num.cachemiss": 1311]],
            "dnsmasq/service/status": ["status": "disabled"],
            "core/backup/providers": [],
            "core/snapshots/is_supported": ["supported": false],
            "firewall/alias_util/aliases": ["studio_clients", "web_ports"],
            "monit/service/status": ["status": "stopped"],
            "diagnostics/netflow/is_enabled": ["enabled": false],
            "captiveportal/voucher/list_providers": [],
            "openvpn/export/providers": [:],
        ]

        let subnets4 = [
            Self.subnet(id: Self.studio, name: "Studio", interface: "lan", number: 1, network: "192.0.2.0/25", pool: "192.0.2.21 - 192.0.2.95"),
            Self.subnet(id: Self.lab, name: "Lab", interface: "opt1", number: 2, network: "192.0.2.128/25", pool: "192.0.2.140 - 192.0.2.199"),
        ]
        let subnets6 = [
            Self.subnet(id: Self.studio6, name: "Studio IPv6", interface: "lan", number: 3, network: "2001:db8:1200::/64", pool: "2001:db8:1200::10 - 2001:db8:1200::ff"),
        ]
        let reservations4 = Self.reservations(for: leases4)
        let reservations6 = Self.reservations(for: leases6)
        let rules = Self.filterRules
        let option: JSON = [
            "uuid": "89B9E815-A369-4D25-ACFA-944B4CDD0120", "description": "Studio domain", "code": "15",
            "encoding": "string", "data": "studio.invalid",
        ]
        let grids: [String: [JSON]] = [
            "kea/leases4/search": leases4,
            "kea/leases6/search": leases6,
            "kea/dhcpv4/search_subnet": subnets4,
            "kea/dhcpv6/search_subnet": subnets6,
            "kea/dhcpv4/search_reservation": reservations4,
            "kea/dhcpv6/search_reservation": reservations6,
            "kea/dhcpv4/search_option": [option],
            "kea/dhcpv6/search_option": [],
            "kea/dhcpv4/search_peer": [],
            "kea/dhcpv6/search_peer": [],
            "kea/dhcpv6/search_pd_pool": [
                ["uuid": "89B9E815-A369-4D25-ACFA-944B4CDD0121", "subnet": .string(Self.studio6), "prefix": "2001:db8:1300::",
                 "prefix_len": 48, "delegated_len": 56, "description": "Lab router delegation"],
            ],
            "dnsmasq/leases/search": [],
            "hostdiscovery/service/search": Self.hostwatch(leases4, at: time),
            "diagnostics/interface/search_arp": Self.neighbors(leases4),
            "diagnostics/interface/search_ndp": Self.neighbors(leases6),
            "wireguard/service/show": [
                ["type": "peer", "name": "Design laptop", "if": "wg0", "ifname": "Studio tunnel",
                 "allowed-ips": "192.0.2.220/32", "peer-status": "online", "latest-handshake-epoch": .string(Self.timestamp(now))],
            ],
            "openvpn/service/search_sessions": [],
            "core/service/search": services,
            "firewall/alias_util/list/studio_clients": [["ip": "192.0.2.0/25"]],
            "firewall/alias_util/list/web_ports": [["port": "80"], ["port": "443"]],
            "unbound/overview/search_queries": [
                ["domain": "studio.invalid", "client": "192.0.2.21", "time": .number(time - 18),
                 "type": "A", "rcode": "NOERROR", "action": "resolved"],
                ["domain": "archive.invalid", "client": "192.0.2.25", "time": .number(time - 39),
                 "type": "AAAA", "rcode": "NOERROR", "action": "cached"],
            ],
            "unbound/settings/search_host_override": [
                ["uuid": "89B9E815-A369-4D25-ACFA-944B4CDD0130", "hostname": "atlas-nas",
                 "domain": "studio.invalid", "rr": "A", "server": "192.0.2.21", "enabled": "1"],
            ],
            "unbound/settings/search_host_alias": [],
            "interfaces/overview/interfaces_info": [
                ["identifier": "wan", "description": "WAN", "device": "igc0", "status": "up", "ipv4": "198.51.100.22/24"],
                ["identifier": "lan", "description": "Studio", "device": "igc1", "status": "up", "ipv4": "192.0.2.1/25"],
                ["identifier": "opt1", "description": "Lab", "device": "vlan20", "status": "up", "ipv4": "192.0.2.129/25"],
            ],
            "firewall/filter/search_rule": rules,
            "firewall/alias/search_item": [
                ["uuid": .string(Self.alias), "name": "studio_clients", "type": "network", "content": "192.0.2.0/25",
                 "description": "Studio clients", "enabled": "1"],
            ],
            "diagnostics/log/core/kea": [
                ["timestamp": .string(Self.timestamp(now)), "process_name": "kea-dhcp4", "severity": "Informational",
                 "message": "DHCP4_LEASE_ALLOC 192.0.2.21 assigned to atlas-nas"],
                ["timestamp": .string(Self.timestamp(now.addingTimeInterval(-95))), "process_name": "kea-dhcp6",
                 "severity": "Informational", "message": "DHCP6_LEASE_ALLOC 2001:db8:1200::21 assigned to atlas-nas"],
            ],
            "diagnostics/log/core/system": [
                ["timestamp": .string(Self.timestamp(now)), "process_name": "configd", "severity": "Notice",
                 "message": "Studio monitoring services ready"],
            ],
            "diagnostics/packet_capture/search_jobs": [],
            "ipsec/key_pairs/search_item": [],
            "ipsec/pre_shared_keys/search_item": [],
            "ipsec/sessions/search_phase1": [],
            "core/snapshots/search": [],
        ]

        var reports: [String: JSON] = [
            "core/firmware/log/0": ["status": "ok", "log": "No firmware operation has been run in this sample."],
            "core/firmware/changelog/26.7.11": ["html": "Sample release record for the Studio firewall."],
            "kea/dhcpv4/get_option/" + option["uuid"].text: ["option": option],
        ]
        Self.insertRecords(subnets4, in: &reports, route: "kea/dhcpv4/get_subnet", key: "subnet4")
        Self.insertRecords(subnets6, in: &reports, route: "kea/dhcpv6/get_subnet", key: "subnet6")
        Self.insertRecords(reservations4, in: &reports, route: "kea/dhcpv4/get_reservation", key: "reservation")
        Self.insertRecords(reservations6, in: &reports, route: "kea/dhcpv6/get_reservation", key: "reservation")
        Self.insertRecords(rules, in: &reports, route: "firewall/filter/get_rule", key: "rule")
        Self.insertRecords(grids["kea/dhcpv6/search_pd_pool"] ?? [], in: &reports, route: "kea/dhcpv6/get_pd_pool", key: "pd_pool")
        Self.insertRecords(grids["firewall/alias/search_item"] ?? [], in: &reports, route: "firewall/alias/get_item", key: "alias")
        Self.insertRecords(grids["unbound/settings/search_host_override"] ?? [], in: &reports,
                           route: "unbound/settings/get_host_override", key: "host_override")
        for package in Self.packages + Self.plugins {
            let name = package["name"].text
            reports["core/firmware/details/" + name] = ["details": package["comment"]]
        }
        self.grids = grids
        details = reports
    }

    private static let clients = [
        "atlas-nas", "design-mac", "build-node", "lobby-display", "studio-ipad", "office-printer",
        "workbench", "archive", "audio-rack", "render-01", "studio-mini", "admin-laptop",
    ]

    private static func ipv4Leases(at time: Double) -> [JSON] {
        clients.enumerated().map { index, hostname in
            let inStudio = index < 8
            let lastOctet = inStudio ? 21 + index : 140 + index - 8
            return [
                "address": .string("192.0.2.\(lastOctet)"), "hostname": .string(hostname),
                "lease_type": index.isMultiple(of: 3) ? "static" : "dynamic",
                "if_descr": inStudio ? "Studio" : "Lab", "if_name": inStudio ? "lan" : "opt1",
                "if": inStudio ? "igc1" : "vlan20", "hwaddr": .string(mac(index)),
                "state": 0, "valid_lifetime": 86400, "expire": .number(time + 17_454 + Double(index) * 1_400),
                "subnet_uuid": .string(inStudio ? studio : lab),
            ]
        }
    }

    private static func ipv6Leases(at time: Double) -> [JSON] {
        let addresses: [JSON] = [0, 1, 4].map { index in
            [
                "address": .string("2001:db8:1200::\(21 + index)"), "hostname": .string(clients[index]),
                "lease_type": index == 0 ? "static" : "dynamic", "if_descr": "Studio",
                "if_name": "lan", "if": "igc1", "hwaddr": .string(mac(index)),
                "duid": .string("00:03:00:01:" + mac(index)), "iaid": 1, "state": 0,
                "valid_lifetime": 86400, "expire": .number(time + 20_000 + Double(index) * 900),
                "subnet_uuid": .string(studio6), "type": "IA_NA", "prefix_len": 128,
            ]
        }
        return addresses + [
            ["address": "2001:db8:1300:100::", "hostname": "lab-router", "lease_type": "dynamic",
             "if_descr": "Studio", "if_name": "lan", "if": "igc1", "duid": "00:03:00:01:02:42:ac:11:00:60",
             "iaid": 2, "state": 0, "valid_lifetime": 86400, "expire": .number(time + 15_300),
             "subnet_uuid": .string(studio6), "type": "IA_PD", "prefix_len": 56],
        ]
    }

    private static func mac(_ index: Int) -> String {
        String(format: "02:42:ac:11:00:%02x", 0x40 + index)
    }

    private static func neighbors(_ leases: [JSON]) -> [JSON] {
        leases.filter { !$0["hwaddr"].text.isEmpty }.map {
            ["ip": $0["address"], "intf": $0["if"], "intf_description": $0["if_descr"],
             "mac": $0["hwaddr"], "hostname": $0["hostname"]]
        }
    }

    private static func hostwatch(_ leases: [JSON], at time: Double) -> [JSON] {
        leases.enumerated().map { index, row in
            ["source": "hostwatch", "interface_name": row["if_descr"], "ip_address": row["address"],
             "ether_address": row["hwaddr"], "organization_name": "Locally administered",
             "last_seen": .string(timestamp(Date(timeIntervalSince1970: time - Double(index) * 46))),
             "first_seen": .string(timestamp(Date(timeIntervalSince1970: time - 86400 * 3)))]
        }
    }

    private static func reservations(for leases: [JSON]) -> [JSON] {
        leases.filter { $0["lease_type"].text == "static" }.enumerated().map { index, row in
            let v6 = row["address"].text.contains(":")
            let uuid = String(format: "89B9E815-A369-4D25-ACFA-944B4CDD%04x", (v6 ? 0x310 : 0x210) + index)
            var reservation: JSON = [
                "uuid": .string(uuid), "hostname": row["hostname"], "ip_address": row["address"],
                "hw_address": row["hwaddr"], "subnet": row["subnet_uuid"], "description": "Managed studio device",
            ]
            if v6 {
                reservation["duid"] = row["duid"]
                reservation["hw_address"] = ""
            }
            return reservation
        }
    }

    private static func subnet(id: String, name: String, interface: String, number: Int, network: String, pool: String) -> JSON {
        ["uuid": .string(id), "description": .string(name), "interface": .string(interface),
         "subnet_id": .number(Double(number)), "subnet": .string(network), "pools": .string(pool),
         "valid_lifetime": 86400, "option_data_autocollect": "1"]
    }

    private static func keaSettings(family: Int) -> JSON {
        let service: JSON = [
            "general": [
                "enabled": "1", "manual_config": "0", "valid_lifetime": 86400, "fwrules": "1",
                "interfaces": [
                    "lan": ["value": "Studio", "selected": "1"],
                    "opt1": ["value": "Lab", "selected": family == 4 ? "1" : "0"],
                ],
            ],
            "lexpire": ["hold_reclaimed_time": 3600, "reclaim_timer_wait_time": 10, "max_reclaim_leases": 100],
            "ha": ["enabled": "0"],
        ]
        return .object(["dhcpv\(family)": service])
    }

    private static let runtimeServices: [JSON] = [
        service("kea-dhcp/v4", name: "kea-dhcp", title: "Kea DHCPv4"),
        service("kea-dhcp/v6", name: "kea-dhcp", title: "Kea DHCPv6"),
        service("unbound", name: "unbound", title: "Unbound DNS"),
        service("hostwatch", name: "hostwatch", title: "Hostwatch"),
        service("radvd", name: "radvd", title: "Router Advertisements"),
        service("ntpd", name: "ntpd", title: "Network Time"),
        service("wireguard", name: "wireguard", title: "WireGuard"),
        service("filter", name: "filter", title: "Packet Filter", locked: true),
        service("dnsmasq", name: "dnsmasq", title: "Dnsmasq DNS and DHCP", running: false),
        service("monit", name: "monit", title: "Monit", running: false),
    ]

    private static func service(_ id: String, name: String, title: String, running: Bool = true, locked: Bool = false) -> JSON {
        ["id": .string(id), "name": .string(name), "description": .string(title), "running": .bool(running), "locked": .bool(locked)]
    }

    private static let filterRules: [JSON] = [
        ["uuid": .string(webRule), "description": "Allow studio web access", "enabled": "1", "interface": "lan",
         "action": "pass", "direction": "in", "protocol": "tcp", "source_net": "studio_clients",
         "destination_net": "any", "destination_port": "443", "log": "1"],
        ["uuid": .string(dnsRule), "description": "Allow local DNS", "enabled": "1", "interface": "lan",
         "action": "pass", "direction": "in", "protocol": "udp", "source_net": "studio_clients",
         "destination_net": "192.0.2.1", "destination_port": "53", "log": "1"],
        ["uuid": "0", "description": "Default deny", "enabled": "1", "interface": "wan", "automatic": "1",
         "action": "block", "direction": "in"],
    ]

    private static func firewallEvents(_ now: Date) -> [JSON] {
        (0..<18).map { index in
            let blocked = index % 4 == 1
            let dns = index % 4 == 2
            return [
                "__digest__": .string("review-event-\(index)"),
                "__timestamp__": .string(timestamp(now.addingTimeInterval(-Double(index) * 3))),
                "interface": blocked ? "WAN" : "Studio", "dir": "in",
                "protoname": blocked || dns ? "udp" : "tcp",
                "src": .string(blocked ? "203.0.113.\(27 + index)" : "192.0.2.\(21 + index % 8)"),
                "dst": .string(blocked || dns ? "192.0.2.1" : "198.51.100.\(70 + index)"),
                "srcport": .number(Double(51230 + index)), "dstport": blocked || dns ? "53" : "443",
                "action": blocked ? "block" : "pass",
                "label": blocked ? "Default deny" : dns ? "Local DNS" : "Studio web access",
                "reason": "match", "ipversion": "4", "rid": .string(blocked ? "0" : dns ? dnsRule : webRule),
            ]
        }
    }

    private static let packages: [JSON] = [
        ["name": "opnsense", "version": .string(version), "installed": true, "repository": "OPNsense", "comment": "OPNsense firewall"],
        ["name": "kea", "version": "3.0.3", "installed": true, "repository": "OPNsense", "comment": "Kea DHCP server"],
        ["name": "unbound", "version": "1.25.0", "installed": true, "repository": "OPNsense", "comment": "Validating DNS resolver"],
    ]

    private static let plugins: [JSON] = [
        ["name": "os-frr", "version": "1.49", "provided": true, "repository": "OPNsense", "tier": "2", "comment": "Dynamic routing"],
        ["name": "os-git-backup", "version": "1.1", "provided": true, "repository": "OPNsense", "tier": "2", "comment": "Git configuration backup"],
        ["name": "os-sftp-backup", "version": "1.0", "provided": true, "repository": "OPNsense", "tier": "2", "comment": "SFTP configuration backup"],
    ]

    private static func insertRecords(_ rows: [JSON], in reports: inout [String: JSON], route: String, key: String) {
        for row in rows where UUID(uuidString: row["uuid"].text) != nil {
            reports[route + "/" + row["uuid"].text] = .object([key: row])
        }
    }

    private static func dnsHistory(at time: Double, interval: Int) -> JSON {
        let totals = [272, 385, 626, 471, 533, 410, 344, 721, 624, 550, 727, 651]
        return .object(Dictionary(uniqueKeysWithValues: totals.enumerated().map { index, count in
            let timestamp = Int(time) - (totals.count - 1 - index) * interval
            let blocked = 2 + index % 5
            return (String(timestamp), ["total": .number(Double(count)), "blocked": .number(Double(blocked)),
                                       "resolved": .number(Double(count - blocked)), "cached": .number(Double(count / 3))])
        }))
    }

    private static func timestamp(_ date: Date) -> String {
        date.formatted(.iso8601)
    }
}
