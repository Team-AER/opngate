import OpnGateKit
import SwiftUI

struct FirewallLogEvent: Identifiable, Equatable {
    let id: String
    let date: String
    let interface: String
    let direction: String
    let action: String
    let proto: String
    let source: String
    let destination: String
    let sourcePort: String
    let destinationPort: String
    let label: String
    let ruleID: String
    let reason: String
    let ipVersion: String

    init?(_ row: JSON) {
        let id = row["__digest__"].text
        guard !id.isEmpty, !row["action"].text.isEmpty else { return nil }
        self.id = id
        date = row["__timestamp__"].text
        interface = row["interface"].text
        direction = row["dir"].text
        action = row["action"].text
        proto = row["protoname"].text.uppercased()
        source = row["src"].text
        destination = row["dst"].text
        sourcePort = row["srcport"].text
        destinationPort = row["dstport"].text
        label = row["label"].text
        let rid = row["rid"].text
        ruleID = rid == "0" ? "" : rid
        reason = row["reason"].text
        ipVersion = row["ipversion"].text
    }

    private func endpoint(_ address: String, _ port: String) -> String {
        guard !address.isEmpty else { return "Unavailable" }
        guard !port.isEmpty else { return address }
        return address.contains(":") ? "[\(address)]:\(port)" : "\(address):\(port)"
    }

    var from: String { endpoint(source, sourcePort) }
    var to: String { endpoint(destination, destinationPort) }
    var color: Color { action == "block" ? .bwAccent : action == "pass" ? .bwPositive : .secondary }
    var candidate: Bool { !ruleID.isEmpty || !label.isEmpty }

    func matches(_ query: String) -> Bool {
        let combined = [date, interface, direction, action, proto, from, to, label, ruleID].joined(separator: " ")
        return query.split(whereSeparator: \.isWhitespace).allSatisfy { term in
            if let address = DHCPAddress(String(term)) {
                return address == DHCPAddress(source) || address == DHCPAddress(destination)
            }
            return combined.localizedCaseInsensitiveContains(term)
        }
    }

    static func parse(_ response: JSON) throws -> [Self] {
        guard case .array(let records) = response else { throw DHCPFailure.unreadable }
        var seen: Set<String> = []
        return records.compactMap(Self.init).filter { seen.insert($0.id).inserted }
    }

}

struct FirewallEventsView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    @State private var query: String
    @State private var action: String?
    @State private var interface: String?
    @State private var events: [FirewallLogEvent] = []
    @State private var paused = false
    @State private var pending: UUID?
    @State private var waitingForConfirmation = false
    @State private var fetchID = UUID()
    @State private var message: String?
    @State private var lastRead: Date?
    @State private var busy = false

    init(search: String = "") { _query = State(initialValue: search) }

    private var filtered: [FirewallLogEvent] {
        events.filter {
            (action == nil || action == $0.action) && (interface == nil || interface == $0.interface)
                && $0.matches(query)
        }
    }
    private var streaming: Bool { scenePhase == .active && !paused && workspace.isConnected }

    var body: some View {
        List {
            Section {
                HStack {
                    if !workspace.isConnected {
                        DeviceBadge("Firewall disconnected", icon: "network.slash")
                    } else if message != nil {
                        DeviceBadge("Refresh required", color: .bwAccent, icon: "exclamationmark.circle")
                    } else if busy && lastRead == nil {
                        ProgressView().accessibilityLabel("Reading firewall events")
                    } else {
                        DeviceBadge(
                            paused ? "Paused" : "Refreshing", color: paused ? .secondary : .bwPositive,
                            icon: paused ? "pause.fill" : "circle.fill")
                    }
                    Spacer()
                    if let lastRead {
                        Text(lastRead.formatted(.dateTime.hour().minute().second()))
                            .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
            }
            if let message { Section { Label(message, systemImage: "info.circle").font(.subheadline) } }
            Section {
                if events.isEmpty && message == nil && workspace.isConnected {
                    if !paused && (waitingForConfirmation || lastRead == nil) {
                        ProgressView(waitingForConfirmation ? "Checking for recent events…" : "Loading events…")
                    } else if lastRead != nil {
                        Text("The last response contained no events.").foregroundStyle(Color.bwMuted)
                    }
                } else if !events.isEmpty && filtered.isEmpty {
                    ContentUnavailableView("No matching events", systemImage: "shield")
                }
                ForEach(filtered) { event in
                    NavigationLink {
                        FirewallEventInspector(event: event)
                    } label: {
                        eventRow(event)
                    }
                    .contextMenu {
                        CopyCommand("source IP", event.source)
                        CopyCommand("destination IP", event.destination)
                        CopyCommand("rule ID", event.ruleID)
                    }
                }
            } header: {
                HStack {
                    Text("Recent traffic")
                    Spacer()
                    Text("\(filtered.count) shown").monospacedDigit()
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeFill.canvas)
        .navigationTitle("Firewall events")
        .searchable(text: $query, prompt: "Address, rule, interface or protocol")
        .onChange(of: workspace.generation) { _, _ in
            events = []
            message = nil
            lastRead = nil
            pending = nil
            waitingForConfirmation = false
            busy = false
            interface = nil
            action = nil
        }
        .task(id: "\(workspace.generation)|\(streaming)|\(fetchID)") {
            guard streaming else { return }
            var first = true
            while !Task.isCancelled && streaming {
                guard await fetch(confirmEmpty: first) else { return }
                first = false
                do { try await Task.sleep(for: .seconds(waitingForConfirmation ? 3 : 8)) } catch { return }
            }
        }
        .refreshable {
            if workspace.isConnected && scenePhase == .active {
                if paused { _ = await fetch() } else { fetchID = UUID() }
            }
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if workspace.isConnected {
                    Button(paused ? "Resume refreshing" : "Pause refreshing", systemImage: paused ? "play" : "pause") {
                        paused.toggle()
                    }
                }
                Menu {
                    Picker("Action", selection: $action) {
                        Text("All actions").tag(String?.none)
                        ForEach(Set(events.map(\.action)).sorted(), id: \.self) {
                            Text($0.capitalized).tag(Optional($0))
                        }
                    }
                    Picker("Interface", selection: $interface) {
                        Text("All interfaces").tag(String?.none)
                        ForEach(Set(events.map(\.interface).filter { !$0.isEmpty }).sorted(), id: \.self) {
                            Text($0).tag(Optional($0))
                        }
                    }
                    if workspace.isConnected {
                        Button("Refresh", systemImage: "arrow.clockwise") {
                            if paused { Task { _ = await fetch() } } else { fetchID = UUID() }
                        }
                    }
                } label: {
                    Label("Filter events", systemImage: "line.3.horizontal.decrease")
                }
            }
        }
    }

    private func eventRow(_ event: FirewallLogEvent) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                DeviceBadge(event.action.capitalized, color: event.color)
                Text(event.proto).font(.caption.monospaced()).foregroundStyle(.secondary)
                Spacer()
                Text(event.date).font(.caption2.monospacedDigit()).foregroundStyle(.secondary).lineLimit(1)
            }
            Text(event.from + " → " + event.to).font(.system(.caption, design: .monospaced)).lineLimit(2)
            if !event.label.isEmpty { Text(event.label).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
        }
        .padding(.vertical, 5)
    }

    private func fetch(confirmEmpty: Bool = false) async -> Bool {
        guard scenePhase == .active, workspace.isConnected else { return false }
        let token = UUID()
        pending = token
        let generation = workspace.generation
        busy = true
        defer {
            if generation == workspace.generation && token == pending {
                busy = false
                pending = nil
            }
        }
        do {
            let data = try await workspace.read("diagnostics/firewall/log")
            let current = try FirewallLogEvent.parse(data)
            guard generation == workspace.generation, pending == token, !Task.isCancelled else { return false }
            waitingForConfirmation = confirmEmpty && current.isEmpty && events.isEmpty
            events = current
            message = nil
            lastRead = .now
            return true
        } catch {
            if generation == workspace.generation && pending == token && !Task.isCancelled {
                message = friendly(error)
                waitingForConfirmation = false
            }
            return false
        }
    }
}

private struct FirewallEventInspector: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    let event: FirewallLogEvent

    var body: some View {
        List {
            Section {
                VStack(alignment: .leading, spacing: 9) {
                    DeviceBadge(
                        event.action.capitalized, color: event.color,
                        icon: event.action == "block" ? "xmark.shield" : "checkmark.shield")
                    Text(event.label.isEmpty ? "Logged traffic" : event.label).font(.title3.weight(.semibold))
                    if !event.date.isEmpty {
                        Text(event.date).font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading).padding(6)
                .listRowBackground(Rectangle().fill(ThemeFill.surface))
            }
            Section("Packet") {
                property("Source IP", event.source)
                if !event.sourcePort.isEmpty { property("Source endpoint", event.from) }
                property("Destination IP", event.destination)
                if !event.destinationPort.isEmpty { property("Destination endpoint", event.to) }
                property("Interface", event.interface)
                property("Direction", event.direction)
                property("Protocol", event.proto)
                property("IP version", event.ipVersion)
                property("Reason", event.reason)
            }
            Section("Investigate") {
                if DHCPAddress(event.source) != nil {
                    NavigationLink {
                        DevicesView(search: event.source)
                    } label: {
                        Label("Find source in Devices", systemImage: "desktopcomputer")
                    }
                }
                if DHCPAddress(event.destination) != nil {
                    NavigationLink {
                        DevicesView(search: event.destination)
                    } label: {
                        Label("Find destination in Devices", systemImage: "desktopcomputer")
                    }
                }
            }
            if event.candidate {
                Section {
                    property("Rule ID", event.ruleID)
                    property("Log label", event.label)
                    NavigationLink(value: "/ui/firewall/filter") {
                        Label("Find candidate rule", systemImage: "list.bullet.rectangle")
                    }
                } header: {
                    Text("Rule evidence")
                } footer: {
                    Text("Compare the current rule with the interface, protocol and endpoints from this event.")
                }
            }
        }
        .scrollContentBackground(.hidden)
        .background(ThemeFill.canvas)
        .navigationTitle("Event details")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: workspace.generation) { _, _ in dismiss() }
    }

    @ViewBuilder private func property(_ key: String, _ value: String) -> some View {
        if !value.isEmpty {
            CopyValue(key, value: value).font(.subheadline.monospacedDigit())
        }
    }
}
