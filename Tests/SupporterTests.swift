import StoreKit
import SwiftUI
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

extension SupporterTests {
    func testBlackPreservesAppearanceAndRequiresActiveSupport() {
        XCTAssertEqual(ColorTheme.black.title, "Black")
        XCTAssertEqual(ColorTheme.black.canvas, .black)
        XCTAssertNotEqual(ColorTheme.black.surface, ColorTheme.black.canvas)
        let fallback = ColorTheme.black.active(for: SupporterEntitlements())
        XCTAssertEqual(fallback, .copper)
        for appearance in Appearance.allCases {
            XCTAssertEqual(ColorTheme.black.scheme(for: appearance), .dark)
            XCTAssertEqual(fallback.scheme(for: appearance), appearance.scheme)
            XCTAssertEqual(ColorTheme.graphite.scheme(for: appearance), appearance.scheme)
        }
    }

    func testAnyVerifiedContributionUnlocksEveryColorTheme() {
        for tier in SupporterTier.allCases {
            var support = SupporterEntitlements()
            XCTAssertEqual(ColorTheme.allCases.filter { $0.isAvailable(for: support) }, [.copper])
            support.applyVerified(productID: tier.id, type: .nonConsumable, transactionID: 1, revoked: false)
            XCTAssertEqual(ColorTheme.allCases.filter { $0.isAvailable(for: support) }, ColorTheme.allCases)
            XCTAssertEqual(ColorTheme.violet.active(for: support), .violet)
            XCTAssertEqual(ColorTheme.black.active(for: support), .black)
        }
    }

    func testRefundFallsBackUntilEntitlementIsRestored() {
        let preference = ColorTheme.cobalt
        var support = SupporterEntitlements()
        XCTAssertEqual(preference.active(for: support), .copper)
        support.applyVerified(productID: SupporterTier.small.id, type: .nonConsumable, transactionID: 1, revoked: false)
        support.applyVerified(productID: SupporterTier.large.id, type: .nonConsumable, transactionID: 2, revoked: false)
        support.applyVerified(productID: SupporterTier.small.id, type: .nonConsumable, transactionID: 1, revoked: true)
        XCTAssertEqual(preference.active(for: support), .cobalt)
        support.applyVerified(productID: SupporterTier.large.id, type: .nonConsumable, transactionID: 2, revoked: true)
        XCTAssertEqual(preference.active(for: support), .copper)
        support.applyVerified(productID: SupporterTier.medium.id, type: .nonConsumable, transactionID: 3, revoked: false)
        XCTAssertEqual(preference.active(for: support), .cobalt)
    }

    func testSystemLightAndDarkRemainAvailableAlongsideCopper() {
        XCTAssertNil(Appearance.system.scheme)
        XCTAssertEqual(Appearance.light.scheme, .light)
        XCTAssertEqual(Appearance.dark.scheme, .dark)
        XCTAssertEqual(ColorTheme.copper.active(for: SupporterEntitlements()), .copper)
    }
}
