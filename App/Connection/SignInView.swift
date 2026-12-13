import OpnGateKit
import SwiftUI

/// A developer may preconfigure a single endpoint on a development device. Only the
/// public certificate hash and address are read. Never load login credentials.
struct LocalRouter: Decodable, Sendable {
    let address: String
    let fingerprint: String
    let expiry: String
    var pin: Data? {
        let hex = fingerprint.replacingOccurrences(of: ":", with: "")
        guard hex.utf8.count == 64, hex.allSatisfy({ $0.isASCII && $0.isHexDigit }) else { return nil }
        return Data(stride(from: 0, to: 64, by: 2).compactMap { UInt8(hex.dropFirst($0).prefix(2), radix: 16) })
    }
    static var configured: Self? {
        guard !AppRuntime.isAutomation,
            !ProcessInfo.processInfo.environment.keys.contains("XCTestConfigurationFilePath"),
            NSClassFromString("XCTestCase") == nil,
            let data = try? Data(contentsOf: URL.applicationSupportDirectory.appending(path: "LocalRouter.json")),
            let value = try? JSONDecoder().decode(Self.self, from: data)
        else { return nil }
        return value
    }
}

struct SignInView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var phase
    @State private var address = LocalRouter.configured?.address ?? ""
    @State private var username = ""
    @State private var password = ""
    @State private var saved: [Profile] = []
    @State private var remember = true
    @State private var attemptedRestore = false
    @State private var restoring = false
    @State private var customPin = ""
    @State private var useCustomPin = false
    @State private var lookup: FingerprintRequest?
    private let vault = WebVault()
    @State private var approved = false
    @State private var busy = false
    @State private var problem: String?
    @State private var profiles = false
    @State private var demo = false
    @State private var client: RouterSession?
    @State private var work: Task<Void, Never>?
    @FocusState private var focus: Field?
    enum Field { case address, username, password }
    private let target = LocalRouter.configured
    private var pinned: LocalRouter? {
        if let target, (try? HTTPSOrigin(target.address).url) == (try? HTTPSOrigin(address).url) { return target }
        return useCustomPin
            ? LocalRouter(
                address: address, fingerprint: customPin.trimmingCharacters(in: .whitespacesAndNewlines), expiry: "")
            : nil
    }
    private var valid: Bool {
        !busy && !username.isEmpty && !password.isEmpty && client != nil && (pinned == nil || approved)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    HStack(spacing: 16) {
                        Image("BrandMark").resizable().frame(width: 64, height: 64)
                            .clipShape(.rect(cornerRadius: 15)).accessibilityHidden(true)
                        VStack(alignment: .leading, spacing: 2) {
                            Text("OPNGate").font(.largeTitle.bold())
                            Text("Firewall administration").font(.subheadline.weight(.medium))
                                .foregroundStyle(Color.bwMuted)
                        }
                    }.padding(.bottom, 6)
                    if !saved.isEmpty && client == nil {
                        VStack(alignment: .leading, spacing: 12) {
                            Text("Saved web logins").font(.headline)
                            ForEach(saved) { item in
                                Button {
                                    restore(item)
                                } label: {
                                    Label(item.origin.absoluteString, systemImage: "lock.open").frame(
                                        maxWidth: .infinity, alignment: .leading
                                    ).padding(.vertical, 6)
                                }.disabled(busy)
                            }
                        }.surface()
                    }
                    VStack(alignment: .leading, spacing: 12) {
                        Text("OPNsense firewall").font(.headline)
                        Group {
                            TextField(
                                "HTTPS host or IP address", text: $address,
                                prompt: Text("Host or IP address").foregroundStyle(Color.bwMuted)
                            ).keyboardType(.URL)
                                .textInputAutocapitalization(.never).autocorrectionDisabled().focused(
                                    $focus, equals: .address
                                )
                                .submitLabel(.go).onSubmit { prepare() }.disabled(busy)
                                .onChange(of: address) {
                                    clear()
                                    customPin = ""
                                    useCustomPin = false
                                }
                                .font(.body.monospaced()).padding(12).background(
                                    ThemeFill.canvas, in: .rect(cornerRadius: 12)
                                )
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12).stroke(
                                        focus == .address ? Color.bwAccent : Color.bwMuted.opacity(0.5),
                                        lineWidth: focus == .address ? 2 : 1)
                                }
                            Text("For a custom HTTPS port, enter host:port.").font(.footnote).foregroundStyle(
                                Color.bwMuted)
                        }
                        if client == nil && !busy && (target == nil || pinned?.expiry.isEmpty != false) {
                            DisclosureGroup("Custom certificate") {
                                VStack(alignment: .leading, spacing: 10) {
                                    Button("Get fingerprint", systemImage: "doc.text.magnifyingglass") {
                                        focus = nil
                                        problem = nil
                                        do {
                                            lookup = FingerprintRequest(origin: try HTTPSOrigin(address))
                                        } catch { problem = error.localizedDescription }
                                    }
                                    .frame(minHeight: 44)
                                    .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                                    Toggle("Use a SHA-256 pin", isOn: $useCustomPin)
                                    if useCustomPin {
                                        TextField("SHA-256 fingerprint", text: $customPin, axis: .vertical)
                                            .accessibilityIdentifier("certificate-pin")
                                            .font(.footnote.monospaced())
                                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                                            .padding(12).background(ThemeFill.canvas, in: .rect(cornerRadius: 12))
                                        Text("Compare the fingerprint with a trusted copy. This pin replaces normal certificate checks for this firewall.")
                                            .font(.footnote).foregroundStyle(.secondary)
                                    }
                                }
                            }.font(.subheadline)
                        }
                        if client == nil && !busy {
                            Button {
                                prepare()
                            } label: {
                                Text("Verify HTTPS").font(.headline).frame(maxWidth: .infinity)
                            }
                            .disabled(address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                            .buttonStyle(ConnectButton())
                        }
                        if client != nil {
                            Label("OPNsense sign-in page received", systemImage: "network")
                                .foregroundStyle(.secondary).font(.footnote)
                        }
                        if busy {
                            ProgressView(
                                restoring
                                    ? "Unlocking saved login…" : client == nil ? "Checking firewall…" : "Signing in…")
                        }
                        if let problem { Text(problem).font(.callout).foregroundStyle(Color.bwAccent) }
                    }.surface()
                    if let pinned, client != nil {
                        VStack(alignment: .leading, spacing: 10) {
                            Label("Verify this certificate", systemImage: "exclamationmark.triangle.fill")
                                .font(.headline).foregroundStyle(Color.bwAccent)
                            Text(
                                pinned.expiry.isEmpty
                                    ? "Check the exact SHA-256 fingerprint before signing in. This pin replaces normal trust checks."
                                    : "Self-signed · expired \(pinned.expiry) · name mismatch. Compare this SHA-256 fingerprint with a trusted copy before signing in."
                            )
                            .font(.footnote)
                            Text(pinned.fingerprint).font(.caption.monospaced()).textSelection(.enabled)
                            Toggle("I verified this fingerprint", isOn: $approved).tint(.bwPositive).font(
                                .subheadline.weight(.medium)
                            )
                            .disabled(client == nil || busy)
                        }.surface()
                    }
                    if client != nil {
                        VStack(alignment: .leading, spacing: 14) {
                            TextField("Username", text: $username).textContentType(.username)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled().focused($focus, equals: .username).submitLabel(.next)
                                .onSubmit { focus = .password }
                            Divider()
                            SecureField("Password", text: $password).textContentType(.password).focused(
                                $focus, equals: .password
                            )
                            .submitLabel(.go).onSubmit { signIn() }.privacySensitive()
                            Divider()
                            Toggle("Remember this login", isOn: $remember).tint(.bwPositive)
                            Text(
                                "Save a reusable password in this device’s Keychain. Turn this off for one-time codes or combined password and OTP sign-ins."
                            ).font(.footnote).foregroundStyle(Color.bwMuted)
                        }.surface().disabled(busy)
                        Button {
                            signIn()
                        } label: {
                            Label("Sign in", systemImage: "arrow.right.circle.fill").font(.headline).frame(
                                maxWidth: .infinity)
                        }.buttonStyle(ConnectButton()).disabled(!valid)
                        Text("Leaving the app locks this session. Device authentication unlocks it when you return.")
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                    if client == nil && !busy {
                        Button {
                            focus = nil
                            demo = true
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: "play.circle.fill").font(.title2)
                                VStack(alignment: .leading, spacing: 3) {
                                    Text("Explore demo").font(.headline)
                                    Text("Sample network · Offline").font(.footnote).foregroundStyle(Color.bwMuted)
                                }
                                Spacer()
                                Image(systemName: "chevron.right").font(.caption)
                            }.surface()
                        }.accessibilityIdentifier("explore-demo")
                        .alert("Studio firewall", isPresented: $demo) {
                            Button("Enter demo") {
                                clear()
                                workspace.select(ReviewRouter.profile, transport: ReviewRouter())
                            }
                            Button("Cancel", role: .cancel) {}
                        } message: {
                            Text("Use the built-in guest account to explore fictional data. This read-only demo never connects to a firewall.")
                        }
                        Button("API profiles", systemImage: "person.crop.rectangle") { profiles = true }
                            .font(.body.weight(.medium)).frame(maxWidth: .infinity, minHeight: 44)
                            .accessibilityIdentifier("profiles")
                    }
                }.padding(22).frame(maxWidth: 530).frame(maxWidth: .infinity)
            }.frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Rectangle().fill(ThemeFill.canvas).ignoresSafeArea()).navigationBarTitleDisplayMode(.inline)
                .scrollDismissesKeyboard(.interactively)
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        Menu {
                            AppearancePicker()
                        } label: {
                            Label("Appearance", systemImage: "circle.lefthalf.filled")
                        }
                        .accessibilityIdentifier("appearance")
                    }
                    if client != nil || busy {
                        ToolbarItem(placement: .topBarLeading) {
                            Button("API profiles", systemImage: "person.crop.rectangle") { profiles = true }
                                .disabled(busy).accessibilityIdentifier("profiles")
                        }
                    }
                }
        }
        .sheet(item: $lookup) { request in
            FingerprintView(origin: request.origin) { value in
                guard !busy, client == nil, (try? HTTPSOrigin(address)) == request.origin else { return }
                approved = false
                customPin = value
                useCustomPin = true
            }
        }
        .sheet(isPresented: $profiles) { ProfilesView() }
        .onChange(of: profiles) { _, showing in if !showing { reloadLogins() } }
        .onChange(of: phase, initial: true) { _, next in
            if next == .background {
                lookup = nil
                clear()
                attemptedRestore = false
            }
            if next == .active && !attemptedRestore && !profiles && !busy && !workspace.isConnected {
                attemptedRestore = true
                reloadLogins()
                if let item = saved.first(where: { $0.id == workspace.preferredLogin }) {
                    restore(item)
                } else if target?.address == address && client == nil && problem == nil && saved.isEmpty {
                    prepare()
                }
            }
        }
        .onDisappear {
            work?.cancel()
            password = ""
        }
    }

    private func reloadLogins() {
        guard !AppRuntime.isAutomation else { return }
        do { saved = try vault.list() } catch { problem = error.localizedDescription }
    }
    private func restore(_ item: Profile) {
        guard !busy, !AppRuntime.isAutomation else { return }
        clear()
        focus = nil
        let stamp = workspace.generation
        restoring = true
        busy = true
        work = Task {
            defer {
                if !Task.isCancelled {
                    busy = false
                    restoring = false
                }
            }
            do {
                let login = try await vault.unlock(item.id)
                guard login.selector == item else { throw WebVaultError.originChanged }
                let origin = try HTTPSOrigin(login.profile.origin)
                if let target, (try? HTTPSOrigin(target.address).url) == origin.url {
                    guard let expected = target.pin, login.pin == expected else { throw WebLoginError.mismatch }
                }
                let connection = RouterSession(origin: origin, expected: login.pin)
                try await connection.prepare()
                try Task.checkCancellation()
                guard workspace.generation == stamp && phase != .background else { throw CancellationError() }
                let identity = try await connection.signIn(
                    username: login.username, password: login.password, certificateConfirmed: login.pin != nil)
                try Task.checkCancellation()
                try login.checkIdentity(identity)
                guard workspace.generation == stamp && phase != .background else {
                    await connection.invalidate()
                    return
                }
                workspace.connect(login.profile, transport: connection, remembered: true)
                workspace.restored()
            } catch is CancellationError {} catch {
                guard !Task.isCancelled else { return }
                if case WebLoginError.rejected = error { workspace.preferredLogin = nil }
                problem = error.localizedDescription
            }
        }
    }

    private func clear() {
        work?.cancel()
        if let client { Task { await client.invalidate() } }
        client = nil
        busy = false
        restoring = false
        approved = false
        password = ""
        problem = nil
    }
    private func prepare() {
        guard !busy && !address.isEmpty else { return }
        clear()
        focus = nil
        let expected = pinned?.pin
        guard pinned == nil || expected?.count == 32 else {
            problem = "Get the fingerprint or enter a SHA-256 fingerprint with 64 hexadecimal digits."
            return
        }
        busy = true
        work = Task {
            defer { if !Task.isCancelled { busy = false } }
            do {
                let origin = try HTTPSOrigin(address)
                let connection = RouterSession(origin: origin, expected: expected)
                try await connection.prepare()
                try Task.checkCancellation()
                client = connection
            } catch { if !Task.isCancelled { problem = error.localizedDescription } }
        }
    }
    private func signIn() {
        guard valid, let client else { return }
        let stamp = workspace.generation
        focus = nil
        busy = true
        problem = nil
        work = Task {
            defer {
                if !Task.isCancelled { busy = false }
                password = ""
            }
            do {
                let identity = try await client.signIn(
                    username: username, password: password, certificateConfirmed: approved)
                try Task.checkCancellation()
                guard workspace.generation == stamp, phase == .active else {
                    await client.invalidate()
                    return
                }
                let wantsSave = remember && !AppRuntime.isAutomation
                let previous = wantsSave ? saved.first(where: { $0.origin == client.origin.url }) : nil
                let profile = Profile(
                    id: previous?.id ?? UUID(), name: identity.name, origin: client.origin.url, environment: "Web login"
                )
                var stored = false
                if wantsSave {
                    let login = WebLogin(
                        profile: profile, username: username, password: password, pin: pinned?.pin,
                        verifiedName: identity.name)
                    let vault = self.vault
                    do {
                        try await Task.detached(priority: .userInitiated) { try vault.save(login) }.value
                        stored = true
                    } catch {
                        if !Task.isCancelled {
                            workspace.notice = "Signed in for this session only. " + error.localizedDescription
                        }
                    }
                }
                try Task.checkCancellation()
                guard workspace.generation == stamp && phase != .background else {
                    await client.invalidate()
                    return
                }
                self.client = nil
                workspace.connect(profile, transport: client, remembered: stored)
            } catch {
                await client.invalidate()
                if !Task.isCancelled {
                    self.client = nil
                    problem = error.localizedDescription
                    approved = false
                }
            }
        }
    }
}
