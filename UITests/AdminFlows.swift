import XCTest

@MainActor
final class AdminFlows: XCTestCase {
    private let app = XCUIApplication()
    override func setUp() async throws {
        continueAfterFailure = false
        app.launchArguments = ["-NoLocalRouter"]
        app.launch()
        XCTAssertTrue(app.buttons["Verify HTTPS"].waitForExistence(timeout: 10))
    }
    func testAppearanceChoicesKeepSignInState() {
        let host = app.textFields.firstMatch
        host.tap()
        host.typeText("lab.invalid")
        for theme in ["Dark", "Light", "System"] {
            app.buttons["appearance"].firstMatch.tap()
            let choice = app.buttons[theme].firstMatch
            XCTAssertTrue(choice.waitForExistence(timeout: 4))
            choice.tap()
            XCTAssertTrue(app.buttons["Verify HTTPS"].waitForExistence(timeout: 4))
            XCTAssertEqual(host.value as? String, "lab.invalid")
            XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        }
    }
    func testFingerprintRejectsNonHTTPSAddress() {
        let host = app.textFields.firstMatch
        host.tap()
        host.typeText("http://lab.invalid")
        app.buttons["Custom certificate"].firstMatch.tap()
        app.buttons["Get fingerprint"].tap()
        let error = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Enter an HTTPS host"))
            .firstMatch
        XCTAssertTrue(error.waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Use fingerprint"].exists)
        XCTAssertFalse(app.textFields["certificate-pin"].exists)
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
    }

    func testDisconnectedLaunch() {
        XCTAssertFalse(app.buttons["Verify HTTPS"].isEnabled)
        XCTAssertFalse(app.navigationBars["Dashboard"].exists)
        XCTAssertFalse(app.tabBars.firstMatch.exists)
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
        XCTAssertTrue(app.staticTexts["Firewall administration"].exists)
    }
    func testAddressInputDoesNotSubmit() {
        let host = app.textFields.firstMatch
        host.tap()
        host.typeText("firewall.example:8443")
        XCTAssertTrue(app.buttons["Verify HTTPS"].isEnabled)
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
    }
    func testGuestTourAndExit() {
        app.buttons["explore-demo"].tap()
        app.buttons["Enter demo"].tap()
        XCTAssertTrue(app.navigationBars["Dashboard"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Offline demo"].exists)
        app.buttons["exit-demo"].tap()
        XCTAssertTrue(app.buttons["Verify HTTPS"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.secureTextFields.firstMatch.exists)
    }
    func testAPIProfiles() {
        app.buttons["profiles"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Profiles"].waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Offline Demo"].exists)
        XCTAssertFalse(app.buttons["Enable Changes"].exists)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.buttons["Verify HTTPS"].waitForExistence(timeout: 5))
    }
}

extension AdminFlows {
    private func openDevices() {
        app.buttons["explore-demo"].tap()
        app.buttons["Enter demo"].tap()
        XCTAssertTrue(app.navigationBars["Dashboard"].waitForExistence(timeout: 10))
        let devices = app.buttons["Devices"].firstMatch
        if !devices.isHittable && app.buttons["Show Sidebar"].firstMatch.exists {
            app.buttons["Show Sidebar"].firstMatch.tap()
        }
        XCTAssertTrue(devices.waitForExistence(timeout: 5))
        devices.tap()
        XCTAssertTrue(app.buttons["leases.Kea DHCPv4"].waitForExistence(timeout: 5))
    }

    private func capture(_ name: String) {
        let image = XCTAttachment(screenshot: app.screenshot())
        image.name = name
        image.lifetime = .keepAlways
        add(image)
    }

    func testLeaseFiltersCopyAndReservation() {
        openDevices()
        app.buttons["leases.Kea DHCPv4"].tap()
        XCTAssertTrue(app.navigationBars["Leases"].waitForExistence(timeout: 6))
        app.segmentedControls.buttons["Reserved"].tap()
        let nas = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "atlas-nas")).firstMatch
        XCTAssertTrue(nas.waitForExistence(timeout: 5))
        capture("Leases")
        nas.tap()
        let copy = app.buttons["copy.Address"].firstMatch
        XCTAssertTrue(copy.waitForExistence(timeout: 5))
        XCTAssertEqual(copy.value as? String, "192.0.2.21")
        copy.tap()
        XCTAssertEqual(copy.value as? String, "Copied")
        XCTAssertTrue(app.buttons["copy.MAC"].exists)
        capture("Client")
        app.buttons["lease-reservation"].tap()
        XCTAssertTrue(app.navigationBars["Reservation"].waitForExistence(timeout: 6))
        XCTAssertTrue(app.buttons["copy.IP address"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["Review"].exists)
        capture("Reservation")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertFalse(app.buttons["Delete lease"].exists)
    }

    func testEventToDeviceLookup() {
        openDevices()
        let nas = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "atlas-nas")).firstMatch
        XCTAssertTrue(nas.waitForExistence(timeout: 5))
        nas.tap()
        let events = app.buttons["Firewall events"].firstMatch
        if !events.isHittable { app.swipeUp() }
        events.tap()
        let packet = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "Studio web access")).firstMatch
        XCTAssertTrue(packet.waitForExistence(timeout: 6))
        packet.tap()
        let source = app.buttons["copy.Source IP"].firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 6))
        XCTAssertEqual(source.value as? String, "192.0.2.21")
        capture("Packet")
        let find = app.buttons["Find source in Devices"].firstMatch
        if !find.isHittable { app.swipeUp() }
        find.tap()
        XCTAssertTrue(nas.waitForExistence(timeout: 6))
    }
}
