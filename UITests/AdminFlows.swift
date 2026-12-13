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
        let error = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Enter an HTTPS host")).firstMatch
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
