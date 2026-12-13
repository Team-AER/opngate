import OpnGateKit
import XCTest

@testable import opngate

@MainActor final class ReadOnlyTests: XCTestCase {
    func testUntrustedProfileCannotPromoteNetworkTransport() async throws {
        let url = try HTTPSOrigin("https://router.invalid:8443")
        let state = Workspace(file: URL.temporaryDirectory.appending(path: UUID().uuidString)) { _ in
            XCTFail("Reached auth")
        }
        let profile = Profile(name: "Test", origin: url.url, environment: "Test", allowsChanges: true)
        let clients: [any Transport] = [HTTPSClient(origin: url), RouterSession(origin: url, expected: nil)]
        for client in clients {
            state.select(profile, transport: client)
            XCTAssertTrue(state.isConnected)
            XCTAssertFalse(state.profile.allowsChanges)
            XCTAssertFalse(state.canWrite)
            do {
                _ = try await state.mutate("forbidden/fixture/action", title: "Fixture") {
                    XCTFail("Reached preflight")
                }
                XCTFail("Mutation was permitted")
            } catch OperationError.restricted {}
            do {
                _ = try await client.request("forbidden/fixture/action", body: [:])
                XCTFail("Unlisted endpoint accepted")
            } catch OperationError.restricted {}
            XCTAssertTrue(state.receipts.isEmpty)
            state.disconnect()
            XCTAssertFalse(state.isConnected)
        }
    }
    func testFirmwareLogIsOnlyTheExistingLog() {
        XCTAssertTrue(ReadPolicy.allows("core/firmware/log/0", body: [:]))
        XCTAssertFalse(ReadPolicy.allows("core/firmware/log/0", body: nil))
        XCTAssertFalse(ReadPolicy.allows("core/firmware/log/0", body: ["clear": "1"]))
        for path in [
            "core/firmware/log", "core/firmware/log/1", "core/firmware/log/0/1", "diagnostics/firewall/pf_statistics",
        ] {
            XCTAssertFalse(ReadPolicy.allows(path, body: nil))
            XCTAssertFalse(ReadPolicy.allows(path, body: [:]))
        }
    }
    func testControlRoutesFailClosed() {
        for path in [
            "core/firmware/check", "core/firmware/update", "core/firmware/upgrade", "core/firmware/reboot",
            "core/firmware/poweroff", "core/service/restart/unbound", "kea/service/reconfigure",
            "firewall/filter/apply", "firewall/filter/set_rule", "core/snapshots/add",
            "core/backup/revert_backup", "diagnostics/log/core/kea/clear", "core/firmware/log/clear",
            "core/firmware/install/os-frr", "diagnostics/interface/flush_arp",
        ] {
            XCTAssertFalse(ReadPolicy.allows(path, body: nil), path)
            XCTAssertFalse(ReadPolicy.allows(path, body: [:]), path)
        }
        XCTAssertTrue(ReadPolicy.allows(HTTPSClient.identityRoute, body: nil))
        XCTAssertTrue(ReadPolicy.allows("diagnostics/traffic/interface", body: nil))
        XCTAssertTrue(ReadPolicy.allows("kea/leases4/search", body: nil))
        // The same status route triggers a firmware probe when called with POST.
        XCTAssertTrue(ReadPolicy.allows("core/firmware/status", body: nil))
        XCTAssertFalse(ReadPolicy.allows("core/firmware/status", body: [:]))
        XCTAssertFalse(ReadPolicy.allows("core/firmware/status", body: ["probe": "1"]))
    }
    func testLoginEncodingAndMissingToken() throws {
        let fake =
            #"<form method="post"><input type="hidden" name="abcdefghijklmnop" value="qrstuvwxyz123456"><input name="usernamefld"><input name="passwordfld"><button name="login">"#
        let form = try LoginForm(Data(fake.utf8))
        XCTAssertEqual(
            String(decoding: form.submission(username: "operator +", password: "a&+%= ü"), as: UTF8.self),
            "abcdefghijklmnop=qrstuvwxyz123456&usernamefld=operator%20%2B&passwordfld=a%26%2B%25%3D%20%C3%BC&login=1")
        XCTAssertThrowsError(try LoginForm(Data("No token".utf8)))
    }
    func testPinnedLoginCannotSubmitWithoutConfirmation() async throws {
        let client = RouterSession(
            origin: try HTTPSOrigin("router.invalid:8443"), expected: Data(repeating: 3, count: 32))
        do {
            _ = try await client.signIn(username: "fixture", password: "fixture", certificateConfirmed: false)
            XCTFail()
        } catch WebLoginError.mismatch {}
        await client.invalidate()
    }
    func testInspectedDigestMatchesPinEncoding() {
        let fingerprint = CertificateFingerprint(der: Data("abc".utf8))
        XCTAssertEqual(
            fingerprint.formatted,
            "BA:78:16:BF:8F:01:CF:EA:41:41:40:DE:5D:AE:22:23:B0:03:61:A3:96:17:7A:9C:B4:10:FF:61:F2:00:15:AD")
        let pin = LocalRouter(address: "router.invalid:8443", fingerprint: fingerprint.formatted, expiry: "").pin
        XCTAssertEqual(pin, fingerprint.digest)
        XCTAssertNotEqual(pin, CertificateFingerprint(der: Data("abcd".utf8)).digest)
    }

    func testCancelledCertificateLookupStopsBeforeConnecting() async throws {
        let origin = try HTTPSOrigin("router.invalid:8443")
        let task = Task { @MainActor in try await CertificateFingerprint.fetch(from: origin) }
        task.cancel()
        do {
            _ = try await task.value
            XCTFail("Cancelled lookup returned a certificate")
        } catch is CancellationError {}
    }

    func testPinParsing() {
        let digest = Array(repeating: "af", count: 32).joined(separator: ":")
        XCTAssertEqual(
            LocalRouter(address: "router.invalid", fingerprint: digest, expiry: "").pin,
            Data(repeating: 0xaf, count: 32))
        XCTAssertNil(LocalRouter(address: "router.invalid", fingerprint: "1234", expiry: "").pin)
    }
}
