import OpnGateKit
import SwiftUI

struct KeaView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dynamicTypeSize) private var type
    @State private var selection: String
    @State private var status: Bool?
    @State private var settings: JSON = [:]
    @State private var leases: [DeviceObservation]?
    @State private var subnets: [JSON]?
    @State private var reservations: [JSON]?
    @State private var busy = false
    @State private var applyReview = false
    @State private var applying = false
    @State private var message: String?

    init(initialSection: String = "IPv4") {
        _selection = State(initialValue: ["IPv4", "IPv6", "Agents"].contains(initialSection) ? initialSection : "IPv4")
    }

    private var family: DHCPFamily { selection == "IPv6" ? .v6 : .v4 }
    private var agents: Bool { selection == "Agents" }
    private var source: DeviceSource { family == .v4 ? .kea4 : .kea6 }
    private var manual: Bool { settings.dhcpValue("general.manual_config").flag }
    private var runtimeText: String {
        if status == true { return "Running" }
        if settings.dhcpValue("general.enabled").text == "0" { return "Disabled" }
        if status == false { return "Stopped" }
        return "Status unavailable"
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 19) {
                Picker("Kea configuration", selection: $selection) {
                    Text("IPv4").tag("IPv4")
                    Text("IPv6").tag("IPv6")
                    Text("Agents").tag("Agents")
                }.pickerStyle(.segmented)
                if !workspace.isConnected { Label("Firewall disconnected", systemImage: "network.slash") }
                if let message {
                    Label(message, systemImage: "info.circle").font(.subheadline).foregroundStyle(Color.bwMuted)
                }
                if !agents {
                    HStack {
                        Text("\(family.rawValue) service").font(.subheadline.weight(.semibold))
                        Spacer()
                        DeviceBadge(runtimeText, color: status == true ? .bwPositive : .secondary, icon: "circle.fill")
                    }
                    let metrics =
                        type >= .xxLarge ? AnyLayout(VStackLayout(spacing: 8)) : AnyLayout(HStackLayout(spacing: 8))
                    metrics {
                        NavigationLink {
                            KeaLeasesView(source: source)
                        } label: { metric("Leases", leases?.count) }
                        NavigationLink {
                            KeaCollectionView(family: family, collection: .reservation, refreshed: refresh)
                        } label: { metric("Reserved", reservations?.count) }
                        NavigationLink {
                            KeaCollectionView(family: family, collection: .subnet, refreshed: refresh)
                        } label: { metric("Subnets", subnets?.count) }
                    }.buttonStyle(.plain)
                    if busy { ProgressView().accessibilityLabel("Reading Kea") }
                    if manual {
                        Label("Manual configuration governs the running file.", systemImage: "doc.plaintext")
                            .font(.subheadline).foregroundStyle(Color.bwMuted)
                    }
                    if let scopes = subnets, !scopes.isEmpty {
                        HStack {
                            Text("Address pools").font(.subheadline.weight(.semibold))
                            Spacer()
                            Text("Active leases").font(.caption).foregroundStyle(Color.bwMuted)
                        }
                        ForEach(scopes.compactMap(KeaRecord.init)) {
                            KeaPoolCard(scope: $0.values, observations: leases, source: source)
                        }
                    }
                }
                links
                if workspace.canWrite {
                    Button(
                        applying ? "Applying Kea…" : "Review apply",
                        systemImage: "arrow.trianglehead.clockwise"
                    ) { applyReview = true }
                    .buttonStyle(.bordered).disabled(applying || (!agents && manual))
                }
            }
            .padding(.horizontal, 18).padding(.top, 5).padding(.bottom, 32)
            .frame(maxWidth: 840).frame(maxWidth: .infinity)
        }
        .background(ThemeFill.canvas)
        .navigationTitle("Kea DHCP")
        .refreshable { await load() }
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh Kea", systemImage: "arrow.clockwise") { Task { await load() } }.disabled(busy)
            }
        }
        .task(id: workspace.generation.uuidString + selection) {
            leases = nil
            subnets = nil
            reservations = nil
            status = nil
            settings = [:]
            message = nil
            busy = false
            await load()
        }
        .confirmationDialog("Apply shared Kea configuration?", isPresented: $applyReview, titleVisibility: .visible) {
            Button("Apply Kea") { Task { await apply() } }
        } message: {
            Text("The reload can apply changes for IPv4, IPv6, and both agents.")
        }
    }

    private var links: some View {
        VStack(spacing: 0) {
            if agents {
                collection(.agent, icon: "antenna.radiowaves.left.and.right")
                collection(.ddns, icon: "arrow.trianglehead.clockwise")
            } else {
                NavigationLink {
                    KeaLeasesView(source: source)
                } label: {
                    link("Leases", "clock", leases?.count)
                }
                collection(.reservation, icon: "pin", count: reservations?.count)
                collection(.subnet, icon: "point.3.connected.trianglepath.dotted", count: subnets?.count)
                collection(.option, icon: "slider.horizontal.3")
                if family == .v6 { collection(.pdPool, icon: "rectangle.split.3x1") }
                collection(.peer, icon: "server.rack")
                collection(.settings, icon: "gearshape")
            }
            Divider().padding(.leading, 44)
            NavigationLink {
                KeaLogsView()
            } label: {
                link("Kea log", "text.alignleft")
            }
        }
        .background(ThemeFill.surface, in: RoundedRectangle(cornerRadius: 16))
        .buttonStyle(.plain)
    }

    private func metric(_ title: String, _ count: Int?) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(title).font(.caption.weight(.medium)).foregroundStyle(Color.bwMuted)
            Text(count?.formatted() ?? "—").font(.system(.title2, design: .rounded, weight: .semibold))
                .monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(12)
        .background(ThemeFill.surface, in: RoundedRectangle(cornerRadius: 14))
        .accessibilityElement(children: .combine)
    }

    private func collection(_ group: KeaCollection, icon: String, count: Int? = nil) -> some View {
        VStack(spacing: 0) {
            if !agents || group != .agent { Divider().padding(.leading, 44) }
            NavigationLink {
                if group.singleton {
                    KeaEditor(input: .init(family: family, collection: group), refreshed: refresh)
                } else {
                    KeaCollectionView(family: family, collection: group, refreshed: refresh)
                }
            } label: {
                link(group.title, icon, count)
            }
        }
    }

    private func link(_ name: String, _ symbol: String, _ count: Int? = nil) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).foregroundStyle(.tint).frame(width: 22)
            Text(name).font(.subheadline.weight(.medium))
            Spacer()
            if let count { Text(count.formatted()).monospacedDigit().font(.caption).foregroundStyle(Color.bwMuted) }
            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(Color.bwMuted)
        }
        .padding(.horizontal, 14).padding(.vertical, 13).contentShape(Rectangle())
    }

    private func refresh() { Task { await load() } }

    private func load() async {
        guard workspace.isConnected, !agents, !busy else { return }
        let generation = workspace.generation
        let selected = selection
        let family = family
        let source = source
        busy = true
        defer { if generation == workspace.generation && selection == selected { busy = false } }
        let resultSettings = try? await KeaRead.settings(family, workspace: workspace)
        let resultRuntime = try? await KeaRead.runtime(family, workspace: workspace)
        let resultLeases = try? await KeaRead.grid(source.path, workspace: workspace)
        let resultSubnets = try? await KeaRead.grid(
            KeaCollection.subnet.endpoint("search", family), workspace: workspace)
        let resultReservations = try? await KeaRead.grid(
            KeaCollection.reservation.endpoint("search", family), workspace: workspace)
        guard generation == workspace.generation, selection == selected, !Task.isCancelled else { return }
        settings = resultSettings ?? [:]
        status = resultRuntime
        leases = resultLeases?.compactMap { DeviceObservation($0, source: source) }
        subnets = resultSubnets?.map(\.dhcpSanitized)
        reservations = resultReservations?.map(\.dhcpSanitized)
        message =
            [resultLeases, resultSubnets, resultReservations].contains(where: { $0 == nil }) || resultSettings == nil
            ? "Some Kea data is unavailable. Check API permissions and refresh." : nil
    }

    private func apply() async {
        guard workspace.canWrite, !applying else { return }
        applying = true
        defer { applying = false }
        let generation = workspace.generation
        let selected = selection
        do {
            _ = try await KeaRead.apply(workspace: workspace, family: agents ? nil : family)
            guard generation == workspace.generation, selected == selection else { return }
            await load()
            message = "Kea applied and runtime status checked."
        } catch {
            if generation == workspace.generation && selected == selection { message = friendly(error) }
        }
    }
}

private struct KeaPoolCard: View {
    let scope: JSON
    let observations: [DeviceObservation]?
    let source: DeviceSource

    var body: some View {
        let pools = DHCPPool.parse(scope["pools"].text)
        let title = [scope["description"].text, scope["subnet"].text].filter { !$0.isEmpty }.joined(separator: " · ")
        VStack(alignment: .leading, spacing: 8) {
            Text(title.isEmpty ? "Subnet \(scope["subnet_id"].text)" : title)
                .font(.system(.subheadline, design: .monospaced, weight: .semibold))
            if pools.isEmpty {
                Text(scope["pools"].text.isEmpty ? "No dynamic address pools" : "Pool format unavailable").font(
                    .caption
                ).foregroundStyle(Color.bwMuted)
            }
            ForEach(pools) { pool in
                let leases = observations?.filter {
                    $0.status == "Active" && $0.kind != "IA_PD" && pool.contains($0.address)
                        && ($0.subnet.isEmpty || $0.subnet == scope["uuid"].text)
                }
                let active = leases.map { Set($0.map(\.address)).count }
                let reserved = leases.map { Set($0.filter(\.reserved).map(\.address)).count }
                NavigationLink {
                    KeaLeasesView(source: source, pool: pool, subnetID: scope["uuid"].text)
                } label: {
                    HStack(alignment: .firstTextBaseline) {
                        Text(pool.label).font(.system(.caption2, design: .monospaced))
                        Spacer()
                        if let active {
                            Text(
                                pool.capacity.map { "\(active.formatted()) / \($0.formatted())" }
                                    ?? "\(active.formatted()) active"
                            )
                            .font(.caption2.monospacedDigit()).foregroundStyle(Color.bwMuted)
                        }
                        Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.secondary)
                    }.frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain)
                .contextMenu { CopyCommand("pool range", pool.label) }
                if let active, let reserved, let capacity = pool.capacity, capacity > 0 {
                    GeometryReader { proxy in
                        HStack(spacing: 0) {
                            Color.bwPositive.frame(
                                width: proxy.size.width * min(1, Double(active - reserved) / Double(capacity)))
                            Color.bwAccent.frame(width: proxy.size.width * min(1, Double(reserved) / Double(capacity)))
                            Spacer(minLength: 0)
                        }.background(Color.secondary.opacity(0.12)).clipShape(Capsule())
                    }.frame(height: 6)
                        .accessibilityLabel("\(active) active leases, \(reserved) reserved, \(capacity) addresses")
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(13)
        .background(ThemeFill.surface, in: RoundedRectangle(cornerRadius: 14))
    }
}
