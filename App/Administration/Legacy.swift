import Foundation
import SwiftUI
internal import libxml2

/// No arbitrary URLs, query strings, web views, cookies exported to Safari or script execution.
enum LegacyPage: String, CaseIterable, Sendable {
    case general = "/system_general.php"
    case administration = "/system_advanced_admin.php"
    case miscellaneous = "/system_advanced_misc.php"
    case firewall = "/system_advanced_firewall.php"
    case normalization = "/firewall_scrub.php"
    case schedules = "/firewall_schedule.php"
    case ppp = "/interfaces_ppps.php"
    case ntp = "/services_ntpd.php"
    case gps = "/services_ntpd_gps.php"
    case pps = "/services_ntpd_pps.php"
    case openDNS = "/services_opendns.php"
    case servers = "/system_authservers.php"

    var fields: [String] {
        let names: String =
            switch self {
            case .general:
                "hostname domain timezone language theme prefer_ipv4 dnssearchdomain[] dnsallowoverride dnsallowoverride_exclude[] dnslocalhost gw_switch_default"
            case .administration:
                "webguiproto webguiport webguiinterfaces[] session_timeout ssl-hsts disablehttpredirect httpaccesslog enablesshd sshport sshinterfaces[] primaryconsole secondaryconsole serialspeed"
            case .miscellaneous:
                "crypto_hardware[] thermal_hardware powerd_enable powerd_ac_mode powerd_battery_mode powerd_normal_mode use_mfs_tmp use_mfs_var max_mfs_tmp max_mfs_var use_swap_file disablebeep"
            case .firewall:
                "optimization maximumstates maximumfrags maximumtableentries adaptivestart adaptiveend state-policy syncookies aliasesresolveinterval bogonsinterval natreflection enablebinatreflection pfdebug pf_share_forward logdefaultblock logdefaultpass logbogons logprivatenets logoutboundnat keepcounters disablereplyto lb_use_sticky skip_rules_gw_down"
            case .normalization: "scrub_interface_disable scrubnodf scrubrnid"
            case .ntp:
                "interface[] timeservers_host[] clientmode maxclock orphan kod limited nomodify nopeer noquery noserve notrap statsgraph clockstats loopstats peerstats logpeer logsys"
            case .gps: "type port speed stratum refid nmea noselect prefer fudge1 fudge2 subsec"
            case .pps: "port stratum refid fudge1 flag2 flag3 flag4"
            case .openDNS: "enable standalone host"
            default: ""
            }
        return names.split(separator: " ").map(String.init) + (self == .general ? (1...8).map { "dns\($0)" } : [])
    }

    var columns: [String] {
        switch self {
        case .normalization: ["", "Interfaces", "Source", "Destination", "Description", ""]
        case .schedules: ["Name", "Time ranges", "Description", ""]
        case .ppp: ["Interface", "Ports", "Description", ""]
        case .servers: ["Server", "Type", "Host", ""]
        default: []
        }
    }
}

struct LegacyFact: Equatable, Sendable {
    let name: String
    let value: String
    var label: String {
        let labels = [
            "webguiproto": "Web protocol", "webguiport": "Web port", "webguiinterfaces[]": "Web interfaces",
            "enablesshd": "SSH enabled", "sshport": "SSH port", "sshinterfaces[]": "SSH interfaces",
            "maximumstates": "State limit", "maximumfrags": "Fragment limit",
            "maximumtableentries": "Table entry limit",
            "timeservers_host[]": "Time servers", "interface[]": "Interfaces", "refid": "Reference ID",
            "enable": "Enabled", "standalone": "Standalone", "prefer_ipv4": "Prefer IPv4",
            "dnsallowoverride": "Allow DNS override",
            "dnslocalhost": "Skip local resolver", "dnssearchdomain[]": "DNS search domains",
            "gw_switch_default": "Gateway switching",
        ]
        return labels[name]
            ?? name.replacingOccurrences(of: "[]", with: "").replacingOccurrences(of: "_", with: " ").capitalized
    }
}

struct LegacySnapshot: Sendable {
    var facts: [LegacyFact] = []
    var records: [[LegacyFact]] = []

    // Traverse a bounded, local DOM. Never load external resources or extract arbitrary text or form values.
    static func parse(_ data: Data, for page: LegacyPage) throws -> Self {
        guard data.count <= 2_097_152 else { throw ConnectionError.oversizedResponse }
        let flags = HTML_PARSE_NONET.rawValue | HTML_PARSE_NOERROR.rawValue | HTML_PARSE_NOWARNING.rawValue
        guard
            let doc = data.withUnsafeBytes({ buffer in
                htmlReadMemory(
                    buffer.bindMemory(to: CChar.self).baseAddress, Int32(buffer.count), nil, "UTF-8", Int32(flags))
            })
        else { throw OperationError.invalid }
        defer { xmlFreeDoc(doc) }
        typealias Node = xmlNodePtr
        func tag(_ node: Node) -> String { String(cString: node.pointee.name) }
        func attr(_ node: Node, _ key: String) -> String? {
            var item = node.pointee.properties
            while let current = item {
                if String(cString: current.pointee.name) == key {
                    guard let value = current.pointee.children?.pointee.content else { return "" }
                    return String(cString: value)
                }
                item = current.pointee.next
            }
            return nil
        }
        func children(_ node: Node) -> [Node] {
            var child = node.pointee.children
            var result: [Node] = []
            while let item = child {
                if item.pointee.type == XML_ELEMENT_NODE || item.pointee.type == XML_TEXT_NODE { result.append(item) }
                child = item.pointee.next
            }
            return result
        }
        func visit(_ node: Node, _ fn: (Node) -> Void) {
            guard
                !["script", "style", "template", "noscript", "svg", "iframe", "button", "textarea"].contains(tag(node))
            else { return }
            fn(node)
            for child in children(node) { visit(child, fn) }
        }
        func text(_ node: Node) -> String {
            var words: [String] = []
            visit(node) { item in
                if item.pointee.type == XML_TEXT_NODE, let value = item.pointee.content {
                    words += String(cString: value).split(whereSeparator: \.isWhitespace).map(String.init)
                }
            }
            return words.joined(separator: " ")
        }
        guard let root = xmlDocGetRootElement(doc) else { throw OperationError.invalid }
        let fields = page.fields
        let columns = page.columns
        var found: [String: [String]] = [:]
        var result = Self()
        var matchedTable = false
        visit(root) { node in
            let kind = tag(node)
            if ["input", "select"].contains(kind), let name = attr(node, "name"), fields.contains(name) {
                if kind == "input" {
                    switch attr(node, "type")?.lowercased() ?? "text" {
                    case "checkbox": found[name, default: []].append(attr(node, "checked") == nil ? "Off" : "On")
                    case "radio" where attr(node, "checked") == nil: break
                    case "radio", "text", "number", "url", "time":
                        found[name, default: []].append(attr(node, "value") ?? "")
                    default: break
                    }
                } else {
                    var options = [Node]()
                    visit(node) { if tag($0) == "option" { options.append($0) } }
                    var picked = options.filter { attr($0, "selected") != nil }
                    if picked.isEmpty, attr(node, "multiple") == nil, let first = options.first { picked = [first] }
                    found[name, default: []] += picked.map(text)
                }
            }
            guard kind == "table", !columns.isEmpty, !matchedTable,
                (attr(node, "class") ?? "").contains("table-striped"),
                page != .normalization || attr(node, "id") == "rules"
            else { return }
            let parts = children(node)
            guard let body = parts.first(where: { tag($0) == "tbody" }),
                let header = parts.first(where: { tag($0) == "thead" }),
                children(header).contains(where: {
                    tag($0) == "tr" && children($0).filter { ["td", "th"].contains(tag($0)) }.count == columns.count
                })
            else { return }
            matchedTable = true
            for row in children(body) where tag(row) == "tr" {
                let cells = children(row).filter { tag($0) == "td" }
                guard cells.count == columns.count else { continue }
                let facts = zip(columns, cells).compactMap { key, cell -> LegacyFact? in
                    guard !key.isEmpty else { return nil }
                    let value = text(cell)
                    return value.isEmpty ? nil : LegacyFact(name: key, value: value)
                }
                if !facts.isEmpty { result.records.append(facts) }
            }
        }
        for field in fields {
            guard let values = found[field] else { continue }
            let value = values.filter { !$0.isEmpty }.joined(separator: ", ")
            if !value.isEmpty { result.facts.append(LegacyFact(name: field, value: value)) }
        }
        guard matchedTable || !result.facts.isEmpty else { throw OperationError.invalid }
        return result
    }
}

struct LegacyView: View {
    let route: LegacyPage
    let title: String
    @Environment(Workspace.self) private var workspace
    @State private var snapshot: LegacySnapshot?
    @State private var problem: String?
    var body: some View {
        ConsoleList {
            if let snapshot {
                if !snapshot.facts.isEmpty {
                    Section("Settings") { facts(snapshot.facts) }
                }
                if snapshot.records.isEmpty && !route.columns.isEmpty { Text("No entries in this table.") }
                ForEach(snapshot.records.indices, id: \.self) { index in
                    Section("Entry \(index+1)") { facts(snapshot.records[index]) }
                }
            } else if let problem {
                Label(problem, systemImage: "info.circle")
            } else {
                ProgressView("Reading settings…")
            }
            Section {
                WebAdmin(path: route.rawValue)
            } footer: {
                Text("Only recognized settings are shown. The full page opens separately in your browser.")
            }
        }.navigationTitle(title).task { await refresh() }.refreshable { await refresh() }
    }
    @ViewBuilder private func facts(_ values: [LegacyFact]) -> some View {
        ForEach(values.indices, id: \.self) { index in
            LabeledContent(values[index].label, value: values[index].value).textSelection(.enabled)
        }
    }
    private func refresh() async {
        problem = nil
        do { snapshot = try await workspace.legacy(route) } catch is CancellationError {} catch {
            snapshot = nil
            problem = error.localizedDescription
        }
    }
}
