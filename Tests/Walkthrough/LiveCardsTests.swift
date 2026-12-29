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

    private func add(_ kinds: [String]) { for kind in kinds { find("add-live.\(kind)").tap() } }

    func testAddEditFoldAndRemove() {
        open()
        clear()
        shoot("live-gallery")
        add(["clock", "weather", "stocks", "news"])
        app.buttons["Done"].firstMatch.tap()
        find("menu-live.weather")
        shoot("live-small")
        find("title-live.stocks").tap()
        XCTAssertTrue(app.navigationBars["Stock prices"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("live-stocks-page")
        app.navigationBars.buttons.firstMatch.tap()
        find("fold-live.stocks").tap()
        sleep(1)
        find("menu-live.news").tap()
        app.buttons["Edit card"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Edit card"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("live-edit")
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(find("headline").exists)
        shoot("live-folded")
        find("menu-live.news").tap()
        app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(app.buttons["menu-live.news"].waitForNonExistence(timeout: 5))
        clear()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["menu-live.stocks"].waitForNonExistence(timeout: 5))
    }

    func testOtherCardsInDark() {
        open("dark")
        clear()
        // In the gallery's order, because find only scrolls one way.
        add(["news", "rates", "storage", "countdown"])
        app.buttons["Done"].firstMatch.tap()
        find("menu-live.rates")
        shoot("live-news-dark")
        find("menu-live.countdown")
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
}
