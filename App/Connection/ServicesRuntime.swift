import OpnGateKit
import SwiftUI

struct RuntimeService: Identifiable, Equatable {
    let id: String
    let name: String
    let title: String
    let running: Bool?
    let locked: Bool?

    private static let controllable: Set<String> = [
        "kea-dhcp/v4", "kea-dhcp/v6", "unbound", "dnsmasq", "radvd", "ntpd", "hostwatch",
    ]

    init?(json: JSON) {
        guard case .string(let id) = json["id"], !id.isEmpty, id.utf8.count <= 192,
            case .string(let name) = json["name"], !name.isEmpty, name.utf8.count <= 128
        else { return nil }
        self.id = id
        self.name = name
        let description = String(json["description"].text.prefix(200))
        self.title = description.isEmpty ? name : description
        self.running = Self.flag(json["running"])
        self.locked = Self.flag(json["locked"])
    }

    private static func flag(_ json: JSON) -> Bool? {
        if case .bool(let value) = json { return value }
        switch json.text {
        case "1": return true
        case "0": return false
        default: return nil
        }
    }

    var state: String {
        if locked == true { return "Locked" }
        switch running {
        case true?: return "Running"
        case false?: return "Stopped"
        case nil: return "Unknown"
        }
    }

    var allowedActions: [RuntimeAction] {
        guard Self.controllable.contains(id), let reportedName = id.split(separator: "/").first, reportedName == name,
            locked == false, let running
        else { return [] }
        return running ? [.restart, .stop] : [.start]
    }
}

enum RuntimeAction: String, Identifiable {
    case start, stop, restart
    var id: String { rawValue }
    var title: String { rawValue.capitalized }
    var expectedRunning: Bool { self != .stop }
}

struct ServiceStatusView: View {
    @Environment(Workspace.self) private var workspace
    @State private var services: [RuntimeService] = []
    @State private var page = 1
    @State private var total = 0
    @State private var lastChecked: Date?
    @State private var notice: String?
    @State private var loading = false
    @State private var reviewed: Review?
    @State private var task: Task<Void, Never>?
    private static let pageSize = 50

    private struct Review: Identifiable {
        let service: RuntimeService
        let action: RuntimeAction
        let generation: UUID
        var id: String { service.id + "/" + action.id }
    }

    var body: some View {
        ConsoleList {
            Section {
                if workspace.isConnected {
                    LabeledContent("Target", value: workspace.profile.name)
                } else {
                    Label("Connect to a firewall to view service status.", systemImage: "wifi.slash")
                }
                if let lastChecked, workspace.isConnected {
                    LabeledContent("Last checked", value: lastChecked.formatted(date: .omitted, time: .standard))
                }
                if workspace.isConnected, !workspace.canWrite { Label("Read-only", systemImage: "lock") }
                if let notice, workspace.isConnected { Text(notice).foregroundStyle(.secondary) }
            }
            if workspace.isConnected {
                Section("Service Status") {
                    if loading { ProgressView("Reading service status") }
                    if services.isEmpty, !loading, lastChecked != nil {
                        Text("No services reported").foregroundStyle(.secondary)
                    }
                    ForEach(services) { service in serviceRow(service) }
                }
            }
            if workspace.isConnected && total > Self.pageSize {
                Section {
                    Button("Previous Page") { load(page - 1) }.disabled(page <= 1 || loading || task != nil)
                    Button("Next Page") { load(page + 1) }.disabled(
                        page * Self.pageSize >= total || loading || task != nil)
                } footer: {
                    Text("Page \(page) · \(total) services")
                }
            }
        }
        .navigationTitle("Service Status")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                if workspace.isConnected {
                    Button("Refresh", systemImage: "arrow.clockwise") { load(page) }.disabled(loading || task != nil)
                }
            }
        }
        .task(id: workspace.generation) {
            task?.cancel()
            task = nil
            services = []
            lastChecked = nil
            total = 0
            page = 1
            notice = nil
            reviewed = nil
            loading = false
            if workspace.isConnected { await refresh(1) }
        }
        .onDisappear { task?.cancel() }
        .alert(item: $reviewed) { review in
            guard workspace.canWrite else { return Alert(title: Text("Read-only session")) }
            return Alert(
                title: Text("\(review.action.title) \(review.service.title)?"),
                message: Text(
                    "\(workspace.profile.environment) · \(workspace.profile.origin.absoluteString)\n\nThis may interrupt clients. Confirm only if you have an independent way to regain access."
                ),
                primaryButton: .destructive(Text(review.action.title)) { run(review) }, secondaryButton: .cancel())
        }
    }

    private func serviceRow(_ service: RuntimeService) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Text(service.title).font(.headline)
                Spacer()
                Text(service.state).font(.footnote)
                    .foregroundStyle(
                        service.running == true && service.locked == false ? Color.bwPositive : Color.secondary)
            }
            CopyValue("Service ID", value: service.id, showsLabel: false).font(.caption.monospaced()).foregroundStyle(.secondary)
            if workspace.canWrite && !service.allowedActions.isEmpty {
                Menu("Actions", systemImage: "ellipsis.circle") {
                    ForEach(service.allowedActions) { action in
                        Button(action.title, role: action == .stop ? .destructive : nil) {
                            reviewed = Review(service: service, action: action, generation: workspace.generation)
                        }
                    }
                }
                .disabled(loading || workspace.busy || task != nil)
            }
        }.padding(.vertical, 3)
    }

    private func load(_ page: Int) {
        guard workspace.isConnected, !loading, task == nil else { return }
        let generation = workspace.generation
        task = Task {
            await refresh(page)
            if workspace.generation == generation { task = nil }
        }
    }

    private func refresh(_ page: Int) async {
        let generation = workspace.generation
        loading = true
        defer { if workspace.generation == generation { loading = false } }
        do {
            let (rows, total) = try await read(page: page)
            guard workspace.generation == generation, !Task.isCancelled else { return }
            services = rows
            self.page = page
            self.total = total
            lastChecked = Date()
        } catch {
            guard workspace.generation == generation, !Task.isCancelled else { return }
            notice = error.localizedDescription
        }
    }

    private func read(page: Int, search: String = "") async throws -> ([RuntimeService], Int) {
        let response = try await workspace.read(
            "core/service/search",
            body: [
                "current": .number(Double(page)), "rowCount": .number(Double(Self.pageSize)),
                "searchPhrase": .string(search),
            ])
        guard case .array(let raw) = response["rows"], Int(response["current"].text) == page,
            let total = Int(response["total"].text), total >= raw.count, raw.count <= Self.pageSize
        else { throw OperationError.invalid }
        let parsed = raw.compactMap(RuntimeService.init(json:))
        guard Set(parsed.map(\.id)).count == parsed.count, parsed.count == raw.count else {
            throw OperationError.invalid
        }
        return (parsed, total)
    }

    private func freshService(_ id: String) async throws -> RuntimeService? {
        let (rows, total) = try await read(page: 1, search: id)
        guard total == rows.count else { throw OperationError.invalid }
        return rows.first { $0.id == id }
    }

    private func run(_ review: Review) {
        let target = review.service
        let action = review.action
        guard review.generation == workspace.generation, workspace.canWrite, !workspace.busy,
            !loading, task == nil, target.allowedActions.contains(action)
        else { return }
        task = Task {
            defer { if review.generation == workspace.generation { task = nil } }
            var preflightPassed = false
            do {
                let answer = try await workspace.mutate(
                    "core/service/\(action.rawValue)/\(target.id)", title: "\(action.title) service"
                ) {
                    guard let latest = try await freshService(target.id), latest == target,
                        latest.allowedActions.contains(action)
                    else { throw OperationError.changed }
                    preflightPassed = true
                }
                guard case .string("ok") = answer["result"] else { throw OperationError.invalid }
                var observed: RuntimeService?
                for delay in [1, 2, 4] {
                    try await Task.sleep(for: .seconds(delay))
                    observed = try await freshService(target.id)
                    if observed?.running == action.expectedRunning { break }
                }
                guard !Task.isCancelled, review.generation == workspace.generation else { return }
                if let observed, let index = services.firstIndex(where: { $0.id == target.id }) {
                    services[index] = observed
                }
                notice =
                    observed?.running == action.expectedRunning
                    ? "The appliance acknowledged the request. \(target.title) is \(action.expectedRunning ? "running" : "stopped")."
                    : "The appliance acknowledged the request. The expected service state has yet to be observed."
            } catch {
                guard !Task.isCancelled, review.generation == workspace.generation else { return }
                notice =
                    preflightPassed
                    ? "The service change is unconfirmed. Refresh its status before trying again."
                    : error.localizedDescription
            }
        }
    }
}

struct PowerReviewView: View {
    @Environment(Workspace.self) private var workspace
    @State private var recoveryReady = false
    @State private var confirming = false
    @State private var baseline: BootSample?
    @State private var status: String?
    @State private var attempted = false
    @State private var task: Task<Void, Never>?
    let reboot: Bool

    private struct BootSample: Equatable {
        let node: String
        let version: String
        let bootTime: String
        let generation: UUID
    }

    private var title: String { reboot ? "Reboot" : "Shut Down" }

    var body: some View {
        Form {
            if workspace.isConnected {
                Section("Target") {
                    LabeledContent("Profile", value: workspace.profile.name)
                    LabeledContent("Environment", value: workspace.profile.environment)
                    Text(workspace.profile.origin.absoluteString).font(.footnote.monospaced()).textSelection(.enabled)
                    if let baseline {
                        LabeledContent("Reported node", value: baseline.node)
                        LabeledContent("Last boot", value: baseline.bootTime)
                    }
                }
            }
            if workspace.canWrite {
                Section("Review") {
                    Text(
                        reboot
                            ? "Traffic and remote management will be interrupted during the reboot."
                            : "Traffic and remote management will stop. Restart the appliance from its physical or out-of-band console."
                    )
                    if !attempted {
                        Toggle("I have independent recovery access", isOn: $recoveryReady)
                        Button("Review \(title)", role: .destructive) { review() }
                            .disabled(!recoveryReady || workspace.busy || task != nil)
                    } else if reboot {
                        Button("Check Reboot Status") { check() }.disabled(task != nil)
                    }
                    if task != nil { ProgressView() }
                    if let status { Text(status).foregroundStyle(.secondary) }
                }
            } else {
                Label("Power controls are unavailable in a read-only session.", systemImage: "lock")
            }
        }
        .navigationTitle(title)
        .confirmationDialog("\(title) \(workspace.profile.name)?", isPresented: $confirming, titleVisibility: .visible)
        {
            if workspace.canWrite { Button(title, role: .destructive) { send() } }
        } message: {
            Text(
                "\(workspace.profile.environment) · \(workspace.profile.origin.absoluteString)\n\nThe appliance can stop routing traffic as soon as it accepts the request."
            )
        }
        .onChange(of: workspace.generation) { _, _ in
            task?.cancel()
            task = nil
            baseline = nil
            status = nil
            attempted = false
            recoveryReady = false
            confirming = false
        }
        .onDisappear { task?.cancel() }
    }

    private func review() {
        guard recoveryReady, workspace.canWrite, !workspace.busy, task == nil, !attempted else { return }
        run { generation in
            let evidence = try await sample()
            guard generation == workspace.generation, !Task.isCancelled else { return }
            baseline = evidence
            confirming = true
        }
    }

    private func send() {
        guard let baseline, baseline.generation == workspace.generation, recoveryReady,
            workspace.canWrite, !workspace.busy, task == nil, !attempted
        else { return }
        run { generation in
            let response = try await workspace.mutate(reboot ? "core/system/reboot" : "core/system/halt", title: title)
            {
                guard try await sample() == baseline, recoveryReady else { throw OperationError.changed }
                attempted = true
            }
            guard generation == workspace.generation, !Task.isCancelled else { return }
            guard case .string("ok") = response["status"] else { throw OperationError.invalid }
            status =
                reboot
                ? "The appliance acknowledged the reboot. Check its boot time after it reconnects."
                : "The appliance acknowledged the shutdown. Confirm its state from the recovery console."
        }
    }

    private func check() {
        guard let baseline, baseline.generation == workspace.generation, attempted, task == nil else { return }
        run { generation in
            let current = try await sample()
            guard generation == workspace.generation, !Task.isCancelled else { return }
            guard current.node == baseline.node else { throw ConnectionError.identityChanged }
            status =
                current.bootTime == baseline.bootTime
                ? "The appliance is reachable. Its boot time has not changed."
                : "The same reported node is reachable with a new boot time. Verify critical services independently."
        }
    }

    private func run(_ action: @escaping @MainActor (UUID) async throws -> Void) {
        let generation = workspace.generation
        status = nil
        task = Task {
            defer { if generation == workspace.generation { task = nil } }
            do { try await action(generation) } catch {
                guard generation == workspace.generation, !Task.isCancelled else { return }
                status =
                    attempted
                    ? "Power status is unconfirmed. \(error.localizedDescription)" : error.localizedDescription
            }
        }
    }

    private func sample() async throws -> BootSample {
        let generation = workspace.generation
        let identity = try await FirewallIdentity(response: workspace.read(HTTPSClient.identityRoute))
        let time = try await workspace.read("diagnostics/system/system_time")
        guard generation == workspace.generation,
            case .string(let bootTime) = time["boottime"], !bootTime.isEmpty, bootTime.utf8.count <= 128
        else {
            throw OperationError.invalid
        }
        return BootSample(node: identity.name, version: identity.version, bootTime: bootTime, generation: generation)
    }
}
