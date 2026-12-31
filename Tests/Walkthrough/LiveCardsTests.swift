import XCTest

/// Adds the cards with outside information to the Records page, with sample answers instead of the internet.
@MainActor
final class LiveCardsTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    private func open(_ look: String = "light", _ language: String = "en") {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "home", "-appearance", look, "-AppleLanguages", "(\(language))"]
        app.launch()
    }

    /// Scrolls until the element is clear of the tab bar.
    @discardableResult
    private func find(_ id: String, up: Bool = true) -> XCUIElement {
        let element = app.buttons[id].firstMatch
        for _ in 0..<12 where !element.exists || !element.isHittable || element.frame.maxY > app.frame.height - 110 { if up { app.swipeUp(velocity: .slow) } else { app.swipeDown(velocity: .slow) } }
        // It can also have gone past: the gallery's two columns are not always in the order asked for.
        for _ in 0..<12 where !element.exists || !element.isHittable { if up { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) } }
        XCTAssertTrue(element.exists, id)
        return element
    }

    private func clear() {
        find("add-card").tap()
        XCTAssertTrue(app.buttons["arrange-cards"].waitForExistence(timeout: 5))
        app.buttons["arrange-cards"].firstMatch.tap()
        find("Back to the standard cards").tap()
        app.navigationBars.buttons.firstMatch.tap()
    }

    private func add(_ kinds: [String]) {
        for kind in kinds {
            let id = "add-live.\(kind)"
            find(id)
            // A tap while the list is still coasting only stops it, and no card is added.
            sleep(1)
            find(id).tap()
            sleep(1)
            if find(id).value as? String == "0" { find(id).tap() }
            XCTAssertEqual(find(id).value as? String, "1", id)
        }
    }

    func testAddEditFoldAndRemove() {
        open()
        clear()
        shoot("live-gallery")
        add(["clock", "weather", "stocks", "news"])
        app.buttons["Done"].firstMatch.tap()
        find("title-live.weather")
        shoot("live-small")
        find("title-live.stocks").tap()
        XCTAssertTrue(app.navigationBars["Stock prices"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("live-stocks-page")
        app.navigationBars.buttons.firstMatch.tap()
        app.editCard("live.stocks")
        app.showOnlyTheTitle()
        app.finishEditing()
        app.editCard("live.news")
        sleep(1)
        shoot("live-edit")
        app.finishEditing()
        XCTAssertTrue(find("headline").exists)
        shoot("live-folded")
        app.removeCard("live.news")
        clear()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["title-live.stocks"].waitForNonExistence(timeout: 5))
    }

    func testOtherCardsInDark() {
        open("dark")
        clear()
        // In the gallery's order, because find only scrolls one way.
        add(["news", "rates", "storage", "countdown"])
        app.buttons["Done"].firstMatch.tap()
        find("title-live.rates")
        shoot("live-news-dark")
        find("rate-USD-SGD").tap()
        XCTAssertTrue(app.buttons["rate-SGD-USD"].waitForExistence(timeout: 5))
        find("title-live.countdown")
        sleep(2)
        shoot("live-others-dark")
        clear()
        app.buttons["Done"].firstMatch.tap()
    }

    func testChinese() {
        open("light", "zh-Hans")
        find("add-card").tap()
        XCTAssertTrue(app.buttons["arrange-cards"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("live-gallery-chinese")
    }

    func testRateCharts() {
        open()
        clear()
        add(["rate", "compare", "stock"])
        app.buttons["Done"].firstMatch.tap()
        find("title-live.rate")
        shoot("live-rate-chart")
        find("title-live.rate").tap()
        XCTAssertTrue(app.navigationBars["USD / SGD"].waitForExistence(timeout: 5))
        app.buttons["1 year"].firstMatch.tap()
        sleep(1)
        shoot("live-rate-page")
        app.buttons["swap-page"].tap()
        XCTAssertTrue(app.navigationBars["SGD / USD"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("live-rate-turned")
        app.navigationBars.buttons.firstMatch.tap()
        find("swap-rate").tap()
        // The label can take a moment to change after the tap, so wait for it.
        let swapped = XCTNSPredicateExpectation(predicate: NSPredicate(format: "label CONTAINS %@", "1 USD in SGD"), object: find("swap-rate"))
        XCTAssertEqual(XCTWaiter().wait(for: [swapped], timeout: 5), .completed)
        sleep(1)
        shoot("live-rate-swapped")
        find("title-live.stock")
        shoot("live-compare")
        clear()
        app.buttons["Done"].firstMatch.tap()
    }

    func testPanel() {
        open()
        let panel = app.descendants(matching: .any)["live-panel"].firstMatch
        XCTAssertTrue(panel.waitForExistence(timeout: 10))
        shoot("panel")
        panel.tap()
        sleep(1)
        shoot("panel-next")
        panel.tap()
        sleep(1)
        shoot("panel-third")
        panel.press(forDuration: 1.2)
        // Longer than a slide stays, so a turn while the menu is open shows up here.
        sleep(6)
        shoot("panel-menu")
        app.buttons["Customise the panel"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Live panel"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("panel-settings")
        app.buttons["panel-add"].firstMatch.tap()
        XCTAssertTrue(app.buttons["panel-add-cities"].waitForExistence(timeout: 5))
        app.buttons["panel-add-cities"].tap()
        shoot("panel-add")
        app.navigationBars["Add to the panel"].buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["panel-cities"].waitForExistence(timeout: 5))
        app.buttons["Done"].firstMatch.tap()
        // It scrolls away with the page.
        app.swipeUp()
        sleep(1)
        shoot("panel-scrolled")
        app.swipeDown()
        app.swipeDown()
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        panel.press(forDuration: 1.2)
        app.buttons["Customise the panel"].firstMatch.tap()
        find("panel-stays").tap()
        app.buttons["Stays at the top"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        app.swipeUp()
        sleep(1)
        shoot("panel-stays")
        XCTAssertTrue(panel.exists)
        app.terminate()
        open("dark")
        sleep(2)
        shoot("panel-dark")
        XCTAssertTrue(panel.waitForExistence(timeout: 5))
        panel.press(forDuration: 1.2)
        app.buttons["Hide the panel"].firstMatch.tap()
        app.alerts.buttons["OK"].firstMatch.tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
    }
}
