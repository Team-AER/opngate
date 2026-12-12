import OpnGateKit
import SwiftUI

struct HostwatchSample {
    static let request: JSON = ["current": 1, "rowCount": 250, "sort": ["last_seen": "desc"], "searchPhrase": ""]
    let rows: [JSON]
    let total: Int
    init(_ data: JSON) throws {
        rows = try checkedDHCPRows(data)
        guard rows.count <= 250, let count = Int(data["total"].text), count >= rows.count,
            count == 0 || !rows.isEmpty
        else { throw DHCPFailure.unreadable }
        total = count
    }
}

struct DevicesView: View {
    @State private var sample: HostwatchSample?
    @Environment(Workspace.self) private var workspace
    @State private var observations: [DeviceObservation] = []
    @State private var unavailable: [DeviceSource] = []
    @State private var query: String
    @State private var network: String?
    @State private var source: DeviceSource?
    @State private var busy = false

    init(search: String = "") { _query = State(initialValue: search) }

    private var visible: [DeviceGroup] {
        DeviceGroup.collect(observations).filter { row in
            let records = [row.primary] + row.evidence
            return (network == nil || records.contains { $0.network == network })
                && (source == nil || records.contains { $0.source == source })
                && row.matches(query)
        }
    }

    private var networks: [String] {
        Set(observations.map(\.network).filter { !$0.isEmpty }).sorted()
    }

    var body: some View {
        List {
            if !workspace.isConnected {
                ContentUnavailableView("Firewall disconnected", systemImage: "network.slash")
            }
            if let sample, sample.total > sample.rows.count, source == nil || source == .hostwatch {
                Section {
                    NavigationLink(value: "/ui/hostdiscovery/settings#hosts") {
                        Label("Search all Hostwatch records", systemImage: "clock.arrow.circlepath")
                    }
                } footer: {
                    Text(
                        "Device filters include the latest \(sample.rows.count) of \(sample.total.formatted()) Hostwatch observations."
                    )
                }
            }
            if !unavailable.isEmpty {
                Section {
                    DisclosureGroup("Some sources are unavailable") {
                        ForEach(unavailable) { Text($0.rawValue).foregroundStyle(.secondary) }
                    }
                }
            }
            Section {
                if busy && visible.isEmpty {
                    ProgressView("Reading device sources")
                } else if workspace.isConnected && visible.isEmpty {
                    ContentUnavailableView(
                        "No observations", systemImage: "dot.radiowaves.left.and.right",
                        description: Text("Try another network, source or search term."))
                }
                ForEach(visible) { group in
                    NavigationLink {
                        DeviceDetailView(group: group, changed: { Task { await load() } })
                    } label: {
                        DeviceRow(record: group.primary, corroboration: group.evidence.count)
                    }
                }
            } header: {
                HStack {
                    Text("Hostname / address")
                    Spacer()
                    Text("\(visible.count) results").monospacedDigit()
                }
            } footer: {
                Text(
                    "A lease or discovery entry records an observation at the appliance. Check the individual source for timing."
                )
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeFill.canvas)
        .navigationTitle("Devices")
        .searchable(text: $query, prompt: "Hostname, address, MAC or interface")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Picker("Network", selection: $network) {
                        Text("All networks").tag(String?.none)
                        ForEach(networks, id: \.self) { Text($0).tag(Optional($0)) }
                    }
                    Picker("Source", selection: $source) {
                        Text("All sources").tag(DeviceSource?.none)
                        ForEach(DeviceSource.allCases) { Text($0.rawValue).tag(Optional($0)) }
                    }
                    Button("Refresh", systemImage: "arrow.clockwise") { Task { await load() } }.disabled(busy)
                } label: {
                    Label("Filter devices", systemImage: "line.3.horizontal.decrease")
                }
            }
        }
        .refreshable { await load() }
        .task(id: workspace.generation) {
            observations = []
            sample = nil
            unavailable = []
            source = nil
            network = nil
            busy = false
            await load()
        }
    }

    private func load() async {
        guard workspace.isConnected, !busy else { return }
        let generation = workspace.generation
        busy = true
        defer { if generation == workspace.generation { busy = false } }
        var records: [DeviceObservation] = []
        var recent: HostwatchSample?
        var failures: [DeviceSource] = []
        for source in DeviceSource.allCases {
            guard generation == workspace.generation, !Task.isCancelled else { return }
            do {
                let rows: [JSON]
                if source == .hostwatch {
                    let page = try await HostwatchSample(workspace.read(source.path, body: HostwatchSample.request))
                    recent = page
                    rows = page.rows
                } else {
                    rows = try await KeaRead.grid(source.path, workspace: workspace)
                }
                records.append(contentsOf: DeviceObservation.decode(rows, source: source))
            } catch { failures.append(source) }
        }
        guard generation == workspace.generation, !Task.isCancelled else { return }
        sample = recent
        observations = records
        unavailable = failures
    }
}

struct DeviceBadge: View {
    let title: String
    let color: Color
    let icon: String?

    init(_ title: String, color: Color = .secondary, icon: String? = nil) {
        self.title = title
        self.color = color
        self.icon = icon
    }

    var body: some View {
        HStack(spacing: 4) {
            if let icon { Image(systemName: icon) }
            Text(title)
        }
        .font(.caption2.weight(.semibold))
        .padding(.vertical, 5)
        .padding(.horizontal, 8)
        .foregroundStyle(color)
        .background(color.opacity(0.12), in: Capsule())
    }
}

struct DeviceRow: View {
    let record: DeviceObservation
    var corroboration = 0

    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: deviceIcon)
                .font(.system(size: 16, weight: .medium))
                .frame(width: 36, height: 36)
                .foregroundStyle(Color.bwAccent)
                .background(Color.bwAccent.opacity(0.09), in: RoundedRectangle(cornerRadius: 10))
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 4) {
                Text(record.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text(details).font(.system(.caption, design: .monospaced)).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            if corroboration > 0 {
                Text("+\(corroboration)").monospacedDigit().font(.caption2).foregroundStyle(.secondary)
            }
            if let expiry = record.expiry, expiry > .now, record.status == "Active" {
                Text(expiry, style: .relative).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(
                    1)
            } else {
                Circle().fill(record.positive ? Color.bwPositive : Color.secondary.opacity(0.55)).frame(
                    width: 6, height: 6
                )
                .accessibilityLabel(record.status)
            }
        }
        .padding(.vertical, 4)
    }

    private var details: String {
        let address = record.hostname.isEmpty ? "" : record.displayAddress
        let type =
            record.source.isLease
            ? (record.kind == "IA_PD" ? "Prefix" : record.reserved ? "Reserved" : "Dynamic") : record.source.rawValue
        return [address, record.network, type].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private var deviceIcon: String {
        if record.source == .openVPN || record.source == .wireGuard { return "shield.lefthalf.filled" }
        if record.hostname.contains("nas") { return "externaldrive" }
        if record.hostname.contains("sensor") { return "sensor" }
        if record.hostname.contains("ap") || record.kind == "IA_PD" { return "wifi.router" }
        return "desktopcomputer"
    }
}

struct DeviceDetailView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let group: DeviceGroup
    var changed: () -> Void = {}

    @State private var editor: KeaEditorInput?
    @State private var confirmDelete = false
    @State private var message: String?
    @State private var busy = false
    @State private var removed = false

    private var record: DeviceObservation { group.primary }

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 9) {
                    Text(
                        [
                            record.family.rawValue
                                + (record.kind == "IA_PD"
                                    ? " prefix" : record.source == .wireGuard ? " allowed IP" : " address"),
                            record.network,
                        ]
                        .filter { !$0.isEmpty }.joined(separator: " · ")
                    )
                    .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                    Text(record.displayAddress).font(.system(.title, design: .monospaced, weight: .medium))
                        .textSelection(.enabled)
                    ViewThatFits(in: .horizontal) {
                        HStack { badges }
                        VStack(alignment: .leading) { badges }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
                .listRowBackground(Rectangle().fill(ThemeFill.surface))
            }
            if let message { Section { Label(message, systemImage: "info.circle") } }
            Section("Client") {
                if !record.hostname.isEmpty { LabeledContent("Hostname", value: record.hostname) }
                if !record.mac.isEmpty { LabeledContent("MAC", value: record.mac).font(.subheadline.monospaced()) }
                if !record.vendor.isEmpty { LabeledContent("Vendor", value: record.vendor) }
                if !record.clientID.isEmpty {
                    LabeledContent("Client ID", value: record.clientID).font(.subheadline.monospaced())
                }
                if !record.duid.isEmpty { LabeledContent("DUID", value: record.duid).font(.subheadline.monospaced()) }
                if !record.iaid.isEmpty { LabeledContent("IAID", value: record.iaid).font(.subheadline.monospaced()) }
                if !record.kind.isEmpty {
                    LabeledContent("Lease type", value: record.kind).font(.subheadline.monospaced())
                }
                if let expiry = record.expiry {
                    LabeledContent("Expires") {
                        Text(expiry, format: .dateTime.month().day().hour().minute().second()).monospacedDigit()
                    }
                }
                if let lifetime = record.lifetime {
                    LabeledContent("Valid lifetime", value: "\(lifetime.formatted()) s").monospacedDigit()
                }
                if !record.lastSeen.isEmpty { LabeledContent("Last seen", value: record.lastSeen).monospacedDigit() }
            }
            if !group.evidence.isEmpty || record.source.family != nil {
                Section("Related evidence") {
                    ForEach(group.evidence) { evidence in
                        NavigationLink {
                            DeviceDetailView(group: DeviceGroup(primary: evidence))
                        } label: {
                            Label(evidence.source.rawValue, systemImage: "point.3.connected.trianglepath.dotted")
                        }
                    }
                    if record.source.family != nil {
                        if group.evidence.isEmpty {
                            NavigationLink {
                                DevicesView(search: record.mac.isEmpty ? record.address : record.mac)
                            } label: {
                                Label("Find device observations", systemImage: "dot.radiowaves.left.and.right")
                            }
                        }
                        NavigationLink {
                            KeaLogsView(search: record.address)
                        } label: {
                            Label("Kea log", systemImage: "text.alignleft")
                        }
                        NavigationLink {
                            FirewallEventsView(search: record.address)
                        } label: {
                            Label("Firewall events", systemImage: "shield")
                        }
                        NavigationLink(value: "/ui/unbound/overrides") {
                            Label("Unbound host overrides", systemImage: "globe")
                        }
                        NavigationLink(value: "/ui/firewall/alias") {
                            Label("Firewall aliases", systemImage: "list.bullet.rectangle")
                        }
                    }
                }
            }
            if let family = record.source.family, workspace.canWrite, !removed {
                Section {
                    if !record.reserved && record.status == "Active" {
                        Button {
                            editor = KeaEditorInput(family: family, collection: .reservation, seed: record)
                        } label: {
                            Label("Create reservation", systemImage: "plus.circle")
                        }
                        .fontWeight(.semibold)
                    }
                    Button("Delete lease", role: .destructive) { confirmDelete = true }
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeFill.canvas)
        .navigationTitle(record.hostname.isEmpty ? "Device details" : record.hostname)
        .navigationBarTitleDisplayMode(.inline)
        .disabled(busy)
        .sheet(item: $editor) { input in NavigationStack { KeaEditor(input: input, refreshed: changed) } }
        .confirmationDialog("Delete this lease?", isPresented: $confirmDelete, titleVisibility: .visible) {
            Button("Delete lease", role: .destructive) { Task { await deleteLease() } }
        } message: {
            Text("The client may still be using this address. Kea may make it available to other clients.")
        }
        .onChange(of: workspace.generation) { _, _ in dismiss() }
    }

    @ViewBuilder private var badges: some View {
        DeviceBadge(
            removed ? "Deleted" : record.status, color: record.positive && !removed ? .bwPositive : .secondary,
            icon: "circle.fill")
        DeviceBadge(record.source.rawValue)
        if record.source.isLease {
            DeviceBadge(record.reserved ? "Reserved" : record.kind == "IA_PD" ? "Delegated" : "Dynamic")
        }
    }

    private func deleteLease() async {
        guard workspace.canWrite, !busy, let family = record.source.family, DHCPAddress(record.address) != nil else {
            return
        }
        busy = true
        defer { busy = false }
        let generation = workspace.generation
        do {
            let path = family.leases + "/del_lease/" + record.address
            let response = try await workspace.mutate(path, title: "Delete Kea lease") {
                let leases = try await KeaRead.grid(record.source.path, workspace: workspace)
                let matches = leases.compactMap { DeviceObservation($0, source: record.source) }.filter {
                    $0.address == record.address
                }
                guard matches.count == 1, matches.first?.sameLease(as: record) == true else {
                    throw DHCPFailure.changed
                }
            }
            guard response["status"].text == "ok" else { throw DHCPFailure.rejected }
            removed = true
            let remaining = try await KeaRead.grid(record.source.path, workspace: workspace)
            guard !remaining.contains(where: { $0["address"].text == record.address }) else {
                throw DHCPFailure.verification
            }
            guard generation == workspace.generation else { return }
            removed = true
            message = "The lease table no longer contains this address."
            changed()

        } catch { if generation == workspace.generation { message = friendly(error) } }
    }
}
