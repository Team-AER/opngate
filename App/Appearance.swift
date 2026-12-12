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

struct AppearancePicker: View {
    @AppStorage("appearance") private var appearance: Appearance = .system
    var body: some View {
        Picker("Appearance", selection: $appearance) {
            ForEach(Appearance.allCases) { mode in
                Label(mode.rawValue, systemImage: mode.symbol).tag(mode)
            }
        }
    }
}

extension View {
    func consoleList() -> some View {
        scrollContentBackground(.hidden).background(Color.bwCanvas)
    }
}

struct ConsoleList<Content: View>: View {
    @ViewBuilder let content: () -> Content
    var body: some View {
        List { content().listRowBackground(Color.bwSurface) }.consoleList()
    }
}

struct ConnectButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    @Environment(\.colorScheme) private var theme
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.vertical, 13)
            .foregroundStyle(enabled ? (theme == .dark ? Color.bwCanvas : Color.white) : Color.bwMuted)
            .background(enabled ? Color.bwAccent : Color.bwCanvas, in: RoundedRectangle(cornerRadius: 14))
            .opacity(configuration.isPressed ? 0.75 : 1)
    }
}
