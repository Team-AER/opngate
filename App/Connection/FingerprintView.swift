import SwiftUI

struct FingerprintRequest: Identifiable {
    let origin: HTTPSOrigin
    var id: URL { origin.url }
}

struct FingerprintView: View {
    let origin: HTTPSOrigin
    let apply: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var fingerprint: CertificateFingerprint?
    @State private var problem: String?
    @State private var attempt = 0
    @State private var copied = false

    // Group into four rows of eight bytes for side-by-side comparison.
    private func rows(_ fingerprint: CertificateFingerprint) -> String {
        let pairs = fingerprint.formatted.split(separator: ":")
        return stride(from: 0, to: pairs.count, by: 8).map {
            pairs.dropFirst($0).prefix(8).joined(separator: ":")
        }.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 12) {
                        Label("Firewall", systemImage: "network").font(.subheadline.weight(.medium))
                            .foregroundStyle(.secondary)
                        Text(origin.url.absoluteString).font(.body.monospaced()).textSelection(.enabled)
                        Divider()
                        if let fingerprint {
                            Label("SHA-256 fingerprint", systemImage: "number")
                                .font(.headline)
                            Text(verbatim: rows(fingerprint).replacingOccurrences(of: ":", with: ":\u{200B}"))
                                .font(.callout.monospaced()).lineSpacing(5)
                                .accessibilityLabel(fingerprint.formatted)
                            Button(
                                copied ? "Copied" : "Copy fingerprint",
                                systemImage: copied ? "checkmark" : "doc.on.doc"
                            ) {
                                LocalClipboard.copy(fingerprint.formatted, label: "Fingerprint")
                                copied = true
                            }.frame(minHeight: 44)
                        } else if let problem {
                            Text(problem)
                            Button("Try again", systemImage: "arrow.clockwise") { attempt += 1 }
                                .frame(minHeight: 44)
                        } else {
                            ProgressView("Reading certificate…").frame(maxWidth: .infinity).padding(.vertical)
                        }
                    }.surface()
                    if let fingerprint {
                        VStack(alignment: .leading, spacing: 8) {
                            Label("Identity unverified", systemImage: "exclamationmark.triangle")
                                .font(.headline)
                            Text(
                                "Compare all four rows with a trusted copy from your firewall administrator or console. If any pair differs, cancel."
                            )
                            .font(.subheadline)
                            Text("Using this fingerprint fills the pin field. You’ll confirm it before signing in.")
                                .font(.footnote).foregroundStyle(.secondary)
                        }.surface()
                        Button {
                            apply(fingerprint.formatted)
                            dismiss()
                        } label: {
                            Text("Use fingerprint").font(.headline).frame(maxWidth: .infinity)
                        }.buttonStyle(ConnectButton())
                    }
                }.padding(20).frame(maxWidth: 530).frame(maxWidth: .infinity)
            }
            .background(Rectangle().fill(ThemeFill.canvas).ignoresSafeArea())
            .navigationTitle("Certificate").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
        .task(id: attempt) {
            problem = nil
            do {
                let result = try await CertificateFingerprint.fetch(from: origin)
                try Task.checkCancellation()
                fingerprint = result
            } catch {
                if !Task.isCancelled { problem = error.localizedDescription }
            }
        }
    }
}
