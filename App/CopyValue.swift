import SwiftUI
import UniformTypeIdentifiers

/// Only pass the displayed, non-secret value. Never serialize the enclosing API record.
@MainActor
enum LocalClipboard {
    static func copy(_ value: String, label: String, into pasteboard: UIPasteboard = .general) {
        pasteboard.setItems(
            [[UTType.utf8PlainText.identifier: value]],
            options: [.localOnly: true, .expirationDate: Date.now.addingTimeInterval(120)])
        UIAccessibility.post(notification: .announcement, argument: "\(label) copied")
    }
}

struct CopyValue: View {
    let label: String
    let value: String
    let showsLabel: Bool
    @Environment(\.colorTheme) private var theme
    @State private var copied: UUID?

    init(_ label: String, value: String, showsLabel: Bool = true) {
        self.label = label
        self.value = value
        self.showsLabel = showsLabel
    }

    var body: some View {
        let available = !["", "—", "Unavailable"].contains(value)
        Button {
            LocalClipboard.copy(value, label: label)
            copied = UUID()
        } label: {
            HStack(spacing: 10) {
                if showsLabel {
                    LabeledContent(label) {
                        Text(verbatim: value).foregroundStyle(Color.bwMuted).multilineTextAlignment(.trailing)
                    }
                } else {
                    Text(verbatim: value).multilineTextAlignment(.leading)
                    Spacer(minLength: 0)
                }
                if available {
                    Image(systemName: copied == nil ? "doc.on.doc" : "checkmark")
                        .font(.footnote.weight(.medium)).foregroundStyle(theme.accent)
                        .frame(width: 18).accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain).disabled(!available)
        .accessibilityLabel(available ? "Copy \(label)" : label)
        .accessibilityValue(copied == nil ? value : "Copied")
        .accessibilityIdentifier("copy." + label)
        .sensoryFeedback(.success, trigger: copied) { _, new in new != nil }
        .onChange(of: value) { copied = nil }
        .task(id: copied) {
            guard copied != nil else { return }
            do { try await Task.sleep(for: .seconds(4)) } catch { return }
            copied = nil
        }
    }
}

struct CopyCommand: View {
    let label: String
    let value: String

    init(_ label: String, _ value: String) {
        self.label = label
        self.value = value
    }

    var body: some View {
        if !value.isEmpty {
            Button("Copy \(label)", systemImage: "doc.on.doc") {
                LocalClipboard.copy(value, label: label)
                UINotificationFeedbackGenerator().notificationOccurred(.success)
            }
        }
    }
}
