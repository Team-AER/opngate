import OpnGateKit
import SwiftUI
import XCTest

@testable import opngate

private actor ReadFake: Transport {
    var calls = [String]()
    let expired: Bool
    init(_ expired: Bool = false) { self.expired = expired }
    func request(_ path: String, body: JSON?) async throws -> JSON {
        calls.append(path)
        if expired { throw WebLoginError.expired }
        if path == "diagnostics/firewall/log" {
            return .array([["__digest__": "a", "action": "pass", "src": "192.0.2.1", "dst": "192.0.2.2"]])
        }
        return ["rows": .array([]), "total": 0, "current": 1]
    }
    func invalidate() async {}
}
@MainActor final class ResilienceAudit: XCTestCase {
    private func make(_ t: ReadFake) -> Workspace {
        let w = Workspace(file: URL.temporaryDirectory.appending(path: UUID().uuidString)) { _ in XCTFail() }
        w.select(
            Profile(
                name: "Test", origin: URL(string: "https://fixture.invalid")!, environment: "Test", allowsChanges: true),
            transport: t)
        return w
    }
    func testBoundedHostwatchSampleAndFullReport() throws {
        let row: JSON = ["ip_address": "192.0.2.1", "interface_name": "LAN"]
        let sample = try HostwatchSample(["rows": .array(Array(repeating: row, count: 250)), "total": "22805"])
        XCTAssertEqual(sample.total, 22805)
        XCTAssertEqual(DeviceObservation.decode(sample.rows, source: .hostwatch).count, 250)
        XCTAssertEqual(HostwatchSample.request["sort"]["last_seen"].text, "desc")
        XCTAssertThrowsError(try HostwatchSample(["rows": .array(Array(repeating: row, count: 251)), "total": 10000]))
        let report = try XCTUnwrap(StatusReport.forPage("/ui/hostdiscovery/settings#hosts"))
        XCTAssertEqual(report.path, DeviceSource.hostwatch.path)
        XCTAssertTrue(report.grid)
        XCTAssertTrue(ReadPolicy.allows(report.path, body: grid(457, "")))
    }
    func testDashboardWindowAlwaysEndsAtMostRecentCounter() {
        let model = Dashboard()
        for time in [1900000000.0, 1900000005.0] {
            model.series.ingest(
                ["time": .number(time), "interfaces": ["wan": ["bytes received": 1000, "bytes transmitted": 20]]],
                interface: "wan")
        }
        XCTAssertEqual(model.timeWindow, 1_899_999_945...1_900_000_005)
    }
    func testHostwatchCeiling() throws {
        let row: JSON = ["ip_address": "192.0.2.1", "interface_name": "LAN"]
        let data: JSON = ["rows": .array(Array(repeating: row, count: 9999)), "total": 10000]
        XCTAssertThrowsError(try checkedDHCPRows(data, complete: true)) { err in
            guard case DHCPFailure.capped = err else { return XCTFail() }
        }
        XCTAssertEqual(try checkedDHCPRows(data, complete: false).count, 9999)
        XCTAssertEqual(try checkedDHCPRows(["rows": .array([row]), "total": 1], complete: true).count, 1)
    }
    func testSessionExpiryDisconnects() async {
        let fake = ReadFake(true)
        let w = make(fake)
        do {
            _ = try await w.read("diagnostics/system/system_information")
            XCTFail()
        } catch {}
        XCTAssertFalse(w.isConnected)
        XCTAssertFalse(w.canWrite)
        let count = await fake.calls.count
        XCTAssertEqual(count, 1)
    }
    func testAccessPolicyAndNoReplay() async throws {
        let fake = ReadFake()
        let w = make(fake)
        XCTAssertFalse(w.canWrite)
        for p in [
            "core/firmware/status", "core/firmware/check", "diagnostics/log/core/filter/clear", "core/firmware/log/1",
            "core/service/restart", "firewall/filter/apply", "kea/service/reconfigure",
        ] {
            do {
                _ = try await w.read(p, body: [:])
                XCTFail()
            } catch OperationError.restricted {}
        }
        _ = try await w.read("core/firmware/status")
        let calls = await fake.calls
        XCTAssertEqual(calls, ["core/firmware/status"])
    }
    func testMalformedEventsAreDropped() throws {
        let events = try FirewallLogEvent.parse(
            .array([["action": "block"], ["__digest__": "z"], ["action": "pass", "__digest__": "a"]]))
        XCTAssertEqual(events.count, 1)
        XCTAssertTrue(events.first?.matches("") == true)
        XCTAssertTrue(try FirewallLogEvent.parse(.array([["action": "pass"]])).isEmpty)
    }
    func testEventFeedStartsInActiveScene() async throws {
        let fake = ReadFake()
        let w = make(fake)
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let win = UIWindow(windowScene: scene)
        defer {
            win.isHidden = true
            win.rootViewController = nil
            w.disconnect()
        }
        let host = UIHostingController(
            rootView: NavigationStack { FirewallEventsView() }.environment(w).environment(\.scenePhase, .active))
        win.rootViewController = host
        win.makeKeyAndVisible()
        try await Task.sleep(for: .seconds(2))
        let first = await fake.calls.count
        XCTAssertGreaterThanOrEqual(first, 1)
        try await Task.sleep(for: .seconds(8))
        let total = await fake.calls.count
        XCTAssertGreaterThanOrEqual(total, 2)
    }
    func testDNSSecretsAndPersonalKeyFieldsAreMasked() {
        XCTAssertTrue(
            ["ddns_domain_key_secret", "pre_shared_key", "psk", "private_key", "api_token", "password", "otp_seed"]
                .allSatisfy { JSON.sensitive($0) })
        let v: JSON = ["a": ["key_secret": "fixture", "ordinary": "ok"]]
        XCTAssertEqual(v.dhcpSanitized["a"]["key_secret"], .null)
        XCTAssertEqual(v.dhcpSanitized["a"]["ordinary"].text, "ok")
    }
}
