import OpnGateKit
import XCTest

@testable import opngate

@MainActor final class MonitoringTests: XCTestCase {
    func testOnlyRecognizedVisibleFields() throws {
        let source = """
            <html><body><form>
            <input name="enable" type=checkbox checked>
            <input name="standalone" type=checkbox>
            <input name="username" value="private">
            <input name="password" type=password value="private">
            <input name="host" type=hidden value="private">
            <input name="host" type=text value="foo&amp;bar">
            <script>document.write('<input name="host" value="private">')</script>
            </form></body></html>
            """
        let s = try LegacySnapshot.parse(Data(source.utf8), for: .openDNS)
        XCTAssertEqual(s.facts.map(\.value), ["On", "Off", "foo&bar"])
        XCTAssertThrowsError(try LegacySnapshot.parse(Data(source.utf8), for: .gps))
        XCTAssertThrowsError(try LegacySnapshot.parse(Data(repeating: 1, count: 2_097_153), for: .ppp))
        XCTAssertNil(LegacyPage(rawValue: "/system_authservers.php?act=del"))
        XCTAssertNil(LegacyPage(rawValue: "/diag_backup.php"))
        XCTAssertNil(LegacyPage(rawValue: "//example.org"))
    }
    func testSelectedOptionsAndNestedCells() throws {
        let page = """
            <select name="interface[]" multiple><option>off</option><option selected>LAN</option><option selected>WAN</option></select>
            <input name="timeservers_host[]" value="clock.local">
            """
        XCTAssertEqual(
            try LegacySnapshot.parse(Data(page.utf8), for: .ntp).facts.map(\.value), ["LAN, WAN", "clock.local"])
        let table = """
            <table class="table table-striped"><thead><tr><td>Name</td><td>Time</td><td>Description</td><td></td></tr></thead>
            <tbody><tr><td>Office</td><td><table><tr><td>Sat</td><td>10–11</td></tr></table></td>
            <td>Weekends</td><td><a>Delete</a></td></tr></tbody></table>
            """
        let result = try LegacySnapshot.parse(Data(table.utf8), for: .schedules)
        XCTAssertEqual(result.records.first?.map(\.value), ["Office", "Sat 10–11", "Weekends"])
    }
    func testCatalogAndBlockedActions() {
        let pages = Set(AdminCatalog.shared.pages.map(\.id))
        for p in RestrictedPage.allCases {
            XCTAssertTrue(pages.contains(p.rawValue))
            for related in p.related { XCTAssertTrue(pages.contains(related), related) }
        }
        for p in LegacyPage.allCases { XCTAssertTrue(pages.contains(p.rawValue)) }
        for p in InventoryPage.allCases {
            XCTAssertTrue(pages.contains(p.rawValue))
            XCTAssertTrue(ReadPolicy.allows(p.path, body: p.paged ? grid(1, "") : nil))
            XCTAssertFalse(ReadPolicy.allows(p.path, body: ["start": "true"]))
        }
        for path in [
            "diagnostics/packet_capture/start", "diagnostics/packet_capture/download", "ipsec/key_pairs/gen_key_pair",
            "openvpn/export/download", "captiveportal/voucher/generate_vouchers",
            "diagnostics/dns_diagnostics/dns_query",
        ] {
            XCTAssertFalse(ReadPolicy.allows(path, body: nil))
            XCTAssertFalse(ReadPolicy.allows(path, body: [:]))
        }
    }
    func testProjectionDiscardsKeyMaterial() throws {
        let grid: JSON = [
            "total": 1,
            "rows": [
                ["name": "Office", "ident": "peer.lan", "privateKey": "secret", "Key": "secret", "publicKey": "secret"]
            ],
        ]
        XCTAssertEqual(try InventoryPage.keyPairs.project(grid).rows.first?.map(\.value), ["Office"])
        XCTAssertEqual(try InventoryPage.shared.project(grid).rows.first?.map(\.value), ["peer.lan"])
        XCTAssertThrowsError(try InventoryPage.capture.project(["status": "failed"]))
        XCTAssertEqual(try InventoryPage.vouchers.project(["staff", "guest"]).total, 2)
        XCTAssertEqual(
            try InventoryPage.exports.project(["abc": ["name": "Lab", "token": "secret"]]).rows.first?.map(\.value),
            ["Lab"])
    }
}
