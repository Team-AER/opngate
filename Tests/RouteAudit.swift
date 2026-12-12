import OpnGateKit
import XCTest

@testable import opngate

@MainActor final class RouteAudit: XCTestCase {
    func testCatalogRoutes() async throws {
        let c = AdminCatalog.shared
        XCTAssertEqual(Set(c.pages.map(\.id)).count, c.pages.count)
        let uuid = "E169C41B-2D12-4A19-A0A1-EF766AEEB767"
        var seen = Set<String>()
        func check(_ name: String, _ path: String, _ body: JSON? = nil, _ expected: Bool = true) {
            let accepted = ReadPolicy.allows(path, body: body)
            XCTAssertEqual(accepted, expected, name + " " + path)
            if expected { XCTAssertNoThrow(try HTTPSOrigin("router.invalid:8443").apiURL(for: path)) }
        }
        for p in c.pages.sorted(by: { $0.id < $1.id }) {
            if let r = StatusReport.forPage(p.id) { check(p.id, r.path, r.grid ? grid(1, "") : nil) }
        }
        for (k, v) in StatusReport.grids.sorted(by: { $0.key < $1.key }) { check(k, v, grid(1, "")) }
        for (k, v) in StatusReport.gets.sorted(by: { $0.key < $1.key }) { check(k, v) }
        for d in DeviceSource.allCases { check("device: " + d.rawValue, d.path) }
        for k in c.forms.keys.sorted() {
            guard let api = FormAPI.lookup(k) else { continue }
            if api.collection { check(k, api.search, grid(1, "")) }
            check(k, api.route("get", id: api.collection ? uuid : nil))
            for verb in ["add", "set", "del", "toggle"] {
                let p = api.route(verb, id: api.collection && verb != "add" ? uuid : nil)
                check(k, p, [:], false)
                check(k, p, nil, false)
            }
            if let apply = api.apply, seen.insert(apply).inserted {
                check(k, apply, [:], false)
                check(k, apply, nil, false)
            }
        }
        for f in DHCPFamily.allCases {
            for kind: KeaCollection in [.subnet, .reservation, .option, .peer, .pdPool, .settings, .agent, .ddns] {
                if kind == .pdPool && f == .v4 { continue }
                if !kind.singleton { check("Kea", kind.endpoint("search", f)) }
                check("Kea", kind.endpoint("get", f, id: kind.singleton ? nil : uuid))
                check("Kea", kind.endpoint("set", f), [:], false)
            }
        }
    }
}
