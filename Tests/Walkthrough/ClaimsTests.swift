import XCTest

/// The Claims page and card: pending claims by month, paid back ones put away, and copying a claim.
@MainActor
final class ClaimsTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-manyClaims", "-AppleLanguages", "(en)"]
    }

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    private func containing(_ text: String) -> XCUIElement { app.buttons.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }

    private func openClaims() {
        app.launchArguments += ["-screen", "more"]
        app.launch()
        app.buttons["Claims"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Claims"].waitForExistence(timeout: 5))
    }

    func testPendingFirstAndPaidBackPutAway() {
        openClaims()
        XCTAssertTrue(containing("Client visit").waitForExistence(timeout: 5))
        XCTAssertFalse(containing("Client lunch").exists, "Paid back claims are put away")
        shoot("claims-pending")
        app.buttons["Paid back"].firstMatch.tap()
        XCTAssertTrue(containing("Client lunch").waitForExistence(timeout: 5))
        XCTAssertFalse(containing("Client visit").exists)
        shoot("claims-paid")
        app.buttons["To claim"].firstMatch.tap()
        containing("Client visit").tap()
        XCTAssertTrue(app.navigationBars["Claim received"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Paid from"].waitForExistence(timeout: 5))
        shoot("claims-mark")
    }

    func testHoldToDuplicate() {
        openClaims()
        containing("Client visit").press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Duplicate"].waitForExistence(timeout: 5))
        shoot("claims-menu")
        app.buttons["Duplicate"].tap()
        XCTAssertTrue(app.navigationBars["New record"].waitForExistence(timeout: 5))
        shoot("claims-duplicate")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["New record"].waitForNonExistence(timeout: 5))
        let copies = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Client visit'"))
        XCTAssertTrue(copies.element(boundBy: 1).waitForExistence(timeout: 5), "The copy is a claim too")
    }

    func testSelectOnlyOneMonth() {
        openClaims()
        app.navigationBars["Claims"].buttons["Select"].tap()
        let month = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'month-'")).firstMatch
        XCTAssertTrue(month.waitForExistence(timeout: 5))
        month.tap()
        let mark = app.buttons.matching(NSPredicate(format: "label MATCHES 'Mark [0-9]+ as paid back'")).firstMatch
        XCTAssertTrue(mark.waitForExistence(timeout: 5))
        // Six claims are to claim in all; one month picks only its own.
        XCTAssertFalse(mark.label.hasPrefix("Mark 6 "), "Selecting a month must not select every month")
        XCTAssertTrue(month.isSelected)
        shoot("claims-month-selected")
        month.tap()
        // The bar stays with its button disabled at zero, so check the month and the count rather than the button's presence.
        XCTAssertFalse(month.isSelected, "Tapping again clears the month")
        XCTAssertTrue(app.buttons["Mark 0 as paid back"].waitForExistence(timeout: 5), "No claims are picked after clearing the month")
    }

    func testClaimsCard() {
        let cards = #"[{"kind":"claims.pending","size":"large"},{"kind":"claims.pending","size":"small"},{"kind":"claims.pending","size":"small"}]"#
        app.launchArguments += ["-screen", "home", "-cards.home", "<" + Data(cards.utf8).map { String(format: "%02x", $0) }.joined() + ">", "-still"]
        app.launch()
        XCTAssertTrue(app.buttons["title-claims.pending"].firstMatch.waitForExistence(timeout: 5))
        shoot("claims-card")
        app.buttons["title-claims.pending"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Claims"].waitForExistence(timeout: 5))
    }
}
