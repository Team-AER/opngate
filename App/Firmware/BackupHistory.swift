import OpnGateKit
import SwiftUI

private struct ConfigRevision: Identifiable, Equatable {
    let raw: JSON
    var id: String { raw["id"].text }
    var date: String {
        if let time = Double(raw["time"].text), time.isFinite, time > 0 {
            return Date(timeIntervalSince1970: time).formatted(date: .abbreviated, time: .shortened)
        }
        let timestamp = raw["time_iso"].text
        return ISO8601DateFormatter().date(from: timestamp)?.formatted(date: .abbreviated, time: .shortened)
            ?? "Date unavailable"
    }
    var size: String {
        Int64(raw["filesize"].text).map { ByteCountFormatter.string(fromByteCount: $0, countStyle: .file) }
            ?? "Size unavailable"
    }
    var valid: Bool { firmwareSegment(id) && id.hasPrefix("config-") && id.hasSuffix(".xml") }
}

struct ConfigDiffSummary {
    var added = 0
    var removed = 0
    var sections: Set<String> = []
    var truncated = false

    init(_ rows: [JSON]) {
        // Only publish counts and known schema names. Config values, unknown tags, attributes and context never reach the UI.
        let sections = [
            "aliases": "Aliases", "cert": "Certificates", "ca": "Certificate authorities", "dhcpd": "DHCP",
            "dhcpdv6": "DHCPv6",
            "dnsmasq": "DNS and DHCP", "filter": "Firewall", "gateways": "Gateways", "interfaces": "Interfaces",
            "ipsec": "IPsec", "kea": "Kea DHCP",
            "nat": "NAT", "openvpn": "OpenVPN", "routes": "Routing", "syslog": "Logging", "system": "System",
            "unbound": "Unbound DNS", "virtualip": "Virtual IPs", "wireguard": "WireGuard",
        ]
        truncated = rows.count > 20_000
        for element in rows.prefix(20_000) {
            let line = element.text
            guard !line.hasPrefix("+++ "), !line.hasPrefix("--- "), let prefix = line.first,
                prefix == "+" || prefix == "-"
            else { continue }
            if prefix == "+" { added += 1 } else { removed += 1 }
            let tags = String(line.dropFirst().prefix(12_000)).lowercased()
            for (key, value) in sections
            where tags.range(of: "&lt;/?\(key)(?:&gt;|[ /])", options: .regularExpression) != nil {
                self.sections.insert(value)
            }
        }
    }
}

private struct BackupChange: Identifiable {
    enum Kind { case restore, delete }
    let id = UUID()
    let kind: Kind
    let revision: ConfigRevision
    let latest: ConfigRevision
    let generation: UUID
    var title: String { kind == .restore ? "Restore revision" : "Delete revision" }
    var endpoint: String { kind == .restore ? "revert_backup" : "delete_backup" }
}

struct ConfigurationHistoryView: View {
    @Environment(Workspace.self) private var workspace
    @State private var providers: [String: String] = [:]
    @State private var provider = ""
    @State private var revisions: [ConfigRevision] = []
    @State private var newID = ""
    @State private var oldID = ""
    @State private var summary: ConfigDiffSummary?
    @State private var busy = true
    @State private var issue = ""
    @State private var loadedGeneration: UUID?
    @State private var requestID = UUID()
    @State private var backupChange: BackupChange?
    @State private var backupConfirmed = false
    @State private var backupSubmitting = false
    @State private var backupResult = ""
    @State private var restoreFingerprint: String?
    @State private var restoreSummary: ConfigDiffSummary?
    @State private var restoreIssue = ""

    var body: some View {
        ConsoleList {
            if busy { Section { ProgressView("Reading configuration history") } }
            if !issue.isEmpty {
                Section { Label(issue, systemImage: "exclamationmark.triangle").foregroundStyle(Color.bwAccent) }
            }
            if !providers.isEmpty {
                Section("Provider") {
                    Picker(
                        "Firewall",
                        selection: Binding(
                            get: { provider },
                            set: { selected in
                                provider = selected
                                Task { await records(selected) }
                            })
                    ) {
                        ForEach(providers.keys.sorted(), id: \.self) { key in
                            Text(providers[key] ?? "Firewall").tag(key)
                        }
                    }
                }
            }
            if revisions.count == 1, !busy {
                Section("Compare revisions") {
                    Text("A second revision is needed to compare changes.").foregroundStyle(.secondary)
                }
            }
            if revisions.count >= 2 {
                Section {
                    revisionPicker("New revision", selection: $newID)
                    revisionPicker("Old revision", selection: $oldID)
                    Button("Compare", systemImage: "arrow.left.arrow.right") { Task { await compare() } }.disabled(
                        busy || newID == oldID)
                    if let summary {
                        LabeledContent("Added lines", value: "\(summary.added)")
                        LabeledContent("Removed lines", value: "\(summary.removed)")
                        if !summary.sections.isEmpty {
                            LabeledContent(
                                "Recognized sections", value: summary.sections.sorted().joined(separator: ", "))
                        }
                        if summary.added == 0 && summary.removed == 0 {
                            Text("The appliance supplied no differing lines.").font(.footnote)
                        }
                        if summary.truncated { Text("Counts cover the first 20,000 returned lines.").font(.footnote) }
                    }
                } header: {
                    Text("Compare revisions")
                } footer: {
                    Text(
                        "The comparison shows change counts and recognized section names. Configuration values are kept private."
                    )
                }
            }
            if !backupResult.isEmpty { Section { Text(backupResult).font(.footnote) } }
            if workspace.canWrite, provider == "this", let latest = revisions.first,
                let selected = revisions.first(where: { $0.id == newID }), selected != latest
            {
                Section("Selected revision") {
                    LabeledContent("Revision", value: selected.date)
                    Button("Review restore", systemImage: "clock.arrow.circlepath") {
                        beginBackupChange(.restore, revision: selected, latest: latest)
                    }
                    Button("Review deletion", systemImage: "trash", role: .destructive) {
                        beginBackupChange(.delete, revision: selected, latest: latest)
                    }
                }.disabled(busy || backupSubmitting)
            }
            Section("Available revisions") {
                ForEach(revisions) { revision in
                    LabeledContent(revision.date, value: revision.size)
                }
                if revisions.isEmpty && !busy && issue.isEmpty {
                    Text(
                        providers.isEmpty
                            ? "The appliance returned no history providers." : "This provider has no revisions."
                    )
                    .foregroundStyle(.secondary)
                }
            }
        }
        .navigationTitle("Configuration history")
        .refreshable { await load() }
        .task(id: workspace.generation) { await load() }
        .onChange(of: newID) { _, _ in summary = nil }
        .onChange(of: oldID) { _, _ in summary = nil }
        .sheet(item: $backupChange) { request in backupReview(request) }
    }

    private func beginBackupChange(_ kind: BackupChange.Kind, revision: ConfigRevision, latest: ConfigRevision) {
        guard workspace.canWrite, loadedGeneration == workspace.generation, provider == "this", revision.valid,
            revision != latest, !backupSubmitting
        else { return }
        backupConfirmed = false
        backupResult = ""
        restoreFingerprint = nil
        restoreSummary = nil
        restoreIssue = ""
        backupChange = .init(kind: kind, revision: revision, latest: latest, generation: workspace.generation)
    }

    private func backupReview(_ request: BackupChange) -> some View {
        NavigationStack {
            Form {
                LabeledContent("Firewall", value: workspace.profile.name)
                LabeledContent("Selected revision", value: request.revision.date)
                LabeledContent("Current revision", value: request.latest.date)
                if request.kind == .restore {
                    Text(
                        "Restoring replaces the firewall’s active configuration file and can interrupt management access. Verify the restored settings and services from the recovery console."
                    )
                    if let restoreSummary {
                        LabeledContent("Lines added", value: "\(restoreSummary.added)")
                        LabeledContent("Lines removed", value: "\(restoreSummary.removed)")
                        Toggle("I reviewed this comparison and have independent console access", isOn: $backupConfirmed)
                    } else if !restoreIssue.isEmpty {
                        Text(restoreIssue).foregroundStyle(.secondary)
                    } else {
                        ProgressView("Comparing with the current revision")
                    }
                } else {
                    Text("This removes the selected configuration revision from the appliance’s history.")
                    Toggle("I no longer need this recovery point", isOn: $backupConfirmed)
                }
                Button(request.title, role: .destructive) { Task { await applyBackupChange(request) } }
                    .disabled(
                        !workspace.canWrite || request.generation != workspace.generation || !backupConfirmed
                            || backupSubmitting
                            || request.kind == .restore && restoreFingerprint == nil)
            }
            .navigationTitle(request.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { backupChange = nil }.disabled(backupSubmitting)
                }
            }
            .interactiveDismissDisabled(backupSubmitting)
            .task(id: request.id) {
                guard request.kind == .restore, request.generation == workspace.generation else { return }
                do {
                    let comparison = try await fetchBackupDiff(from: request.latest.id, to: request.revision.id)
                    guard backupChange?.id == request.id, !Task.isCancelled else { return }
                    restoreFingerprint = firmwareDigest(comparison)
                    restoreSummary = ConfigDiffSummary(comparison)
                } catch {
                    if !Task.isCancelled { restoreIssue = "The revision comparison could not be verified." }
                }
            }
        }
    }

    private func fetchBackupDiff(from older: String, to newer: String) async throws -> [JSON] {
        let reply = try await workspace.read("core/backup/diff/this/\(newer)/\(older)")
        guard case .array(let lines) = reply["items"], !lines.isEmpty else { throw OperationError.changed }
        return lines
    }

    private func applyBackupChange(_ request: BackupChange) async {
        guard workspace.canWrite, request.generation == workspace.generation, backupConfirmed, !backupSubmitting else {
            return
        }
        let reviewedDiff = restoreFingerprint
        guard request.kind != .restore || reviewedDiff != nil else { return }
        backupSubmitting = true
        defer {
            backupSubmitting = false
            backupChange = nil
        }
        do {
            let result = try await workspace.mutate(
                "core/backup/\(request.endpoint)/\(request.revision.id)", title: request.title
            ) {
                let current = try await fetchRevisions("this")
                guard current.first == request.latest, current.contains(request.revision), request.revision.valid else {
                    throw OperationError.changed
                }
                if request.kind == .restore {
                    let comparison = try await fetchBackupDiff(from: request.latest.id, to: request.revision.id)
                    guard firmwareDigest(comparison) == reviewedDiff else { throw OperationError.changed }
                }
            }
            let expected = request.kind == .restore ? "reverted" : "deleted"
            guard result["status"].text == expected else {
                throw FirmwareIssue(
                    message: "The firewall rejected the request or did not acknowledge it. Refresh before trying again."
                )
            }
            let current = try await fetchRevisions("this")
            if request.kind == .delete {
                backupResult =
                    current.contains(where: { $0.id == request.revision.id })
                    ? "The revision remains in history after the delete response."
                    : "Deletion verified in configuration history."
            } else if let head = current.first, head.id != request.latest.id {
                backupResult =
                    "The firewall acknowledged the restore and recorded a new revision. Verify the restored settings and services from the console."
            } else {
                backupResult =
                    "The firewall acknowledged the restore. History did not show a new revision. Verify the outcome from the console."
            }
        } catch OperationError.changed {
            backupResult =
                "The revision history changed during review. Review the refreshed history before trying again."
        } catch let error as FirmwareIssue {
            backupResult = error.message
        } catch {
            backupResult =
                "The outcome could not be verified. Check history and the recovery console before making another request."
        }
        if request.generation == workspace.generation { await load() }
    }

    private func revisionPicker(_ label: String, selection: Binding<String>) -> some View {
        Picker(label, selection: selection) {
            ForEach(revisions) { revision in Text(revision.date).tag(revision.id) }
        }
    }

    private func load() async {
        let stamp = workspace.generation
        if loadedGeneration != stamp {
            loadedGeneration = stamp
            providers = [:]
            provider = ""
            revisions = []
            newID = ""
            oldID = ""
            summary = nil
            backupChange = nil
            backupConfirmed = false
            backupResult = ""
        }
        let token = UUID()
        requestID = token
        busy = true
        defer { if requestID == token { busy = false } }
        issue = ""
        do {
            let response = try await workspace.read("core/backup/providers")
            guard requestID == token, !Task.isCancelled else { return }
            let records = response["items"]
            guard records != .null else { throw FirmwareIssue(message: "Configuration history is unavailable.") }
            providers = records.fields.filter { firmwareSegment($0.key) }.mapValues {
                let label = firmwarePlain($0["description"].text)
                return label.isEmpty ? "Firewall" : label
            }
            if providers[provider] == nil {
                provider = providers["this"] != nil ? "this" : providers.keys.sorted().first ?? ""
            }
            guard !provider.isEmpty else {
                revisions = []
                summary = nil
                return
            }
            try await readRevisions(provider, token: token)
        } catch {
            if requestID == token, !Task.isCancelled {
                issue = "Configuration history could not be read. Check the profile and history permissions."
            }
        }
    }

    private func records(_ selected: String) async {
        guard selected == provider else { return }
        let token = UUID()
        requestID = token
        busy = true
        defer { if requestID == token { busy = false } }
        issue = ""
        revisions = []
        summary = nil
        do {
            try await readRevisions(selected, token: token)
        } catch {
            if requestID == token, !Task.isCancelled { issue = "The provider did not return a revision list." }
        }
    }

    private func readRevisions(_ selected: String, token: UUID) async throws {
        guard firmwareSegment(selected) else { return }
        let items = try await fetchRevisions(selected)
        guard provider == selected, requestID == token, !Task.isCancelled else { return }
        revisions = items
        newID = revisions.first?.id ?? ""
        oldID = revisions.dropFirst().first?.id ?? newID
        summary = nil
    }

    private func fetchRevisions(_ selected: String) async throws -> [ConfigRevision] {
        let response = try await workspace.read("core/backup/backups/\(selected)")
        guard case .array(let items) = response["items"] else {
            throw FirmwareIssue(message: "The provider did not return a revision list.")
        }
        return items.map(ConfigRevision.init).filter(\.valid)
    }

    private func compare() async {
        let selection = (provider, newID, oldID)
        guard firmwareSegment(selection.0), newID != oldID, revisions.contains(where: { $0.id == newID && $0.valid }),
            revisions.contains(where: { $0.id == oldID && $0.valid })
        else { return }
        let token = UUID()
        requestID = token
        busy = true
        issue = ""
        summary = nil
        defer { if requestID == token { busy = false } }
        do {
            let reply = try await workspace.read("core/backup/diff/\(selection.0)/\(selection.1)/\(selection.2)")
            guard case .array(let lines) = reply["items"] else {
                throw FirmwareIssue(message: "The appliance did not return a comparison.")
            }
            guard (provider, newID, oldID) == selection, requestID == token, !Task.isCancelled else { return }
            summary = ConfigDiffSummary(lines)
        } catch {
            if requestID == token, !Task.isCancelled { issue = "The selected revisions could not be compared." }
        }
    }
}

private struct BootEnvironment: Identifiable, Equatable {
    let raw: JSON
    var id: String { raw["uuid"].text }
    var name: String { raw["name"].text }
    var active: String { raw["active"].text }
    var state: String {
        switch active {
        case "N": "Running now"
        case "R": "Selected for next boot"
        case "NR": "Running and selected"
        case "-": "Inactive"
        default: "State unavailable"
        }
    }
    var created: String { raw["created_str"].text }
    var valid: Bool {
        UUID(uuidString: id) != nil && ![".", ".."].contains(name) && name.utf8.count <= 120
            && name.range(of: #"^[A-Za-z0-9_.-]+$"#, options: .regularExpression) != nil
    }
}

private struct SnapshotChange: Identifiable {
    enum Mode { case create, clone, rename, activate, delete }
    let mode: Mode
    let generation: UUID
    let bootSelection: Set<String>
    var snapshot: BootEnvironment?
    let id = UUID()
    var title: String {
        switch mode {
        case .create: "Create snapshot"
        case .clone: "Clone snapshot"
        case .rename: "Edit snapshot"
        case .activate: "Select snapshot for next boot"
        case .delete: "Delete snapshot"
        }
    }
}

struct SnapshotsView: View {
    @Environment(Workspace.self) private var workspace
    @State private var supported: Bool?
    @State private var rows: [BootEnvironment] = []
    @State private var change: SnapshotChange?
    @State private var loading = true
    @State private var message = ""
    var body: some View {
        ConsoleList {
            if loading { Section { ProgressView("Reading snapshot state") } }
            if !message.isEmpty { Section { Text(message).font(.footnote) } }
            if supported == false {
                ContentUnavailableView(
                    "Snapshots unavailable", systemImage: "externaldrive.badge.xmark",
                    description: Text(
                        "The appliance reports that its root filesystem does not support ZFS boot environments."))
            }
            if supported == true {
                Section {
                    ForEach(rows) { row in
                        HStack {
                            NavigationLink {
                                SnapshotDetailsView(snapshot: row)
                            } label: {
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(row.name).font(.body.monospaced())
                                    Text(
                                        [row.state, row.created, row.raw["size"].text].filter { !$0.isEmpty }.joined(
                                            separator: " · ")
                                    )
                                    .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            if workspace.canWrite { actions(row) }
                        }
                    }
                    if rows.isEmpty && !loading && message.isEmpty {
                        Text("No boot environments were returned.").foregroundStyle(.secondary)
                    }
                } header: {
                    Text("Boot environments")
                } footer: {
                    if workspace.canWrite {
                        Text("Selecting a boot environment applies on the next reboot.")
                    }
                }
            }
        }
        .navigationTitle("Snapshots")
        .toolbar {
            if supported == true && workspace.canWrite {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Create snapshot", systemImage: "plus") { reviewSnapshot(.create) }
                        .labelStyle(.iconOnly)
                }
            }
        }
        .task(id: workspace.generation) { await load() }
        .refreshable { await load() }
        .sheet(item: $change) { request in
            SnapshotReview(
                request: request,
                save: { name, note in
                    try await mutate(request, name: name, note: note)
                    change = nil
                })
        }
    }

    private func reviewSnapshot(_ mode: SnapshotChange.Mode, _ row: BootEnvironment? = nil) {
        guard workspace.canWrite, !loading else { return }
        change = SnapshotChange(
            mode: mode, generation: workspace.generation,
            bootSelection: Set(rows.filter { $0.active.contains("R") }.map(\.id)), snapshot: row)
    }

    private func actions(_ row: BootEnvironment) -> some View {
        Menu {
            Button("Clone", systemImage: "plus.square.on.square") {
                reviewSnapshot(.clone, row)
            }
            Button("Edit", systemImage: "pencil") { reviewSnapshot(.rename, row) }
            if !row.active.contains("R") {
                Button("Select for next boot", systemImage: "restart") {
                    reviewSnapshot(.activate, row)
                }
            }
            if row.active == "-" {
                Button("Delete", systemImage: "trash", role: .destructive) {
                    reviewSnapshot(.delete, row)
                }
            }
        } label: {
            Label("Snapshot actions", systemImage: "ellipsis.circle").labelStyle(.iconOnly)
        }
        .disabled(loading)
    }

    private func load() async {
        loading = true
        message = ""
        supported = nil
        rows = []
        defer { loading = false }
        do {
            let state = try await workspace.read("core/snapshots/is_supported")
            guard ["0", "1"].contains(state["supported"].text) else {
                throw FirmwareIssue(message: "Snapshot support is unknown.")
            }
            supported = state["supported"].flag
            if supported == true { rows = try await readRows() }
        } catch {
            if !Task.isCancelled {
                message = "Snapshot state could not be verified. Check the connection and snapshot permissions."
            }
        }
    }

    private func readRows() async throws -> [BootEnvironment] {
        let response = try await workspace.read(
            "core/snapshots/search", body: ["current": 1, "rowCount": -1, "searchPhrase": ""])
        guard case .array(let items) = response["rows"] else {
            throw FirmwareIssue(message: "The snapshot list could not be read.")
        }
        return items.map(BootEnvironment.init).filter(\.valid)
    }

    private func note(_ request: SnapshotChange) async throws -> String {
        guard request.mode == .rename, let row = request.snapshot else { return "" }
        let record = try await workspace.read("core/snapshots/get/\(row.id)")
        guard record["uuid"].text == row.id, record["name"].text == row.name else {
            throw FirmwareIssue(message: "The snapshot changed. Refresh the list and review it again.")
        }
        return record["note"].text
    }

    private func mutate(_ request: SnapshotChange, name: String, note: String) async throws {
        guard request.generation == workspace.generation else { throw OperationError.changed }
        guard workspace.canWrite, supported == true else {
            throw FirmwareIssue(message: "Snapshot writes are unavailable on this profile.")
        }
        let renamesOrCreates = [.create, .clone, .rename].contains(request.mode)
        guard
            !renamesOrCreates
                || firmwareSegment(name) && name.utf8.count <= 80 && !name.contains("+") && note.utf8.count <= 8_192
        else {
            throw FirmwareIssue(
                message:
                    "Use letters, numbers, dots, underscores or hyphens for the snapshot name. Keep the note under 8 KB."
            )
        }
        let source = request.snapshot?.id ?? ""
        let existingNote = try await self.note(request)
        let path: String
        let body: JSON
        switch request.mode {
        case .create, .clone:
            path = "add"
            body = ["name": .string(name), "uuid": .string(source), "note": .string(note)]
        case .rename:
            path = "set/\(source)"
            body = ["name": .string(name), "note": .string(note.isEmpty ? existingNote : note)]
        case .activate:
            path = "activate/\(source)"
            body = [:]
        case .delete:
            path = "del/\(source)"
            body = [:]
        }
        let result = try await workspace.mutate("core/snapshots/\(path)", body: body, title: request.title) {
            let current = try await readRows()
            if request.mode == .rename, try await self.note(request) != existingNote { throw OperationError.changed }
            if let reviewed = request.snapshot, !current.contains(reviewed) { throw OperationError.changed }
            if request.mode == .activate,
                Set(current.filter { $0.active.contains("R") }.map(\.id)) != request.bootSelection
            {
                throw OperationError.changed
            }
            if renamesOrCreates,
                current.contains(where: { $0.name == name && (request.mode != .rename || $0.id != source) })
            {
                throw FirmwareIssue(message: "A snapshot already has that name.")
            }
        }
        let decoded =
            result.fields.isEmpty
            ? (try? JSONDecoder().decode(JSON.self, from: Data(result.text.utf8))) ?? result : result
        guard decoded["status"].text == "ok" else {
            throw FirmwareIssue(
                message:
                    "The snapshot request was rejected or its response was unrecognized. Refresh before trying again.")
        }
        rows = try await readRows()
        let verified: Bool
        switch request.mode {
        case .create, .clone: verified = rows.contains { $0.name == name }
        case .rename: verified = rows.contains { $0.id == source && $0.name == name }
        case .activate: verified = rows.contains { $0.id == source && $0.active.contains("R") }
        case .delete: verified = !rows.contains { $0.id == source }
        }
        guard verified else {
            throw FirmwareIssue(
                message: "The appliance acknowledged the request, but its updated snapshot state could not be verified."
            )
        }
        message =
            request.mode == .activate ? "Selection verified for the next boot." : "Updated snapshot inventory verified."
    }

}

private struct SnapshotDetailsView: View {
    @Environment(Workspace.self) private var workspace
    let snapshot: BootEnvironment
    @State private var hasNote: Bool?
    @State private var issue = ""

    var body: some View {
        ConsoleList {
            Section("Boot environment") {
                LabeledContent("Status", value: snapshot.state)
                if !snapshot.created.isEmpty { LabeledContent("Created", value: snapshot.created) }
                let size = snapshot.raw["size"].text
                if !size.isEmpty { LabeledContent("Size", value: size) }
                let mount = snapshot.raw["mountpoint"].text
                if !mount.isEmpty { LabeledContent("Mounted", value: mount == "-" ? "No" : "Yes") }
                if let hasNote { LabeledContent("Notes", value: hasNote ? "Present" : "None") }
                if !issue.isEmpty { Text(issue).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle(snapshot.name)
        .task(id: workspace.generation) {
            do {
                let detail = try await workspace.read("core/snapshots/get/\(snapshot.id)")
                guard detail["uuid"].text == snapshot.id, detail["name"].text == snapshot.name else {
                    throw FirmwareIssue(message: "Snapshot details unavailable.")
                }
                hasNote = !detail["note"].text.isEmpty
            } catch {
                if !Task.isCancelled { issue = "Additional snapshot metadata could not be read." }
            }
        }
    }
}

private struct SnapshotReview: View {
    @Environment(\.dismiss) private var dismiss
    let request: SnapshotChange
    let save: (String, String) async throws -> Void
    @State private var name = ""
    @State private var note = ""
    @State private var message = ""
    @State private var ready = false
    @State private var recovery = false
    @State private var submitting = false

    var body: some View {
        NavigationStack {
            Form {
                if let source = request.snapshot { LabeledContent("Reviewed environment", value: source.name) }
                if [.create, .clone, .rename].contains(request.mode) {
                    TextField("Snapshot name", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
                    TextField(
                        request.mode == .rename ? "Replace note (optional)" : "Non-sensitive note", text: $note,
                        axis: .vertical
                    ).privacySensitive()
                }
                if request.mode == .activate {
                    Text("This environment will be used the next time the appliance boots.")
                    Toggle("I reviewed the target environment and console recovery", isOn: $recovery)
                }
                if request.mode == .delete {
                    Text("Deleting this inactive environment removes its boot recovery point.")
                    Toggle("I verified that this recovery point is no longer needed", isOn: $recovery)
                }
                if !message.isEmpty { Text(message).foregroundStyle(Color.bwAccent) }
                Button(request.title, role: request.mode == .delete || request.mode == .activate ? .destructive : nil) {
                    Task { await submit() }
                }
                .disabled(
                    submitting || !ready || name.isEmpty || [.activate, .delete].contains(request.mode) && !recovery)
            }
            .navigationTitle(request.title).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() }.disabled(submitting) }
            }
            .interactiveDismissDisabled(submitting)
            .task {
                name =
                    request.mode == .clone
                    ? "\(request.snapshot?.name ?? "snapshot")-copy" : request.snapshot?.name ?? "pre-update"
                ready = true
            }
        }
    }

    private func submit() async {
        submitting = true
        defer { submitting = false }
        do {
            try await save(name, note)
        } catch {
            message =
                (error as? FirmwareIssue)?.message
                ?? "The snapshot outcome could not be verified. Close this review and refresh before trying again."
            ready = false
        }
    }
}
