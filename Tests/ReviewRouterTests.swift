import Foundation
import OpnGateKit
import XCTest
@testable import opngate

final class ReviewRouterTests: XCTestCase {
    func testProfileUsesReservedOriginAndNoWriteTransport() {
        XCTAssertTrue(ReviewRouter.profile.origin.host?.hasSuffix(".invalid") == true)
        XCTAssertFalse(ReviewRouter.profile.allowsChanges)
        let router: any Transport = ReviewRouter()
        XCTAssertFalse(router is any FixtureTransport)
        XCTAssertFalse(router is any AdministrationTransport)
    }

    func testTrafficHistoryDrawsAChartAndPollsAdvanceCounters() async throws {
        let router = ReviewRouter(now: Date(timeIntervalSince1970: 2_000_000))
        let path = "diagnostics/traffic/interface"
        let first = try await router.request(path, body: nil)
        let next = try await router.request(path, body: nil)

        var series = TrafficSeries()
        let history = first["review_history"].list
        XCTAssertEqual(history.count, 13)
        for packet in history + [first, next] {
            series.ingest(packet, interface: "wan")
        }
        XCTAssertGreaterThanOrEqual(series.samples.count, 12)
        XCTAssertGreaterThan(Set(series.samples.map(\.inbound)).count, 5)
        XCTAssertTrue(series.samples.allSatisfy { $0.inbound > 0 && $0.outbound > 0 })
        XCTAssertEqual(Double(next["time"].text)! - Double(first["time"].text)!, 5)
        for interface in ["wan", "lan", "opt1"] {
            XCTAssertGreaterThan(
                Double(next["interfaces"][interface]["bytes received"].text)!,
                Double(first["interfaces"][interface]["bytes received"].text)!)
            XCTAssertGreaterThan(
                Double(next["interfaces"][interface]["bytes transmitted"].text)!,
                Double(first["interfaces"][interface]["bytes transmitted"].text)!)
        }
    }

    func testGridPaginationSearchAndRecordIdentity() async throws {
        let router = ReviewRouter()
        let page = try await router.request("hostdiscovery/service/search", body: [
            "current": 2, "rowCount": 3, "searchPhrase": "Studio", "sort": ["last_seen": "desc"],
        ])
        XCTAssertEqual(page["current"], 2)
        XCTAssertEqual(page["total"], 8)
        XCTAssertEqual(page.rows.count, 3)
        XCTAssertTrue(page.rows.allSatisfy { $0["interface_name"] == "Studio" })

        let reservations = try await router.request("kea/dhcpv4/search_reservation", body: nil)
        let first = try XCTUnwrap(reservations.rows.first)
        let identifier = try XCTUnwrap(UUID(uuidString: first["uuid"].text))
        let result = try await router.request("kea/dhcpv4/get_reservation/\(identifier.uuidString)", body: nil)
        XCTAssertEqual(result["reservation"]["ip_address"], first["ip_address"])
        let leases = try await router.request("kea/leases4/search", body: nil)
        XCTAssertTrue(leases.rows.contains { $0["address"] == first["ip_address"] && $0["state"] == 0 })

        let events = try await router.request("diagnostics/firewall/log", body: nil)
        XCTAssertFalse(try FirewallLogEvent.parse(events).isEmpty)
        let services = try await router.request("core/service/search", body: ["rowCount": 50, "current": 1, "searchPhrase": "kea"])
        XCTAssertEqual(services.rows.compactMap(RuntimeService.init(json:)).count, 2)
    }

    func testUnknownWriteAndInvalidatedRequestsAreRejected() async throws {
        let router = ReviewRouter()
        for path in ["core/service/restart/kea-dhcp/v4", "kea/dhcpv4/set", "diagnostics/firewall/kill_states", "core/firmware/update"] {
            do {
                _ = try await router.request(path, body: [:])
                XCTFail("Accepted unsupported route \(path)")
            } catch {}
        }
        do {
            _ = try await router.request("core/service/search", body: ["action": "start"])
            XCTFail("Accepted a mutation field on a read")
        } catch {}
        await router.invalidate()
        do {
            _ = try await router.request("diagnostics/system/system_information", body: nil)
            XCTFail("Read continued after disconnect")
        } catch {}
    }
}
