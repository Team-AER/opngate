import OpnGateKit
import SwiftUI

/// Project server responses onto an exact public column set before creating any view state.
enum InventoryPage: String, CaseIterable, Sendable {
    case capture = "/ui/diagnostics/packet_capture"
    case vouchers = "/ui/captiveportal/voucher"
    case keyPairs = "/ui/ipsec/key_pairs"
    case shared = "/ui/ipsec/pre_shared_keys"
    case exports = "/ui/openvpn/export"

    var path: String {
        switch self {
        case .capture: "diagnostics/packet_capture/search_jobs"
        case .vouchers: "captiveportal/voucher/list_providers"
        case .keyPairs: "ipsec/key_pairs/search_item"
        case .shared: "ipsec/pre_shared_keys/search_item"
        case .exports: "openvpn/export/providers"
        }
    }
    var paged: Bool { self != .vouchers && self != .exports }
    var scope: String {
        switch self {
        case .capture: "Existing jobs only. Packet contents and capture controls are excluded."
        case .vouchers: "Voucher providers only. Voucher codes stay on the firewall."
        case .keyPairs, .shared: "Only identifiers and metadata appear here. Key material is discarded."
        case .exports: "Eligible servers only. No client profiles are generated or downloaded."
        }
    }
    var columns: [(String, String)] {
        switch self {
        case .capture: [("description", "Job"), ("status", "Status"), ("id", "Job ID")]
        case .keyPairs: [("name", "Name"), ("keyType", "Type"), ("keySize", "Bits"), ("keyFingerprint", "Fingerprint")]
        case .shared:
            [("ident", "Local ID"), ("remote_ident", "Remote ID"), ("keyType", "Type"), ("description", "Description")]
        case .vouchers: [("provider", "Provider")]
        case .exports: [("name", "Server"), ("mode", "Mode"), ("vpnid", "VPN ID")]
        }
    }
    func project(_ response: JSON) throws -> (rows: [[LegacyFact]], total: Int) {
        var records: [JSON]
        let total: Int
        if paged {
            guard case .array(let rows) = response["rows"], let count = Int(response["total"].text), count >= rows.count
            else { throw OperationError.invalid }
            records = rows
            total = count
        } else {
            switch response {
            case .array(let items): records = items
            case .object(let items) where self == .exports: records = items.sorted { $0.key < $1.key }.map(\.value)
            default: throw OperationError.invalid
            }
            if self == .vouchers { records = records.map { ["provider": $0] } }
            total = records.count
        }
        let safe = try records.map { row in
            let facts = columns.compactMap { key, label -> LegacyFact? in
                let value = row[key].text
                return value.isEmpty ? nil : LegacyFact(name: label, value: value)
            }
            guard !facts.isEmpty else { throw OperationError.invalid }
            return facts
        }
        return (safe, total)
    }
}

struct InventoryView: View {
    let route: InventoryPage
    let title: String
    @Environment(Workspace.self) private var session
    @State private var index = 1
    @State private var records = [[LegacyFact]]()
    @State private var total = 0
    @State private var problem: String?
    @State private var busy = true
    @State private var request = UUID()
    var body: some View {
        ConsoleList {
            Section {
                if busy {
                    ProgressView("Reading inventory…")
                } else if let problem {
                    Label(problem, systemImage: "exclamationmark.triangle")
                } else if records.isEmpty {
                    Text("No entries returned.")
                } else {
                    Text("\(total) entries").monospacedDigit()
                }
            } footer: {
                Text(route.scope)
            }
            ForEach(records.indices, id: \.self) { i in
                Section {
                    ForEach(records[i], id: \.name) { fact in
                        LabeledContent(fact.name, value: fact.value).textSelection(.enabled)
                    }
                }
            }
            if total > 50 && route.paged || index > 1 { pager($index, total).disabled(busy) }
            Section { WebAdmin(path: route.rawValue) }
        }.navigationTitle(title).task(id: index) { await refresh() }.refreshable { await refresh() }.privacySensitive()
    }
    private func refresh() async {
        let token = UUID()
        request = token
        busy = true
        records = []
        problem = nil
        defer { if request == token { busy = false } }
        do {
            let data = try await session.read(route.path, body: route.paged ? grid(index, "") : nil)
            guard request == token else { return }
            (records, total) = try route.project(data)
        } catch { if request == token { problem = error.localizedDescription } }
    }
}

/// Active operations have no read-only equivalent. Link to the relevant passive evidence instead.
enum RestrictedPage: String, CaseIterable {
    case dns = "/ui/diagnostics/dns_diagnostics"
    case ping = "/ui/diagnostics/ping"
    case port = "/ui/diagnostics/portprobe"
    case trace = "/ui/diagnostics/traceroute"
    case password = "/system_usermanager_passwordmg.php"
    case tester = "/diag_authentication.php"
    case defaults = "/ui/core/defaults"
    case wizard = "/ui/core/initial_setup"
    case reporter = "/crash_reporter.php"
    case peer = "/ui/wireguard/general#configbuilder"

    var explanation: String {
        switch self {
        case .dns, .ping, .port, .trace:
            "Run this diagnostic in the firewall web interface. It sends traffic from the appliance."
        case .password, .tester: "Use the firewall web interface to change or test account credentials."
        case .defaults: "Resetting this appliance would erase its configuration. You can inspect saved revisions here."
        case .wizard: "Initial setup changes the running configuration. Review the current settings below."
        case .reporter: "Crash reports may contain private configuration. This app never submits them."
        case .peer: "Generating a peer creates key material. Review peers and tunnel status below."
        }
    }
    var related: [String] {
        switch self {
        case .dns: ["/ui/unbound/overview", "/ui/unbound/stats", "/system_general.php"]
        case .ping: ["/ui/core/dashboard", "/ui/diagnostics/log/core/gateways"]
        case .port: ["/ui/diagnostics/interface/netstat", "/ui/diagnostics/firewall/log"]
        case .trace: ["/ui/diagnostics/interface/routes", "/ui/diagnostics/log/core/routing"]
        case .password, .tester: ["/ui/auth/user", "/system_authservers.php"]
        case .defaults: ["/ui/core/backup/history/this", "/ui/core/snapshots"]
        case .wizard: ["/system_general.php", "/ui/interfaces/overview", "/ui/routing/configuration"]
        case .reporter: ["/ui/diagnostics/log/core/system", "/ui/core/firmware#status"]
        case .peer: ["/ui/wireguard/general#peers", "/ui/wireguard/diagnostics/"]
        }
    }
}

struct RestrictedView: View {
    let route: RestrictedPage
    let title: String
    var body: some View {
        ConsoleList {
            Section { Label(route.explanation, systemImage: "safari") }
            Section("Related information") {
                ForEach(route.related, id: \.self) { id in
                    if let page = AdminCatalog.shared.pages.first(where: { $0.id == id }) {
                        NavigationLink(value: id) {
                            VStack(alignment: .leading) {
                                Text(page.title)
                                Text(page.group).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                }
            }
            Section {
                WebAdmin(path: route.rawValue)
            } footer: {
                Text("The browser uses its own session and permissions.")
            }
        }.navigationTitle(title)
    }
}
