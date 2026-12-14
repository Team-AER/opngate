import Foundation
import OpnGateKit
import UIKit
import XCTest

@testable import opngate

final class DevicesTests: XCTestCase {
    func testPoolRangeUsesInclusiveCapacityAndExactAddressFamilies() throws {
        let pool = try XCTUnwrap(DHCPPool("10.0.0.100 - 10.0.0.199"))
        XCTAssertEqual(pool.capacity, 100)
        XCTAssertTrue(pool.contains("10.0.0.100"))
        XCTAssertTrue(pool.contains("10.0.0.199"))
        XCTAssertFalse(pool.contains("10.0.0.200"))
        XCTAssertFalse(pool.contains("::ffff:a00:64"))
        XCTAssertEqual(DHCPPool("0.0.0.0/0")?.capacity, 4_294_967_296)
        XCTAssertNil(DHCPPool("10.0.0.2 - 10.0.0.1"))
        XCTAssertNil(DHCPPool("2001:db8::/129"))
        XCTAssertTrue(DHCPPool("2001:db8:1::/64")?.contains("2001:db8:1::abc") == true)
    }

    func testDeviceMergePreservesConflictingInterfacesAndDoesNotInferIdentityFromIP() throws {
        let lease = try XCTUnwrap(
            DeviceObservation(
                [
                    "address": "10.0.0.117", "hostname": "studio-mini", "hwaddr": "02:16:3e:21:7a:04",
                    "if": "igc1", "if_descr": "LAN", "state": 0,
                ], source: .kea4))
        let same = try XCTUnwrap(
            DeviceObservation(
                ["ip": "10.0.0.117", "mac": "02:16:3e:21:7a:04", "intf": "igc1", "intf_description": "LAN"],
                source: .arp))
        let otherInterface = try XCTUnwrap(
            DeviceObservation(
                ["ip_address": "10.0.0.117", "ether_address": "02:16:3e:21:7a:04", "interface_name": "GUEST"],
                source: .hostwatch))
        let otherClient = try XCTUnwrap(
            DeviceObservation(
                ["ip": "10.0.0.117", "mac": "02:16:3e:21:7a:05", "intf": "igc1", "intf_description": "LAN"],
                source: .arp))
        let groups = DeviceGroup.collect([lease, same, otherInterface, otherClient])
        XCTAssertEqual(groups.count, 3)
        XCTAssertEqual(groups.first?.evidence, [same])
        XCTAssertTrue(groups.first?.matches("studio-mini LAN arp") == true)
    }

    func testWireGuardUsesAllowedNetworksAndKeepsPeerEvidenceSeparate() {
        let rows: [JSON] = [
            ["type": "interface", "name": "Studio", "if": "wg0", "endpoint": "51820"],
            [
                "type": "peer", "name": "Remote studio", "if": "wg0", "peer-status": "stale",
                "endpoint": "192.0.2.200:51820", "allowed-ips": "10.0.60.12/32,2001:db8:1200::22/128",
            ],
        ]
        let peers = DeviceObservation.decode(rows, source: .wireGuard)
        XCTAssertEqual(peers.map(\.address), ["10.0.60.12/32", "2001:db8:1200::22/128"])
        XCTAssertTrue(peers.allSatisfy { $0.status == "Stale handshake" && !$0.positive })
    }

    func testReservationPrefillPrefersExplicitSubnetAndHandlesDelegatedPrefix() throws {
        let lease = try XCTUnwrap(
            DeviceObservation(
                [
                    "address": "2001:db8:1300:100::", "type": "IA_PD", "prefix_len": 56, "duid": "00:01:02",
                    "subnet_uuid": "10000000-0000-4000-8000-000000000001",
                ], source: .kea6))
        let scopes: [JSON] = [
            ["uuid": "10000000-0000-4000-8000-000000000001", "subnet": "2001:db8:1200:1::/64"],
            ["uuid": "10000000-0000-4000-8000-000000000002", "subnet": "2001:db8:1300::/48"],
        ]
        let draft = try KeaReservation.prefill(lease, subnets: scopes)
        XCTAssertEqual(draft["prefix"], "2001:db8:1300:100::/56")
        XCTAssertEqual(draft["duid"], "00:01:02")
        XCTAssertEqual(draft["subnet"], scopes[0]["uuid"].text)
        XCTAssertNil(draft["ip_address"])
        XCTAssertThrowsError(try KeaReservation.prefill(lease, subnets: [scopes[1]]))
    }

    func testReservationChecksDuplicateIdentityAndOutOfScopeAddress() throws {
        let scopes: [JSON] = [["uuid": "scope-a", "subnet": "10.0.0.0/24"]]
        let existing: [JSON] = [
            [
                "uuid": "id", "subnet": "scope-a", "ip_address": "10.0.0.117",
                "hw_address": "02:16:3e:21:7a:04",
            ]
        ]
        let patch: JSON = ["subnet": "scope-a", "ip_address": "10.0.0.118", "hw_address": "02:16:3E:21:7A:04"]
        XCTAssertThrowsError(
            try KeaReservation.validate(patch, family: .v4, records: existing, subnets: scopes, recordID: nil))
        XCTAssertNoThrow(
            try KeaReservation.validate(patch, family: .v4, records: existing, subnets: scopes, recordID: "id"))
        var invalid = patch
        invalid["ip_address"] = "10.0.1.118"
        XCTAssertThrowsError(
            try KeaReservation.validate(invalid, family: .v4, records: [], subnets: scopes, recordID: nil))
    }

    func testRenewalRequiresNewClientTransactionAndReservationMatch() throws {
        let applied = Date.now.addingTimeInterval(-60)
        let reservation: JSON = ["ip_address": "10.0.0.117", "hw_address": "02:16:3e:21:7a:04"]
        let target = KeaRenewal(family: .v4, reservation: reservation, previous: nil)
        var row: JSON = [
            "address": "10.0.0.117", "state": 0, "hwaddr": "02:16:3e:21:7a:04", "lease_type": "static",
            "valid_lifetime": 3600, "expire": .number(applied.addingTimeInterval(3599).timeIntervalSince1970),
        ]
        XCTAssertFalse(target.matches(try XCTUnwrap(DeviceObservation(row, source: .kea4)), after: applied))
        row["expire"] = .number(applied.addingTimeInterval(3601).timeIntervalSince1970)
        XCTAssertTrue(target.matches(try XCTUnwrap(DeviceObservation(row, source: .kea4)), after: applied))
        row["lease_type"] = "dynamic"
        XCTAssertFalse(target.matches(try XCTUnwrap(DeviceObservation(row, source: .kea4)), after: applied))
    }

    func testCSVPreviewResolvesSubnetAndRejectsConflicts() throws {
        let scopes: [JSON] = [["uuid": "scope-a", "subnet": "10.0.0.0/24"]]
        let header = "ip_address;hw_address;description"
        let raw = header + "\r\n" + #"10.0.0.117;02:16:3e:21:7a:04;"Lab; ""spare""""# + "\r\n"
        let preview = try KeaCSV.read(raw, family: .v4, scopes: scopes, existing: [])
        let row = try XCTUnwrap(preview.records.first)
        XCTAssertEqual(row["description"].text, #"Lab; "spare""#)
        XCTAssertEqual(row["subnet"].text, "scope-a")
        XCTAssertThrowsError(try KeaCSV.read(raw, family: .v4, scopes: scopes, existing: preview.records))
        let exported = KeaCSV.export(preview.records, columns: preview.columns)
        XCTAssertEqual(try KeaCSV.read(exported, family: .v4, scopes: scopes, existing: []).records, preview.records)
    }

    func testFirewallLogParsesTypedFieldsAndDeduplicates() throws {
        let row: JSON = [
            "__digest__": "demo", "action": "block", "interface": "igc1", "dir": "in", "protoname": "tcp",
            "src": "2001:db8::1", "srcport": "49152", "dst": "2001:db8::2", "dstport": "443",
            "rid": "0", "label": "",
        ]
        let events = try FirewallLogEvent.parse([row, row])
        let event = try XCTUnwrap(events.first)
        XCTAssertEqual(events.count, 1)
        XCTAssertEqual(event.from, "[2001:db8::1]:49152")
        XCTAssertEqual(event.to, "[2001:db8::2]:443")
        XCTAssertTrue(event.matches("block igc1 443"))
        XCTAssertFalse(event.candidate)
        XCTAssertThrowsError(try FirewallLogEvent.parse(["error": "unavailable"]))
    }
}

private actor ReservationFixture: FixtureTransport {
    let rows: [JSON]
    init(_ rows: [JSON]) { self.rows = rows }
    func invalidate() {}
    func request(_ path: String, body: JSON?) async throws -> JSON {
        switch path {
        case "kea/dhcpv4/search_subnet":
            return ["rows": [["uuid": "lan", "subnet": "192.0.2.0/24"]]]
        case "kea/dhcpv4/search_reservation":
            return ["rows": .array(rows)]
        default:
            guard let row = rows.first(where: { path == "kea/dhcpv4/get_reservation/" + $0["uuid"].text }) else {
                throw OperationError.invalid
            }
            return ["reservation": row]
        }
    }
}

extension DevicesTests {
    func testReservationChoosesOneIdentifierPerFamily() throws {
        let scopes: [JSON] = [["uuid": "lan", "subnet": "192.0.2.0/24"]]
        let lease: JSON = [
            "address": "192.0.2.12", "subnet_uuid": "lan", "hwaddr": "00:aa:bb:cc:dd:ee",
            "client_id": "ff:aa", "duid": "01:ff",
        ]
        let v4 = try KeaReservation.prefill(XCTUnwrap(DeviceObservation(lease, source: .kea4)), subnets: scopes)
        XCTAssertEqual(v4["hw_address"], lease["hwaddr"].text)
        XCTAssertNil(v4["client_id"])
        let v6 = try KeaReservation.prefill(XCTUnwrap(DeviceObservation(lease, source: .kea6)), subnets: scopes)
        XCTAssertNil(v6["hw_address"])
        XCTAssertEqual(v6["duid"], "01:ff")
        XCTAssertThrowsError(
            try KeaReservation.validate(
                ["hw_address": "00:aa:bb:cc:dd:ee", "client_id": "ff:aa", "subnet": "lan"],
                family: .v4, records: [], subnets: scopes, recordID: nil))
    }

    func testLeaseOccupancyAndStaleSelection() throws {
        let first: JSON = ["address": "192.0.2.21", "state": 0, "hwaddr": "02:aa:bb:cc:dd:ff"]
        let second: JSON = ["address": "192.0.2.22", "state": 0, "hwaddr": "02:aa:bb:cc:dd:fe"]
        let leases = DeviceObservation.decode([first, second], source: .kea4)
        var draft: JSON = ["ip_address": "192.0.2.21", "hw_address": "02-AA-BB-CC-DD-FF"]
        XCTAssertNoThrow(try KeaReservation.checkOccupancy(draft, leases: leases, seed: leases[0]))
        draft["ip_address"] = "192.0.2.22"
        XCTAssertThrowsError(try KeaReservation.checkOccupancy(draft, leases: leases, seed: leases[0]))
        draft["ip_address"] = "192.0.2.23"
        XCTAssertNoThrow(try KeaReservation.checkOccupancy(draft, leases: leases, seed: leases[0]))
        XCTAssertThrowsError(try KeaReservation.checkOccupancy(draft, leases: [leases[1]], seed: leases[0]))
    }

    func testIPv6PrefixConflictAndScope() throws {
        let scopes: [JSON] = [["uuid": "lan", "subnet": "2001:db8::/32"]]
        var draft: JSON = ["subnet": "lan", "prefix": "2001:db8:2::/48", "duid": "01:ab"]
        let leases = DeviceObservation.decode(
            [
                ["address": "2001:db8:2:3::", "type": "IA_PD", "prefix_len": 64, "state": 0, "duid": "01:aa"]
            ], source: .kea6)
        XCTAssertThrowsError(try KeaReservation.checkOccupancy(draft, leases: leases, seed: nil))
        XCTAssertNoThrow(try KeaReservation.validate(draft, family: .v6, records: [], subnets: scopes, recordID: nil))
        draft["prefix"] = "2001:db9::/48"
        XCTAssertThrowsError(
            try KeaReservation.validate(draft, family: .v6, records: [], subnets: scopes, recordID: nil))
    }

    func testNumericOrderingAndUnknownExpiration() {
        let rows = DeviceObservation.decode(
            [
                ["address": "192.0.2.10", "expire": 200],
                ["address": "192.0.2.2"],
                ["address": "192.0.2.40", "expire": 100],
            ], source: .kea4)
        XCTAssertEqual(LeaseOrder.address.ordered(rows), [rows[1], rows[0], rows[2]])
        XCTAssertEqual(LeaseOrder.expiry.ordered(rows), [rows[2], rows[0], rows[1]])
    }

    @MainActor func testFindReservationByScopeAndClientEvenAfterAddressChange() async throws {
        let workspace = Workspace(file: URL.temporaryDirectory.appending(path: UUID().uuidString))
        let profile = Profile(
            name: "Lab", origin: URL(string: "https://lab.invalid")!, environment: "Fixture", allowsChanges: true)
        let lease = try XCTUnwrap(
            DeviceObservation(
                ["address": "192.0.2.21", "subnet_uuid": "lan", "hwaddr": "02:aa:bb:cc:dd:ff", "state": 0],
                source: .kea4))
        let row: JSON = [
            "uuid": .string(UUID().uuidString), "hw_address": "02-AA-BB-CC-DD-FF",
            "subnet": ["lan": ["selected": "1"]], "ip_address": "192.0.2.92",
        ]
        var other = row
        other["uuid"] = .string(UUID().uuidString)
        other["subnet"] = "guest"
        workspace.select(profile, transport: ReservationFixture([other, row]))
        let edit = try await KeaReservation.editor(for: lease, workspace: workspace)
        XCTAssertEqual(edit.recordID, row["uuid"].text)
        workspace.select(profile, transport: ReservationFixture([other]))
        let create = try await KeaReservation.editor(for: lease, workspace: workspace)
        XCTAssertNil(create.recordID)
        other["subnet"] = "lan"
        workspace.select(profile, transport: ReservationFixture([row, other]))
        do {
            _ = try await KeaReservation.editor(for: lease, workspace: workspace)
            XCTFail("Ambiguous reservations must not be selected")
        } catch DHCPFailure.invalid {}
        XCTAssertTrue(workspace.receipts.isEmpty)
    }
}

extension DevicesTests {
    @MainActor func testClipboardContainsOnlyTheUnformattedValue() {
        let board = UIPasteboard.withUniqueName()
        defer { UIPasteboard.remove(withName: board.name) }
        for text in ["192.0.2.21", "02:42:ac:11:00:40", "[2001:db8::7]:443", "2001:db8::/56"] {
            LocalClipboard.copy(text, label: "Fixture", into: board)
            XCTAssertEqual(board.string, text)
            XCTAssertEqual(board.numberOfItems, 1)
        }
    }

    func testDnsmasqDraftUsesOnlyTheSelectedClient() throws {
        let lease = try XCTUnwrap(
            DeviceObservation(
                [
                    "address": "192.0.2.2", "hostname": "client.studio.invalid",
                    "hwaddr": "02:aa:bb:cc:dd:ee", "client_id": "01:ff",
                ], source: .dnsmasq))
        XCTAssertEqual(
            lease.hostDraft,
            [
                "host.ip": "192.0.2.2", "host.host": "client", "host.domain": "studio.invalid",
                "host.hwaddr": "02:aa:bb:cc:dd:ee",
            ])
    }

    func testInvestigationMatchesWholeIPIncludingIPv6Aliases() throws {
        let event = try XCTUnwrap(
            FirewallLogEvent([
                "__digest__": "fixture", "action": "pass", "src": "192.0.2.21", "dst": "2001:db8::2",
            ]))
        XCTAssertFalse(event.matches("192.0.2.2"))
        XCTAssertTrue(event.matches("pass 2001:0db8:0:0:0:0:0:2"))
        let lease = try XCTUnwrap(DeviceObservation(["address": "192.0.2.21"], source: .kea4))
        XCTAssertFalse(DeviceGroup(primary: lease).matches("192.0.2.2"))
        XCTAssertTrue(DeviceGroup(primary: lease).matches("192.0.2.21"))
    }
}
