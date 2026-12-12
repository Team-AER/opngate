import Foundation
import OpnGateKit
import XCTest

@testable import opngate

final class ConnectionTests: XCTestCase {
    func testHTTPSOriginPreservesCustomPortAndIPv6() throws {
        let host = try HTTPSOrigin("  https://FIREWALL.example.:8443/  ")
        XCTAssertEqual(host.url.absoluteString, "https://firewall.example:8443")
        XCTAssertTrue(host.contains(URL(string: "https://firewall.example:8443/api/core/service/search")))
        XCTAssertFalse(host.contains(URL(string: "https://firewall.example/api/core/service/search")))
        XCTAssertFalse(host.contains(URL(string: "https://another.example:8443/api/core/service/search")))
        XCTAssertEqual(try HTTPSOrigin("[2001:db8::1]:8443").url.absoluteString, "https://[2001:db8::1]:8443")
    }

    func testOriginRejectsNonHTTPSAndUnexpectedComponents() {
        for address in [
            "http://firewall.example", "https://x:y@firewall.example", "site.example/path",
            "firewall.example?", "firewall.example#", "firewall.example:0", "firewall.example:65536",
            "https://firewall.example:/", "https://%65xample.invalid", "https://firewall.example\\other.example",
            "https://firewall.example:bogus", "https://[not-ipv6]", "https://fire wall.example",
        ] {
            XCTAssertThrowsError(try HTTPSOrigin(address))
        }
    }

    func testAPIRouteEncodesSegmentsAndRejectsTraversal() throws {
        let origin = try HTTPSOrigin("firewall.example:8443")
        let url = try origin.apiURL(for: "interfaces/overview/get_interface/vlan:26+")
        XCTAssertEqual(
            url.absoluteString, "https://firewall.example:8443/api/interfaces/overview/get_interface/vlan%3A26%2B")
        for route in [
            "/core/service/search", "api/core/service/search", "core//search", "core/service/..",
            "core/service/%2e%2e", "core/service/search?rowCount=10", "core/service/search#fragment",
        ] {
            XCTAssertThrowsError(try origin.apiURL(for: route))
        }
    }

    func testKeyImportMatchesGeneratedFormat() throws {
        let pair = try APICredentials(contents: Data("\u{FEFF}key=fixture-key=\r\nsecret=fixture-secret==\r\n".utf8))
        XCTAssertEqual(pair, try APICredentials(key: "fixture-key=", secret: "fixture-secret=="))
        for fixture in [
            "key=\nsecret=fixture\n", "key=a\nkey=b\nsecret=c", "key=a", "key=:a\nsecret=b",
            "key=a\nsecret=b\nextra=c", "key=a\nsecret=b\u{0000}",
        ] {
            XCTAssertThrowsError(try APICredentials(contents: Data(fixture.utf8)))
        }
    }

    func testIdentityRequiresOPNsenseShapeAndDetectsChangedName() throws {
        let version: JSON = ["name": "test-node.example", "versions": ["OPNsense 26.7.11-amd64"]]
        let identity = try FirewallIdentity(response: version)
        let profile = Profile(name: "Test", origin: try HTTPSOrigin("test-node.example").url, environment: "Lab")
        XCTAssertNoThrow(try SavedConnection(profile: profile, verifiedName: "test-node.example").verify(identity))
        XCTAssertThrowsError(
            try SavedConnection(profile: profile, verifiedName: "different-node.example").verify(identity)
        ) {
            XCTAssertEqual($0 as? ConnectionError, .identityChanged)
        }
        XCTAssertThrowsError(try FirewallIdentity(response: ["status": "ok"]))
        XCTAssertThrowsError(
            try FirewallIdentity(response: ["name": "test-node.example", "versions": ["Unrecognized 1.0"]]))
    }

    func testAPIStatusDistinguishesCredentialsPermissionsAndRedirects() throws {
        XCTAssertNoThrow(try HTTPSClient.check(200))
        for (status, expected) in [
            (301, ConnectionError.redirect), (401, .credentialsRejected), (403, .denied),
            (404, .unknownRoute), (429, .rateLimited), (503, .unavailableProvider),
        ] {
            XCTAssertThrowsError(try HTTPSClient.check(status)) { XCTAssertEqual($0 as? ConnectionError, expected) }
        }
    }

    func testDeviceOnlyProfileRecordCanBeListedRotatedAndRemoved() throws {
        let store = ProfileStore(service: "opngate.test.\(UUID().uuidString)")
        let profile = Profile(name: "Test", origin: try HTTPSOrigin("firewall.example:8443").url, environment: "Lab")
        let record = SavedConnection(profile: profile, verifiedName: "test-node.example")
        let first = try APICredentials(key: "key-fixture-a", secret: "secret-fixture-a")
        let next = try APICredentials(key: "key-fixture-b", secret: "secret-fixture-b")
        defer { try? store.remove(profile.id) }
        XCTAssertEqual(try store.list(), [])
        try store.add(record, credentials: first)
        XCTAssertEqual(try store.list(), [record])
        XCTAssertEqual(try store.credentials(for: profile.id), first)
        try store.rotate(profile.id, credentials: next)
        var updated = record
        updated.profile.allowsChanges = true
        try store.update(updated)
        XCTAssertEqual(try store.list(), [updated])
        XCTAssertEqual(try store.credentials(for: profile.id), next)
        try store.remove(profile.id)
        XCTAssertEqual(try store.list(), [])
        XCTAssertThrowsError(try store.credentials(for: profile.id))
    }
}

extension ConnectionTests {
    func testRuntimeActionsRequireKnownUnlockedServiceAndValidState() throws {
        let kea: JSON = ["id": "kea-dhcp/v4", "name": "kea-dhcp", "locked": 0, "running": "1"]
        XCTAssertEqual(RuntimeService(json: kea)?.allowedActions, [.restart, .stop])
        let stopped: JSON = ["id": "unbound", "name": "unbound", "locked": false, "running": 0]
        XCTAssertEqual(RuntimeService(json: stopped)?.allowedActions, [.start])
        for unsafeService: JSON in [
            ["id": "kea-dhcp/v4", "name": "other", "locked": 0, "running": 1],
            ["id": "kea-dhcp/v4", "name": "kea-dhcp", "locked": 1, "running": 1],
            ["id": "kea-dhcp/v4", "name": "kea-dhcp", "running": 1],
            ["id": "webgui", "name": "webgui", "locked": 0, "running": 1],
        ] {
            XCTAssertEqual(RuntimeService(json: unsafeService)?.allowedActions, [])
        }
    }

    func testHealthArchivesValidateDiscoveredIDsAndPreserveMissingSamples() throws {
        let archive: JSON = [
            "result": "ok", "data": ["system": ["memory", "../navigation"], "traffic": ["wan"]],
            "interfaces": ["wan": ["descr": "Transit"]],
        ]
        let choices = try HealthReportChoice.decode(archive)
        XCTAssertEqual(choices.map(\.id), ["memory-system", "wan-traffic"])
        XCTAssertEqual(choices.last?.label, "Traffic · Transit")
        let timeline: JSON = [
            "title": "Memory", "field_scales": ["used": 2], "field_units": ["used": "bytes"],
            "set": [
                "data": [
                    [
                        "key": "used",
                        "values": [
                            [1_800_000_000_000, 42],
                            [1_800_000_060_000, .null], [1_800_000_120_000, 43],
                        ],
                    ]
                ]
            ],
        ]
        let series = try XCTUnwrap(HealthReportChoice.series(timeline).first)
        XCTAssertEqual(series.unit, "bytes")
        XCTAssertEqual(series.samples.map(\.value), [84, nil, 86])
        XCTAssertEqual(series.samples.first?.date.timeIntervalSince1970, 1_800_000_000)
        XCTAssertEqual(series.segments().map(\.count), [1, 1])
    }

    func testReportingCodecsUseCorrectTimeUnitsAndPreserveMissingCounters() throws {
        let insight: JSON = [
            ["key": "em0,in", "interface": "WAN", "direction": "in", "values": [[1_800_000_000_000, 1000]]]
        ]
        let dns: JSON = ["1800000000": ["total": 10, "blocked": 2]]
        let netflow: JSON = ["netflow_1": ["if": "em0", "DstIPaddresses": "21", "Pkts": 8_021]]
        let traffic = try XCTUnwrap(insightSeries(insight).first)
        let queries = try dnsReportSeries(dns)
        let cache = try XCTUnwrap(NetFlowCacheRow.decode(netflow).first)
        XCTAssertEqual(traffic.label, "WAN · Inbound")
        XCTAssertEqual(traffic.unit, "bit/s")
        XCTAssertEqual(queries.map(\.id), ["total", "blocked"])
        XCTAssertEqual(traffic.samples.first?.date, queries.first?.samples.first?.date)
        XCTAssertEqual(cache.destinations, 21)
        XCTAssertNil(cache.sources)
        XCTAssertEqual(cache.packets, 8_021)
    }
}

extension ConnectionTests {
    func testFirewallStatisticsSectionsUseExactEndpointsAndExpectedResponseEnvelopes() throws {
        XCTAssertEqual(
            FirewallStatisticsSection.allCases.map(\.path),
            ["info", "memory", "timeouts", "interfaces", "rules"].map { "diagnostics/firewall/pf_statistics/" + $0 })
        let info = try FirewallStatisticsSection.info.records([
            "info": ["state-table": ["current-entries": ["total": 348, "rate": 1]], "uptime": "Enabled for 4 days"]
        ])
        XCTAssertEqual(info.first?.rows.first?.label, "State table")
        XCTAssertEqual(info.first?.rows.first?.value["current-entries"]["total"], 348)
        let memory = try FirewallStatisticsSection.memory.records(["memory": ["states": 400_000]])
        XCTAssertEqual(memory.first?.rows.first?.value, 400_000)
        let timeouts = try FirewallStatisticsSection.timeouts.records(["timeouts": ["tcp.first": "120s"]])
        XCTAssertEqual(timeouts.first?.rows.first?.value, "120s")
        let interfaces = try FirewallStatisticsSection.interfaces.records(["interfaces": ["igc0": ["references": 5]]])
        XCTAssertEqual(interfaces.first?.rows.first?.label, "igc0")
        let rule = "@5 block in on igc0 all"
        let rules = try FirewallStatisticsSection.rules.records([
            "rules": ["filter rules": [rule: ["packets": 60]], "nat rules": [:]]
        ])
        XCTAssertEqual(rules.map(\.title), ["Filter rules", "NAT rules"])
        XCTAssertEqual(rules.first?.rows.first?.label, rule)
        XCTAssertEqual(rules.first?.rows.first?.value["packets"], 60)
        XCTAssertTrue(try FirewallStatisticsSection.rules.records(["rules": []]).isEmpty)
        XCTAssertThrowsError(try FirewallStatisticsSection.info.records(["result": "failed"]))
    }

    func testMonitDistinguishesDaemonStateAndUnavailableServiceDetails() throws {
        for state in [MonitDaemonStatus.disabled, .stopped, .unknown, .running] {
            XCTAssertEqual(try MonitDaemonStatus(response: ["status": .string(state.rawValue)]), state)
        }
        XCTAssertThrowsError(try MonitDaemonStatus(response: ["result": "failed"]))
        XCTAssertThrowsError(try MonitStatusReport(response: ["result": "failed", "status": "Fixture failure"])) {
            XCTAssertEqual($0 as? MonitStatusReport.Failure, .serviceReportUnavailable)
        }
        XCTAssertThrowsError(try MonitStatusReport(response: ["result": "ok", "status": false]))
        let empty = try MonitStatusReport(response: ["result": "ok", "status": ["server": ["version": "5.35.2"]]])
        XCTAssertEqual(empty.version, "5.35.2")
        XCTAssertTrue(empty.checks.isEmpty)
    }

    func testMonitAcceptsSingleAndMultipleServiceChecksWithAccurateHealth() throws {
        let dns: JSON = ["name": "dns", "monitor": "1", "status": "0", "@attributes": ["type": "3"]]
        let singleton = try MonitStatusReport(response: ["result": "ok", "status": ["service": dns]])
        XCTAssertEqual(singleton.checks.first?.name, "dns")
        XCTAssertEqual(singleton.checks.first?.kind, "Process")
        XCTAssertEqual(singleton.checks.first?.health, .healthy)
        let many = try MonitStatusReport(response: [
            "result": "ok",
            "status": [
                "service": [
                    dns,
                    ["name": "gateway", "monitor": 1, "status": "16384"],
                    ["name": "paused", "monitor": 0, "status": 0],
                    ["name": "initializing", "monitor": 2, "status": 0],
                    ["name": "unknown", "monitor": 1],
                ]
            ],
        ])
        XCTAssertEqual(
            many.checks.map(\.health), [.healthy, .issue(16_384), .unmonitored, .otherMonitorState(2), .unknown])
    }

    func testActivityAndNetstatReportsExposeMeaningfulRowsWithoutArguments() throws {
        let activity = try DiagnosticGroup.activity([
            "headers": ["load averages 0.42, 0.21, 0.19"],
            "details": [
                ["COMMAND": "/usr/local/sbin/unbound --fixture-secret", "PID": "73", "WCPU": "2.15%", "RES": "24M"]
            ],
        ])
        XCTAssertEqual(activity.map(\.title), ["System summary", "Processes"])
        let process = try XCTUnwrap(activity.last?.rows.first)
        XCTAssertEqual(process.label, "unbound")
        XCTAssertEqual(
            RecordPresentation.summary(process.value, excluding: "unbound"),
            ["PID 73", "Weighted CPU 2.15%", "Resident memory 24M"])
        XCTAssertFalse(RecordPresentation.matches("fixture-secret", in: process))
        XCTAssertThrowsError(try DiagnosticGroup.activity(["result": "failed"]))

        let endpoint = "tcp4/[192.0.2.2:22-192.0.2.42:49324]"
        let sockets = try DiagnosticGroup.netstat(
            [
                "statistics": [
                    "Active Internet connections": .object([
                        endpoint: ["local": ["address": "192.0.2.2"], "remote": ["address": "192.0.2.42"]]
                    ])
                ]
            ], path: "diagnostics/interface/get_socket_statistics")
        let socket = try XCTUnwrap(sockets.first?.rows.first)
        XCTAssertEqual(sockets.first?.title, "Active Internet connections")
        XCTAssertEqual(socket.label, endpoint)
        XCTAssertTrue(RecordPresentation.matches("192.0.2.42", in: socket))
        XCTAssertTrue(RecordPresentation.matches("address", in: socket))
        let protocols = try DiagnosticGroup.netstat(
            [
                "statistics": ["tcp": ["packets-received": 0]]
            ], path: "diagnostics/interface/get_protocol_statistics")
        XCTAssertEqual(protocols.first?.rows.first?.label, "TCP")
        let tcp = try XCTUnwrap(protocols.first?.rows.first)
        XCTAssertEqual(RecordPresentation.summary(tcp.value, excluding: "TCP"), ["Packets received 0"])
    }
}
