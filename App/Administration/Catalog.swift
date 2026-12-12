import OpnGateKit
import SwiftUI

struct AdminPage: Decodable, Identifiable, Sendable {
    let id: String
    let parts: [String]
    var forms: [String]
    var title: String { parts.last ?? id }
    var group: String { parts.dropLast().joined(separator: " › ") }
}

struct FieldSpec: Decodable, Sendable {
    let key, label, kind: String
    var safe: Bool {
        !key.isEmpty && !JSON.sensitive(key) && !JSON.sensitive(label) && !kind.contains("password") && kind != "hidden"
    }
}
struct Plugin: Decodable, Sendable {
    let name, summary: String
    let forms: [String]
}

struct AdminCatalog: Decodable, Sendable {
    var pages: [AdminPage]
    var forms: [String: [FieldSpec]]
    let plugins: [String: Plugin]
    static let shared: Self = {
        guard let path = Bundle.main.url(forResource: "AdminCatalog", withExtension: "json"),
            let data = try? Data(contentsOf: path), var catalog = try? JSONDecoder().decode(Self.self, from: data)
        else { return Self(pages: [], forms: [:], plugins: [:]) }
        catalog.forms["Unbound/queryForward"] = catalog.forms["Unbound/dialogDot"]
        if let index = catalog.pages.firstIndex(where: { $0.id == "/ui/unbound/forward" }) {
            catalog.pages[index].forms.append("Unbound/queryForward")
        }
        return catalog
    }()
    static func symbol(_ name: String) -> String {
        switch name {
        case "System": "gearshape"
        case "Firewall": "shield.lefthalf.filled"
        case "VPN": "lock.shield"
        case "Interfaces": "cable.connector"
        case "Reporting": "chart.xyaxis.line"
        case "Power": "power"
        case "Services": "server.rack"
        case "Help": "questionmark.circle"
        default: "square.grid.2x2"
        }
    }
    static func label(_ key: String) -> String {
        let labels = [
            "Quagga/dialogEditBGPRedistribution": "BGP redistribution",
            "Quagga/dialogEditOSPFRedistribution": "OSPF redistribution",
            "Quagga/dialogEditOSPF6Redistribution": "OSPFv3 redistribution",
            "Firewall/dialogFilterRule": "Rules", "Firewall/aliases": "Aliases",
            "Unbound/dialogHostOverride": "Host overrides", "Unbound/dialogHostAlias": "Host aliases",
            "Wireguard/dialogEditWireguardServer": "Instances", "Wireguard/dialogEditWireguardClient": "Peers",
            "Unbound/dialogAcl": "Access lists", "Unbound/acl": "Access settings",
            "OpenVPN/dialogCSO": "Client overrides",
        ]
        if let label = labels[key] { return label }
        let raw = (key.components(separatedBy: "/").last ?? key).replacingOccurrences(of: "dialog", with: "")
            .replacingOccurrences(of: "Edit", with: "")
        let spaced = raw.replacingOccurrences(of: "([a-z])([A-Z])", with: "$1 $2", options: .regularExpression)
        return spaced.prefix(1).uppercased() + spaced.dropFirst()
    }
}

struct BrowseView: View {
    @State private var query = ""
    private let catalog = AdminCatalog.shared
    private var results: [AdminPage] {
        catalog.pages.filter { $0.parts.first != "Power" }.filter { p in
            p.parts.joined(separator: " ").localizedCaseInsensitiveContains(query)
                || p.forms.contains { form in
                    catalog.forms[form]?.contains { $0.label.localizedCaseInsensitiveContains(query) } == true
                }
        }
    }
    var body: some View {
        ConsoleList {
            if query.isEmpty {
                Section("Maintenance") {
                    jump("Firmware", "arrow.down.circle", "firmware")
                    jump("Standard plugins", "puzzlepiece.extension", "plugins")
                    jump("Configuration history", "clock.arrow.circlepath", "/ui/core/backup/history/this")
                    jump("Snapshots", "externaldrive", "/ui/core/snapshots")
                }
                Section("Administration") {
                    ForEach(
                        ["Reporting", "System", "Interfaces", "Firewall", "VPN", "Services", "Lobby", "Help"],
                        id: \.self
                    ) { key in
                        jump(key, AdminCatalog.symbol(key), key)
                    }
                }
                Section("On this device") {
                    jump("Change history", "list.bullet.rectangle", "receipts")
                    jump("About OPNGate", "info.circle", "about")
                }
            } else {
                ForEach(results) { page in
                    NavigationLink(value: page.id) {
                        VStack(alignment: .leading) {
                            Text(page.title)
                            Text(page.group).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                }
                if results.isEmpty { ContentUnavailableView.search(text: query) }
            }
        }.navigationTitle("Browse").searchable(text: $query, prompt: "Pages and settings")
    }
}

private func jump(_ title: String, _ symbol: String, _ route: String) -> some View {
    NavigationLink(value: route) { Label(title, systemImage: symbol) }
}

struct ServicesView: View {
    var body: some View {
        ConsoleList {
            Section("Operations") {
                jump("Service status", "waveform.path.ecg", "runtime")
                jump("Kea DHCP", "network", "kea")
                jump("Leases and devices", "desktopcomputer", "clients")
                jump("Standard plugins", "puzzlepiece.extension", "plugins")
            }
            Section("Configuration") {
                ForEach(
                    Set(
                        AdminCatalog.shared.pages.filter { $0.parts.first == "Services" }.compactMap {
                            $0.parts.dropFirst().first
                        }
                    ).sorted(), id: \.self
                ) { item in
                    let entries = AdminCatalog.shared.pages.filter {
                        $0.parts.prefix(2).elementsEqual(["Services", item])
                    }
                    NavigationLink(item, value: entries.count == 1 ? entries[0].id : "Services/" + item)
                }
            }
        }.navigationTitle("Services")
    }
}
struct FirewallView: View {
    var body: some View {
        ConsoleList {
            Section("Inspect") {
                jump("Live events", "waveform.path.ecg", "events")
                jump("States", "rectangle.connected.to.line.below", "/ui/diagnostics/firewall/states")
                jump("Statistics", "chart.bar", "/ui/diagnostics/firewall/stats")
            }
            Section("Policy") {
                jump("Rules", "list.number", "/ui/firewall/filter")
                jump("Aliases", "tag", "/ui/firewall/alias")
                jump("Categories", "folder", "/ui/firewall/category")
                jump("Groups", "square.stack", "/ui/firewall/group")
            }
            Section("NAT") {
                jump("Destination NAT", "arrow.right.to.line", "/ui/firewall/d_nat")
                jump("Outbound NAT", "arrow.up.right", "/ui/firewall/source_nat")
                jump("One-to-one", "arrow.left.arrow.right", "/ui/firewall/one_to_one")
                jump("NPTv6", "network", "/ui/firewall/npt")
            }
            jump("All firewall pages", "shield", "Firewall")
        }.navigationTitle("Firewall")
    }
}
struct Chapter: View {
    let route: String
    var body: some View {
        let prefix = route.components(separatedBy: "/")
        let pages = AdminCatalog.shared.pages.filter { $0.parts.starts(with: prefix) }
        let sections = Dictionary(grouping: pages, by: \.group)
        ConsoleList {
            ForEach(sections.keys.sorted(), id: \.self) { group in
                Section(group) {
                    ForEach(sections[group] ?? []) { page in NavigationLink(page.title, value: page.id) }
                }
            }
        }.navigationTitle(prefix.last ?? route)
    }
}

struct AdminDestination: View {
    let route: String
    @Environment(Workspace.self) private var session
    var body: some View {
        switch route {
        case "/ui/diagnostics/systemhealth", "/ui/diagnostics/networkinsight", "/ui/diagnostics/netflow",
            "/ui/unbound/overview":
            ReportingView(route: route)
        case "/ui/firewall/alias_util/": AliasTables()
        case "/ui/diagnostics/interface/netstat":
            ConsoleList {
                ReportLink("Adapters", "netstat/adapter")
                ReportLink("Protocols", "netstat/protocol")
                ReportLink("Sockets", "netstat/socket")
                ReportLink("Memory", "netstat/memory")
                ReportLink("NetISR", "netstat/netisr")
                ReportLink("BPF", "netstat/bpf")
            }.navigationTitle("Network statistics")
        case "/ui/diagnostics/firewall/statistics": FirewallStatisticsView()
        case "/ui/monit/status": MonitStatusView()
        case "firmware": FirmwareView()
        case "plugins", "/ui/core/firmware#plugins": StandardPluginsView()
        case "runtime", "/ui/core/service": ServiceStatusView()
        case "/ui/core/reboot", "/ui/core/halt": PowerReviewView(reboot: route.hasSuffix("reboot"))
        case "/ui/core/backup/history/this": ConfigurationHistoryView()
        case "/ui/core/snapshots": SnapshotsView()
        case "clients": DevicesView()
        case "/ui/dnsmasq/leases": KeaLeasesView(source: .dnsmasq)
        case "/ui/kea/dhcp/leases4": KeaLeasesView(source: .kea4)
        case "/ui/kea/dhcp/leases6": KeaLeasesView(source: .kea6)
        case "kea", "/ui/kea/dhcp/v4": KeaView()
        case "/ui/kea/dhcp/v6": KeaView(initialSection: "IPv6")
        case "/ui/kea/dhcp/ctrl_agent", "/ui/kea/dhcp/ddns": KeaView(initialSection: "Agents")
        case "events", "/ui/diagnostics/firewall/log": FirewallEventsView()
        case "receipts": ReceiptList()
        case "about", "/ui/core/license": AboutView()
        case "/ui/core/dashboard", "/ui/diagnostics/traffic": HomeView()
        case "/index.php?logout":
            Button("Sign Out", role: .destructive) { session.signOut() }.disabled(!session.isConnected)
        default:
            if route.hasPrefix("/ui/core/firmware#") {
                FirmwareView(initialSection: String(route.split(separator: "#").last ?? "status"))
            } else if let page = AdminCatalog.shared.pages.first(where: { $0.id == route }) {
                PageView(page: page)
            } else {
                Chapter(route: route)
            }
        }
    }
}
struct WebAdmin: View {
    @Environment(Workspace.self) private var session
    let path: String
    var body: some View {
        if path.hasPrefix("https://"), let url = URL(string: path) {
            Link("Open \(url.host() ?? "help")", destination: url)
        } else if session.isConnected, path.hasPrefix("/"), !path.hasPrefix("//"),
            let url = URL(string: path, relativeTo: session.profile.origin)?.absoluteURL
        {
            Link(destination: url) { Label("Open in web admin", systemImage: "safari") }
        } else {
            Label("Web admin unavailable", systemImage: "network.slash").foregroundStyle(.secondary)
        }
    }
}
struct PageView: View {
    let page: AdminPage
    var body: some View {
        if let inventory = InventoryPage(rawValue: page.id) {
            InventoryView(route: inventory, title: page.title)
        } else if let restriction = RestrictedPage(rawValue: page.id) {
            RestrictedView(route: restriction, title: page.title)
        } else if page.id == "/diag_backup.php" {
            ConfigurationHistoryView()
        } else if let legacy = LegacyPage(rawValue: page.id) {
            LegacyView(route: legacy, title: page.title)
        } else if let report = StatusReport.forPage(page.id) {
            ReportView(title: page.title, report: report)
        } else if page.forms.count == 1, let form = page.forms.first, FormAPI.lookup(form) != nil {
            ResourceView(form: form, title: page.title, path: page.id)
        } else {
            ConsoleList {
                if page.id == "/ui/ids" {
                    Section("Activity") {
                        ReportLink("Alerts", "ids/alerts")
                        ReportLink("Installed rules", "ids/installed")
                        ReportLink("Rule sets", "ids/rulesets")
                    }
                }
                ForEach(page.forms, id: \.self) { key in
                    if FormAPI.lookup(key) != nil {
                        NavigationLink(AdminCatalog.label(key)) {
                            ResourceView(form: key, title: AdminCatalog.label(key), path: page.id)
                        }
                    } else {
                        Label(AdminCatalog.label(key) + " · Web admin", systemImage: "safari").foregroundStyle(
                            .secondary)
                    }
                }
                Section {
                    WebAdmin(path: page.id)
                } footer: {
                    if !page.id.hasPrefix("https") {
                        Text("Use the appliance for options without a native editor. Sign in separately in Safari.")
                    }
                }
            }.navigationTitle(page.title)
        }
    }
}
struct PluginConfigurationView: View {
    let package: String
    var body: some View {
        let plugin = AdminCatalog.shared.plugins[package]
        ConsoleList {
            Section { Text(plugin?.summary ?? package) }
            ForEach(plugin?.forms ?? [], id: \.self) { form in
                if FormAPI.lookup(form) != nil {
                    NavigationLink(AdminCatalog.label(form)) {
                        ResourceView(form: form, title: AdminCatalog.label(form), path: "/")
                    }
                } else {
                    Text(AdminCatalog.label(form) + " · Web admin")
                }
            }
            if package == "os-isc-dhcp" {
                ReportLink("IPv4 leases", "isc/lease4")
                ReportLink("IPv6 leases", "isc/lease6")
                ReportLink("Delegated prefixes", "isc/prefix")
            }
            if package == "os-relayd" { ReportLink("Backend health", "relayd/summary") }
            if package == "os-q-feeds-connector" {
                ReportLink("Feeds", "qfeeds/feeds")
                ReportLink("Events", "qfeeds/events")
            }
            if package == "os-etpro-telemetry" { jump("Intrusion detection", "shield", "/ui/ids") }
            if ["os-vmware", "os-dec-hw", "os-stunnel", "os-frr", "os-relayd"].contains(package) {
                jump("Service status", "server.rack", "runtime")
            }
            Section {
                WebAdmin(
                    path: [
                        "os-git-backup": "/diag_backup.php", "os-sftp-backup": "/diag_backup.php",
                        "os-relayd": "/ui/relayd", "os-frr": "/ui/quagga/general/index",
                        "os-q-feeds-connector": "/ui/q_feeds/#settings", "os-stunnel": "/ui/stunnel/services/",
                        "os-isc-dhcp": "/ui/dhcpv4/leases", "os-etpro-telemetry": "/ui/ids",
                    ][package] ?? "/")
            }
        }.navigationTitle(plugin?.name ?? package)
    }
}
struct AboutView: View {
    private var version: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "1.0"
    }

    var body: some View {
        ConsoleList {
            Text("OPNGate · \(version)\nIndependent open-source client for OPNsense. MIT license.")
            Link("OPNGate website", destination: URL(string: "https://aer.app/opngate/")!)
            ForEach(["OPNsense-LICENSE", "Plugins-LICENSE"], id: \.self) { name in
                if let url = Bundle.main.url(forResource: name, withExtension: "txt"),
                    let text = try? String(contentsOf: url, encoding: .utf8)
                {
                    NavigationLink(name) { ScrollView { Text(text).font(.footnote).padding() } }
                }
            }
        }.navigationTitle("About")
    }
}
