import OpnGateKit
import SwiftUI

struct UnlockView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.scenePhase) private var phase
    @State private var attempted = false
    @State private var busy = false
    @State private var problem: String?
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "lock.shield").font(.largeTitle).foregroundStyle(Color.bwAccent)
            Text("OPNGate is locked").font(.title2.bold())
            if let problem { Text(problem).font(.callout).foregroundStyle(Color.bwMuted) }
            Button("Unlock") { unlock() }.buttonStyle(.borderedProminent).disabled(busy)
            Button("Sign Out") { workspace.signOut() }.disabled(busy)
        }.padding().frame(maxWidth: .infinity, maxHeight: .infinity).background(ThemeFill.canvas)
            .onChange(of: phase, initial: true) { _, next in
                if next == .background { attempted = false }
                if next == .active && !attempted { unlock() }
            }
    }
    private func unlock() {
        guard !busy else { return }
        attempted = true
        busy = true
        Task {
            defer { busy = false }
            do { try await workspace.unlock() } catch { problem = error.localizedDescription }
        }
    }
}

struct SavedWebProfiles: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.dismiss) private var dismiss
    @State private var items: [Profile] = []
    @State private var removing: Profile?
    @State private var errorMessage: String?
    private let vault = WebVault()

    var body: some View {
        Section("Saved web logins") {
            if items.isEmpty && errorMessage == nil { Text("No saved web logins").foregroundStyle(.secondary) }
            if let errorMessage { Text(errorMessage).foregroundStyle(Color.bwCritical) }
            ForEach(items) { item in
                VStack(alignment: .leading, spacing: 8) {
                    Text(item.origin.absoluteString).font(.subheadline.monospaced()).textSelection(.enabled)
                    Button("Forget Credentials", role: .destructive) { removing = item }.disabled(workspace.busy)
                }
            }
        }.onAppear(perform: reload)
            .alert(
                "Forget this login?",
                isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }), presenting: removing
            ) { item in
                Button("Forget Credentials", role: .destructive) {
                    guard !workspace.busy else { return }
                    do {
                        try vault.remove(item.id)
                        let current = workspace.profile.id == item.id
                        workspace.forget(item.id)
                        reload()
                        if current { dismiss() }
                    } catch { errorMessage = error.localizedDescription }
                }
                Button("Cancel", role: .cancel) {}
            } message: { item in
                Text(
                    "Remove the saved password, certificate preference and local history for \(item.origin.absoluteString) from this device. This signs out an active web session for that profile."
                )
            }
    }
    private func reload() {
        guard !AppRuntime.isAutomation else { return }
        do {
            items = try vault.list()
            errorMessage = nil
        } catch { errorMessage = error.localizedDescription }
    }
}

extension WebLogin {
    func checkIdentity(_ identity: FirewallIdentity) throws {
        try SavedConnection(profile: profile, verifiedName: verifiedName).verify(identity)
    }
}
