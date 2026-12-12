import StoreKit
import XCTest

@testable import opngate

final class SupporterTests: XCTestCase {
    func testEachSupportAmountGrantsTheSameBadge() {
        XCTAssertEqual(
            SupporterTier.allCases.map(\.id),
            ["app.aer.opngate.support.1", "app.aer.opngate.support.5", "app.aer.opngate.support.10"])
        for (index, tier) in SupporterTier.allCases.enumerated() {
            var state = SupporterEntitlements()
            XCTAssertFalse(state.hasBadge)
            state.applyVerified(productID: tier.id, type: .nonConsumable, transactionID: UInt64(index + 1), revoked: false)
            XCTAssertTrue(state.hasBadge)
            XCTAssertTrue(state.owns(tier))
            XCTAssertEqual(state.purchases.count, 1)
        }
    }

    func testRefundOnlyRemovesTheMatchingContribution() {
        var state = SupporterEntitlements()
        state.applyVerified(productID: SupporterTier.small.id, type: .nonConsumable, transactionID: 2, revoked: false)
        state.applyVerified(productID: SupporterTier.large.id, type: .nonConsumable, transactionID: 3, revoked: false)
        state.applyVerified(productID: SupporterTier.small.id, type: .nonConsumable, transactionID: 1, revoked: true)
        XCTAssertTrue(state.owns(.small))
        state.applyVerified(productID: SupporterTier.small.id, type: .nonConsumable, transactionID: 2, revoked: true)
        XCTAssertFalse(state.owns(.small))
        XCTAssertTrue(state.hasBadge)
        state.applyVerified(productID: SupporterTier.large.id, type: .nonConsumable, transactionID: 3, revoked: true)
        XCTAssertFalse(state.hasBadge)
    }

    func testUnknownAndMistypedProductsNeverGrantBadge() {
        var state = SupporterEntitlements()
        state.applyVerified(productID: "another.product", type: .nonConsumable, transactionID: 1, revoked: false)
        state.applyVerified(productID: SupporterTier.small.id, type: .consumable, transactionID: 2, revoked: false)
        state.applyVerified(productID: SupporterTier.large.id, type: .nonConsumable, transactionID: 3, revoked: true)
        XCTAssertFalse(state.hasBadge)
        XCTAssertTrue(state.purchases.isEmpty)
    }
}
