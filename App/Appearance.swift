import SwiftUI

enum Appearance: String, CaseIterable, Identifiable {
    case system = "System"
    case light = "Light"
    case dark = "Dark"
    var id: Self { self }
    var scheme: ColorScheme? {
        switch self {
        case .system: nil
        case .light: .light
        case .dark: .dark
        }
    }
    var symbol: String {
        switch self {
        case .system: "circle.lefthalf.filled"
        case .light: "sun.max"
        case .dark: "moon"
        }
    }
}

enum ColorTheme: String, CaseIterable, Identifiable, Sendable {
    case copper, cobalt, violet, graphite, black

    var id: Self { self }
    var title: String { rawValue.capitalized }

    func isAvailable(for support: SupporterEntitlements) -> Bool {
        self == .copper || support.hasBadge
    }

    func active(for support: SupporterEntitlements) -> Self {
        isAvailable(for: support) ? self : .copper
    }

    func scheme(for appearance: Appearance) -> ColorScheme? {
        self == .black ? .dark : appearance.scheme
    }

    var accent: Color {
        switch self {
        case .copper: .bwAccent
        case .cobalt: .adaptive(0x214EA8, 0x91BDFF)
        case .violet: .adaptive(0x7438AA, 0xCAA5FF)
        case .graphite: .adaptive(0x475262, 0xD1DBE9)
        case .black: Color(red: 1, green: 0.60, blue: 0.32)
        }
    }

    var canvas: Color {
        switch self {
        case .copper: .bwCanvas
        case .cobalt: .adaptive(0xEFF4FB, 0x0B1528)
        case .violet: .adaptive(0xF5F0F9, 0x171021)
        case .graphite: .adaptive(0xF1F2F4, 0x13171C)
        case .black: Color.black
        }
    }

    var surface: Color {
        switch self {
        case .copper: .bwSurface
        case .cobalt: .adaptive(0xFCFDFF, 0x172641)
        case .violet: .adaptive(0xFEFCFF, 0x281D35)
        case .graphite: .adaptive(0xFDFDFE, 0x242A33)
        case .black: Color(white: 0.065)
        }
    }
}

extension EnvironmentValues {
    @Entry var colorTheme: ColorTheme = .copper
}

struct AppearancePicker: View {
    @Environment(\.colorTheme) private var theme
    @AppStorage("appearance") private var appearance: Appearance = .system
    var body: some View {
        if theme == .black {
            Label("Black uses Dark appearance", systemImage: "moon.fill")
                .foregroundStyle(.secondary)
        } else {
            Picker("Appearance", selection: $appearance) {
                ForEach(Appearance.allCases) { mode in
                    Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
                }
            }
        }
    }
}

struct ColorThemePicker: View {
    @AppStorage("colorTheme") private var selected: ColorTheme = .copper
    @State private var support = SupporterStore.shared

    var body: some View {
        Section {
            ForEach(ColorTheme.allCases) { theme in
                if theme.isAvailable(for: support.entitlements) {
                    Button {
                        if theme.isAvailable(for: support.entitlements) { selected = theme }
                    } label: {
                        row(theme, locked: false)
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("color-theme-\(theme.rawValue)")
                } else {
                    NavigationLink {
                        SupporterView(store: support)
                    } label: {
                        row(theme, locked: true)
                    }
                    .accessibilityIdentifier("color-theme-\(theme.rawValue)")
                }
            }
        } header: {
            Text("Color theme")
        } footer: {
            if !support.entitlements.hasBadge {
                Text("Any supporter contribution unlocks Cobalt, Violet, Graphite, and Black.")
            } else if selected == .black {
                Text("Choose another color theme to restore your previous appearance.")
            }
        }
    }

    private func row(_ theme: ColorTheme, locked: Bool) -> some View {
        let active = theme == selected.active(for: support.entitlements)
        return HStack(spacing: 14) {
            swatch(theme).accessibilityHidden(true)
            Text(theme.title).font(.body.weight(.medium))
            Spacer(minLength: 0)
            if active {
                Image(systemName: "checkmark.circle.fill").foregroundStyle(theme.accent).accessibilityHidden(true)
            } else if locked {
                Image(systemName: "lock.fill").font(.footnote).foregroundStyle(.secondary).accessibilityHidden(true)
            }
        }
        .foregroundStyle(Color.primary)
        .frame(minHeight: 44)
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityValue(active ? "Selected" : locked ? "Locked, supporter contribution required" : "Available")
        .accessibilityAddTraits(active ? .isSelected : [])
    }

    private func swatch(_ theme: ColorTheme) -> some View {
        ZStack(alignment: .leading) {
            RoundedRectangle(cornerRadius: 9).fill(theme.canvas)
            RoundedRectangle(cornerRadius: 5).fill(theme.surface).padding(5)
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(theme.accent).frame(width: 26, height: 5)
                Capsule().fill(theme.accent.opacity(0.4)).frame(width: 17, height: 3)
            }
            .padding(.leading, 11)
        }
        .frame(width: 58, height: 34)
        .overlay { RoundedRectangle(cornerRadius: 9).strokeBorder(theme.accent.opacity(0.33)) }
    }
}

extension View {
    func consoleList() -> some View { modifier(ConsoleListCanvas()) }
}

private struct ConsoleListCanvas: ViewModifier {
    @Environment(\.colorTheme) private var theme

    func body(content: Content) -> some View {
        content.scrollContentBackground(.hidden).background(theme.canvas)
    }
}

struct ConsoleList<Content: View>: View {
    @Environment(\.colorTheme) private var theme
    @ViewBuilder let content: () -> Content
    var body: some View {
        List { content().listRowBackground(theme.surface) }.consoleList()
    }
}

struct ConnectButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorTheme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 13)
            .foregroundStyle(enabled ? (scheme == .dark ? theme.canvas : Color.white) : Color.bwMuted)
            .background(enabled ? theme.accent : theme.canvas, in: RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}

/// Resolves through the entitlement-checked root environment, including sheet presentations.
struct ThemeFill: ShapeStyle {
    enum Layer { case canvas, surface }
    let layer: Layer
    static let canvas = Self(layer: .canvas)
    static let surface = Self(layer: .surface)
    func resolve(in environment: EnvironmentValues) -> Color {
        layer == .canvas ? environment.colorTheme.canvas : environment.colorTheme.surface
    }
}
