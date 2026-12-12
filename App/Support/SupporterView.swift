import StoreKit
import SwiftUI

struct SupporterSection: View {
    @State private var store = SupporterStore.shared

    var body: some View {
        Section("Support") {
            NavigationLink {
                SupporterView(store: store)
            } label: {
                HStack(spacing: 12) {
                    Label("Support OPNGate", systemImage: "heart")
                    Spacer(minLength: 8)
                    if store.entitlements.hasBadge { SupporterBadge() }
                }
                .accessibilityIdentifier("supporter-options")
            }
        }
        .task { await store.refreshEntitlements() }
    }
}

struct SupporterBadge: View {
    @Environment(\.colorTheme) private var theme

    var body: some View {
        Label("Supporter", systemImage: "heart.fill")
            .font(.caption.weight(.semibold))
            .foregroundStyle(theme.accent)
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(theme.accent.opacity(0.13), in: Capsule())
            .accessibilityIdentifier("supporter-badge")
    }
}

struct SupporterView: View {
    @Environment(\.purchase) private var confirmPurchase
    let store: SupporterStore

    var body: some View {
        ConsoleList {
            Section {
                VStack(alignment: .leading, spacing: 10) {
                    if store.entitlements.hasBadge { SupporterBadge() }
                    Text(store.entitlements.hasBadge ? "Thank you for supporting OPNGate" : "Help maintain OPNGate")
                        .font(.title3.weight(.semibold))
                    Text("A one-time contribution adds a Supporter badge and unlocks Cobalt, Violet, Graphite, and Black themes. All firewall features stay free.")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .padding(.vertical, 8)
                .accessibilityElement(children: .combine)
            }
            Section("One-time contributions") {
                switch store.catalogState {
                case .idle, .loading:
                    ProgressView("Loading prices")
                case .unavailable:
                    Text("Contributions are currently unavailable in the App Store.")
                        .foregroundStyle(.secondary)
                    Button("Try Again") { Task { await store.loadCatalog() } }
                case .loaded:
                    ForEach(SupporterTier.allCases) { tier in
                        if let product = store.products[tier] { contribution(product, tier: tier) }
                    }
                    if !store.canPurchase {
                        Label("Purchases are disabled on this device.", systemImage: "lock")
                            .foregroundStyle(.secondary)
                    } else if store.products.count < SupporterTier.allCases.count {
                        Text("Some contribution amounts are unavailable in this storefront.")
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Section {
                Button("Restore Purchases", systemImage: "arrow.clockwise") {
                    Task { await store.restore() }
                }
                .disabled(store.working)
                if store.restoring { ProgressView("Checking purchases") }
                if let notice = store.notice { Text(notice).font(.footnote).foregroundStyle(.secondary) }
            }
        }
        .navigationTitle("Support OPNGate")
        .task {
            await store.refreshEntitlements()
            await store.loadCatalog()
        }
    }

    private func contribution(_ product: Product, tier: SupporterTier) -> some View {
        Button {
            Task { await store.purchase(tier) { try await confirmPurchase($0) } }
        } label: {
            LabeledContent {
                if store.entitlements.owns(tier) {
                    Label("Purchased", systemImage: "checkmark.circle.fill").foregroundStyle(Color.bwPositive)
                } else if store.pending.contains(tier) {
                    Text("Pending").foregroundStyle(.secondary)
                } else if store.purchasing == tier {
                    ProgressView().accessibilityLabel("Confirming purchase")
                } else {
                    Text(product.displayPrice).font(.subheadline.weight(.semibold)).monospacedDigit()
                }
            } label: {
                Text(product.displayName)
            }
        }
        .disabled(!store.canPurchase || store.working || store.entitlements.owns(tier) || store.pending.contains(tier))
        .accessibilityIdentifier(tier.id)
    }
}
