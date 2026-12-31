import XCTest

/// Uses the Accounts page: its cards, their pages, the looks of the list, and the types and icons of accounts.
@MainActor
final class AccountsTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    private func open(_ look: String = "light", _ language: String = "en", many: Bool = true) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "accounts", "-appearance", look, "-AppleLanguages", "(\(language))"] + (many ? ["-manyAccounts"] : [])
        app.launch()
        XCTAssertTrue(app.buttons["card-assets.worth"].waitForExistence(timeout: 10))
    }

    /// Scrolls until the element is clear of the tab bar.
    @discardableResult
    private func find(_ element: XCUIElement, tries: Int = 14) -> XCUIElement {
        for _ in 0..<tries where !element.exists || element.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        return element
    }

    private func top() { for _ in 0..<5 { app.swipeDown(velocity: .fast) } }

    private func resetCards() {
        app.buttons["add-card"].firstMatch.tap()
        app.buttons["arrange-cards"].firstMatch.tap()
        find(app.buttons["Back to the standard cards"].firstMatch).tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
    }

    /// Chooses another way to show the accounts.
    private func show(_ style: String) {
        find(app.buttons["show-as"].firstMatch).tap()
        XCTAssertTrue(app.navigationBars["Show accounts as"].waitForExistence(timeout: 5))
        find(app.buttons["style-\(style)"].firstMatch).tap()
        XCTAssertTrue(app.navigationBars["Show accounts as"].waitForNonExistence(timeout: 5))
    }

    /// Pictures of every asset card at every size, with accounts of very different sizes.
    func testEverySizeOfTheAssetCards() throws {
        let kinds = ["worth", "parts", "history", "balances", "gains", "flow", "balance", "changes", "limits", "cards", "account"]
        for (size, screens) in [("small", 1), ("tall", 3), ("medium", 3), ("large", 5), ("huge", 7)] {
            let cards = kinds.map { ["kind": "assets.\($0)", "size": size] }
            let saved = try JSONSerialization.data(withJSONObject: cards)
            app = XCUIApplication()
            app.launchArguments = ["-demo", "-screen", "accounts", "-appearance", "light", "-AppleLanguages", "(en)", "-manyAccounts", "-uneven",
                                   "-cards.accounts", "<" + saved.map { String(format: "%02x", $0) }.joined() + ">"]
            app.launch()
            XCTAssertTrue(app.buttons["title-assets.worth"].firstMatch.waitForExistence(timeout: 10), size)
            sleep(1)
            for i in 0...screens {
                shoot("assets-size-\(size)-\(i)")
                if i < screens { app.swipeUp(velocity: .slow) }
            }
        }
    }

    /// Each ledger has its own list of accounts.
    func testAccountsByLedger() {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "accounts", "-appearance", "light", "-AppleLanguages", "(en)", "-twoLedgers"]
        app.launch()
        XCTAssertTrue(find(app.buttons["account-Rewards Card"].firstMatch).exists)
        top()
        func choose(_ name: String) {
            app.buttons["accounts-ledger"].firstMatch.tap()
            app.buttons[name].firstMatch.tap()
        }
        shoot("assets-ledger-all")
        choose("Work")
        XCTAssertTrue(app.buttons["account-Rewards Card"].firstMatch.waitForNonExistence(timeout: 5))
        sleep(1)
        shoot("assets-ledger-work")
        find(app.buttons["account-Everyday Bank"].firstMatch)
        shoot("assets-ledger-work-list")
        top()
        app.buttons["accounts-ledger"].firstMatch.tap()
        app.buttons["Choose accounts"].firstMatch.tap()
        let tick = find(app.switches["in-ledger-Rewards Card"].firstMatch)
        shoot("assets-ledger-choose")
        tick.coordinate(withNormalizedOffset: CGVector(dx: 0.92, dy: 0.5)).tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(find(app.buttons["account-Rewards Card"].firstMatch).exists)
        choose("All ledgers")
    }

    /// Arranging one ledger leaves the others alone.
    func testOrderByLedger() {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "accounts", "-appearance", "light", "-AppleLanguages", "(en)", "-twoLedgers"]
        app.launch()
        XCTAssertTrue(app.buttons["accounts-ledger"].waitForExistence(timeout: 10))
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'"))
        /// Opens the arrange page for a ledger, on its types.
        func arrange(_ ledger: String) {
            top()
            app.buttons["accounts-ledger"].firstMatch.tap()
            app.buttons[ledger].firstMatch.tap()
            find(app.buttons["arrange-accounts"].firstMatch).tap()
            XCTAssertTrue(app.navigationBars["Arrange accounts"].waitForExistence(timeout: 5))
            app.buttons["Types only"].firstMatch.tap()
            XCTAssertTrue(handles.element(boundBy: 1).waitForExistence(timeout: 5))
        }
        func done() {
            app.buttons["arrange-accounts-done"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Arrange accounts"].waitForNonExistence(timeout: 5))
        }
        arrange("Work")
        let first = handles.element(boundBy: 0).label, second = handles.element(boundBy: 1).label
        handles.element(boundBy: 1).press(forDuration: 0.6, thenDragTo: handles.element(boundBy: 0), withVelocity: .slow, thenHoldForDuration: 0.3)
        sleep(1)
        XCTAssertEqual(handles.element(boundBy: 0).label, second)
        shoot("assets-arrange-ledger")
        done()
        arrange("All ledgers")
        XCTAssertEqual(handles.element(boundBy: 0).label, first, "The other ledgers keep their order")
        done()
        arrange("Work")
        XCTAssertEqual(handles.element(boundBy: 0).label, second, "The ledger keeps its own order")
        done()
    }

    func testAccountsAsCharts() {
        open()
        resetCards()
        find(app.buttons["show-as"].firstMatch).tap()
        XCTAssertTrue(app.navigationBars["Show accounts as"].waitForExistence(timeout: 5))
        app.swipeUp()
        sleep(1)
        shoot("assets-show-as")
        app.buttons["style-pie"].firstMatch.tap()
        find(app.buttons["part-Bank account"].firstMatch).tap()
        find(app.buttons["account-Maybank"].firstMatch)
        sleep(1)
        shoot("assets-view-pie")
        app.buttons["account-Maybank"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Maybank"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        top()
        show("pies")
        find(app.buttons["pie-Bank account"].firstMatch)
        shoot("assets-view-pies")
        app.buttons["pie-Bank account"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Bank account"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("assets-view-one-group")
        app.navigationBars.buttons.firstMatch.tap()
        top()
        show("blocks")
        find(app.buttons["part-Bank account"].firstMatch)
        shoot("assets-view-blocks")
        top()
        show("bars")
        find(app.buttons["account-Maybank"].firstMatch)
        shoot("assets-view-bars")
        top()
        show("compact")
    }

    func testCardsAndTheirPages() {
        open()
        resetCards()
        shoot("assets-top")
        app.buttons["add-card"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Add a card"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("assets-gallery")
        let pages = [("balances", "Balances compared"), ("gains", "Gain each month"), ("flow", "Money in and out"), ("limits", "Credit used"), ("balance", "Assets and debts")]
        for (kind, _) in pages { find(app.buttons["add-assets.\(kind)"].firstMatch).tap() }
        shoot("assets-gallery-lower")
        app.buttons["Done"].firstMatch.tap()
        for (kind, title) in [("parts", "What you own"), ("changes", "What moved"), ("history", "Growth over time")] + pages {
            find(app.buttons["card-assets.\(kind)"].firstMatch)
            shoot("assets-card-\(kind)")
            app.buttons["card-assets.\(kind)"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 5), title)
            sleep(1)
            shoot("assets-page-\(kind)")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["Accounts"].waitForExistence(timeout: 5))
        }
        top()
        // Another shape, from the card's own options.
        app.editCard("assets.parts")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Shape'")).firstMatch.tap()
        app.buttons["Blocks"].firstMatch.tap()
        app.buttons["Medium"].firstMatch.tap()
        app.finishEditing()
        sleep(1)
        shoot("assets-blocks")
        resetCards()
    }

    func testLooksOfTheList() {
        open("dark")
        resetCards()
        find(app.buttons["group-and-sort"].firstMatch)
        find(app.buttons["account-OCBC 360"].firstMatch)
        shoot("assets-compact-dark")
        app.swipeUp()
        shoot("assets-compact-lower-dark")
        top()
        show("wallet")
        app.swipeUp(velocity: .slow)
        shoot("assets-wallet-dark")
        app.swipeDown(velocity: .slow)
        find(app.buttons["group-and-sort"].firstMatch).tap()
        app.buttons["Bank"].firstMatch.tap()
        app.buttons["group-and-sort"].firstMatch.tap()
        app.buttons["A to Z"].firstMatch.tap()
        show("list")
        app.swipeUp(velocity: .slow)
        shoot("assets-list-dark")
        find(app.buttons["account-Maybank"].firstMatch).tap()
        XCTAssertTrue(app.navigationBars["Maybank"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        top()
        find(app.buttons["group-and-sort"].firstMatch).tap()
        app.buttons["My types"].firstMatch.tap()
        app.buttons["group-and-sort"].firstMatch.tap()
        app.buttons["My order"].firstMatch.tap()
        show("compact")
    }

    func testATypeOfYourOwn() {
        open()
        resetCards()
        find(app.buttons["arrange-accounts"].firstMatch).tap()
        find(app.buttons["Icons and logos"].firstMatch).tap()
        XCTAssertTrue(app.navigationBars["Types and icons"].waitForExistence(timeout: 5))
        shoot("assets-types")
        app.buttons["New type"].firstMatch.tap()
        let field = app.textFields["Name of the type"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        XCTAssertTrue(app.navigationBars["New type"].exists)
        field.typeText("Overseas")
        shoot("assets-new-type")
        app.buttons["Save"].firstMatch.tap()
        for name in ["Maybank", "Wise"] { find(app.buttons["pick-\(name)"].firstMatch).tap() }
        shoot("assets-types-chosen")
        app.buttons["move-accounts"].firstMatch.tap()
        app.buttons["Overseas"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["arrange-accounts-done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Arrange accounts"].waitForNonExistence(timeout: 5))
        // Only the two chosen accounts are in it.
        XCTAssertTrue(find(app.buttons.matching(NSPredicate(format: "label CONTAINS 'Overseas, 2'")).firstMatch).exists)
        shoot("assets-own-type")
    }

    /// Types and accounts are put in order by dragging.
    func testArrange() {
        open()
        resetCards()
        find(app.buttons["arrange-accounts"].firstMatch).tap()
        XCTAssertTrue(app.navigationBars["Arrange accounts"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("assets-arrange")
        app.buttons["Types only"].firstMatch.tap()
        let handles = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Reorder'"))
        XCTAssertTrue(handles.element(boundBy: 1).waitForExistence(timeout: 5))
        let second = handles.element(boundBy: 1).label
        // A drag can land short while the list is still settling, so it gets one more try.
        for _ in 0..<2 where handles.element(boundBy: 0).label != second {
            handles.element(boundBy: 1).press(forDuration: 0.6, thenDragTo: handles.element(boundBy: 0), withVelocity: .slow, thenHoldForDuration: 0.3)
            sleep(1)
        }
        shoot("assets-arrange-types")
        XCTAssertEqual(handles.element(boundBy: 0).label, second)
        app.buttons["arrange-accounts-done"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Arrange accounts"].waitForNonExistence(timeout: 5))
        find(app.buttons["account-OCBC 360"].firstMatch)
        shoot("assets-arranged")
    }

    func testANameGivesTheBankItsIcon() {
        open(many: false)
        app.buttons["Add account"].firstMatch.tap()
        let field = app.textFields["Name"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("OCBC credit card")
        shoot("assets-new")
        // The section with a card's limit only shows for that type.
        XCTAssertTrue(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Credit card' OR value CONTAINS 'Credit card' OR label == 'Credit limit'")).firstMatch.waitForExistence(timeout: 5), "The type follows the name")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(find(app.buttons["account-OCBC credit card"].firstMatch).exists)
        shoot("assets-new-tile")
    }

    func testChinese() {
        open("light", "zh-Hans")
        shoot("assets-top-chinese")
        find(app.buttons["account-OCBC 360"].firstMatch)
        shoot("assets-compact-chinese")
    }
}
