import OpnGateKit
import SwiftUI

struct FirmwareView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var scenePhase
    @State private var model = FirmwareModel.shared
    @State private var page: String
    @State private var review: FirmwareRequest?
    @State private var document: FirmwareDocument?
    @State private var manualReview = false
    @State private var query = ""

    init(initialSection: String = "status") {
        _page = State(
            initialValue: ["status", "updates", "packages", "settings", "changelog"].contains(initialSection)
                ? initialSection : "status")
    }

    var body: some View {
        ConsoleList {
            Section {
                Picker("Firmware section", selection: $page) {
                    Text("Status").tag("status")
                    Text("Updates").tag("updates")
                    Text("Packages").tag("packages")
                    if page == "settings" { Text("Settings").tag("settings") }
                    if page == "changelog" { Text("Notes").tag("changelog") }
                }
                .pickerStyle(.segmented)
            }
            FirmwareActivitySections(model: model, confirmManual: { manualReview = true })
            switch page {
            case "updates": updatesSections
            case "packages": packageSections
            case "settings":
                Section("Repository settings") {
                    NavigationLink("Repository configuration") { FirmwareSettingsView(model: model) }
                }
            case "changelog": changelogSections
            default: statusSections
            }
        }
        .navigationTitle("Firmware")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Button("Firmware settings", systemImage: "gearshape") { page = "settings" }
                    Button("Release notes", systemImage: "doc.text") { page = "changelog" }
                } label: {
                    Label("More", systemImage: "ellipsis.circle")
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button("Refresh", systemImage: "arrow.clockwise") { Task { await model.refresh(workspace) } }
                    .labelStyle(.iconOnly).accessibilityLabel("Refresh cached firmware status")
            }
        }
        .refreshable { await model.refresh(workspace) }
        .task(id: workspace.generation) { await model.activate(workspace) }
        .task(id: followKey) { if scenePhase == .active { await model.follow(workspace) } }
        .sheet(item: $review) { request in
            FirmwareReviewView(model: model, request: request) {
                review = nil
                Task { await model.submit(request, workspace) }
            }
        }
        .sheet(item: $document) { document in FirmwareTextView(document: document) }
        .confirmationDialog(
            "Continue after independent verification?", isPresented: $manualReview, titleVisibility: .visible
        ) {
            Button("Record manual review") { model.recordManualReview(workspace) }
        } message: {
            Text(
                "Use this only after checking the reviewed node at its console and confirming that it is safe to continue."
            )
        }
    }

    private var followKey: String {
        "\(workspace.generation)/\(model.job?.id.uuidString ?? "")/\(model.submitting)/\(model.job?.resolved != false && model.execution == "busy")/\(scenePhase == .active)"
    }

    @ViewBuilder private var statusSections: some View {
        Section("Appliance") {
            let facts = model.facts
            LabeledContent("Installed build", value: fwOrUnavailable(facts.build))
            LabeledContent("Edition", value: fwOrUnavailable(facts.edition))
            LabeledContent("Architecture", value: fwOrUnavailable(facts.architecture))
            LabeledContent("Node", value: fwOrUnavailable(facts.node))
            if !facts.operatingSystem.isEmpty { LabeledContent("Operating system", value: facts.operatingSystem) }
            if !facts.processor.isEmpty { LabeledContent("Processor", value: firmwarePlain(facts.processor)) }
            LabeledContent("Mirror", value: firmwareMirror(facts.mirror))
            if !facts.repositories.isEmpty { LabeledContent("Repositories", value: firmwarePlain(facts.repositories)) }
            if !facts.installedOn.isEmpty { LabeledContent("Updated on", value: facts.installedOn) }
            LabeledContent(
                "Last check", value: facts.reportsNoCachedCheck ? "No cached check" : fwOrUnavailable(facts.lastCheck))
        }
        updatesSections
        if workspace.canWrite {
            Section("Power") {
                action(.reboot, symbol: "restart")
                action(.poweroff, symbol: "power")
            }
        }
    }

    @ViewBuilder private var updatesSections: some View {
        Section("Release offer") {
            if model.facts.reportsNoCachedCheck {
                Text("The appliance has no cached firmware check.").foregroundStyle(.secondary)
            } else if !model.status["status_msg"].text.isEmpty {
                Text(firmwarePlain(model.status["status_msg"].text))
                    .foregroundStyle(model.status["status"].text == "error" ? Color.bwCritical : Color.bwMuted)
            } else if model.loading {
                ProgressView("Reading cached release status…")
            } else if model.offer == nil {
                if model.status["status"].text == "none" {
                    Label("No update in the cached result.", systemImage: "checkmark.circle")
                } else {
                    Text("Cached release status unavailable.").foregroundStyle(Color.bwMuted)
                }
            }
            if let offer = model.offer {
                LabeledContent("Offered target", value: offer.target ?? "Package-only release offer")
                if offer.reboot {
                    Label(
                        offer.kind == .upgrade ? "Offline upgrade with reboots" : "Reboot required",
                        systemImage: "exclamationmark.triangle")
                }
                action(offer.kind, symbol: "arrow.down.circle", offer: offer)
                if let target = offer.target { notesButton(target, title: "Release notes for \(target)") }
            }
            action(.check, symbol: "arrow.clockwise")
        }
        if let offer = model.offer, !offer.changes.isEmpty {
            Section(offer.kind == .upgrade ? "Offered firmware sets" : "Offered package changes") {
                ForEach(offer.changes) { change in
                    FirmwareChangeRow(
                        change: change, locked: model.packages.first { $0.id == change.name }?.locked == true)
                }
            }
        }
        Section(workspace.canWrite ? "Audits" : "Upgrade history") {
            action(.connection, symbol: "network")
            action(.health, symbol: "heart.text.square")
            action(.audit, symbol: "checkmark.shield")
            action(.cleanup, symbol: "trash")
            Button("Prior upgrade log", systemImage: "doc.text.magnifyingglass") {
                document = .init(title: "Prior upgrade log") {
                    await model.loadPrevious(workspace)
                    return model.previousLog
                }
            }
        }
    }

    @ViewBuilder private var packageSections: some View {
        Section("Installed packages") {
            if model.info["package"] != .null {
                LabeledContent("Total installed", value: "\(model.packages.filter(\.installed).count)")
                TextField("Filter packages", text: $query)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
                let matching = model.installedPackages.filter {
                    query.isEmpty
                        || [$0.id, $0.repository, $0.raw["comment"].text].contains {
                            $0.localizedCaseInsensitiveContains(query)
                        }
                }
                ForEach(matching) { package in
                    NavigationLink {
                        FirmwarePackageView(model: model, packageID: package.id, standard: package.id.hasPrefix("os-"))
                    } label: {
                        FirmwarePackageLabel(package: package)
                    }
                }
                if matching.isEmpty {
                    Text(
                        query.isEmpty
                            ? "No supported installed packages were returned." : "No packages match your search."
                    )
                    .foregroundStyle(.secondary)
                }
            } else if !model.loading {
                Text("Package inventory unavailable.").foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private var changelogSections: some View {
        Section("Release notes") {
            ForEach(Array(model.info["changelog"].list.enumerated()), id: \.offset) { _, row in
                let version = row["version"].text
                if firmwareSegment(version) {
                    notesButton(
                        version, title: [version, row["date"].text].filter { !$0.isEmpty }.joined(separator: " · "))
                }
            }
            if model.info["changelog"].list.isEmpty {
                Text("The appliance did not provide a release index.").foregroundStyle(.secondary)
            }
        }
    }

    private func notesButton(_ version: String, title: String) -> some View {
        Button(title, systemImage: "doc.plaintext") {
            document = .init(title: version) { try await model.notes(workspace, version: version) }
        }
    }

    @ViewBuilder private func action(_ operation: FirmwareOperation, symbol: String, offer: FirmwareOffer? = nil)
        -> some View
    {
        if workspace.canWrite {
            Button(role: operation.destructive ? .destructive : nil) {
                review = FirmwareRequest(
                    operation: operation, generation: workspace.generation, offer: offer, safety: model.safety)
            } label: {
                Label(operation.title, systemImage: symbol)
            }
            .disabled(
                !model.idle
                    || (operation.offersFirmware || [.reboot, .poweroff].contains(operation)) && model.safety == nil)
        }
    }
}

struct StandardPluginsView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var phase
    @State private var model = FirmwareModel.shared
    @State private var query = ""
    @State private var installed = false
    @State private var review: FirmwareRequest?
    @State private var manualReview = false

    var body: some View {
        ConsoleList {
            FirmwareActivitySections(model: model, confirmManual: { manualReview = true })
            Section("Standard plugins") {
                Toggle("Installed only", isOn: $installed)
                ForEach(visible) { package in
                    NavigationLink {
                        FirmwarePackageView(model: model, packageID: package.id, standard: true)
                    } label: {
                        FirmwarePackageLabel(package: package)
                    }
                }
                if visible.isEmpty {
                    if !model.loading {
                        Text(
                            model.catalogReported
                                ? "No standard plugins match the current filters."
                                : "The appliance did not supply its plugin catalog."
                        )
                        .foregroundStyle(.secondary)
                    }
                }
            }
            if workspace.canWrite {
                Section("Registration") {
                    ForEach([FirmwareOperation.syncPlugins, .resyncPlugins]) { operation in
                        Button(operation.title) {
                            review = FirmwareRequest(
                                operation: operation, generation: workspace.generation, safety: model.safety)
                        }
                        .disabled(!model.idle || !model.reconcileAllowed(operation))
                    }
                    if model.pluginRows.contains(where: { !$0.standard && ($0.installed || $0.configured) }) {
                        Text(
                            "Some appliance-wide reconciliation actions are unavailable while other installed or configured extensions could be affected."
                        ).font(.footnote).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .navigationTitle("Plugins")
        .searchable(text: $query, prompt: "Find standard plugins")
        .refreshable { await model.refresh(workspace) }
        .task(id: workspace.generation) { await model.activate(workspace) }
        .task(
            id:
                "\(workspace.generation)/\(model.job?.id.uuidString ?? "")/\(model.submitting)/\(model.job?.resolved != false && model.execution == "busy")/\(phase == .active)"
        ) {
            if phase == .active { await model.follow(workspace) }
        }
        .sheet(item: $review) { request in
            FirmwareReviewView(model: model, request: request) {
                review = nil
                Task { await model.submit(request, workspace) }
            }
        }
        .confirmationDialog(
            "Continue after independent verification?", isPresented: $manualReview, titleVisibility: .visible
        ) {
            Button("Record manual review") { model.recordManualReview(workspace) }
        }
    }

    private var visible: [FirmwarePackage] {
        model.plugins.filter {
            (!installed || $0.installed)
                && (query.isEmpty || $0.id.localizedCaseInsensitiveContains(query)
                    || $0.raw["comment"].text.localizedCaseInsensitiveContains(query))
        }
    }
}

private struct FirmwarePackageLabel: View {
    let package: FirmwarePackage
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text(package.id).font(.system(.body, design: .monospaced).weight(.medium))
                Spacer()
                if package.locked { Image(systemName: "lock.fill").accessibilityLabel("Locked") }
                let version = firmwareKnownText(.string(package.version))
                if !version.isEmpty { Text(version).font(.caption.monospacedDigit()).foregroundStyle(.secondary) }
            }
            Text(
                [
                    package.state, package.standard ? "Tier \(package.tier)" : "",
                    firmwareKnownText(.string(package.repository)),
                ].filter { !$0.isEmpty }.joined(separator: " · ")
            )
            .font(.caption).foregroundStyle(.secondary)
            let comment = firmwareKnownText(package.raw["comment"])
            if !comment.isEmpty { Text(firmwarePlain(comment)).font(.footnote).foregroundStyle(.secondary) }
        }.padding(.vertical, 3)
    }
}

private struct FirmwarePackageView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var phase
    var model: FirmwareModel
    let packageID: String
    let standard: Bool
    @State private var review: FirmwareRequest?
    @State private var document: FirmwareDocument?
    @State private var manualReview = false

    private var package: FirmwarePackage? {
        (standard ? model.plugins : model.installedPackages).first { $0.id == packageID }
    }
    var body: some View {
        ConsoleList {
            FirmwareActivitySections(model: model, confirmManual: { manualReview = true })
            if let package {
                Section("Inventory") {
                    FirmwarePackageLabel(package: package)
                    LabeledContent("Repository", value: fwOrUnavailable(firmwareKnownText(.string(package.repository))))
                    LabeledContent("Package size", value: fwOrUnavailable(firmwareKnownText(package.raw["flatsize"])))
                    if !model.facts.architecture.isEmpty {
                        LabeledContent("Appliance architecture", value: model.facts.architecture)
                    }
                    if standard, !package.standard {
                        Text("Known standard package. The appliance catalog does not confirm its current tier.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if package.installed || package.provided {
                        Button("Repository details", systemImage: "info.circle") { showPackageDocument(license: false) }
                    }
                    if package.installed {
                        Button("License", systemImage: "doc.plaintext") { showPackageDocument(license: true) }
                    }
                }
                if standard, package.installed {
                    Section("Extension") {
                        NavigationLink("Configuration and diagnostics") { PluginConfigurationView(package: package.id) }
                    }
                }
                if workspace.canWrite, !standard || package.standard {
                    Section("Lifecycle") {
                        if package.installed {
                            if !package.locked, package.provided, package.trusted { packageAction(.reinstall, package) }
                            packageAction(package.locked ? .unlock : .lock, package)
                            if standard && !package.locked { packageAction(.remove, package) }
                            if let update = model.offer, update.kind == .update,
                                update.changes.contains(where: { $0.name == package.id && $0.action == "Upgrade" })
                            {
                                Button("Review firmware package update") {
                                    review = FirmwareRequest(
                                        operation: .update, generation: workspace.generation, offer: update,
                                        safety: model.safety)
                                }
                                .disabled(!model.idle || model.safety == nil)
                            }
                        } else if package.provided && standard {
                            packageAction(.install, package)
                        }
                    }
                }
            } else {
                Text("Package unavailable in the refreshed catalog.").foregroundStyle(.secondary)
            }
        }
        .navigationTitle(packageID).navigationBarTitleDisplayMode(.inline)
        .task(
            id:
                "\(workspace.generation)/\(model.job?.id.uuidString ?? "")/\(model.submitting)/\(model.job?.resolved != false && model.execution == "busy")/\(phase == .active)"
        ) {
            if phase == .active { await model.follow(workspace) }
        }
        .sheet(item: $review) { request in
            FirmwareReviewView(model: model, request: request) {
                review = nil
                Task { await model.submit(request, workspace) }
            }
        }
        .sheet(item: $document) { document in FirmwareTextView(document: document) }
        .confirmationDialog(
            "Continue after independent verification?", isPresented: $manualReview, titleVisibility: .visible
        ) {
            Button("Record manual review") { model.recordManualReview(workspace) }
        }
    }

    private func packageAction(_ operation: FirmwareOperation, _ package: FirmwarePackage) -> some View {
        Button(operation.title, role: operation.destructive ? .destructive : nil) {
            review = FirmwareRequest(
                operation: operation, generation: workspace.generation, package: package, safety: model.safety)
        }
        .disabled(!workspace.canWrite || !model.idle || !package.trusted)
    }

    private func showPackageDocument(license: Bool) {
        document = .init(title: license ? "Package license" : "Repository details") {
            try await model.details(workspace, package: packageID, license: license)
        }
    }
}

private struct FirmwareActivitySections: View {
    @Environment(Workspace.self) private var workspace
    var model: FirmwareModel
    var confirmManual: () -> Void
    @State private var document: FirmwareDocument?

    var body: some View {
        if model.loading, model.info == .null { Section { ProgressView("Reading cached status") } }
        if !model.issue.isEmpty {
            Section { Label(model.issue, systemImage: "exclamationmark.triangle").foregroundStyle(Color.bwAccent) }
        }
        if model.journalBlocked {
            Section {
                Text(
                    "The protected firmware journal is unavailable. Reopen this profile with the device unlocked to review earlier work."
                )
            }
        }
        if let job = model.job {
            Section("Last operation") {
                LabeledContent(job.title, value: job.phase.rawValue)
                if let contact = job.lastContact {
                    LabeledContent("Last contact", value: contact.formatted(date: .abbreviated, time: .shortened))
                }
                if job.uuid != nil {
                    Label("Server acknowledgment recorded", systemImage: "checkmark.bubble").font(.footnote)
                }
                if job.versionWasVerified == true {
                    Label("Target version verified", systemImage: "checkmark.seal").font(.footnote)
                }
                if job.observedReboot { Label("Server reported a reboot", systemImage: "restart").font(.footnote) }
                if job.sawOutage {
                    Label("Management interruption observed", systemImage: "network.slash").font(.footnote)
                }
                ForEach(Array(job.findings.enumerated()), id: \.offset) { _, finding in Text(finding).font(.footnote) }
                if !model.activity.isEmpty {
                    Button("Operation log", systemImage: "doc.text") {
                        document = .init(title: "Operation log") { model.activity }
                    }
                }
                if job.phase == .manual {
                    Button("Recheck the appliance") { Task { await model.follow(workspace, manual: true) } }.disabled(
                        model.following)
                    if workspace.canWrite {
                        Button("Record independent review", action: confirmManual).disabled(model.execution != "ready")
                    }
                }
                if model.following || model.submitting { ProgressView("Observing appliance state") }
            }
            .sheet(item: $document) { value in FirmwareTextView(document: value) }
        }
        if model.execution == "busy", model.job?.resolved != false {
            Section("Appliance activity") {
                Label("Firmware is busy", systemImage: "clock.badge.exclamationmark")
                Text("You can observe the appliance-wide state and available log while another operation is running.")
                    .font(.footnote).foregroundStyle(.secondary)
                if !model.externalActivity.isEmpty {
                    Text(model.externalActivity).font(.caption.monospaced()).textSelection(.enabled).lineLimit(12)
                }
            }
        }
    }
}

private struct FirmwareDocument: Identifiable {
    let id = UUID()
    let title: String
    let read: @MainActor () async throws -> String
}

private struct FirmwareTextView: View {
    @Environment(\.dismiss) private var dismiss
    let document: FirmwareDocument
    @State private var value = ""
    @State private var loading = true
    var body: some View {
        NavigationStack {
            ScrollView {
                if loading {
                    ProgressView().padding()
                } else {
                    Text(value).font(.system(.footnote, design: .monospaced)).frame(
                        maxWidth: .infinity, alignment: .leading
                    ).padding().textSelection(.enabled)
                }
            }
            .navigationTitle(document.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .task {
                do { value = try await document.read() } catch let error as FirmwareIssue {
                    value = error.message
                } catch { value = "The appliance did not provide this document." }
                loading = false
            }
        }
    }
}

private func fwOrUnavailable(_ value: String) -> String { value.isEmpty ? "Unavailable" : value }

private struct FirmwareReviewView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    var model: FirmwareModel
    let request: FirmwareRequest
    var submit: () -> Void
    @State private var backups = false
    @State private var recovery = false
    @State private var window = false
    @State private var independentConsole = false
    @State private var reviewedAudit = false
    @State private var document: FirmwareDocument?
    @State private var notes = ""
    @State private var packageDetails = ""

    var body: some View {
        NavigationStack {
            Form {
                Section("Appliance") {
                    LabeledContent("Profile", value: workspace.profile.name)
                    LabeledContent("Environment", value: workspace.profile.environment)
                    LabeledContent("Management host", value: workspace.profile.origin.host() ?? "Unavailable")
                    if let safety = request.safety {
                        LabeledContent("Node", value: safety.node)
                        LabeledContent("Installed build", value: safety.build)
                        LabeledContent("Edition", value: safety.edition)
                        LabeledContent(
                            "CARP roles",
                            value: safety.roles.map { values in
                                values.isEmpty
                                    ? "No CARP roles reported" : values.values.sorted().joined(separator: ", ")
                            } ?? "Unavailable")
                        LabeledContent(
                            "Daemon baseline",
                            value: safety.services.map { "\($0.values.filter { $0 == "running" }.count) running" }
                                ?? "Unavailable")
                        LabeledContent(
                            "WAN baseline",
                            value: safety.gateways.map { "\($0.values.filter { $0 != "none" }.count) monitored" }
                                ?? "Unavailable")
                    }
                }
                if let offer = request.offer { offerSections(offer) }
                if let package = request.package {
                    Section("Package impact") {
                        FirmwarePackageLabel(package: package)
                        if !packageDetails.isEmpty {
                            Text(packageDetails).font(.footnote.monospaced()).textSelection(.enabled)
                        }
                        if [.install, .remove, .reinstall].contains(request.operation) {
                            Text(
                                "The package manager may change dependencies or restart affected services. Review repository details and verify those services afterward."
                            ).font(.footnote)
                        }
                    }
                }
                if request.operation == .cleanup {
                    Section("Cleanup impact") {
                        Text(
                            "The appliance removes packages it considers unused, stale update files, and cached package files. Review dependency impact in the health audit before running cleanup."
                        )
                    }
                }
                if request.operation.synchronous {
                    Section("Registration impact") {
                        Text(
                            request.operation == .syncPlugins
                                ? "Install every configured plugin missing from the reviewed standard catalog."
                                : "Rebuild plugin configuration records from the currently installed inventory.")
                        ForEach(model.plugins.filter { $0.configured != $0.installed }) { package in
                            LabeledContent(package.id, value: package.state)
                        }
                    }
                }
                if request.requiresRecovery { recoverySection }
                Section {
                    Button(
                        request.operation.title, role: request.operation.destructive ? .destructive : nil,
                        action: submit
                    ).disabled(!workspace.canWrite || !ready).accessibilityIdentifier("firmware.confirm")
                } footer: {
                    Text(
                        "The app checks the current appliance state again after device authentication and submits once."
                    )
                }
            }
            .navigationTitle(request.operation.title).navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
            .sheet(item: $document) { value in FirmwareTextView(document: value) }
            .task {
                if let target = request.offer?.target {
                    do { notes = try await model.notes(workspace, version: target) } catch {
                        notes = "Release notes are unavailable for the reviewed target."
                    }
                }
                if let package = request.package {
                    do { packageDetails = try await model.details(workspace, package: package.id) } catch {
                        packageDetails = "The repository did not supply dependency details."
                    }
                }
            }
        }
    }

    private var ready: Bool {
        (!request.requiresRecovery || backups && recovery && window)
            && (request.operation != .upgrade || independentConsole) && (request.offer == nil || reviewedAudit)
    }

    @ViewBuilder private func offerSections(_ offer: FirmwareOffer) -> some View {
        Section("Server offer") {
            LabeledContent("Target", value: offer.target ?? "Package-only update")
            LabeledContent("Last check", value: fwOrUnavailable(offer.lastCheck))
            LabeledContent("Repository connectivity", value: fwOrUnavailable(model.status["connection"].text))
            LabeledContent("Repository trust", value: fwOrUnavailable(model.status["repository"].text))
            Text(offer.message)
            if !offer.instructions.isEmpty { Text(offer.instructions) }
            if offer.reboot { Label("Management may be interrupted", systemImage: "exclamationmark.triangle") }
            if !notes.isEmpty {
                Button("Read release notes", systemImage: "doc.text") {
                    document = .init(title: "Release notes") { notes }
                }
            }
        }
        Section(offer.kind == .upgrade ? "Upgrade sets" : "Package changes") {
            ForEach(offer.changes) { change in
                let row = model.packages.first { $0.id == change.name }
                FirmwareChangeRow(change: change, locked: row?.locked == true)
            }
            if offer.kind == .upgrade {
                Text(
                    "The offered sets describe the offline upgrade. The appliance does not publish a complete package transaction in this offer."
                ).font(.footnote).foregroundStyle(.secondary)
            }
            if model.pluginRows.contains(where: { $0.installed && !$0.standard }) {
                Text(
                    "Installed extensions outside the standard catalog may be affected. Verify their compatibility and any removals before continuing."
                ).font(.footnote)
            }
        }
        Section("Audit review") {
            ForEach([FirmwareOperation.connection, .health, .audit]) { audit in
                if let findings = model.audits[audit] {
                    Button(audit.title, systemImage: "doc.text") { document = .init(title: audit.title) { findings } }
                } else {
                    LabeledContent(audit.title, value: "No report reviewed in this session")
                }
            }
            if !model.previousLog.isEmpty {
                Button("Prior upgrade log", systemImage: "doc.text") {
                    document = .init(title: "Prior upgrade log") { model.previousLog }
                }
            } else {
                LabeledContent("Prior upgrade log", value: "Available from firmware audits")
            }
            Toggle("I reviewed the preflight evidence and any missing checks", isOn: $reviewedAudit)
        }
    }

    @ViewBuilder private var recoverySection: some View {
        Section("Recovery") {
            Toggle("A current configuration backup is available", isOn: $backups)
            Toggle("An alternate management path is ready", isOn: $recovery)
            Toggle("The maintenance window and WAN, HA, VPN impact are reviewed", isOn: $window)
            if request.operation == .upgrade {
                Toggle("I have independent console access", isOn: $independentConsole)
                Text(
                    "The upgrade can reboot more than once. Management and progress reporting may be unavailable throughout the offline phase. The app verifies the returning node and installed state when it reconnects."
                ).font(.footnote)
            }
        }
    }

}

private struct FirmwareChangeRow: View {
    let change: FirmwareChange
    let locked: Bool

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(change.name).font(.body.monospaced())
            Text(
                [change.action, change.repository, size, locked ? "Locked" : ""].filter { !$0.isEmpty }.joined(
                    separator: " · ")
            )
            .font(.caption).foregroundStyle(.secondary)
            if !change.old.isEmpty || !change.new.isEmpty {
                Text([change.old, change.new].filter { !$0.isEmpty }.joined(separator: " → "))
                    .font(.caption.monospacedDigit())
            }
        }
    }

    private var size: String {
        guard let bytes = Int64(change.size), bytes > 0 else { return change.size }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .binary)
    }
}

private struct FirmwareSettingsView: View {
    @Environment(Workspace.self) private var workspace
    var model: FirmwareModel
    @State private var options: JSON = .null
    @State private var original: JSON = .null
    @State private var reviewedGeneration: UUID?
    @State private var mirror = ""
    @State private var flavour = ""
    @State private var type = ""
    @State private var reboot = false
    @State private var auxiliary = false
    @State private var subscription = ""
    @State private var loading = true
    @State private var saving = false
    @State private var message = ""
    @State private var confirm = false

    var body: some View {
        Form {
            if loading { ProgressView("Loading settings") }
            if !message.isEmpty { Text(message).font(.footnote) }
            if original != .null {
                Section("Repository") {
                    if workspace.canWrite {
                        choice("Mirror", selection: $mirror, choices: options["mirrors"])
                        choice("Release type", selection: $type, choices: options["families"])
                        choice("Flavour", selection: $flavour, choices: options["flavours"])
                        SecureField("Replace subscription key", text: $subscription)
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                    } else {
                        LabeledContent("Mirror", value: mirror.isEmpty ? "Default" : firmwareMirror(mirror))
                        LabeledContent("Release type", value: type.isEmpty ? "Default" : firmwarePlain(type))
                        LabeledContent("Flavour", value: flavour.isEmpty ? "Default" : firmwarePlain(flavour))
                    }
                }
                Section("Update behavior") {
                    if workspace.canWrite {
                        Toggle("Always reboot after updating", isOn: $reboot)
                        Toggle("Auxiliary repositories", isOn: $auxiliary)
                    } else {
                        LabeledContent("Always reboot after updating", value: reboot ? "Enabled" : "Disabled")
                        LabeledContent("Auxiliary repositories", value: auxiliary ? "Enabled" : "Disabled")
                    }
                }
                if workspace.canWrite {
                    Section {
                        Button("Review save") { confirm = true }.disabled(!model.idle || saving)
                    }
                }
            }
        }
        .navigationTitle("Firmware settings")
        .task(id: workspace.generation) { await load() }
        .confirmationDialog("Save firmware settings?", isPresented: $confirm, titleVisibility: .visible) {
            Button("Save") { Task { await save() } }
        } message: {
            Text("The firewall reloads repository settings and refreshes its firmware offer after the change.")
        }
    }

    private func choice(_ label: String, selection: Binding<String>, choices: JSON) -> some View {
        Picker(label, selection: selection) {
            if choices[selection.wrappedValue] == .null {
                Text(selection.wrappedValue.isEmpty ? "Default" : "Existing custom value").tag(selection.wrappedValue)
            }
            ForEach(choices.fields.keys.sorted(), id: \.self) { key in Text(firmwarePlain(choices[key].text)).tag(key) }
        }
    }

    private func load() async {
        let stamp = workspace.generation
        reviewedGeneration = nil
        original = .null
        message = ""
        subscription = ""
        loading = true
        defer { loading = false }
        do {
            let remote = try await model.read(workspace, "get")["firmware"]
            guard !remote.fields.isEmpty else { throw FirmwareIssue(message: "Firmware settings are unavailable.") }
            if workspace.canWrite { options = try await model.read(workspace, "get_options") }
            guard stamp == workspace.generation, !Task.isCancelled else { return }
            reviewedGeneration = stamp
            original = .object(
                remote.fields.filter { ["mirror", "flavour", "type", "reboot", "aux"].contains($0.key) })
            mirror = original["mirror"].text
            flavour = original["flavour"].text
            type = original["type"].text
            reboot = original["reboot"].flag
            auxiliary = original["aux"].flag
        } catch { message = "Firmware settings could not be loaded. Check firmware permissions." }
    }

    private func save() async {
        guard let reviewedGeneration, reviewedGeneration == workspace.generation else { return }
        saving = true
        defer {
            saving = false
            subscription = ""
        }
        let values: JSON = [
            "mirror": .string(mirror), "flavour": .string(flavour), "type": .string(type), "reboot": reboot ? "1" : "0",
            "aux": auxiliary ? "1" : "0",
        ]
        var submission = values
        if !subscription.isEmpty { submission["subscription"] = .string(subscription) }
        do {
            try await model.saveSettings(
                workspace, reviewedGeneration: reviewedGeneration, original: original, values: submission)
            original = values
            message = "Firmware settings read back from the appliance."
        } catch let error as FirmwareIssue { message = error.message } catch {
            message = "The settings outcome could not be verified. Reload the appliance settings before trying again."
        }
    }
}
