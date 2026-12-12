import OpnGateKit
import SwiftUI
import XCTest

@testable import opngate

private actor InertTransport: Transport {
    var calls = [String]()
    func invalidate() async {}
    func request(_ path: String, body: JSON?) async throws -> JSON {
        calls.append((body == nil ? "GET " : "POST ") + path)
        if path == "diagnostics/firewall/log" { return .array([]) }
        if path == "core/firmware/running" { return ["status": "ready"] }
        if path == "core/firmware/status" { return ["status": "ok"] }
        if path == "core/firmware/info" { return ["package": .array([]), "plugin": .array([])] }
        return ["rows": .array([]), "current": 1, "total": 0]
    }
}
@MainActor final class MountAudit: XCTestCase {
    func testMount() async throws {
        let c = AdminCatalog.shared
        let scene = try XCTUnwrap(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        let window = UIWindow(windowScene: scene)
        let model = Workspace(file: URL.temporaryDirectory.appending(path: UUID().uuidString)) { _ in
            XCTFail("Authentication was requested")
        }
        let t = InertTransport()
        model.select(
            Profile(name: "Test", origin: URL(string: "https://fixture.invalid")!, environment: "Read only"),
            transport: t)
        window.makeKeyAndVisible()
        defer {
            window.isHidden = true
            window.rootViewController = nil
            model.disconnect()
        }
        func mount<V: View>(_ key: String, _ view: V) async throws {
            let host = UIHostingController(rootView: NavigationStack { view }.environment(model))
            window.rootViewController = host
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(100))
            XCTAssertTrue(host.view.window === window, key)
            XCTAssertFalse(host.view.bounds.isEmpty, key)
            XCTAssertFalse(model.canWrite)
            XCTAssertTrue(model.receipts.isEmpty)
            window.rootViewController = nil
        }
        for p in c.pages where p.parts.first != "Power" && p.id != "/index.php?logout" {
            try await mount(p.id, AdminDestination(route: p.id))
        }
        for (pkg, _) in c.plugins.sorted(by: { $0.key < $1.key }) {
            try await mount("plugin:" + pkg, PluginConfigurationView(package: pkg))
        }
        for f in c.forms.keys.sorted() where FormAPI.lookup(f) != nil {
            try await mount("resource:" + f, ResourceView(form: f, title: "Inspection", path: "/"))
        }
        for name in [
            "clients", "runtime", "kea", "receipts", "about", "plugins", "events", "firmware", "Firewall", "Services",
            "System", "VPN", "Interfaces", "Reporting", "Lobby", "Help",
        ] {
            try await mount("shortcut:" + name, AdminDestination(route: name))
        }
        let paths = await t.calls
        XCTAssertGreaterThan(paths.count, 100)
        for m in paths {
            let path = String(m.dropFirst(m.hasPrefix("POST ") ? 5 : 4))
            XCTAssertFalse(
                [
                    "set", "update", "save", "reboot", "apply", "restart", "delete", "reconfigure", "upgrade", "check",
                    "install", "add", "del", "start", "stop", "toggle", "clear",
                ].contains(String(path.split(separator: "/")[2].split(separator: "_")[0])), m)
        }
    }
}
