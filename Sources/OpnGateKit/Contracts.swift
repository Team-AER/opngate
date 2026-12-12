import Foundation

/// Known MVC resources. Only bundled descriptions are ever used to construct routes.
public struct FormAPI: Sendable, Equatable {
    public let controller: String
    public let item: String?
    public let plural: Bool
    public let apply: String?
    public let writable: Bool
    public var collection: Bool { item != nil }
    public init(
        _ controller: String, _ item: String? = nil, _ apply: String? = nil,
        plural: Bool = false, writable: Bool = true
    ) {
        self.controller = controller
        self.item = item
        self.apply = apply
        self.plural = plural
        self.writable = writable
    }
    public var search: String { route("search") + (plural ? "s" : "") }
    public func route(_ action: String, id: String? = nil) -> String {
        if controller == "relayd/settings" {
            let node = item ?? "general"
            return controller + "/" + (action == "add" ? "set" : action) + "/" + node + (id.map { "/" + $0 } ?? "")
        }
        let suffix = (item ?? "").isEmpty ? "" : "_" + (item ?? "")
        return controller + "/" + action + suffix + (id.map { "/" + $0 } ?? "")
    }

    public static func lookup(_ form: String) -> FormAPI? {
        if let api = mapping[form] { return api }
        if form.hasPrefix("Quagga/") {
            let suffix = String(form.dropFirst("Quagga/".count))
            if ["general", "ospf", "ospf6", "rip", "static", "bgp", "bfd"].contains(suffix) {
                let ctrl = suffix.hasPrefix("ospf") ? suffix + "settings" : suffix
                return .init("quagga/" + ctrl, nil, "quagga/service/reconfigure")
            }
            let kinds = [
                "OSPF6": "ospf6settings", "OSPF": "ospfsettings", "BGP": "bgp", "BFD": "bfd", "STATIC": "static",
            ]
            for key in ["OSPF6", "OSPF", "BGP", "BFD", "STATIC"] where suffix.hasPrefix("dialogEdit" + key) {
                var item = suffix.dropFirst(10 + key.count).lowercased()
                if item.hasSuffix("s") { item.removeLast() }
                if !item.isEmpty { return .init("quagga/" + (kinds[key] ?? ""), item, "quagga/service/reconfigure") }
            }
        }
        return nil
    }

    public static let mapping: [String: FormAPI] = {
        var m: [String: FormAPI] = [:]
        func service(_ module: String, _ prefix: String, _ entries: [String: String], plural: Bool = false) {
            for (form, item) in entries {
                m[prefix + "/" + form] = .init(
                    module + "/settings", item == "-" ? nil : item,
                    module + "/service/reconfigure", plural: plural)
            }
        }
        service(
            "dnsmasq", "Dnsmasq",
            [
                "general": "-", "dialogDomainOverride": "domain", "dialogHostOverride": "host",
                "dialogDHCPrange": "range", "dialogDHCPoption": "option", "dialogDHCPtag": "tag",
                "dialogDHCPboot": "boot",
            ])
        service("dhcrelay", "DHCRelay", ["dialogDest": "dest", "dialogRelay": "relay"])
        service("radvd", "Radvd", ["dialogEntry": "entry"])
        service(
            "unbound", "Unbound",
            [
                "general": "-", "advanced": "-", "acl": "-", "forwarding": "-", "dnsreporting": "-",
                "dialogHostOverride": "host_override", "dialogHostAlias": "host_alias", "dialogAcl": "acl",
                "dialogDot": "dot", "dnsbl": "dnsbl",
            ])
        m["Unbound/queryForward"] = .init("unbound/settings", "forward", "unbound/service/reconfigure")
        m["Unbound/general"] = .init("unbound/settings", nil, "unbound/service/reconfigure_general")
        service("monit", "Monit", ["general": "-", "alerts": "alert", "tests": "test", "services": "service"])
        service(
            "ids", "IDS",
            [
                "generalSettings": "-", "dialogPolicy": "policy", "dialogPolicyRule": "policy_rule",
                "dialogUserDefined": "user_rule",
            ])
        service("hostdiscovery", "Hostdiscovery", ["general": "-"])
        service("syslog", "Syslog", ["local": "-"])
        service("syslog", "Syslog", ["dialogDestination": "destination"], plural: true)
        service("cron", "Cron", ["dialogEdit": "job"], plural: true)
        service(
            "trafficshaper", "TrafficShaper", ["dialogPipe": "pipe", "dialogQueue": "queue", "dialogRule": "rule"],
            plural: true)
        service("captiveportal", "CaptivePortal", ["dialogZone": "zone"], plural: true)
        for (form, ctrl) in [
            "dialogFilterRule": "filter", "dialogDNatRule": "d_nat", "dialogSNatRule": "source_nat",
            "dialogNptRule": "npt", "dialogOneToOneRule": "one_to_one",
        ] {
            m["Firewall/" + form] = .init("firewall/" + ctrl, "rule", "firewall/" + ctrl + "/apply")
        }
        m["Firewall/dialogSNatMode"] = .init("firewall/source_nat", nil, "firewall/source_nat/apply")
        m["Firewall/aliases"] = .init("firewall/alias", "item", "firewall/alias/reconfigure")
        m["Firewall/categoryEdit"] = .init("firewall/category", "item")
        m["Firewall/groupEdit"] = .init("firewall/group", "item", "firewall/group/reconfigure")
        m["Routing/dialogEditGateway"] = .init("routing/settings", "gateway", "routing/settings/reconfigure")
        m["Routing/dialogEditGatewayGroup"] = .init("routing/group_settings", "", "routing/group_settings/reconfigure")
        m["Routes/dialogEditRoute"] = .init("routes/routes", "route", "routes/routes/reconfigure")
        for device in [
            "Bridge", "Gif", "Gre", "Lagg", "Loopback", "Neighbor", "Tap", "Vip", "Vlan", "Vxlan", "Wireless",
        ] {
            let ctrl = "interfaces/" + device.lowercased() + "_settings"
            m["Interfaces/dialog" + device] = .init(ctrl, "item", ctrl + "/reconfigure")
        }
        m["Interfaces/dialogSettings"] = .init("interfaces/settings", nil, "interfaces/settings/reconfigure")
        m["Interfaces/dialogAssignment"] = .init("interfaces/assignment", "item", nil, writable: false)
        m["Wireguard/general"] = .init("wireguard/general", nil, "wireguard/service/reconfigure")
        for kind in ["Server", "Client"] {
            m["Wireguard/dialogEditWireguard" + kind] = .init(
                "wireguard/" + kind.lowercased(), kind.lowercased(), "wireguard/service/reconfigure")
        }
        m["OpenVPN/dialogInstance"] = .init("openvpn/instances", "", "openvpn/service/reconfigure")
        m["OpenVPN/dialogCSO"] = .init("openvpn/client_overwrites", "", "openvpn/service/reconfigure")
        for kind in ["Connection", "Child", "Remote", "Local"] {
            m["IPsec/dialog" + kind] = .init("ipsec/connections", kind.lowercased(), "ipsec/service/reconfigure")
        }
        for (form, path) in ["dialogPool": "pools", "dialogVTI": "vti", "dialogSPD": "manual_spd"] {
            m["IPsec/" + form] = .init("ipsec/" + path, "", "ipsec/service/reconfigure")
        }
        m["IPsec/settings"] = .init("ipsec/settings", nil, "ipsec/service/reconfigure")
        m["Core/tunable"] = .init("core/tunables", "item", "core/tunables/reconfigure")
        m["Core/hasyncSettings"] = .init("core/hasync", nil, "core/hasync/reconfigure", writable: false)
        for (name, path) in [
            "Auth/dialogUser": "auth/user", "Auth/dialogGroup": "auth/group", "Auth/dialogPriv": "auth/priv",
            "Trust/dialogCa": "trust/ca", "Trust/dialogCert": "trust/cert", "Trust/dialogCrl": "trust/crl",
        ] {
            m[name] = .init(path, "", nil, writable: false)
        }
        m["Trust/settings"] = .init("trust/settings", nil, "trust/settings/reconfigure")
        m["Stunnel/dialogService"] = .init("stunnel/services", "item", "stunnel/service/reconfigure")
        m["Stunnel/general"] = .init("stunnel/services", nil, "stunnel/service/reconfigure")
        m["QFeeds/settings"] = .init("q_feeds/settings", nil, nil, writable: false)
        for node in ["general", "host", "protocol", "table", "tablecheck", "virtualserver"] {
            m["Relayd/" + node] = .init("relayd/settings", node == "general" ? nil : node, "relayd/service/reconfigure")
        }
        return m
    }()
}

extension JSON {
    public func nested(_ path: String) -> JSON {
        path.split(separator: ".").reduce(self) { $0[String($1)] }
    }
    public mutating func insert(_ value: JSON, at path: String) {
        let parts = path.split(separator: ".", maxSplits: 1)
        guard let first = parts.first else { return }
        if parts.count == 1 {
            self[String(first)] = value
        } else {
            self[String(first)].insert(value, at: String(parts[1]))
        }
    }
    public var selectedValue: String {
        if !fields.isEmpty {
            return fields.filter { $0.value["selected"].flag }.keys.sorted().joined(separator: ",")
        }
        if !list.isEmpty { return list.map(\.text).joined(separator: ",") }
        return text
    }
    public static func sensitive(_ key: String) -> Bool {
        let k = key.lowercased().replacingOccurrences(of: "_", with: "").replacingOccurrences(of: "-", with: "")
        return [
            "password", "passwd", "secret", "private", "preshared", "apikey", "token", "authorizedkey", "passwordhash",
            "psk", "privkey", "credential", "passphrase", "sharedkey", "otpseed", "keydata",
        ].contains { k.contains($0) }
            || ["key", "prv", "p12", "csr", "crt", "certdata", "seed", "authkey", "tlsauth"].contains(
                k.split(separator: ".").last.map(String.init) ?? "")
    }
}
