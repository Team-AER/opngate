import Foundation
import OpnGateKit
import SwiftUI

struct StatusReport {
    let path: String
    let grid: Bool
    static let grids = [
        "/ui/core/hasync_status": "core/hasync_status/services",
        "/ui/diagnostics/firewall/pf_top": "diagnostics/firewall/query_pf_top",
        "ids/installed": "ids/settings/search_installed_rules",
        "ids/rulesets": "ids/settings/list_rulesets",
        "ids/alerts": "ids/service/query_alerts",
        "isc/lease4": "dhcpv4/leases/search_lease",
        "isc/lease6": "dhcpv6/leases/search_lease",
        "isc/prefix": "dhcpv6/leases/search_prefix",
        "qfeeds/feeds": "q_feeds/settings/search_feeds",
        "qfeeds/events": "q_feeds/settings/search_events",
        "ipsec/spd": "ipsec/spd/search",
        "ipsec/phase2": "ipsec/sessions/search_phase2",
        "openvpn/routes": "openvpn/service/search_routes",
        "/ui/diagnostics/interface/arp": "diagnostics/interface/search_arp",
        "/ui/diagnostics/interface/ndp": "diagnostics/interface/search_ndp",
        "/ui/diagnostics/interface/vip": "diagnostics/interface/get_vip_status",
        "/ui/diagnostics/firewall/states": "diagnostics/firewall/query_states",
        "/ui/hostdiscovery/settings#hosts": "hostdiscovery/service/search",
        "/ui/interfaces/overview": "interfaces/overview/interfaces_info",
        "/ui/ntpd/status": "ntpd/service/status",
        "/ui/wireguard/diagnostics/": "wireguard/service/show",
        "/ui/openvpn/status": "openvpn/service/search_sessions",
        "/ui/ipsec/sessions": "ipsec/sessions/search_phase1",
        "/ui/ipsec/leases": "ipsec/leases/search",
        "/ui/ipsec/sad": "ipsec/sad/search",
        "/ui/captiveportal/session": "captiveportal/session/search",
    ]
    static let gets = [
        "netstat/protocol": "diagnostics/interface/get_protocol_statistics",
        "netstat/adapter": "diagnostics/interface/get_interface_statistics",
        "netstat/memory": "diagnostics/interface/get_memory_statistics",
        "netstat/socket": "diagnostics/interface/get_socket_statistics",
        "netstat/netisr": "diagnostics/interface/get_netisr_statistics",
        "netstat/bpf": "diagnostics/interface/get_bpf_statistics",
        "relayd/summary": "relayd/status/sum",
        "/ui/diagnostics/interface/routes": "diagnostics/interface/get_routes",
        "/ui/diagnostics/system/memory": "diagnostics/system/memory",
        "/ui/diagnostics/firewall/stats": "diagnostics/firewall/stats",
        "/ui/diagnostics/activity": "diagnostics/activity/get_activity",
        "/ui/trafficshaper/service/statistics": "trafficshaper/service/statistics",
        "/ui/unbound/stats": "unbound/diagnostics/stats",
    ]
    static func forPage(_ route: String) -> Self? {
        if let url = grids[route] { return Self(path: url, grid: true) }
        if let url = gets[route] { return Self(path: url, grid: false) }
        if route.hasPrefix("/ui/diagnostics/log/core/") { return Self(path: String(route.dropFirst(4)), grid: true) }
        return nil
    }

}

enum FirewallStatisticsSection: String, CaseIterable, Identifiable {
    case info, memory, timeouts, interfaces, rules

    var id: Self { self }
    var title: String {
        switch self {
        case .info: "Info"
        case .memory: "Memory limits"
        case .timeouts: "Timeouts"
        case .interfaces: "Interfaces"
        case .rules: "Rules"
        }
    }
    var path: String { "diagnostics/firewall/pf_statistics/" + rawValue }

    func records(_ response: JSON) throws -> [DiagnosticGroup] {
        let data = response[rawValue]
        switch data {
        case .array(let values) where values.isEmpty: return []
        case .object:
            if self == .rules {
                return DiagnosticGroup.named(data).map { group in
                    DiagnosticGroup(title: group.label, rows: DiagnosticGroup.named(group.value, preserveKeys: true))
                }
            }
            return [DiagnosticGroup(title: nil, rows: DiagnosticGroup.named(data, preserveKeys: self == .interfaces))]
        default: throw OperationError.invalid
        }
    }
}

struct FirewallStatisticsView: View {
    var body: some View {
        List(FirewallStatisticsSection.allCases) { section in
            NavigationLink(section.title) {
                ReportView(title: section.title, report: StatusReport(path: section.path, grid: false))
            }
        }.navigationTitle("Firewall Statistics")
    }
}

struct DiagnosticRecord: Equatable {
    let label: String?
    let value: JSON
}

struct DiagnosticGroup: Equatable {
    let title: String?
    let rows: [DiagnosticRecord]

    static func named(_ response: JSON, preserveKeys: Bool = false) -> [DiagnosticRecord] {
        response.fields.keys.filter(RecordPresentation.isVisible).sorted().map { key in
            DiagnosticRecord(label: preserveKeys ? key : RecordPresentation.fieldLabel(key), value: response[key])
        }
    }

    static func activity(_ response: JSON) throws -> [Self] {
        guard case .array(let details) = response["details"] else { throw OperationError.invalid }
        let overview = response["headers"].list.filter { !$0.text.isEmpty }.map {
            DiagnosticRecord(label: nil, value: $0)
        }
        let processes = details.map { row in
            let name = RecordPresentation.processName(row["COMMAND"].text)
            let pid = row["PID"].text
            let thread = row["THR"].text
            let title =
                if let name { name } else if !pid.isEmpty { "Process \(pid)" } else if !thread.isEmpty {
                    "Thread \(thread)"
                } else { "Process" }
            return DiagnosticRecord(label: title, value: row)
        }
        var result: [Self] = []
        if !overview.isEmpty { result.append(Self(title: "System summary", rows: overview)) }
        result.append(Self(title: "Processes", rows: processes))
        return result
    }

    static func netstat(_ response: JSON, path: String) throws -> [Self] {
        guard case .object = response else {
            if response == .array([]) { return [] }
            throw OperationError.invalid
        }
        let wrapped = response["statistics"]
        let data = wrapped == .null ? response : wrapped
        if case .array(let entries) = data {
            return [Self(title: nil, rows: entries.map { DiagnosticRecord(label: nil, value: $0) })]
        }
        guard case .object = data else { throw OperationError.invalid }
        if path == "diagnostics/interface/get_socket_statistics" {
            return named(data, preserveKeys: true).map { group in
                Self(title: group.label, rows: named(group.value, preserveKeys: true))
            }
        }
        return [
            Self(title: nil, rows: named(data, preserveKeys: path == "diagnostics/interface/get_interface_statistics"))
        ]
    }
}

enum RecordPresentation {
    private static let fields = [
        "@attributes": "Attributes", "BPF": "BPF", "bpf": "BPF", "icmp": "ICMP", "icmp6": "ICMPv6",
        "ip": "IP", "ip6": "IPv6", "nat rules": "NAT rules", "netisr": "NetISR", "tcp": "TCP", "udp": "UDP",
        "sctp": "SCTP",
        "WCPU": "Weighted CPU", "RES": "Resident memory", "SIZE": "Virtual size", "PID": "PID",
        "THR": "Thread", "USERNAME": "User", "STATE": "State", "TIME": "CPU time", "PRI": "Priority",
        "timestamp": "Time", "C": "CPU", "NICE": "Nice",
    ]

    static func isVisible(_ key: String) -> Bool {
        !JSON.sensitive(key) && !["command", "args", "environment", "arguments"].contains(key.lowercased())
    }

    static func fieldLabel(_ key: String) -> String {
        if let label = fields[key] { return label }
        let words = key.replacingOccurrences(of: "_", with: " ").replacingOccurrences(of: "-", with: " ")
        guard let first = words.first else { return key }
        return first.uppercased() + words.dropFirst()
    }

    static func processName(_ command: String) -> String? {
        guard let invocation = command.split(whereSeparator: \.isWhitespace).first,
            let executable = invocation.split(separator: "/").last,
            let first = executable.first, first.isLetter || first.isNumber || first == "_", executable.utf8.count <= 48,
            executable.allSatisfy({ $0.isASCII && ($0.isLetter || $0.isNumber || "_.-".contains($0)) })
        else { return nil }
        return String(executable)
    }

    static func title(_ row: JSON, label: String?) -> String {
        if let label { return label }
        let title = row.first(
            "description", "descr", "name", "hostname", "src", "address", "interface", "destination", "program",
            "timestamp", "ip_address", "ip", "mac", "filename", "sid", "uuid")
        if !title.isEmpty { return title }
        if !row.text.isEmpty { return row.text }
        if let key = row.fields.keys.sorted().first(where: isVisible) { return fieldLabel(key) }
        return "Details"
    }

    static func summary(_ row: JSON, excluding title: String) -> [String] {
        let preferred = [
            "interface_name", "ether_address", "last_seen", "PID", "WCPU", "RES", "USERNAME", "STATE", "packets",
            "bytes", "total", "rate", "state", "status",
            "action", "interface", "protocol", "source_net", "destination_net", "destination_port", "server", "domain",
            "content", "device", "address", "dst", "endpoint", "message", "timestamp",
        ]
        let additional = row.fields.keys.filter { !preferred.contains($0) }.sorted()
        return Array(
            (preferred + additional).lazy.filter(isVisible).compactMap { key -> String? in
                let value = row[key].text
                guard !value.isEmpty, value != title else { return nil }
                return "\(fieldLabel(key)) \(value.prefix(96))"
            }.prefix(3))
    }

    static func matches(_ query: String, in row: DiagnosticRecord) -> Bool {
        if row.label?.localizedCaseInsensitiveContains(query) == true { return true }
        return matches(query, in: row.value, depth: 0)
    }

    private static func matches(_ query: String, in data: JSON, depth: Int) -> Bool {
        guard depth < 8 else { return false }
        if data.text.localizedCaseInsensitiveContains(query) { return true }
        if data.fields.contains(where: { key, value in
            isVisible(key)
                && (fieldLabel(key).localizedCaseInsensitiveContains(query)
                    || matches(query, in: value, depth: depth + 1))
        }) {
            return true
        }
        return data.list.contains { matches(query, in: $0, depth: depth + 1) }
    }
}

struct RecordLabel: View {
    let row: JSON
    var label: String? = nil

    var body: some View {
        let title = RecordPresentation.title(row, label: label)
        let subtitle = RecordPresentation.summary(row, excluding: title).joined(separator: " · ")
        VStack(alignment: .leading, spacing: 5) {
            HStack {
                if row["enabled"] != .null {
                    Image(systemName: row["enabled"].flag ? "checkmark.circle.fill" : "minus.circle").foregroundStyle(
                        row["enabled"].flag ? Color.bwPositive : .secondary)
                }
                Text(title).font(.headline).lineLimit(3)
            }
            if !subtitle.isEmpty {
                Text(subtitle).font(.footnote).monospacedDigit().foregroundStyle(.secondary).lineLimit(3)
            } else {
                let count = row.list.count + row.fields.keys.filter(RecordPresentation.isVisible).count
                if count > 0 { Text("\(count) fields").font(.footnote).foregroundStyle(.secondary) }
            }
        }.padding(.vertical, 3)
    }
}

struct RecordView: View {
    let data: JSON
    var label: String? = nil

    var body: some View {
        let named = DiagnosticGroup.named(data)
        ConsoleList {
            if let label { Text(label).font(.headline).textSelection(.enabled) }
            if named.isEmpty, data.list.isEmpty {
                Text(data.text.isEmpty ? "No values reported" : data.text)
                    .foregroundStyle(.secondary).textSelection(.enabled)
            }
            ForEach(Array(named.enumerated()), id: \.offset) { _, row in DiagnosticRecordRow(record: row) }
            ForEach(Array(data.list.enumerated()), id: \.offset) { index, value in
                let fallback = RecordPresentation.title(value, label: nil)
                let label = value.text.isEmpty && fallback == "Details" ? "Item \(index + 1)" : nil
                DiagnosticRecordRow(record: DiagnosticRecord(label: label, value: value))
            }
        }.navigationTitle("Details").navigationBarTitleDisplayMode(.inline).privacySensitive()
    }
}

private struct DiagnosticRecordRow: View {
    let record: DiagnosticRecord

    var body: some View {
        let hasChildren =
            !record.value.list.isEmpty
            || record.value.fields.keys.contains(where: RecordPresentation.isVisible)
        if hasChildren {
            NavigationLink {
                RecordView(data: record.value, label: record.label)
            } label: {
                RecordLabel(row: record.value, label: record.label)
            }
        } else if let label = record.label {
            LabeledContent(label, value: record.value.text.isEmpty ? "Unavailable" : record.value.text)
                .monospacedDigit().textSelection(.enabled)
        } else if !record.value.text.isEmpty {
            Text(record.value.text).monospacedDigit().textSelection(.enabled)
        }
    }
}

struct ReportView: View {
    let title: String
    let report: StatusReport
    @Environment(Workspace.self) private var session
    @State private var groups: [DiagnosticGroup] = []
    @State private var total = 0
    @State private var page = 1
    @State private var errorText: String?
    @State private var search = ""
    @State private var query = ""
    @State private var loading = true
    @State private var requestID = UUID()

    var body: some View {
        ConsoleList {
            if report.path == "ipsec/sessions/search_phase1" { ReportLink("Phase 2 sessions", "ipsec/phase2") }
            if report.path == "openvpn/service/search_sessions" { ReportLink("Client routes", "openvpn/routes") }
            if !session.isConnected {
                ContentUnavailableView("Connect to a firewall", systemImage: "wifi.slash")
            } else if loading {
                ProgressView("Reading report")
            } else if let errorText {
                Label(errorText, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
            } else if groups.allSatisfy({ $0.rows.isEmpty }) {
                ContentUnavailableView("No records", systemImage: "tray")
            } else {
                ForEach(Array(groups.enumerated()), id: \.offset) { _, group in
                    if let groupTitle = group.title {
                        Section(groupTitle) {
                            if group.rows.isEmpty { Text("No records reported").foregroundStyle(.secondary) }
                            reportRows(group.rows)
                        }
                    } else {
                        reportRows(group.rows)
                    }
                }
                if total > 50 { pager($page, total) }
            }
        }.navigationTitle(title).searchable(text: $search, prompt: "Filter records")
            .onSubmit(of: .search) {
                page = 1
                query = search
            }
            .onChange(of: search) {
                if search.isEmpty {
                    query = ""
                    page = 1
                }
            }
            .task(id: "\(session.generation)-\(page)-\(query)") { await refresh() }.refreshable { await refresh() }
            .privacySensitive()
    }

    private func reportRows(_ rows: [DiagnosticRecord]) -> some View {
        ForEach(Array(rows.enumerated()), id: \.offset) { _, row in DiagnosticRecordRow(record: row) }
    }

    func refresh() async {
        guard session.isConnected else {
            groups = []
            total = 0
            return
        }
        let generation = session.generation
        let requestedPage = page
        let requestedQuery = query
        let attempt = UUID()
        requestID = attempt
        errorText = nil
        loading = true
        defer {
            if !Task.isCancelled, requestID == attempt, generation == session.generation,
                requestedPage == page, requestedQuery == query
            {
                loading = false
            }
        }
        do {
            let response = try await session.read(
                report.path, body: report.grid ? grid(requestedPage, requestedQuery) : nil)
            try Task.checkCancellation()
            guard requestID == attempt, generation == session.generation, requestedPage == page, requestedQuery == query
            else { return }
            let responseGroups = try decode(response)
            if !report.grid, !requestedQuery.isEmpty {
                groups = responseGroups.compactMap { group in
                    let matches =
                        group.title?.localizedCaseInsensitiveContains(requestedQuery) == true
                        ? group.rows : group.rows.filter { RecordPresentation.matches(requestedQuery, in: $0) }
                    guard !matches.isEmpty else { return nil }
                    return DiagnosticGroup(title: group.title, rows: matches)
                }
            } else {
                groups = responseGroups
            }
            total = report.grid ? Int(response["total"].text) ?? 0 : 0
        } catch {
            if !Task.isCancelled, requestID == attempt, generation == session.generation,
                requestedPage == page, requestedQuery == query
            {
                errorText = error.localizedDescription
            }
        }
    }

    private func decode(_ response: JSON) throws -> [DiagnosticGroup] {
        if report.grid {
            let data = response["rows"] == .null ? response : response["rows"]
            guard case .array(let rows) = data else { throw OperationError.invalid }
            return [DiagnosticGroup(title: nil, rows: rows.map { DiagnosticRecord(label: nil, value: $0) })]
        }
        if let section = FirewallStatisticsSection.allCases.first(where: { $0.path == report.path }) {
            return try section.records(response)
        }
        if report.path == "diagnostics/activity/get_activity" { return try DiagnosticGroup.activity(response) }
        if report.path.hasPrefix("diagnostics/interface/get_"), report.path.hasSuffix("_statistics") {
            return try DiagnosticGroup.netstat(response, path: report.path)
        }
        if case .array(let rows) = response["rows"] {
            return [DiagnosticGroup(title: nil, rows: rows.map { DiagnosticRecord(label: nil, value: $0) })]
        }
        let rows =
            switch response {
            case .array(let data): data.map { DiagnosticRecord(label: nil, value: $0) }
            case .object: DiagnosticGroup.named(response)
            default: [DiagnosticRecord(label: nil, value: response)]
            }
        return [DiagnosticGroup(title: nil, rows: rows)]
    }
}

enum MonitDaemonStatus: String, Equatable {
    case disabled, stopped, running, unknown

    init(response: JSON) throws {
        guard case .string(let status) = response["status"], let reported = Self(rawValue: status) else {
            throw OperationError.invalid
        }
        self = reported
    }

    var detail: String {
        switch self {
        case .disabled: "Monit is disabled on this firewall."
        case .stopped: "Monit is enabled and the daemon is stopped."
        case .unknown: "The firewall could not determine whether Monit is running."
        case .running: "The Monit daemon is running."
        }
    }
}

struct MonitStatusReport {
    static let daemonPath = "monit/service/status"
    static let servicesPath = "monit/status/get/xml"

    enum Failure: LocalizedError, Equatable {
        case serviceReportUnavailable

        var errorDescription: String? {
            "Monit did not return its monitored-service report. Check that its local status interface is available."
        }
    }

    struct Check: Equatable {
        enum Health: Equatable {
            case healthy
            case issue(UInt64)
            case unmonitored
            case otherMonitorState(UInt64)
            case unknown

            var label: String {
                switch self {
                case .healthy: "Healthy"
                case .issue(let code): "Issue · status \(code)"
                case .unmonitored: "Unmonitored"
                case .otherMonitorState(let code): "Monitor state \(code)"
                case .unknown: "Unknown"
                }
            }

            var symbol: String {
                switch self {
                case .healthy: "checkmark.circle"
                case .issue: "exclamationmark.triangle"
                case .unmonitored: "pause.circle"
                case .otherMonitorState, .unknown: "questionmark.circle"
                }
            }
        }

        private static let kinds = [
            "Filesystem", "Directory", "File", "Process", "Host", "System", "FIFO", "Custom", "Network",
        ]
        let name: String
        let kind: String?
        let health: Health

        init(response: JSON) throws {
            guard case .string(let name) = response["name"], !name.isEmpty else {
                throw OperationError.invalid
            }
            self.name = name
            let type = Int(response["@attributes"]["type"].text)
            self.kind = type.flatMap { Self.kinds.indices.contains($0) ? Self.kinds[$0] : nil }
            let monitor = UInt64(response["monitor"].text)
            switch monitor {
            case 0?: health = .unmonitored
            case 1?:
                if let status = UInt64(response["status"].text) {
                    health = status == 0 ? .healthy : .issue(status)
                } else {
                    health = .unknown
                }
            case let status?: health = .otherMonitorState(status)
            case nil: health = .unknown
            }
        }
    }

    let version: String?
    let checks: [Check]

    init(response: JSON) throws {
        if response["result"].text == "failed" { throw Failure.serviceReportUnavailable }
        guard response["result"].text == "ok", case .object(let status) = response["status"],
            status.keys.contains("server") || status.keys.contains("service")
        else { throw OperationError.invalid }
        let version = response["status"]["server"]["version"].text
        self.version = version.isEmpty ? nil : version
        switch status["service"] {
        case .none, .some(.null): self.checks = []
        case .some(.array(let services)): self.checks = try services.map(Check.init(response:))
        case .some(.object(let fields)): self.checks = [try Check(response: .object(fields))]
        default: throw OperationError.invalid
        }
    }
}

struct MonitStatusView: View {
    @Environment(Workspace.self) private var session
    @State private var daemon: MonitDaemonStatus?
    @State private var report: MonitStatusReport?
    @State private var errorText: String?
    @State private var loading = false
    @State private var requestID = UUID()

    var body: some View {
        ConsoleList {
            if !session.isConnected {
                ContentUnavailableView("Connect to a firewall", systemImage: "wifi.slash")
            } else {
                if loading { ProgressView("Reading Monit status") }
                if let daemon {
                    Section("Daemon") {
                        LabeledContent("Status", value: daemon.rawValue.capitalized)
                        Text(daemon.detail).foregroundStyle(.secondary)
                        if let version = report?.version { LabeledContent("Monit version", value: version) }
                    }
                }
                if let errorText {
                    Label(errorText, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                }
                if let report {
                    Section("Monitored services") {
                        if report.checks.isEmpty {
                            Text("No monitored services were reported").foregroundStyle(.secondary)
                        }
                        ForEach(Array(report.checks.enumerated()), id: \.offset) { _, check in
                            LabeledContent {
                                Label(check.health.label, systemImage: check.health.symbol)
                                    .foregroundStyle(check.health == .healthy ? Color.bwPositive : .secondary)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(check.name)
                                    if let kind = check.kind { Text(kind).font(.caption).foregroundStyle(.secondary) }
                                }
                            }
                        }
                    }
                }
            }
        }.navigationTitle("Monit Status")
            .task(id: session.generation) { await refresh() }
            .refreshable { await refresh() }
            .privacySensitive()
    }

    private func refresh() async {
        daemon = nil
        report = nil
        errorText = nil
        guard session.isConnected else { return }
        let generation = session.generation
        let attempt = UUID()
        requestID = attempt
        loading = true
        defer { if requestID == attempt, generation == session.generation { loading = false } }
        do {
            let state = try await MonitDaemonStatus(response: session.read(MonitStatusReport.daemonPath))
            try Task.checkCancellation()
            guard requestID == attempt, generation == session.generation else { return }
            daemon = state
            if state == .running {
                let current = try await MonitStatusReport(response: session.read(MonitStatusReport.servicesPath))
                try Task.checkCancellation()
                if requestID == attempt, generation == session.generation { report = current }
            }
        } catch {
            if !Task.isCancelled, requestID == attempt, generation == session.generation {
                errorText = error.localizedDescription
            }
        }
    }
}

func grid(_ page: Int, _ query: String) -> JSON {
    ["current": .number(Double(page)), "rowCount": 50, "searchPhrase": .string(query)]
}
func pager(_ page: Binding<Int>, _ total: Int) -> some View {
    HStack {
        Button("Previous") { page.wrappedValue -= 1 }.disabled(page.wrappedValue <= 1)
        Spacer()
        Text("\(page.wrappedValue) / \((total-1)/50+1)").monospacedDigit()
        Spacer()
        Button("Next") { page.wrappedValue += 1 }.disabled(page.wrappedValue >= (total - 1) / 50 + 1)
    }.buttonStyle(.borderless)
}

/// Auxiliary tables share the same bounded, allowlisted read path as the main reports.
struct ReportLink: View {
    let title: String
    let key: String
    init(_ title: String, _ key: String) {
        self.title = title
        self.key = key
    }
    var body: some View {
        if let report = StatusReport.forPage(key) {
            NavigationLink(title) { ReportView(title: title, report: report) }
        }
    }
}

struct AliasTables: View {
    @Environment(Workspace.self) private var session
    @State private var tables: [String] = []
    @State private var errorText: String?
    @State private var search = ""
    nonisolated static func valid(_ name: String) -> Bool {
        !name.isEmpty && name.utf8.count <= 64
            && name.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || "_-".contains($0)) }
    }
    var body: some View {
        ConsoleList {
            if let errorText { Text(errorText).foregroundStyle(.secondary) }
            ForEach(tables.filter { search.isEmpty || $0.localizedCaseInsensitiveContains(search) }, id: \.self) {
                name in
                NavigationLink(name) {
                    ReportView(title: name, report: .init(path: "firewall/alias_util/list/" + name, grid: true))
                }
            }
            if session.isConnected { WebAdmin(path: "/ui/firewall/alias_util/") }
        }.navigationTitle("Alias tables").searchable(text: $search).task { await fetch() }.refreshable { await fetch() }
    }
    func fetch() async {
        do {
            let result: JSON = try await session.read("firewall/alias_util/aliases")
            guard case .array = result else { throw OperationError.invalid }
            tables = result.list.map(\.text).filter(Self.valid)
            errorText = tables.isEmpty ? "No tables available." : nil
        } catch { errorText = error.localizedDescription }
    }
}
