import XCTest

/// Uses the Accounts page: its widgets, their pages, and the icons for banks.
@MainActor
final class AccountsTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    private func open(_ look: String = "light", _ language: String = "en") {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "accounts", "-appearance", look, "-AppleLanguages", "(\(language))"]
        app.launch()
    }

    /// Scrolls until the element is clear of the tab bar.
    @discardableResult
    private func find(_ element: XCUIElement) -> XCUIElement {
        for _ in 0..<8 where !element.exists || element.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        return element
    }

    private func resetWidgets() {
        app.buttons["Arrange accounts"].firstMatch.tap()
        find(app.buttons["Back to the standard widgets"].firstMatch).tap()
        app.buttons["Done"].firstMatch.tap()
    }

    func testAddResizeAndRemoveWidgets() {
        open()
        XCTAssertTrue(app.buttons["widget-worth"].waitForExistence(timeout: 10))
        resetWidgets()
        app.buttons["Arrange accounts"].firstMatch.tap()
        shoot("assets-arrange")
        for kind in ["history", "balance", "account", "debts"] { find(app.buttons["add-\(kind)"].firstMatch).tap() }
        app.buttons["Done"].firstMatch.tap()
        shoot("assets-top")
        for kind in ["history", "balance", "account", "debts"] { XCTAssertTrue(find(app.buttons["widget-\(kind)"].firstMatch).exists, kind) }
        shoot("assets-added")
        app.buttons["menu-debts"].firstMatch.tap()
        app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(app.buttons["widget-debts"].waitForNonExistence(timeout: 5))
        app.buttons["menu-account"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Size'")).firstMatch.tap()
        app.buttons["Half width"].firstMatch.tap()
        sleep(1)
        shoot("assets-half")
        app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast)
        resetWidgets()
        find(app.staticTexts["Rainy Day"].firstMatch)
        shoot("assets-list")
    }

    func testWidgetPages() {
        open("dark")
        XCTAssertTrue(app.buttons["widget-worth"].waitForExistence(timeout: 10))
        resetWidgets()
        app.buttons["Arrange accounts"].firstMatch.tap()
        for kind in ["cards", "history", "balance"] { find(app.buttons["add-\(kind)"].firstMatch).tap() }
        app.buttons["Done"].firstMatch.tap()
        shoot("assets-top-dark")
        for (kind, title) in [("parts", "What you own"), ("changes", "What moved"), ("cards", "Cards to pay"), ("history", "Growth by group"), ("balance", "Assets and debts")] {
            find(app.buttons["widget-\(kind)"].firstMatch).tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)
            sleep(1)
            shoot("assets-page-\(kind)-dark")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Accounts"].waitForExistence(timeout: 5))
        }
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        resetWidgets()
    }

    func testANameGivesTheBankItsIcon() {
        open()
        app.buttons["Add account"].firstMatch.tap()
        let field = app.textFields["Name"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("OCBC credit card")
        shoot("assets-new")
        // The section with a card's limit only shows for that type.
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Credit card' OR value CONTAINS 'Credit card' OR label == 'Credit limit'")).firstMatch.waitForExistence(timeout: 5), "The type follows the name")
        app.buttons["Save"].firstMatch.tap()
        app.buttons["Arrange accounts"].firstMatch.tap()
        app.buttons["Tiles"].firstMatch.tap()
        app.buttons["Groups and icons"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Groups and icons"].waitForExistence(timeout: 5))
        shoot("assets-types")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        find(app.buttons.matching(NSPredicate(format: "label CONTAINS 'OCBC credit card'")).firstMatch)
        shoot("assets-tiles")
        for _ in 0..<4 { app.swipeDown(velocity: .fast) }
        resetWidgets()
    }

    func testChinese() {
        open("light", "zh-Hans")
        XCTAssertTrue(app.buttons["widget-worth"].waitForExistence(timeout: 10))
        shoot("assets-top-chinese")
    }
}
