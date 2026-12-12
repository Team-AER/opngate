import StoreKit
import StoreKitTest
import XCTest

@testable import opngate

@MainActor
final class StoreKitCatalogTests: XCTestCase {
    private func waitForEntitlement(_ expected: Bool, in store: SupporterStore) async throws {
        let deadline = ContinuousClock.now + .seconds(20)
        repeat {
            await store.refreshEntitlements()
            if store.entitlements.owns(.small) == expected { return }
            try await Task.sleep(for: .milliseconds(250))
        } while ContinuousClock.now < deadline
        XCTFail("StoreKit did not report the expected entitlement state (owned: \(expected))")
    }

    func testCatalogPurchaseAndRefund() async throws {
        let session = try SKTestSession(configurationFileNamed: "Supporter")
        session.resetToDefaultState()
        session.storefront = "USA"
        session.disableDialogs = true
        session.clearTransactions()
        defer { session.clearTransactions() }
        let store = SupporterStore.shared
        // A cold simulator may need to start the App Store daemon and switch storefronts.
        let timeout = ContinuousClock.now + .seconds(45)
        repeat {
            await store.loadCatalog()
            if store.products.count == 3 { break }
            try await Task.sleep(for: .seconds(1))
        } while ContinuousClock.now < timeout
        XCTAssertEqual(store.products.count, 3)
        for (tier, amount) in zip(SupporterTier.allCases, [1, 5, 10]) {
            let product = try XCTUnwrap(store.products[tier])
            XCTAssertEqual(product.type, .nonConsumable)
            XCTAssertEqual(product.price, Decimal(amount))
        }
        // Prime the transaction cache before injecting the first purchase on a fresh simulator.
        await store.refreshEntitlements()
        XCTAssertFalse(store.entitlements.hasBadge)
        try await session.buyProduct(identifier: SupporterTier.small.id)
        try await waitForEntitlement(true, in: store)
        XCTAssertTrue(store.entitlements.hasBadge)
        XCTAssertEqual(ColorTheme.black.active(for: store.entitlements), .black)
        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        try await waitForEntitlement(false, in: store)
        XCTAssertFalse(store.entitlements.hasBadge)
        XCTAssertEqual(ColorTheme.black.active(for: store.entitlements), .copper)
    }
}
