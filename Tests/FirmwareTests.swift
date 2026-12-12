import OpnGateKit
import XCTest

@testable import opngate

final class FirmwareTests: XCTestCase {
    func testUsesExplicitOfferedTargetAndRecognizesRemoval() throws {
        let response: JSON = [
            "status": "update", "product_target": "opnsense", "last_check": "recent", "status_reboot": "1",
            "product": ["product_latest": "98.9"],
            "upgrade_packages": [
                ["name": "opnsense", "new_version": "26.7.12", "current_version": "26.7.11", "repository": "OPNsense"]
            ],
            "remove_packages": [["name": "os-test", "version": "2.4", "repository": "OPNsense"]],
        ]
        let offer = try XCTUnwrap(FirmwareOffer(response))
        XCTAssertEqual(offer.target, "26.7.12")
        XCTAssertTrue(offer.reboot)
        XCTAssertEqual(offer.changes.first { $0.name == "os-test" }?.removed, true)
        var changed = response
        changed["last_check"] = "later"
        XCTAssertNotEqual(offer, FirmwareOffer(changed))
        XCTAssertNil(FirmwareOffer(["status": "none", "product": ["product_latest": "99.1"]]))
    }

    func testMajorUpgradeRequiresAnExplicitTarget() throws {
        let response: JSON = [
            "status": "upgrade", "product": ["product_latest": "27.1"],
            "upgrade_sets": [["name": "base", "new_version": "27.1"]],
        ]
        let unknown = try XCTUnwrap(FirmwareOffer(response))
        XCTAssertNil(unknown.target)
        XCTAssertTrue(unknown.reboot)
        var identified = response
        identified["upgrade_major_version"] = "27.1"
        XCTAssertEqual(FirmwareOffer(identified)?.target, "27.1")
    }

    func testReconciliationExcludesOtherCatalogs() async {
        await MainActor.run {
            let standard = FirmwarePackage(raw: [
                "name": "os-frr", "repository": "OPNsense", "tier": "2", "provided": "1", "configured": "1",
            ])
            let impostor = FirmwarePackage(raw: [
                "name": "os-local", "repository": "Custom", "tier": "1", "provided": "1", "configured": "1",
            ])
            let tierThree = FirmwarePackage(raw: [
                "name": "os-test", "repository": "OPNsense", "tier": "3", "provided": "1", "configured": "1",
            ])
            XCTAssertTrue(standard.standard)
            XCTAssertFalse(impostor.standard)
            XCTAssertFalse(tierThree.standard)
            XCTAssertTrue(FirmwareModel.reconcileAllowed(.syncPlugins, rows: [standard]))
            XCTAssertFalse(FirmwareModel.reconcileAllowed(.syncPlugins, rows: [standard, impostor]))
        }
    }

    func testLogRecognitionRejectsOldOrUnrelatedOperation() {
        let old = "***GOT REQUEST TO INSTALL***\nInstalling os-frr\n***DONE***"
        let safety = safetyBaseline()
        let job = FirmwareJob(
            id: UUID(), profileID: UUID(), started: Date(), operation: .install,
            package: "os-frr", expectedPackageVersion: "1.50", offer: nil, baseline: safety,
            priorLog: firmwareDigest(old), priorCheck: "", mayReboot: false, phase: .acknowledgmentUnknown)
        XCTAssertFalse(job.recognizes(old))
        XCTAssertFalse(job.recognizes("***GOT REQUEST TO INSTALL***\nInstalling os-frr-devel\n***DONE***"))
        XCTAssertFalse(job.recognizes("***GOT REQUEST TO REMOVE***\nRemoving os-frr\n***DONE***"))
        XCTAssertTrue(job.recognizes("***GOT REQUEST TO INSTALL***\nInstalling os-frr 1.50"))
    }

    func testPostchecksKeepDegradedWANAndDNSVisible() {
        let baseline = safetyBaseline()
        let degraded = FirmwareSafety(
            node: baseline.node, architecture: baseline.architecture, edition: baseline.edition, build: "26.7.12",
            boot: "new",
            services: ["unbound": "stopped"], gateways: ["WAN": "loss"], roles: ["1": "INIT"], extensions: [],
            expectedPlugins: [], hardware: "")
        let findings = firmwarePostchecks(before: baseline, after: degraded, offer: nil, packages: [])
        XCTAssertTrue(findings.contains { $0.contains("unbound") })
        XCTAssertTrue(findings.contains { $0.contains("WAN") })
        XCTAssertTrue(findings.contains { $0.contains("CARP") })
        XCTAssertTrue(findings.contains { $0.contains("os-frr") })
        XCTAssertEqual(firmwareGatewayState(["status": "none", "loss": "0.0 %", "monitor": "192.0.2.1"]), "online")
        XCTAssertEqual(firmwareGatewayState(["status": "none", "loss": "~", "monitor": "~"]), "none")
    }

    func testMarkupAndSecretsAreSanitized() {
        let sample =
            "<p>Release ready</p><script>evil()</script> https://user:pass@example.invalid/token password=secret"
        let cleaned = firmwarePlain(sample)
        XCTAssertTrue(cleaned.contains("Release ready"))
        XCTAssertFalse(cleaned.contains("evil"))
        XCTAssertFalse(cleaned.contains("user:pass"))
        XCTAssertFalse(cleaned.contains("secret"))
        XCTAssertFalse(firmwareSegment("../../etc/passwd"))
    }

    private func safetyBaseline() -> FirmwareSafety {
        .init(
            node: "edge.example", architecture: "amd64", edition: "opnsense", build: "26.7.11", boot: "old",
            services: ["unbound": "running"], gateways: ["WAN": "online"], roles: ["1": "MASTER"],
            extensions: ["os-frr"], expectedPlugins: ["os-frr"], hardware: "Virtual appliance")
    }
}

extension FirmwareTests {
    @MainActor func testInterruptedDispatchReattachesWithoutReplayingUpdate() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let transport = InterruptedFirmwareTransport()
        let workspace = Workspace(file: directory.appending(path: "Receipts.json"), authenticate: { _ in })
        workspace.select(
            Profile(
                name: "Test firewall", origin: URL(string: "https://edge.example")!, environment: "Test",
                allowsChanges: true), transport: transport)
        let folder = directory.appending(path: "Firmware")
        let first = FirmwareModel(journalFolder: folder)
        await first.activate(workspace)
        let offer = try XCTUnwrap(first.offer)
        await first.submit(
            FirmwareRequest(operation: .update, generation: workspace.generation, offer: offer, safety: first.safety),
            workspace)
        XCTAssertEqual(first.job?.phase, .acknowledgmentUnknown)
        XCTAssertEqual(workspace.currentReceipts.first?.status, "Unconfirmed · check before retrying")
        let relaunched = FirmwareModel(journalFolder: folder)
        await relaunched.activate(workspace)
        XCTAssertEqual(relaunched.job?.phase, .acknowledgmentUnknown)
        XCTAssertFalse(relaunched.idle)
        await relaunched.follow(workspace)
        XCTAssertEqual(relaunched.job?.phase, .verified)
        XCTAssertEqual(relaunched.job?.versionWasVerified, true)
        let submits = await transport.submits
        XCTAssertEqual(submits, 1)
    }

    func testConfigDiffSummaryDoesNotExposeCustomNamesOrValues() {
        let report = ConfigDiffSummary([
            "--- old", "+++ new", "+&lt;system password=&quot;value&quot;&gt;&lt;/system&gt;",
            "-&lt;not-a-public-tag&gt;private&lt;/not-a-public-tag&gt;",
        ])
        XCTAssertEqual(report.added, 1)
        XCTAssertEqual(report.removed, 1)
        XCTAssertEqual(report.sections, ["System"])
    }
}

private actor InterruptedFirmwareTransport: FixtureTransport {
    private(set) var submits = 0

    func invalidate() async {}

    func request(_ path: String, body: JSON?) async throws -> JSON {
        let installed = submits > 0
        let build: JSON = installed ? "26.7.12" : "26.7.11"
        let product: JSON = [
            "product_arch": "amd64", "product_id": "opnsense", "product_version": build,
            "product_mirror": "https://pkg.example/",
        ]
        switch path {
        case "core/firmware/update":
            submits += 1
            throw URLError(.networkConnectionLost)
        case "core/firmware/running": return ["status": "ready"]
        case "core/firmware/upgradestatus":
            return installed
                ? ["status": "done", "log": "***GOT REQUEST TO UPDATE***\nInstalled version 26.7.12\n***DONE***"]
                : ["status": "error"]
        case "core/firmware/status":
            return installed
                ? ["status": "none", "product": product]
                : [
                    "status": "update", "last_check": "checked", "connection": "ok", "repository": "ok",
                    "status_reboot": 0,
                    "product_target": "opnsense", "product": product,
                    "upgrade_packages": [
                        [
                            "name": "opnsense", "new_version": "26.7.12", "current_version": "26.7.11",
                            "repository": "OPNsense",
                        ]
                    ],
                ]
        case "core/firmware/info":
            return [
                "product": product, "product_id": "opnsense", "product_version": build,
                "plugin": [],
                "package": [["name": "opnsense", "version": build, "installed": 1, "repository": "OPNsense"]],
            ]
        case "diagnostics/system/system_information": return ["name": "edge.example"]
        case "diagnostics/system/system_time": return ["boottime": "prior boot"]
        case "core/service/search", "diagnostics/interface/get_vip_status": return ["rows": []]
        case "routes/gateway/status": return ["status": "ok", "items": []]
        default: throw FirmwareIssue(message: "Unexpected test route")
        }
    }
}

extension FirmwareTests {
    func testFirmwareFactsUseCachedStatusAndDiagnosticSources() {
        let status: JSON = ["status": "none", "last_check": "unknown", "product": ["product_arch": "amd64"]]
        let info: JSON = [
            "product_version": "26.7.11", "product": ["product_check": ["last_check": "Mon Dec 7 12:00:00 UTC 2026"]],
        ]
        let system: JSON = [
            "name": "edge.example", "versions": ["OPNsense 26.7.11-amd64", "FreeBSD 14.3-RELEASE", "OpenSSL 3"],
        ]
        let facts = FirmwareFacts(
            status: status, info: info, system: system, processorRecord: ["Example processor (4 cores, 8 threads)"])
        XCTAssertEqual(facts.architecture, "amd64")
        XCTAssertEqual(facts.operatingSystem, "FreeBSD 14.3-RELEASE")
        XCTAssertEqual(facts.processor, "Example processor (4 cores, 8 threads)")
        XCTAssertEqual(facts.lastCheck, "Mon Dec 7 12:00:00 UTC 2026")
        XCTAssertFalse(facts.reportsNoCachedCheck)
        XCTAssertEqual(firmwareLastCheck(status: ["last_check": "Newer check"], info: info), "Newer check")
        XCTAssertTrue(
            FirmwareFacts(
                status: ["product": ["product_check": .null]], info: .null, system: .null, processorRecord: .null
            ).reportsNoCachedCheck)
        XCTAssertFalse(
            FirmwareFacts(status: .null, info: .null, system: .null, processorRecord: .null).reportsNoCachedCheck)
    }

    func testReadOnlyCatalogRetainsKnownLocalPackagesWithoutPromotingOtherTiers() {
        let local = FirmwarePackage(raw: [
            "name": "os-frr", "repository": "OPNsense", "tier": "4", "provided": 0, "installed": 1,
        ])
        let community = FirmwarePackage(raw: [
            "name": "os-frr", "repository": "Custom", "tier": "4", "provided": 0, "installed": 1,
        ])
        let tierThree = FirmwarePackage(raw: [
            "name": "os-frr", "repository": "OPNsense", "tier": "3", "provided": 1, "installed": 1,
        ])
        let newlyStandard = FirmwarePackage(raw: [
            "name": "os-new-standard", "repository": "OPNsense", "tier": "1", "provided": 1,
        ])
        let missing = FirmwarePackage(raw: [
            "name": "os-stunnel", "repository": "N/A", "tier": "4", "provided": 0, "configured": 1,
        ])
        XCTAssertTrue(local.appearsInStandardInventory)
        XCTAssertFalse(local.standard)
        XCTAssertFalse(community.appearsInStandardInventory)
        XCTAssertFalse(tierThree.appearsInStandardInventory)
        XCTAssertTrue(newlyStandard.appearsInStandardInventory)
        XCTAssertTrue(missing.appearsInStandardInventory)
        XCTAssertFalse(missing.standard)
        XCTAssertEqual(FirmwarePackage(raw: ["name": "libxml2", "installed": 1]).state, "Installed")
    }

    @MainActor func testReadOnlyFirmwareRetainsPartialDataAndReadsPriorLogWithShowRoute() async {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let transport = PartialFirmwareTransport()
        let workspace = Workspace(file: directory.appending(path: "Receipts.json"))
        workspace.select(
            Profile(name: "Read only", origin: URL(string: "https://edge.example")!, environment: "Test"),
            transport: transport)
        let model = FirmwareModel(journalFolder: directory.appending(path: "Firmware"))
        await model.activate(workspace)
        XCTAssertEqual(model.build, "26.7.11")
        XCTAssertEqual(model.facts.lastCheck, "Thu Dec 10 18:00:00 UTC 2026")
        XCTAssertTrue(model.execution.isEmpty)
        await model.loadPrevious(workspace)
        XCTAssertEqual(model.previousLog, "Verified fixture upgrade")
        let posts = await transport.postedPaths
        XCTAssertEqual(posts, ["core/firmware/log/0"])
    }
}

private actor PartialFirmwareTransport: Transport {
    private(set) var postedPaths: [String] = []
    func invalidate() async {}

    func request(_ path: String, body: JSON?) async throws -> JSON {
        if body != nil { postedPaths.append(path) }
        switch path {
        case "core/firmware/info":
            return [
                "product_version": "26.7.11", "package": [], "plugin": [],
                "product": ["product_check": ["last_check": "Thu Dec 10 18:00:00 UTC 2026"]],
            ]
        case "core/firmware/log/0":
            guard body == .object([:]) else { throw OperationError.invalid }
            return ["status": "ok", "log": "Verified fixture upgrade"]
        default: throw ConnectionError.denied
        }
    }
}

extension FirmwareTests {
    func testFirmwareActionRoutesAndPackageEligibility() {
        XCTAssertEqual(FirmwareOperation.syncPlugins.endpoint, "syncPlugins")
        XCTAssertEqual(FirmwareOperation.resyncPlugins.endpoint, "resyncPlugins")
        let locked = FirmwarePackage(raw: [
            "name": "os-frr", "repository": "OPNsense", "tier": 2, "provided": 1, "installed": 1, "locked": 1,
        ])
        XCTAssertFalse(FirmwareOperation.install.supports(locked))
        XCTAssertFalse(FirmwareOperation.remove.supports(locked))
        XCTAssertFalse(FirmwareOperation.lock.supports(locked))
        XCTAssertTrue(FirmwareOperation.unlock.supports(locked))
        XCTAssertFalse(FirmwareOperation.check.supports(locked))
    }
}
