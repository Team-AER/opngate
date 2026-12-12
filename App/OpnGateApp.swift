import OpnGateKit
import SwiftUI

extension Color {
    static let bwAccent = adaptive(0xA83C08, 0xFF9A60)
    static let bwMuted = adaptive(0x505F70, 0xB1C0D0)
    static let bwCritical = adaptive(0xB42635, 0xFF969C)
    static let bwPositive = adaptive(0x006C59, 0x68E1BE)
    static let bwCanvas = adaptive(0xF1F4F7, 0x0C141D)
    static let bwSurface = adaptive(0xFFFFFF, 0x192531)
    static let bwOutbound = adaptive(0x1462B3, 0x79BAFF)

    static func adaptive(_ daylight: Int, _ night: Int) -> Color {
        Color(
            uiColor: UIColor { t in
                let n = t.userInterfaceStyle == .dark ? night : daylight
                return UIColor(
                    red: CGFloat(n >> 16) / 255, green: CGFloat(n >> 8 & 255) / 255,
                    blue: CGFloat(n & 255) / 255, alpha: 1)
            })
    }
}

@main
struct OpnGateApp: App {
    @AppStorage("appearance") private var appearance: Appearance = .system
    @AppStorage("colorTheme") private var selectedTheme: ColorTheme = .copper
    @State private var session = Workspace()
    @State private var support: SupporterStore? = {
        #if DEBUG
        // Hosted unit tests must configure SKTestSession before the first StoreKit request.
        // Initializing the transaction listener earlier binds a fresh process to the sandbox.
        if ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil { return nil }
        #endif
        return .shared
    }()
    @Environment(\.scenePhase) private var phase
    private var theme: ColorTheme {
        selectedTheme.active(for: support?.entitlements ?? SupporterEntitlements())
    }

    var body: some Scene {
        WindowGroup {
            Group {
                if session.locked { UnlockView() } else if session.isConnected { RootView() } else { SignInView() }
            }.id(session.generation).environment(session)
                .environment(\.colorTheme, theme)
                .tint(theme.accent)
                .preferredColorScheme(theme.scheme(for: appearance))
                .task { await support?.refreshEntitlements() }
                .alert(
                    "Sign-in notice",
                    isPresented: Binding(get: { session.notice != nil }, set: { if !$0 { session.notice = nil } })
                ) {
                    Button("OK") { session.notice = nil }
                } message: {
                    Text(session.notice ?? "")
                }
                .overlay {
                    if phase != .active {
                        ZStack {
                            theme.canvas.ignoresSafeArea()
                            Label("OPNGate", systemImage: "lock.fill").font(.headline)
                        }.accessibilityHidden(true)
                    }
                }
                .onChange(of: phase) { _, next in
                    if next == .background { session.lock() }
                    if next == .active { Task { await support?.refreshEntitlements() } }
                }
        }
    }
}

enum Area: String, CaseIterable, Identifiable {
    case home = "Home"
    case devices = "Devices"
    case services = "Services"
    case firewall = "Firewall"
    case browse = "Browse"
    var id: Self { self }
    var symbol: String {
        switch self {
        case .home: "square.grid.2x2.fill"
        case .devices: "desktopcomputer"
        case .services: "server.rack"
        case .firewall: "shield.lefthalf.filled"
        case .browse: "list.bullet"
        }
    }
}

private struct RootView: View {
    @Environment(Workspace.self) private var workspace
    @Environment(\.horizontalSizeClass) private var size
    @Environment(\.dynamicTypeSize) private var type
    @Environment(\.colorTheme) private var theme
    @State private var area: Area = .home
    @State private var profiles = false
    @State private var paths: [Area: NavigationPath] = [:]

    var body: some View {
        Group {
            if size == .regular {
                NavigationSplitView {
                    List {
                        Text(
                            workspace.profile.origin.host() ?? workspace.profile.name
                        ).font(.subheadline.monospaced()).foregroundStyle(.secondary)
                        Section("Workspace") {
                            ForEach(Area.allCases) { item in
                                Button {
                                    area = item
                                    paths[item] = NavigationPath()
                                } label: {
                                    Label(item.rawValue, systemImage: item.symbol)
                                        .foregroundStyle(area == item ? theme.accent : Color.primary)
                                }.listRowBackground(area == item ? theme.accent.opacity(0.12) : theme.surface)
                            }
                        }
                        Section("Administration") {
                            ForEach(["System", "Interfaces", "Reporting", "VPN"], id: \.self) { name in
                                Button {
                                    area = .browse
                                    paths[.browse] = NavigationPath([name])
                                } label: {
                                    Label(name, systemImage: AdminCatalog.symbol(name)).foregroundStyle(Color.primary)
                                }
                            }
                        }
                    }.navigationTitle("OPNGate").consoleList()
                } detail: {
                    stack(area).id(area)
                }
            } else {
                TabView(selection: $area) {
                    ForEach(Area.allCases) { item in
                        Tab(item.rawValue, systemImage: item.symbol, value: item) { stack(item) }
                    }
                }
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            if workspace.isReview {
                HStack {
                    Label("Offline demo", systemImage: "play.circle")
                    Spacer()
                    Button("Exit demo") { workspace.disconnect() }
                        .frame(minHeight: 44).accessibilityIdentifier("exit-demo")
                }
                .font(.subheadline.weight(.semibold)).padding(.horizontal)
                .background(theme.surface)
            }
        }
        .sheet(isPresented: $profiles) { ProfilesView() }
    }

    private var profileLabel: some View {
        HStack(spacing: 6) {
            Image(systemName: "server.rack")
            if !type.isAccessibilitySize {
                Text(workspace.profile.name).lineLimit(1).truncationMode(.middle)
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: size == .regular ? 230 : 132, alignment: .leading)
            }
            Text(workspace.canWrite ? "MANAGE" : "READ ONLY").fixedSize()
                .font(.caption2.bold().monospaced()).foregroundStyle(Color.bwAccent)
            Image(systemName: "chevron.down").font(.caption2)
        }.foregroundStyle(.primary)
    }

    private func stack(_ item: Area) -> some View {
        NavigationStack(path: Binding(get: { paths[item] ?? NavigationPath() }, set: { paths[item] = $0 })) {
            Group {
                switch item {
                case .home: HomeView()
                case .devices: DevicesView()
                case .services: ServicesView()
                case .firewall: FirewallView()
                case .browse: BrowseView()
                }
            }
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button {
                        profiles = true
                    } label: {
                        profileLabel
                    }
                    .tint(.primary)
                    .accessibilityIdentifier("profiles")
                    .accessibilityLabel("Profiles, \(workspace.profile.name), \(workspace.profile.environment), \(workspace.canWrite ? "Manage" : "Read only")")
                }
            }
            .navigationDestination(for: String.self) { route in AdminDestination(route: route) }
        }
    }
}

struct ReceiptList: View {
    @Environment(Workspace.self) private var session
    var body: some View {
        List {
            Section {
                ForEach(session.currentReceipts) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(item.title).bold()
                        Text(item.status)
                        Text(item.date, format: .dateTime).font(.caption).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(
                    "Local records expire after seven days. A server response alone does not confirm the running configuration."
                )
            }
        }.overlay {
            if session.currentReceipts.isEmpty {
                ContentUnavailableView("No recent changes", systemImage: "clock.arrow.circlepath")
            }
        }
        .navigationTitle("Change history")
        .toolbar {
            Button("Clear") { session.clearHistory() }.disabled(session.currentReceipts.isEmpty || session.busy)
        }
    }
}
