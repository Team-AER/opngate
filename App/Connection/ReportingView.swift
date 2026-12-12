import Charts
import OpnGateKit
import SwiftUI

struct ReportingView: View {
    let route: String

    var body: some View {
        if let report = Report(rawValue: route) {
            ReportPage(report: report).id(report)
        } else {
            ContentUnavailableView("Report unavailable", systemImage: "chart.xyaxis.line")
        }
    }
}

private enum Report: String, Hashable {
    case health = "/ui/diagnostics/systemhealth"
    case insight = "/ui/diagnostics/networkinsight"
    case netflow = "/ui/diagnostics/netflow"
    case dns = "/ui/unbound/overview"

    var title: String {
        switch self {
        case .health: "System Health"
        case .insight: "Network Insight"
        case .netflow: "NetFlow"
        case .dns: "Unbound Reporting"
        }
    }
}

private struct ReportSection: Identifiable {
    let title: String
    let rows: [ReportRow]
    var id: String { title }
}

private struct ReportPage: View {
    @Environment(Workspace.self) private var workspace
    @State private var healthChoices: [HealthReportChoice] = []
    @State private var healthID = ""
    @State private var detail = 0
    @State private var longRange = false
    @State private var chart: [ReportSeries] = []
    @State private var sections: [ReportSection] = []
    @State private var errors: [String] = []
    @State private var notice: String?
    @State private var loadedAt: Date?
    @State private var loading = false
    @State private var refreshKey = UUID()
    @State private var queryDetails = false
    let report: Report

    private struct RequestKey: Equatable {
        let generation: UUID
        let refresh: UUID
        let health: String
        let detail: Int
        let longRange: Bool
        let queryDetails: Bool
    }

    var body: some View {
        ConsoleList {
            Section {
                if !workspace.isConnected {
                    Label("Connect to a firewall to view this report.", systemImage: "wifi.slash")
                        .foregroundStyle(.secondary)
                } else {
                    if let loadedAt {
                        LabeledContent("Last checked", value: loadedAt.formatted(date: .omitted, time: .standard))
                    }
                    if loading { ProgressView("Loading report") }
                    if let notice { Text(notice).foregroundStyle(.secondary) }
                    ForEach(Array(errors.enumerated()), id: \.offset) { _, error in
                        Label(error, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                    }
                }
            }
            if workspace.isConnected, report == .health, !healthChoices.isEmpty {
                Section("Archive") {
                    Picker("Report", selection: $healthID) {
                        ForEach(healthChoices) { Text($0.label).tag($0.id) }
                    }
                    Picker("Interval", selection: $detail) {
                        Text("1 minute").tag(0)
                        Text("5 minutes").tag(1)
                        Text("1 hour").tag(2)
                        Text("24 hours").tag(3)
                    }
                }
            }
            if workspace.isConnected, report == .insight || report == .dns {
                Section {
                    Picker("Time range", selection: $longRange) {
                        Text(report == .insight ? "24 hours" : "1 hour").tag(false)
                        Text(report == .insight ? "7 days" : "24 hours").tag(true)
                    }
                    if report == .dns { Toggle("Show recent query details", isOn: $queryDetails) }
                }
            }
            if workspace.isConnected, !chart.isEmpty { ReportChart(series: chart) }
            ForEach(workspace.isConnected ? sections : []) { section in
                Section(section.title) {
                    if section.rows.isEmpty { Text("No records returned").foregroundStyle(.secondary) }
                    ForEach(section.rows) { row in
                        VStack(alignment: .leading, spacing: 5) {
                            LabeledContent(row.label, value: row.value).monospacedDigit()
                            if let detail = row.detail { Text(detail).font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                }
            }
        }
        .navigationTitle(report.title)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if workspace.isConnected {
                    Button("Refresh", systemImage: "arrow.clockwise") { refreshKey = UUID() }.disabled(loading)
                }
            }
        }
        .privacySensitive()
        .task(
            id: RequestKey(
                generation: workspace.generation, refresh: refreshKey, health: healthID,
                detail: detail, longRange: longRange, queryDetails: queryDetails)
        ) { await load() }
    }

    private func load() async {
        let generation = workspace.generation
        loading = true
        loadedAt = nil
        chart = []
        sections = []
        errors = []
        notice = nil
        defer { if active(generation) { loading = false } }
        guard workspace.isConnected else {
            healthChoices = []
            return
        }
        do {
            switch report {
            case .health: try await loadHealth(generation)
            case .insight: try await loadInsight(generation)
            case .netflow: try await loadNetFlow(generation)
            case .dns: try await loadDNS(generation)
            }
            if active(generation) { loadedAt = Date() }
        } catch {
            if active(generation) { errors.append(error.localizedDescription) }
        }
    }

    private func active(_ generation: UUID) -> Bool { workspace.generation == generation && !Task.isCancelled }

    private func loadHealth(_ generation: UUID) async throws {
        let choices = try await HealthReportChoice.decode(workspace.read("diagnostics/systemhealth/get_rrd_list"))
        guard active(generation) else { return }
        healthChoices = choices
        guard let first = choices.first else {
            notice = "The firewall has no archived health measurements."
            return
        }
        if !choices.contains(where: { $0.id == healthID }) {
            healthID = first.id
            return
        }
        let response = try await workspace.read("diagnostics/systemhealth/get_system_health/\(healthID)/\(detail)")
        guard active(generation) else { return }
        chart = try HealthReportChoice.series(response)
        if !chart.contains(where: { $0.samples.contains { $0.value != nil } }) {
            notice = "No measurements are available for this archive interval."
        }
    }

    private func loadInsight(_ generation: UUID) async throws {
        let enabled = try await workspace.read("diagnostics/netflow/is_enabled")
        guard active(generation) else { return }
        guard let local = reportFlag(enabled["local"]) else { throw OperationError.invalid }
        guard local else {
            notice = "Local NetFlow collection is disabled."
            return
        }
        let end = Int(Date().timeIntervalSince1970)
        let duration = longRange ? 604_800 : 86_400
        let resolution = longRange ? 3_600 : 300
        let start = (end - duration) / resolution * resolution
        await panel("Traffic history", generation) {
            let data = try await workspace.read(
                "diagnostics/networkinsight/timeserie/FlowInterfaceTotals/bps/\(start)/\(end)/\(resolution)/if,direction"
            )
            guard active(generation) else { return }
            chart = try insightSeries(data)
            if chart.isEmpty { notice = "No flow history was returned for this period." }
        }
        await panel("Top source addresses", generation) {
            let response = try await workspace.read(
                "diagnostics/networkinsight/top/FlowSourceAddrTotals/\(start)/\(end)/src_addr/octets/10")
            guard active(generation) else { return }
            guard case .array(let data) = response else { throw OperationError.invalid }
            let rows = data.prefix(10).enumerated().compactMap { index, item -> ReportRow? in
                guard case .string(let source) = item["src_addr"],
                    let bytes = reportCount(item["total"])
                else { return nil }
                let label = source.isEmpty ? "Other sources" : source
                return ReportRow(id: String(index), label: label, value: bytes.formatted(.byteCount(style: .decimal)))
            }
            sections.append(ReportSection(title: "Top source addresses", rows: rows))
        }
    }

    private func loadNetFlow(_ generation: UUID) async throws {
        await panel("Collector status", generation) {
            let response = try await workspace.read("diagnostics/netflow/status")
            guard active(generation) else { return }
            let status = response["status"].text
            guard ["active", "inactive"].contains(status) else { throw OperationError.invalid }
            sections.append(
                ReportSection(
                    title: "Collector",
                    rows: [
                        ReportRow(id: "status", label: "Exporter", value: status.capitalized),
                        ReportRow(
                            id: "collectors", label: "Configured collectors",
                            value: response["collectors"].text.isEmpty ? "Unavailable" : response["collectors"].text),
                    ]))
        }
        await panel("Capture settings", generation) {
            let response = try await workspace.read("diagnostics/netflow/getconfig")
            guard active(generation) else { return }
            let model = response["netflow"]
            let capture = model["capture"]
            guard case .object = capture, let collecting = reportFlag(model["collect"]["enable"]) else {
                throw OperationError.invalid
            }
            let settings = [
                ReportRow(id: "version", label: "Protocol version", value: selected(capture["version"])),
                ReportRow(id: "interfaces", label: "Capture interfaces", value: selected(capture["interfaces"])),
                ReportRow(id: "egress", label: "Egress only", value: selected(capture["egress_only"])),
                ReportRow(id: "targets", label: "Export targets", value: selected(capture["targets"])),
                ReportRow(id: "local", label: "Local collection", value: collecting ? "Enabled" : "Disabled"),
                ReportRow(id: "active", label: "Active timeout", value: seconds(model["activeTimeout"])),
                ReportRow(id: "inactive", label: "Inactive timeout", value: seconds(model["inactiveTimeout"])),
            ]
            sections.append(ReportSection(title: "Capture settings", rows: settings))
        }
        await panel("Flow cache", generation) {
            let response = try await workspace.read("diagnostics/netflow/cache_stats")
            guard active(generation) else { return }
            let rows = try NetFlowCacheRow.decode(response).map { entry in
                ReportRow(
                    id: entry.id, label: entry.interface.isEmpty ? entry.id : entry.interface,
                    value: entry.packets.map { "\($0.formatted()) packets" } ?? "Packets unavailable",
                    detail:
                        "Sources \(entry.sources?.formatted() ?? "unavailable") · Destinations \(entry.destinations?.formatted() ?? "unavailable")"
                )
            }
            sections.append(ReportSection(title: "Flow cache", rows: rows))
        }
    }

    private func loadDNS(_ generation: UUID) async throws {
        let enabled = try await workspace.read("unbound/overview/is_enabled")
        guard active(generation) else { return }
        guard let reporting = reportFlag(enabled["enabled"]) else { throw OperationError.invalid }
        guard reporting else {
            notice = "Unbound query reporting is disabled."
            return
        }
        await panel("DNS totals", generation) {
            let response = try await workspace.read("unbound/overview/totals/10")
            guard active(generation) else { return }
            if response == .array([]) {
                notice = "No DNS query totals are available."
                return
            }
            guard let total = reportCount(response["total"]) else { throw OperationError.invalid }
            var rows = [ReportRow(id: "total", label: "Queries", value: total.formatted())]
            for (key, label) in [("blocked", "Blocked"), ("resolved", "Resolved")] {
                if let count = reportCount(response[key]["total"]) {
                    let percentage = reportNumber(response[key]["pcnt"]).map { "\($0.formatted())%" }
                    rows.append(ReportRow(id: key, label: label, value: count.formatted(), detail: percentage))
                }
            }
            if let epoch = reportNumber(response["start_time"]), epoch > 0, epoch < 33_000_000_000 {
                rows.append(
                    ReportRow(id: "start", label: "Since", value: Date(timeIntervalSince1970: epoch).formatted()))
            }
            sections.append(ReportSection(title: "DNS totals", rows: rows))
            sections.append(ReportSection(title: "Top domains", rows: domains(response["top"])))
            sections.append(ReportSection(title: "Top blocked domains", rows: domains(response["top_blocked"])))
        }
        await panel("Query history", generation) {
            let response = try await workspace.read("unbound/overview/rolling/\(longRange ? 24 : 1)")
            if active(generation) { chart = try dnsReportSeries(response) }
        }
        guard queryDetails else { return }
        await panel("Recent queries", generation) {
            let response = try await workspace.read(
                "unbound/overview/search_queries", body: ["current": 1, "rowCount": 50])
            guard active(generation) else { return }
            guard case .array(let rows) = response["rows"] else { throw OperationError.invalid }
            let queries = rows.prefix(50).enumerated().compactMap { index, item -> ReportRow? in
                guard case .string(let domain) = item["domain"], !domain.isEmpty else { return nil }
                let values = ["time", "client", "type", "rcode"].compactMap { key -> String? in
                    if key == "time", let time = reportNumber(item[key]), time > 0, time < 33_000_000_000 {
                        return Date(timeIntervalSince1970: time).formatted(date: .omitted, time: .standard)
                    }
                    return item[key].text.isEmpty ? nil : item[key].text
                }
                return ReportRow(
                    id: String(index), label: domain, value: item["action"].text,
                    detail: values.joined(separator: " · "))
            }
            sections.append(ReportSection(title: "Recent queries · first 50", rows: queries))
        }
    }

    private func panel(_ name: String, _ generation: UUID, action: () async throws -> Void) async {
        guard active(generation) else { return }
        do { try await action() } catch {
            if active(generation) { errors.append("\(name) · \(error.localizedDescription)") }
        }
    }

    private func selected(_ value: JSON) -> String {
        if case .string(let selected) = value { return selected.isEmpty ? "None" : selected }
        if case .array(let data) = value { return data.isEmpty ? "None" : data.map(\.text).joined(separator: ", ") }
        let options = value.fields.filter { reportFlag($0.value["selected"]) == true }.sorted { $0.key < $1.key }
        return options.isEmpty
            ? "None"
            : options.map { $0.value["value"].text.isEmpty ? $0.key : $0.value["value"].text }.joined(separator: ", ")
    }

    private func seconds(_ value: JSON) -> String { reportCount(value).map { "\($0.formatted()) s" } ?? "Unavailable" }

    private func domains(_ data: JSON) -> [ReportRow] {
        let ranked = data.fields.compactMap { domain, row -> (count: Int, row: ReportRow)? in
            guard let count = reportCount(row["total"]) else { return nil }
            let category = row["category"].text
            return (
                count,
                ReportRow(
                    id: domain, label: domain, value: count.formatted(), detail: category.isEmpty ? nil : category)
            )
        }
        return ranked.sorted { $0.count > $1.count }.prefix(10).map(\.row)
    }
}

private struct ReportChart: View {
    let series: [ReportSeries]
    @State private var selected = ""

    private var active: ReportSeries? { series.first { $0.id == selected } ?? series.first }

    var body: some View {
        Section("History") {
            if series.count > 1 {
                Picker("Series", selection: $selected) {
                    ForEach(series) { Text($0.label).tag($0.id) }
                }
            }
            if let active, active.samples.contains(where: { $0.value != nil }) {
                Chart {
                    ForEach(Array(active.segments().enumerated()), id: \.offset) { index, segment in
                        ForEach(segment) { sample in
                            if let value = sample.value {
                                if segment.count == 1 {
                                    PointMark(x: .value("Time", sample.date), y: .value(active.unit, value))
                                } else {
                                    LineMark(
                                        x: .value("Time", sample.date), y: .value(active.unit, value),
                                        series: .value("Segment", index))
                                }
                            }
                        }
                    }
                }
                .foregroundStyle(Color.bwPositive)
                .frame(height: 180)
                .accessibilityLabel("\(active.label) over time, \(active.unit)")
                NavigationLink("View Sample Table") {
                    List(active.samples.reversed()) { sample in
                        LabeledContent(
                            sample.date.formatted(date: .abbreviated, time: .shortened),
                            value: sample.value.map { "\($0.formatted()) \(active.unit)" } ?? "No sample"
                        )
                        .monospacedDigit()
                    }
                    .navigationTitle(active.label)
                    .privacySensitive()
                }
            } else {
                Text("No samples for this series").foregroundStyle(.secondary)
            }
        }
        .onChange(of: series, initial: true) { _, new in
            if !new.contains(where: { $0.id == selected }) { selected = new.first?.id ?? "" }
        }
    }
}
