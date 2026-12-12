import OpnGateKit
import XCTest

@testable import opngate

private actor Stub: FixtureTransport {
    var calls = 0
    let fail: Bool
    init(fail: Bool = false) { self.fail = fail }
    func request(_ path: String, body: JSON?) async throws -> JSON {
        calls += 1
        if fail { throw URLError(.timedOut) }
        return ["result": "saved"]
    }
    func invalidate() {}
}

@MainActor final class WorkspaceTests: XCTestCase {
    private let url = URL.temporaryDirectory.appending(path: UUID().uuidString)
    private func profile(_ write: Bool) -> Profile {
        .init(name: "Lab", origin: URL(string: "https://unit.example")!, environment: "Lab", allowsChanges: write)
    }
    func testRestrictedProfileAndWriteDisguisedAsRead() async {
        let stub = Stub()
        let w = Workspace(file: url) { _ in XCTFail("authentication called") }
        w.select(profile(false), transport: stub)
        do {
            _ = try await w.mutate("firewall/filter/apply", title: "Apply")
            XCTFail()
        } catch {}
        do {
            _ = try await w.read("core/firmware/reboot", body: [:])
            XCTFail()
        } catch {}
        let count = await stub.calls
        XCTAssertEqual(count, 0)
        XCTAssertTrue(w.receipts.isEmpty)
    }
    func testSwitchDuringPreflight() async {
        let w = Workspace(file: url) { _ in }
        let stub = Stub()
        w.select(profile(true), transport: stub)
        do {
            _ = try await w.mutate("firewall/filter/apply", title: "Apply") { w.disconnect() }
            XCTFail()
        } catch OperationError.profile {} catch { XCTFail() }
        let count = await stub.calls
        XCTAssertEqual(count, 0)
        XCTAssertTrue(w.receipts.isEmpty)
        XCTAssertFalse(w.busy)
    }
    func testNoReplayAndPersistence() async {
        let w = Workspace(file: url) { _ in }
        let stub = Stub(fail: true)
        let p = profile(true)
        w.select(p, transport: stub)
        do {
            _ = try await w.mutate("firewall/filter/apply", title: "Apply") {
                do {
                    _ = try await w.mutate("core/firmware/update", title: "Reentry")
                    XCTFail()
                } catch OperationError.busy {}
            }
            XCTFail()
        } catch is URLError {} catch { XCTFail(error.localizedDescription) }
        let count = await stub.calls
        XCTAssertEqual(count, 1)
        let restored = Workspace(file: url)
        XCTAssertTrue(restored.currentReceipts.isEmpty)
        restored.select(p, transport: stub)
        XCTAssertEqual(restored.currentReceipts.count, 1)
        XCTAssertTrue(restored.currentReceipts.first?.status.contains("Unconfirmed") == true)
        restored.forget(p.id)
        XCTAssertTrue(Workspace(file: url).receipts.isEmpty)
        try? FileManager.default.removeItem(at: url)
    }
    func testCatalogAndRequestBoundary() {
        let c = AdminCatalog.shared
        XCTAssertEqual(c.pages.count, 172)
        XCTAssertEqual(c.plugins.count, 12)
        for package in c.plugins.values {
            for key in package.forms {
                XCTAssertNotNil(FormAPI.lookup(key), key)
                XCTAssertFalse(c.forms[key]?.isEmpty ?? true, key)
            }
        }
        XCTAssertEqual(
            FormAPI.lookup("Quagga/dialogEditOSPF6Redistribution")?.search,
            "quagga/ospf6settings/search_redistribution")
        XCTAssertEqual(Set(c.pages.map(\.id)).count, c.pages.count)
        for key in c.forms.keys {
            guard let api = FormAPI.lookup(key) else { continue }
            XCTAssertTrue(ReadPolicy.allows(api.route("get"), body: nil), key)
            XCTAssertFalse(ReadPolicy.allows(api.route("set"), body: [:]), key)
            if api.collection { XCTAssertTrue(ReadPolicy.allows(api.search, body: grid(1, "")), key) }
        }
        XCTAssertFalse(ReadPolicy.allows("core/firmware/log/clear", body: [:]))
        XCTAssertFalse(ReadPolicy.allows("diagnostics/log/core/kea/clear", body: [:]))
        XCTAssertFalse(ReadPolicy.allows("firewall/filter/get_rule/../../reboot", body: nil))
        XCTAssertTrue(ReadPolicy.allows("core/firmware/changelog/26.7.11", body: [:]))
        XCTAssertTrue(ReadPolicy.allows("kea/dhcpv6/get_pd_pool/" + UUID().uuidString, body: nil))
    }
    func testNarrowPatch() {
        var plan = EditPlan(original: [
            "rule": ["enabled": "1", "log": "0", "secret": "fixture", "unknown": "dont-send"]
        ])
        plan.edits = ["rule.enabled": "1", "rule.log": "1", "rule.secret": "x"]
        XCTAssertEqual(plan.patch, ["rule": ["log": "1"]])
        XCTAssertFalse(plan.matches(plan.original))
    }
}
