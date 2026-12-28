import XCTest

/// Uses the app as a person would, with sample data, and saves a picture of each screen.
@MainActor
final class WalkthroughTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(en)"]
    }

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    private func open(_ screen: String) {
        app.launchArguments += ["-screen", screen]
        app.launch()
    }

    /// Leaves out the tab bar, whose buttons can cover a row.
    private func row(_ name: String) -> XCUIElement {
        let row = app.buttons[name].firstMatch
        for _ in 0..<4 where !row.exists || row.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        return row
    }

    func testEveryPageUnderMore() {
        continueAfterFailure = true
        open("more")
        for name in ["Budgets", "Recurring", "Installments", "Savings", "Reimbursements", "Categories", "Ledgers", "Templates", "Currencies", "Import",
                     "Export", "Backups", "Sync and family", "Edit on a computer", "Passcode", "Reminders", "Preferences", "Shortcuts and links", "About"] {
            row(name).tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5), "\(name) did not open")
            shoot("more-\(name)")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        }
    }

    func testFindAnUpdate() {
        open("more")
        row("About").tap()
        row("Check for updates").tap()
        let update = app.buttons["Update to iRich 0.1.999"].firstMatch
        XCTAssertTrue(update.waitForExistence(timeout: 5))
        update.tap()
        XCTAssertTrue(app.navigationBars["Update"].waitForExistence(timeout: 5))
        shoot("flow-update")
        app.swipeUp()
        XCTAssertTrue(app.buttons["Install with SideStore"].waitForExistence(timeout: 5))
        shoot("flow-update-install")
        app.buttons["Later"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
    }

    func testAddAnExpenseAndOpenIt() {
        open("home")
        app.buttons["Add record"].firstMatch.tap()
        app.buttons["Food"].firstMatch.tap()
        for key in ["1", "2", "+", "3"] { app.buttons[key].firstMatch.tap() }
        XCTAssertTrue(app.staticTexts["= $15.00"].waitForExistence(timeout: 3) || app.buttons["="].exists)
        app.buttons["="].firstMatch.tap()
        shoot("flow-entry")
        app.buttons["Save"].firstMatch.tap()
        let saved = app.staticTexts["-$15.00"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        shoot("flow-record")
        app.buttons["Share as a picture"].firstMatch.tap()
        sleep(3)
        shoot("flow-share")
    }

    func testSmartEntryReadsASentence() {
        open("home")
        app.buttons["Smart entry"].firstMatch.tap()
        let field = app.textViews.firstMatch.waitForExistence(timeout: 3) ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("Lunch 12.50 yesterday")
        app.buttons["Fill in the record"].tap()
        XCTAssertTrue(app.staticTexts["12.5"].waitForExistence(timeout: 5) || app.staticTexts["12.50"].exists)
        shoot("flow-smart")
    }

    func testStatisticsAndAccounts() {
        open("stats")
        app.swipeUp()
        shoot("stats-lower")
        row("Year in review").tap()
        XCTAssertTrue(app.navigationBars["Year in review"].waitForExistence(timeout: 5))
        shoot("stats-year")
        app.tabBars.buttons["Accounts"].tap()
        app.buttons["Net worth over time"].firstMatch.tap()
        sleep(1)
        shoot("accounts-worth")
        app.navigationBars.buttons.firstMatch.tap()
        app.staticTexts["Rewards Card"].firstMatch.tap()
        sleep(1)
        shoot("accounts-card")
    }
}
