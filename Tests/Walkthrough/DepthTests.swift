import XCTest

/// Uses the deeper options: splitting a payment, statements, lending, changing many records and taking a change back.
@MainActor
final class DepthTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(en)"]
    }

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        sleep(1)
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    private func open(_ screen: String) {
        app.launchArguments += ["-screen", screen]
        app.launch()
    }

    private func find(_ element: XCUIElement) -> XCUIElement {
        for _ in 0..<5 where !element.exists || element.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        return element
    }

    private func containing(_ text: String) -> XCUIElement { app.buttons.containing(NSPredicate(format: "label CONTAINS %@", text)).firstMatch }

    /// What is on screen, for the message of a failed check: pictures of a branch can't be opened from the log.
    private var seen: String {
        "On screen: " + (app.staticTexts.allElementsBoundByIndex + app.buttons.allElementsBoundByIndex).prefix(80).map { "\($0.label)\($0.isEnabled ? "" : " (off)")" }.joined(separator: " | ")
    }

    func testSplitAPayment() {
        open("home")
        app.buttons["Add record"].firstMatch.tap()
        app.buttons["Food"].firstMatch.tap()
        for key in ["3", "0"] { app.buttons[key].firstMatch.tap() }
        app.buttons["account"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Pay with several accounts"].waitForExistence(timeout: 5))
        shoot("deep-accounts")
        app.buttons["Pay with several accounts"].tap()
        XCTAssertTrue(app.navigationBars["Split payment"].waitForExistence(timeout: 5))
        let amounts = app.textFields.matching(NSPredicate(format: "placeholderValue == '0'"))
        app.buttons.matching(NSPredicate(format: "label CONTAINS 'Choose' OR value CONTAINS 'Choose'")).firstMatch.tap()
        app.buttons["Rainy Day"].firstMatch.tap()
        amounts.element(boundBy: 1).tap()
        amounts.element(boundBy: 1).typeText("12")
        // The first one stays clear of the keyboard.
        app.buttons["Put the rest here"].firstMatch.tap()
        shoot("deep-split")
        let save = app.navigationBars["Split payment"].buttons["Save"]
        XCTAssertTrue(save.isEnabled, seen)
        save.tap()
        XCTAssertTrue(app.staticTexts["-$18.00"].firstMatch.waitForExistence(timeout: 5), seen)
        XCTAssertTrue(app.staticTexts["-$12.00"].firstMatch.exists)
    }

    func testSaveAndAddAnother() {
        open("home")
        app.buttons["Add record"].firstMatch.tap()
        app.buttons["Food"].firstMatch.tap()
        app.buttons["7"].firstMatch.tap()
        app.buttons["Save and add another"].tap()
        XCTAssertTrue(app.navigationBars["New record"].exists)
        app.buttons["8"].firstMatch.tap()
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["-$8.00"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["-$7.00"].firstMatch.exists)
    }

    func testChangeManyAndUndo() {
        open("home")
        let record = find(app.staticTexts["-$32.60"].firstMatch)
        record.press(forDuration: 1.2)
        XCTAssertTrue(app.buttons["Select"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Edit"].exists && app.buttons["Copy"].exists && app.buttons["Delete"].exists)
        shoot("deep-menu")
        app.buttons["Select"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["1 selected"].waitForExistence(timeout: 5))
        app.buttons["Select all"].tap()
        shoot("deep-selection")
        app.buttons["Select none"].tap()
        find(app.staticTexts["-$32.60"].firstMatch).tap()
        XCTAssertTrue(app.buttons["Change 1"].waitForExistence(timeout: 5), seen)
        app.buttons["Change 1"].tap()
        XCTAssertTrue(app.navigationBars["Change 1 record"].waitForExistence(timeout: 5), seen)
        shoot("deep-batch")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Delete"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Undo"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["-$32.60"].exists)
        shoot("deep-undo")
        app.buttons["Undo"].tap()
        XCTAssertTrue(app.staticTexts["-$32.60"].firstMatch.waitForExistence(timeout: 5))
    }

    func testStatementsAndCardPayment() {
        open("accounts")
        shoot("deep-account-groups")
        find(app.buttons["account-Rewards Card"].firstMatch).tap()
        XCTAssertTrue(app.buttons["Statements"].waitForExistence(timeout: 5))
        shoot("deep-card")
        app.buttons["Pay this card"].tap()
        XCTAssertTrue(app.navigationBars["New record"].waitForExistence(timeout: 5))
        shoot("deep-pay")
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["Statements"].tap()
        XCTAssertTrue(app.navigationBars["Statements"].waitForExistence(timeout: 5))
        shoot("deep-statements")
    }

    func testLending() {
        open("more")
        find(app.buttons["Lent and borrowed"].firstMatch).tap()
        XCTAssertTrue(app.navigationBars["Lent and borrowed"].waitForExistence(timeout: 5))
        containing("Ben").tap()
        XCTAssertTrue(app.buttons["Record a repayment"].waitForExistence(timeout: 5))
        app.buttons["Record a repayment"].tap()
        XCTAssertTrue(app.navigationBars["Repayment"].waitForExistence(timeout: 5))
        shoot("deep-repay")
        app.navigationBars["Repayment"].buttons["Save"].tap()
        XCTAssertTrue(app.navigationBars["Ben"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Record a repayment"].waitForNonExistence(timeout: 5), "Nothing is left to pay back")
    }

    func testMarkClaimsAsPaidBack() {
        open("more")
        app.buttons["Claims"].firstMatch.tap()
        app.navigationBars["Claims"].buttons["Select"].tap()
        containing("Client visit").tap()
        XCTAssertTrue(app.buttons["Mark 1 as paid back"].waitForExistence(timeout: 5), seen)
        app.buttons["Mark 1 as paid back"].tap()
        XCTAssertTrue(app.navigationBars["Claim received"].waitForExistence(timeout: 5), seen)
        shoot("deep-claims")
    }

    func testBudgetAndRecurringPages() {
        open("more")
        app.buttons["Budgets"].firstMatch.tap()
        containing("All categories").tap()
        XCTAssertTrue(app.navigationBars["All categories"].waitForExistence(timeout: 5))
        shoot("deep-budget")
        app.navigationBars.buttons.firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Recurring"].firstMatch.tap()
        app.buttons["Coming up"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Coming up"].waitForExistence(timeout: 5))
        shoot("deep-upcoming")
        app.navigationBars.buttons.firstMatch.tap()
        containing("Streamly").tap()
        XCTAssertTrue(app.buttons["Record the next one now"].waitForExistence(timeout: 5))
        app.buttons["Record the next one now"].tap()
        let once = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS '1 time' OR value CONTAINS '1 time'")).firstMatch
        XCTAssertTrue(once.waitForExistence(timeout: 5), seen)
        shoot("deep-recurring")
    }

    func testAllTimeAndCategoryPage() {
        open("stats")
        app.buttons["period"].firstMatch.tap()
        app.buttons["All"].firstMatch.tap()
        shoot("deep-all-time")
        find(containing("Food")).tap()
        XCTAssertTrue(app.navigationBars["Food"].waitForExistence(timeout: 5))
        shoot("deep-category")
    }

    func testFiltersAndIcons() {
        open("home")
        app.buttons["Search"].firstMatch.tap()
        app.buttons["Filters"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Filters"].waitForExistence(timeout: 5))
        shoot("deep-filters")
        app.terminate()
        app.launchArguments = ["-demo", "-AppleLanguages", "(en)", "-screen", "more"]
        app.launch()
        find(app.buttons["Categories"].firstMatch).tap()
        app.buttons["Add category"].firstMatch.tap()
        let search = app.textFields["Search, or type an emoji"].firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("coffee")
        XCTAssertTrue(app.buttons["mug"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["tram"].exists)
        shoot("deep-icons")
    }

    func testSwipeAndSelectToDeleteCategories() {
        open("more")
        find(app.buttons["Categories"].firstMatch).tap()
        app.buttons["Show subcategories of Food"].firstMatch.tap()
        let groceries = app.staticTexts["Groceries"].firstMatch
        XCTAssertTrue(groceries.waitForExistence(timeout: 5), seen)
        groceries.swipeLeft(velocity: .slow)
        shoot("categories-swipe")
        // A full swipe may already have deleted it.
        if app.buttons["Delete"].firstMatch.waitForExistence(timeout: 2) { app.buttons["Delete"].firstMatch.tap() }
        XCTAssertTrue(groceries.waitForNonExistence(timeout: 5), seen)
        app.buttons["Undo"].firstMatch.tap()
        XCTAssertTrue(groceries.waitForExistence(timeout: 5), seen)
        app.buttons["Select"].firstMatch.tap()
        groceries.tap()
        app.staticTexts["Eating out"].firstMatch.tap()
        shoot("categories-select")
        app.buttons["Delete 2"].firstMatch.tap()
        // Records are filed in them, so it asks first.
        sleep(1)
        let confirm = app.buttons.matching(NSPredicate(format: "label == 'Delete 2'"))
        if confirm.count > 1 { confirm.element(boundBy: confirm.count - 1).tap() }
        XCTAssertTrue(groceries.waitForNonExistence(timeout: 5), seen)
    }

    func testEditACategoryWhileRecording() {
        open("home")
        app.buttons["Add record"].firstMatch.tap()
        let coffee = app.buttons["Coffee & snacks"].firstMatch
        XCTAssertTrue(coffee.waitForExistence(timeout: 5), seen)
        coffee.press(forDuration: 1.2)
        app.buttons["Edit"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Edit category"].waitForExistence(timeout: 5), seen)
        shoot("categories-edit-while-recording")
    }
}
