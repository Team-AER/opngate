import Foundation
import Observation
import StoreKit

// These non-consumables all recognize support with the same badge.
enum SupporterTier: String, CaseIterable, Identifiable, Sendable {
    case small = "app.aer.opngate.support.1"
    case medium = "app.aer.opngate.support.5"
    case large = "app.aer.opngate.support.10"

    var id: String { rawValue }
}

struct SupporterEntitlements: Equatable {
    private(set) var purchases: [SupporterTier: UInt64] = [:]

    var hasBadge: Bool { !purchases.isEmpty }

    func owns(_ tier: SupporterTier) -> Bool { purchases[tier] != nil }

    mutating func applyVerified(
        productID: String, type: Product.ProductType, transactionID: UInt64, revoked: Bool
    ) {
        guard type == .nonConsumable, let tier = SupporterTier(rawValue: productID) else { return }
        if revoked {
            if purchases[tier] == transactionID { purchases.removeValue(forKey: tier) }
        } else {
            purchases[tier] = transactionID
        }
    }
}

@MainActor @Observable
final class SupporterStore {
    static let shared = SupporterStore()

    enum CatalogState: Equatable { case idle, loading, loaded, unavailable }

    private(set) var catalogState: CatalogState = .idle
    private(set) var products: [SupporterTier: Product] = [:]
    private(set) var entitlements = SupporterEntitlements()
    private(set) var pending: Set<SupporterTier> = []
    private(set) var purchasing: SupporterTier?
    private(set) var restoring = false
    private(set) var notice: String?

    @ObservationIgnored private var updates: Task<Void, Never>?
    @ObservationIgnored private var entitlementRead = UUID()

    var canPurchase: Bool { AppStore.canMakePayments }
    var working: Bool { purchasing != nil || restoring }

    private init() {
        updates = Task { [weak self] in
            for await update in StoreKit.Transaction.updates {
                guard let self, !Task.isCancelled else { return }
                if case .verified(let transaction) = update {
                    _ = await accept(transaction)
                }
            }
        }
    }

    deinit { updates?.cancel() }

    func loadCatalog() async {
        guard catalogState != .loading else { return }
        catalogState = .loading
        do {
            let available = try await Product.products(for: SupporterTier.allCases.map(\.rawValue))
            try Task.checkCancellation()
            var recognized: [SupporterTier: Product] = [:]
            for product in available where product.type == .nonConsumable {
                if let tier = SupporterTier(rawValue: product.id) { recognized[tier] = product }
            }
            products = recognized
            catalogState = recognized.isEmpty ? .unavailable : .loaded
        } catch is CancellationError {
            catalogState = products.isEmpty ? .idle : .loaded
        } catch {
            products = [:]
            catalogState = .unavailable
        }
    }

    func refreshEntitlements() async {
        let read = UUID()
        entitlementRead = read
        var snapshot = SupporterEntitlements()
        for await result in StoreKit.Transaction.currentEntitlements {
            if case .verified(let transaction) = result, transaction.revocationDate == nil {
                snapshot.applyVerified(
                    productID: transaction.productID, type: transaction.productType,
                    transactionID: transaction.id, revoked: false)
            }
        }
        guard !Task.isCancelled, entitlementRead == read else { return }
        entitlements = snapshot
        pending = pending.filter { !snapshot.owns($0) }
    }

    func purchase(
        _ tier: SupporterTier, using confirm: @MainActor (Product) async throws -> Product.PurchaseResult
    ) async {
        guard canPurchase, !working, !entitlements.owns(tier), !pending.contains(tier), let product = products[tier]
        else { return }
        purchasing = tier
        notice = nil
        defer { purchasing = nil }
        do {
            switch try await confirm(product) {
            case .success(.verified(let transaction)):
                guard transaction.productID == tier.id, await accept(transaction) else {
                    notice = "The App Store returned an unexpected purchase."
                    return
                }
                notice = entitlements.owns(tier) ? "Thank you for supporting OPNGate." : "This purchase is no longer active."
            case .success(.unverified(_, _)):
                notice = "The purchase could not be verified. You can try Restore Purchases."
            case .pending:
                if !entitlements.owns(tier) {
                    pending.insert(tier)
                    notice = "Your purchase is awaiting approval."
                }
            case .userCancelled: break
            @unknown default:
                notice = "The App Store did not confirm the purchase."
            }
        } catch is CancellationError {
        } catch StoreKitError.userCancelled {
        } catch {
            notice = "The App Store could not complete the purchase. Try again."
        }
    }

    func restore() async {
        guard !working else { return }
        restoring = true
        notice = nil
        defer { restoring = false }
        do {
            try await AppStore.sync()
            await refreshEntitlements()
            if !Task.isCancelled {
                notice = entitlements.hasBadge ? "Supporter badge restored." : "No supporter purchases were found."
            }
        } catch is CancellationError {
        } catch StoreKitError.userCancelled {
        } catch {
            notice = "The App Store could not restore purchases. Try again."
        }
    }

    private func accept(_ transaction: StoreKit.Transaction) async -> Bool {
        guard transaction.productType == .nonConsumable,
            let tier = SupporterTier(rawValue: transaction.productID)
        else { return false }
        entitlementRead = UUID()
        entitlements.applyVerified(
            productID: transaction.productID, type: transaction.productType,
            transactionID: transaction.id, revoked: transaction.revocationDate != nil)
        pending.remove(tier)
        await transaction.finish()
        await refreshEntitlements()
        return true
    }
}
