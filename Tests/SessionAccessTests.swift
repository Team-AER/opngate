import OpnGateKit
import XCTest

@testable import opngate

private actor ReviewedStub: AdministrationTransport, FixtureTransport {
    private(set) var actions = [String]()
    private(set) var reads = [String]()
    func send(_ change: ReviewedChange) async throws -> JSON {
        actions.append(change.path)
        if change.path == "testing/expire/save" { throw WebLoginError.expired }
        return ["result": "saved"]
    }
    func request(_ path: String, body: JSON?) async throws -> JSON {
        reads.append(path)
        return [:]
    }
    func invalidate() {}
}

@MainActor
final class SessionAccessTests: XCTestCase {
    private let profile = Profile(
        name: "Synthetic", origin: URL(string: "https://firewall.example")!, environment: "Test", allowsChanges: true)
    private let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
    func testReviewedChangeDoesNotUseOrdinaryReadChannel() async throws {
        let transport = ReviewedStub()
        var events = [String]()
        let w = Workspace(file: file) { _ in events.append("auth") }
        w.select(profile, transport: transport)
        _ = try await w.mutate("kea/service/reconfigure", title: "Apply") { events.append("preflight") }
        XCTAssertEqual(events, ["auth", "preflight"])
        let writes = await transport.actions
        let reads = await transport.reads
        XCTAssertEqual(writes, ["kea/service/reconfigure"])
        XCTAssertEqual(reads, [])
        XCTAssertEqual(w.currentReceipts.count, 1)
    }
    func testBackgroundLockRetainsSessionAndCancelsPendingWrite() async throws {
        let transport = ReviewedStub()
        let w = Workspace(file: file) { _ in }
        w.select(profile, transport: transport)
        let stamp = w.generation
        do {
            _ = try await w.mutate("kea/service/reconfigure", title: "Apply") { w.lock() }
            XCTFail()
        } catch OperationError.profile {}
        XCTAssertTrue(w.locked)
        XCTAssertTrue(w.isConnected)
        XCTAssertFalse(w.canWrite)
        try await w.unlock()
        XCTAssertTrue(w.canWrite)
        XCTAssertEqual(stamp, w.generation)
        let writes = await transport.actions
        XCTAssertTrue(writes.isEmpty)
        w.signOut()
        XCTAssertFalse(w.isConnected)
    }
    func testExpiredWriteIsNeverReplayed() async throws {
        let transport = ReviewedStub()
        let w = Workspace(file: file) { _ in }
        w.select(profile, transport: transport)
        do {
            _ = try await w.mutate("testing/expire/save", title: "Save")
            XCTFail()
        } catch WebLoginError.expired {}
        XCTAssertFalse(w.isConnected)
        let writes = await transport.actions
        XCTAssertEqual(writes.count, 1)
        XCTAssertTrue(w.receipts.first?.status.hasPrefix("Unconfirmed") == true)
    }
    func testAutomatedNetworkLoginCannotSubmit() async throws {
        let transport = ReviewedStub()
        let w = Workspace(file: file) { _ in XCTFail() }
        w.connect(profile, transport: transport)
        XCTAssertTrue(AppRuntime.isAutomation)
        XCTAssertFalse(w.canWrite)
        do {
            _ = try await w.mutate("core/firmware/check", title: "Check")
            XCTFail()
        } catch OperationError.restricted {}
        let writes = await transport.actions
        XCTAssertTrue(writes.isEmpty)
    }
    func testRestoredIdentityMustMatch() throws {
        let saved = WebLogin(
            profile: profile, username: "test", password: "synthetic", pin: nil, verifiedName: "edge.example")
        let identity = try FirewallIdentity(response: ["name": "other.example", "versions": ["OPNsense 26.7"]])
        XCTAssertThrowsError(try saved.checkIdentity(identity))
    }
}

@MainActor
final class DashboardLabelTests: XCTestCase {
    func testUptimeNormalizesAppliancePrefix() {
        XCTAssertEqual(Dashboard.uptimeText(" up 2 days, 01:10 "), "2 days, 01:10")
        XCTAssertEqual(Dashboard.uptimeText("Up 03:12"), "03:12")
        XCTAssertEqual(Dashboard.uptimeText("4 days"), "4 days")
        XCTAssertEqual(Dashboard.uptimeText("  "), "")
    }
}
