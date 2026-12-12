import StoreKit
import StoreKitTest
import XCTest

@testable import opngate

@MainActor
final class StoreKitCatalogTests: XCTestCase {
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
        try await session.buyProduct(identifier: SupporterTier.small.id)
        for _ in 0..<10 {
            await store.refreshEntitlements()
            if store.entitlements.hasBadge { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertTrue(store.entitlements.hasBadge)
        XCTAssertEqual(ColorTheme.black.active(for: store.entitlements), .black)
        let transaction = try XCTUnwrap(session.allTransactions().first)
        try session.refundTransaction(identifier: transaction.identifier)
        for _ in 0..<10 {
            await store.refreshEntitlements()
            if !store.entitlements.hasBadge { break }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTAssertFalse(store.entitlements.hasBadge)
        XCTAssertEqual(ColorTheme.black.active(for: store.entitlements), .copper)
    }
}
