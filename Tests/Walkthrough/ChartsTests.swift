import XCTest

/// Opens every extra chart with sample data, touches it, and saves pictures.
@MainActor
final class ChartsTests: XCTestCase {
    private var app: XCUIApplication!

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    /// Opens Statistics with the standard cards.
    private func open(_ look: String, _ language: String = "en") {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "stats", "-appearance", look, "-AppleLanguages", "(\(language))", "-cards.statistics", "none"]
        app.launch()
        XCTAssertTrue(app.buttons["add-card"].waitForExistence(timeout: 10))
    }

    @discardableResult
    private func find(_ element: XCUIElement, clear: CGFloat = 110) -> XCUIElement {
        for _ in 0..<14 where !element.exists || !element.isHittable || element.frame.maxY > app.frame.height - clear { app.swipeUp(velocity: .slow) }
        return element
    }

    private func gallery() { app.buttons["add-card"].firstMatch.tap(); XCTAssertTrue(app.buttons["arrange-cards"].waitForExistence(timeout: 5)) }
    private func preview(_ id: String) -> XCUIElement { app.buttons["preview-stats.\(id)"].firstMatch }

    /// Opens a chart in full from the gallery, uses it, and comes back.
    private func visit(_ id: String, _ use: () -> Void = {}) {
        find(preview(id), clear: 60).tap()
        // A tap while the page before is still sliding away goes nowhere.
        if !app.buttons["add-this"].waitForExistence(timeout: 4) { preview(id).tap() }
        XCTAssertTrue(app.buttons["add-this"].waitForExistence(timeout: 5), id)
        find(app.buttons["full-stats.\(id)"].firstMatch, clear: 40).tap()
        sleep(2)
        use()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["add-this"].waitForExistence(timeout: 5), id)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["arrange-cards"].waitForExistence(timeout: 5), id)
    }

    func testCardsFoldResizeMoveAndGo() {
        open("light")
        shoot("stats-top")
        gallery()
        shoot("gallery-top")
        app.swipeUp(velocity: .slow)
        shoot("gallery-middle")
        app.swipeUp(velocity: .slow)
        shoot("gallery-lower")
        app.swipeDown(velocity: .fast); app.swipeDown(velocity: .fast)
        // Tapping a preview shows it large, with its sizes.
        find(preview("shape"), clear: 40).tap()
        XCTAssertTrue(app.buttons["add-this"].waitForExistence(timeout: 5))
        shoot("gallery-one")
        app.buttons["Large"].firstMatch.tap()
        app.buttons["add-this"].firstMatch.tap()
        XCTAssertTrue(app.buttons["arrange-cards"].waitForExistence(timeout: 5))
        app.buttons["arrange-cards"].firstMatch.tap()
        XCTAssertTrue(app.buttons["remove-stats.shape"].waitForExistence(timeout: 5))
        shoot("cards-arrange")
        app.navigationBars.buttons.firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()

        // Folding hides the chart and keeps the title.
        let fold = app.buttons["fold-stats.bars"].firstMatch
        XCTAssertTrue(fold.waitForExistence(timeout: 5))
        fold.tap()
        app.buttons["fold-summary"].firstMatch.tap()
        sleep(1)
        XCTAssertEqual(fold.label, "Unfold")
        shoot("stats-folded")
        app.buttons["fold-summary"].firstMatch.tap()

        // The menu edits a card in place.
        app.buttons["menu-stats.bars"].firstMatch.tap()
        app.buttons["Edit card"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Edit card"].waitForExistence(timeout: 5))
        shoot("card-edit")
        app.buttons["Small"].firstMatch.tap()
        app.navigationBars["Edit card"].buttons["Done"].firstMatch.tap()

        find(app.buttons["menu-stats.days"].firstMatch, clear: 300)
        shoot("stats-small")
        find(app.buttons["menu-stats.shape"].firstMatch, clear: 460)
        sleep(1)
        shoot("stats-shape")
        app.buttons["menu-stats.shape"].firstMatch.tap()
        app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(app.buttons["menu-stats.shape"].firstMatch.waitForNonExistence(timeout: 5))
        let pace = app.buttons["title-stats.pace"].firstMatch
        for _ in 0..<4 where !pace.exists || !pace.isHittable { app.swipeDown(velocity: .slow) }
        pace.tap()
        XCTAssertTrue(app.navigationBars["Spending pace"].waitForExistence(timeout: 5))
    }

    func testEveryChartOpensInDarkAndChinese() {
        open("dark")
        gallery()
        shoot("gallery-dark")
        for id in ["bars", "balance", "shape", "days", "years", "largest", "budgets"] {
            visit(id) { shoot("chart-\(id)-dark") }
        }
        open("light", "zh-Hans")
        shoot("stats-cards-chinese")
        gallery()
        shoot("gallery-chinese")
        for id in ["steps", "shape"] { visit(id) { shoot("chart-\(id)-chinese") } }
    }

    func testChartsRespondToTouch() {
        open("light")
        gallery()
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        visit("pace") {
            middle.press(forDuration: 0.6, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
            shoot("chart-pace")
        }
        visit("steps") { shoot("chart-steps") }
        visit("flow") {
            app.buttons["Year"].firstMatch.tap()
            let home = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Home'")).firstMatch
            XCTAssertTrue(home.waitForExistence(timeout: 5))
            home.tap()
            XCTAssertTrue(app.buttons["Show records"].waitForExistence(timeout: 5), "Tapping a stream shows its details")
            sleep(1)
            shoot("chart-flow")
        }
        visit("map") {
            app.buttons["Year"].firstMatch.tap()
            sleep(1)
            app.buttons["Food"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Groceries"].waitForExistence(timeout: 5), "Tapping a category opens it")
            sleep(1)
            shoot("chart-map-inside")
            app.buttons["All categories"].firstMatch.tap()
            XCTAssertTrue(app.buttons["Food"].waitForExistence(timeout: 5))
        }
        visit("days") {
            app.buttons.matching(NSPredicate(format: "value CONTAINS '$' AND NOT value CONTAINS '$0.00'")).firstMatch.tap()
            sleep(1)
            shoot("chart-days")
        }
        visit("heat") {
            app.descendants(matching: .any)["heat-grid"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            sleep(1)
            shoot("chart-heat")
        }
        visit("years") { shoot("chart-years") }
        visit("rhythm") {
            app.buttons["Year"].firstMatch.tap()
            app.buttons["Number of purchases"].firstMatch.tap()
            sleep(1)
            shoot("chart-rhythm")
        }
        visit("trend") {
            app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Food'")).firstMatch.tap()
            sleep(1)
            shoot("chart-trend-alone")
        }
        visit("changes") { shoot("chart-changes") }
        visit("kept") { shoot("chart-kept") }
        visit("sizes") {
            app.buttons["Year"].firstMatch.tap()
            sleep(1)
            middle.tap()
            sleep(1)
            shoot("chart-sizes")
        }
    }
}
