import Foundation
import OpnGateKit
import XCTest

@testable import opngate

final class WebVaultTests: XCTestCase {
    func testValidationPreservesExactCredentialsAndFingerprintInProtectedPayload() throws {
        let profile = Profile(
            name: "Upstairs router", origin: URL(string: "https://FIREWALL.example:8443/")!,
            environment: "Home", allowsChanges: true)
        let pin = Data((0..<32).map(UInt8.init))
        let login = WebLogin(
            profile: profile, username: "FixtureUser", password: " fixture é password ",
            pin: pin, verifiedName: "node.example")
        let validated = try login.validated()
        XCTAssertEqual(validated.profile.origin.absoluteString, "https://firewall.example:8443")
        XCTAssertEqual(validated.profile.id, profile.id)
        XCTAssertFalse(validated.profile.allowsChanges)
        XCTAssertEqual(validated.username, login.username)
        XCTAssertEqual(validated.password, login.password)
        XCTAssertEqual(validated.pin, pin)
        XCTAssertEqual(validated.verifiedName, "node.example")
        XCTAssertEqual(try JSONDecoder().decode(WebLogin.self, from: JSONEncoder().encode(validated)), validated)
    }

    func testRejectsInvalidOriginFingerprintAndMissingIdentity() throws {
        let target = try HTTPSOrigin("firewall.example").url
        let profile = Profile(name: "Firewall", origin: target, environment: "Home")
        for size in [0, 31, 33] {
            let login = WebLogin(
                profile: profile, username: "fixture-user", password: "fixture-password",
                pin: Data(repeating: 3, count: size), verifiedName: "node.example")
            XCTAssertThrowsError(try login.validated()) { XCTAssertEqual($0 as? WebVaultError, .invalidPin) }
        }
        let noIdentity = WebLogin(
            profile: profile, username: "fixture-user", password: "fixture-password",
            pin: nil, verifiedName: "")
        XCTAssertThrowsError(try noIdentity.validated()) { XCTAssertEqual($0 as? WebVaultError, .invalidLogin) }
        let unsafeTarget = Profile(
            name: "Firewall", origin: URL(string: "http://firewall.example")!, environment: "Home")
        let insecure = WebLogin(
            profile: unsafeTarget, username: "fixture-user", password: "fixture-password",
            pin: nil, verifiedName: "node.example")
        XCTAssertThrowsError(try insecure.validated())
    }

    func testExplicitDefaultHTTPSPortNormalizesToTheSameOrigin() throws {
        let entered = URL(string: "https://firewall.example:443/")!
        let profile = Profile(name: "Firewall", origin: entered, environment: "Home")
        let login = WebLogin(
            profile: profile, username: "fixture-user", password: "fixture-password",
            pin: nil, verifiedName: "node.example")
        XCTAssertEqual(try login.validated().profile.origin, URL(string: "https://firewall.example"))
    }

    func testListingMasksVerifiedIdentityOrUsernameWhenUsedAsLabel() throws {
        let origin = try HTTPSOrigin("firewall.example:8443").url
        for label in ["NODE.example", "Router for fixture-user", "fixture-password"] {
            let profile = Profile(name: label, origin: origin, environment: "Home")
            let login = try WebLogin(
                profile: profile, username: "fixture-user", password: "fixture-password",
                pin: nil, verifiedName: "node.example"
            ).validated()
            XCTAssertEqual(login.selector.id, profile.id)
            XCTAssertEqual(login.selector.origin, origin)
            XCTAssertEqual(login.selector.name, origin.absoluteString)
            XCTAssertEqual(login.selector.environment, "Web login")
            XCTAssertNil(login.pin)
        }
    }
}
