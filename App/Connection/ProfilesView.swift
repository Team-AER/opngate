import LocalAuthentication
import OpnGateKit
import SwiftUI
import UniformTypeIdentifiers

struct ProfilesView: View {
    @Environment(\.colorTheme) private var theme
    @AppStorage("appearance") private var appearance: Appearance = .system
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var records: [SavedConnection] = []
    @State private var storageError: String?
    private let store = ProfileStore()

    var body: some View {
        NavigationStack {
            ConsoleList {
                if workspace.isConnected {
                    Section("Current session") {
                        LabeledContent("Connected to", value: workspace.profile.name)
                        Button("Sign Out", systemImage: "rectangle.portrait.and.arrow.right") {
                            if workspace.isReview { workspace.disconnect() } else { workspace.signOut() }
                            dismiss()
                        }
                    }
                }
                SavedWebProfiles()
                Section("API profiles") {
                    if records.isEmpty, storageError == nil {
                        Text("No saved profiles").foregroundStyle(.secondary)
                    }
                    if let storageError {
                        Text(storageError).foregroundStyle(.secondary)
                        Button("Retry", action: reload)
                    }
                    ForEach(records) { record in
                        NavigationLink {
                            SavedProfileView(record: record, store: store, onUpdate: reload, onUse: { dismiss() })
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(record.profile.name).font(.headline)
                                    Text(record.profile.origin.absoluteString)
                                        .font(.footnote.monospaced()).foregroundStyle(.secondary)
                                    Text(record.profile.environment).font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if workspace.isConnected, workspace.profile.id == record.id {
                                    Image(systemName: "checkmark.circle.fill").foregroundStyle(Color.bwPositive)
                                        .accessibilityLabel("Active profile")
                                }
                            }
                        }
                    }
                    NavigationLink {
                        ProfileSetupView(store: store, onSave: reload)
                    } label: {
                        Label("Add Firewall", systemImage: "plus.circle")
                    }
                }
                Section("Display") { AppearancePicker() }
                ColorThemePicker()
                SupporterSection()
            }
            .navigationTitle("Profiles")
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } } }
            .onAppear(perform: reload)
        }
        .preferredColorScheme(theme.scheme(for: appearance))
        .privacySensitive()
        .overlay {
            if scenePhase != .active {
                Color(uiColor: .systemBackground).ignoresSafeArea()
                    .overlay { Label("OPNGate", systemImage: "lock.fill").font(.headline) }
                    .accessibilityHidden(true)
            }
        }
    }

    private func reload() {
        do {
            records = try store.list()
            storageError = nil
        } catch {
            records = []
            storageError = error.localizedDescription
        }
    }
}

@MainActor @Observable
private final class ConnectionOperation {
    private(set) var running = false
    var notice: String?
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var id = UUID()

    func perform(_ action: @escaping @MainActor () async throws -> Void) {
        guard !running else { return }
        id = UUID()
        let stamp = id
        notice = nil
        running = true
        task = Task { [weak self] in
            do {
                try await action()
            } catch is CancellationError {
                // Leaving the connection screen cancels its pending action.
            } catch {
                if !Task.isCancelled { self?.notice = error.localizedDescription }
            }
            if self?.id == stamp {
                self?.running = false
                self?.task = nil
            }
        }
    }

    func cancel() {
        id = UUID()
        task?.cancel()
        task = nil
        running = false
    }
}

private struct ProfileSetupView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @State private var name = ""
    @State private var environment = "Lab"
    @State private var address = ""
    @State private var trustedOrigin: HTTPSOrigin?
    @State private var verifiedKey: VerifiedKey?
    @State private var credentials = KeyEntry()
    @State private var operation = ConnectionOperation()
    @State private var discovery = LocalDiscovery()
    let store: ProfileStore
    let onSave: () -> Void

    var body: some View {
        Form {
            Section {
                TextField("Profile name", text: $name).textContentType(.nickname)
                Picker("Environment", selection: $environment) {
                    ForEach(["Lab", "Home", "Staging", "Production"], id: \.self) { Text($0) }
                }
                TextField("firewall.example:8443", text: $address)
                    .accessibilityLabel("HTTPS host or address")
                    .textContentType(.URL).keyboardType(.URL).textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                Button("Verify HTTPS") { verifyHTTPS() }.disabled(address.isEmpty || operation.running)
                if let trustedOrigin {
                    Label(trustedOrigin.url.absoluteString, systemImage: "lock.shield")
                        .font(.footnote.monospaced()).foregroundStyle(Color.bwPositive)
                        .accessibilityLabel("Verified HTTPS address \(trustedOrigin.url.absoluteString)")
                }
            } header: {
                Text("Firewall")
            } footer: {
                Text(
                    "Enter the firewall’s HTTPS host and custom port if it uses one. iOS must trust the certificate for that host."
                )
            }
            discoverySection
            if let trustedOrigin {
                CredentialSection(entry: $credentials, title: "OPNsense API Key")
                    .disabled(operation.running)
                Section {
                    Button("Test API Key") { test(on: trustedOrigin) }
                        .disabled(!credentials.isComplete || operation.running)
                    if let verifiedKey, verifiedKey.input == credentials {
                        IdentitySummary(identity: verifiedKey.identity)
                        Button("Save Profile") { save(origin: trustedOrigin, key: verifiedKey) }
                            .disabled(cleanName.isEmpty || operation.running)
                    }
                } footer: {
                    Text(
                        "The key needs access to Diagnostics system information. Its firewall privileges determine which changes are allowed."
                    )
                }
            }
            ConnectionNotice(operation: operation)
        }
        .navigationTitle("Add Firewall")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: address) { _, _ in
            operation.cancel()
            trustedOrigin = nil
            credentials.clear()
            verifiedKey = nil
            operation.notice = nil
        }
        .onChange(of: credentials) { _, _ in verifiedKey = nil }
        .onChange(of: discovery.selection) { _, discovered in
            if let discovered { address = discovered.url.absoluteString }
        }
        .onChange(of: scenePhase) { _, phase in if phase == .background { clearSession() } }
        .onDisappear(perform: clearSession)
    }

    private var cleanName: String { name.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var discoverySection: some View {
        Section {
            Button {
                if discovery.browsing { discovery.stop() } else { discovery.start() }
            } label: {
                Label(discovery.browsing ? "Stop Discovery" : "Find on Local Network", systemImage: "bonjour")
            }
            .disabled(operation.running || discovery.resolving)
            if discovery.browsing || discovery.resolving {
                ProgressView(discovery.resolving ? "Resolving address" : "Looking for HTTPS services")
            }
            ForEach(discovery.services) { service in
                Button {
                    discovery.resolve(service)
                } label: {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(service.name)
                        if let interfaceName = service.interfaceName {
                            Text(interfaceName).font(.caption.monospaced()).foregroundStyle(.secondary)
                        }
                    }
                }
                .disabled(discovery.resolving || operation.running)
            }
            if let message = discovery.message { Text(message).foregroundStyle(.secondary) }
            if discovery.permissionDenied, let settings = URL(string: UIApplication.openSettingsURLString) {
                Button("Open Settings") { openURL(settings) }
            }
        } header: {
            Text("Discovery")
        } footer: {
            Text("Bonjour advertisements can come from any device. Check the resolved address before verifying HTTPS.")
        }
    }

    private func verifyHTTPS() {
        let input = address
        operation.perform {
            let origin = try HTTPSOrigin(input)
            let client = HTTPSClient(origin: origin)
            try await client.verifyTrust()
            try Task.checkCancellation()
            trustedOrigin = origin
        }
    }

    private func test(on origin: HTTPSOrigin) {
        let input = credentials
        verifiedKey = nil
        operation.perform {
            let client = HTTPSClient(origin: origin, credentials: try input.validated())
            let result = try await client.readIdentity()
            try Task.checkCancellation()
            verifiedKey = VerifiedKey(input: input, identity: result)
        }
    }

    private func save(origin: HTTPSOrigin, key: VerifiedKey) {
        operation.perform {
            guard cleanName.utf8.count <= 96,
                !cleanName.unicodeScalars.contains(where: CharacterSet.controlCharacters.contains)
            else {
                throw ProfileInputError.invalidName
            }
            guard credentials == key.input, trustedOrigin == origin else { throw CancellationError() }
            let profile = Profile(name: cleanName, origin: origin.url, environment: environment)
            try store.add(
                SavedConnection(profile: profile, verifiedName: key.identity.name), credentials: key.input.validated())
            credentials.clear()
            onSave()
            dismiss()
        }
    }

    private func clearSession() {
        operation.cancel()
        discovery.stop()
        trustedOrigin = nil
        verifiedKey = nil
        credentials.clear()
    }
}

private struct SavedProfileView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    let record: SavedConnection
    @State private var operation = ConnectionOperation()
    @State private var identity: FirewallIdentity?
    @State private var confirmRemoval = false
    let store: ProfileStore
    let onUpdate: () -> Void
    let onUse: () -> Void

    var body: some View {
        Form {
            Section("Firewall") {
                LabeledContent("Environment", value: record.profile.environment)
                VStack(alignment: .leading, spacing: 6) {
                    Text("HTTPS address").font(.subheadline)
                    CopyValue("Server URL", value: record.profile.origin.absoluteString, showsLabel: false).font(.footnote.monospaced())
                }
                if let identity { IdentitySummary(identity: identity) }
                Button("Test Connection") { connect(select: false) }
                    .disabled(operation.running)
                Button(workspace.isConnected && workspace.profile.id == record.id ? "Reconnect" : "Use Profile") {
                    connect(select: true)
                }.disabled(operation.running || workspace.busy)
            }
            Section {
                NavigationLink("Replace API Key") {
                    RotateKeyView(record: record, store: store, onUpdate: onUpdate)
                }.disabled(operation.running || workspace.busy)
            } header: {
                Text("Access")
            } footer: {
                Text(
                    "Testing reads system information. Changes require device authentication and the corresponding firewall privileges."
                )
            }
            ConnectionNotice(operation: operation)
            Section {
                Button("Remove Profile", role: .destructive) { confirmRemoval = true }
                    .disabled(operation.running || workspace.busy)
            }
        }
        .navigationTitle(record.profile.name)
        .navigationBarTitleDisplayMode(.inline)
        .confirmationDialog("Remove \(record.profile.name)?", isPresented: $confirmRemoval, titleVisibility: .visible) {
            Button("Remove Profile and Key", role: .destructive, action: remove)
        } message: {
            Text(
                "This removes the saved key and local history for this profile from OPNGate. The key remains active on the firewall."
            )
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background {
                operation.cancel()
                identity = nil
            }
        }
        .onDisappear { operation.cancel() }
    }

    private func connect(select: Bool) {
        let workspaceGeneration = workspace.generation
        operation.perform {
            try await authenticate("Unlock the saved API profile")
            let client = try makeClient()
            let evidence = try await client.readIdentity()
            try Task.checkCancellation()
            try record.verify(evidence)
            identity = evidence
            if select {
                guard workspace.generation == workspaceGeneration, !workspace.busy else { throw CancellationError() }
                workspace.connect(record.profile, transport: client)
                onUse()
            }
        }
    }

    private func remove() {
        operation.perform {
            guard !workspace.busy else { throw OperationError.busy }
            try store.remove(record.id)
            workspace.forget(record.id)
            onUpdate()
            dismiss()
        }
    }

    private func makeClient() throws -> HTTPSClient {
        HTTPSClient(origin: try HTTPSOrigin(record.profile.origin), credentials: try store.credentials(for: record.id))
    }
}

private struct RotateKeyView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var credentials = KeyEntry()
    @State private var verifiedKey: VerifiedKey?
    @State private var operation = ConnectionOperation()
    let record: SavedConnection
    let store: ProfileStore
    let onUpdate: () -> Void

    var body: some View {
        Form {
            Section("Firewall") {
                Text(record.profile.name)
                Text(record.profile.origin.absoluteString).font(.footnote.monospaced()).foregroundStyle(.secondary)
            }
            CredentialSection(entry: $credentials, title: "New OPNsense API Key").disabled(operation.running)
            Section {
                Button("Test New Key", action: test).disabled(!credentials.isComplete || operation.running)
                if let verifiedKey, verifiedKey.input == credentials {
                    IdentitySummary(identity: verifiedKey.identity)
                    Button("Replace Saved Key") { replace(verifiedKey) }.disabled(operation.running || workspace.busy)
                }
            } footer: {
                Text("After replacement, revoke the previous key on the firewall if it is no longer needed.")
            }
            ConnectionNotice(operation: operation)
        }
        .navigationTitle("Replace API Key")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: credentials) { _, _ in verifiedKey = nil }
        .onChange(of: scenePhase) { _, phase in if phase == .background { clearSession() } }
        .onDisappear(perform: clearSession)
    }

    private func test() {
        let input = credentials
        verifiedKey = nil
        operation.perform {
            let client = HTTPSClient(origin: try HTTPSOrigin(record.profile.origin), credentials: try input.validated())
            let evidence = try await client.readIdentity()
            try record.verify(evidence)
            try Task.checkCancellation()
            verifiedKey = VerifiedKey(input: input, identity: evidence)
        }
    }

    private func replace(_ key: VerifiedKey) {
        operation.perform {
            try await authenticate("Replace the saved key on \(record.profile.name)")
            try Task.checkCancellation()
            guard !workspace.busy else { throw OperationError.busy }
            guard credentials == key.input else { throw CancellationError() }
            let validated = try key.input.validated()
            let origin = try HTTPSOrigin(record.profile.origin)
            try store.rotate(record.id, credentials: validated)
            if workspace.isConnected, workspace.profile.id == record.id {
                workspace.connect(record.profile, transport: HTTPSClient(origin: origin, credentials: validated))
            }
            credentials.clear()
            onUpdate()
            dismiss()
        }
    }

    private func clearSession() {
        operation.cancel()
        verifiedKey = nil
        credentials.clear()
    }
}

private enum ProfileInputError: Error, LocalizedError {
    case invalidName
    var errorDescription: String? { "Enter a profile name of at most 96 bytes without control characters." }
}

private struct KeyEntry: Equatable, Sendable {
    var key = ""
    var secret = ""
    var isComplete: Bool { !key.isEmpty && !secret.isEmpty }
    func validated() throws -> APICredentials { try APICredentials(key: key, secret: secret) }

    mutating func clear() { self = KeyEntry() }
}

private struct VerifiedKey {
    let input: KeyEntry
    let identity: FirewallIdentity
}

private struct CredentialSection: View {
    @Binding var entry: KeyEntry
    @State private var importer = false
    @State private var importError: String?
    let title: String

    var body: some View {
        Section {
            SecureField("API key", text: $entry.key)
                .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
            SecureField("API secret", text: $entry.secret)
                .textInputAutocapitalization(.never).autocorrectionDisabled().privacySensitive()
            Button("Import Key File", systemImage: "square.and.arrow.down") { importer = true }
            if let importError { Label(importError, systemImage: "exclamationmark.circle").foregroundStyle(.secondary) }
        } header: {
            Text(title)
        } footer: {
            Text(
                "The original file remains sensitive after import. OPNGate stores a saved key in this device’s Keychain."
            )
        }
        .fileImporter(isPresented: $importer, allowedContentTypes: [.plainText, .data]) { result in
            do {
                let url = try result.get()
                let access = url.startAccessingSecurityScopedResource()
                defer { if access { url.stopAccessingSecurityScopedResource() } }
                let file = try FileHandle(forReadingFrom: url)
                defer { try? file.close() }
                let parsed = try APICredentials(contents: file.read(upToCount: 8_193) ?? Data())
                entry = KeyEntry(key: parsed.key, secret: parsed.secret)
                importError = nil
            } catch {
                importError = ConnectionError.invalidKeyFile.errorDescription
            }
        }
    }
}

private struct ConnectionNotice: View {
    let operation: ConnectionOperation

    var body: some View {
        if operation.running {
            Section { ProgressView("Working") }
        } else if let notice = operation.notice {
            Section { Label(notice, systemImage: "exclamationmark.circle").foregroundStyle(.secondary) }
        }
    }
}

private struct IdentitySummary: View {
    let identity: FirewallIdentity

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Label("System information verified", systemImage: "checkmark.circle").foregroundStyle(Color.bwPositive)
            Text(identity.name).font(.subheadline.monospaced())
            Text(identity.version).font(.footnote).foregroundStyle(.secondary)
        }
    }
}

extension HTTPSClient {
    fileprivate func readIdentity() async throws -> FirewallIdentity {
        try await FirewallIdentity(response: request(Self.identityRoute, body: nil))
    }
}

@MainActor
private func authenticate(_ reason: String) async throws {
    let context = LAContext()
    defer { context.invalidate() }
    let authorized = try? await context.evaluatePolicy(.deviceOwnerAuthentication, localizedReason: reason)
    try Task.checkCancellation()
    guard authorized == true else { throw ConnectionError.authenticationRequired }
}
