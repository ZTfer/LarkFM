import XCTest

final class StorageUITests: XCTestCase {
    @MainActor
    func testPodcastSelectionBecomesMixedWhenAnotherEpisodeArrives() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Test Episode"].waitForExistence(timeout: 10))
        app.buttons["Podcasts"].click()
        app.buttons["Edit"].click()
        app.buttons["Select All"].click()
        app.buttons["Download another episode"].click()
        XCTAssertTrue(app.buttons["Select All"].waitForExistence(timeout: 5))
        let checkbox = app.checkBoxes.firstMatch
        XCTAssertEqual(String(describing: checkbox.value ?? ""), "2")
        app.buttons["Delete"].click()
        app.buttons["Clean Up"].click()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        app.buttons["Episodes"].click()
        XCTAssertTrue(app.staticTexts["New Episode"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Test Episode"].waitForNonExistence(timeout: 5))
    }

    @MainActor
    func testCleanupFromPodcast() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        let menu = app.menuButtons["Clean Up…"]
        XCTAssertTrue(menu.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Test Episode"].waitForExistence(timeout: 5))
        app.buttons["Podcasts"].click()
        XCTAssertTrue(menu.exists)
        app.buttons["Test Podcast"].click()
        XCTAssertTrue(app.staticTexts["Test Episode"].waitForExistence(timeout: 3))
        XCTAssertTrue(menu.exists)
        app.buttons["Edit"].click()
        menu.click()
        XCTAssertTrue(app.menuItems["Keep Newest 5 Downloads…"].exists)
        XCTAssertTrue(app.menuItems["Keep Newest 10 Downloads…"].exists)
        XCTAssertTrue(app.menuItems["Remove Played Downloads…"].exists)
        app.menuItems["Clear Artwork Cache…"].click()
        XCTAssertTrue(app.buttons["Cancel"].waitForExistence(timeout: 3))
        let message = app.sheets.staticTexts.matching(NSPredicate(
            format: "value CONTAINS 'all podcasts' AND value CONTAINS 'Protected:'"
        ))
        XCTAssertTrue(message.firstMatch.exists)
        app.buttons["Cancel"].click()
        app.buttons["Select All"].click()
        app.buttons["Delete"].click()
        XCTAssertTrue(app.buttons["Clean Up"].waitForExistence(timeout: 3))
        app.buttons["Clean Up"].click()
        XCTAssertTrue(app.buttons["Podcasts"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Test Episode"].exists)
    }

    @MainActor
    func testArtworkNotificationRefreshesUsage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Test Episode"].waitForExistence(timeout: 10))
        app.buttons["Cache artwork"].click()
        let total = app.staticTexts.matching(NSPredicate(
            format: "identifier == 'storage.total' AND value ENDSWITH 'MB'"
        )).firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["2 kB"].exists)
        app.menuButtons["Clean Up…"].click()
        app.menuItems["Clear Artwork Cache…"].click()
        app.buttons["Clean Up"].click()
        XCTAssertTrue(total.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["storage.total"].exists)
        XCTAssertTrue(app.staticTexts["4 kB"].exists)
        XCTAssertTrue(app.staticTexts["Test Episode"].exists)
    }
}
