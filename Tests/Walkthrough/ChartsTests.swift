import XCTest

/// Opens every extra chart with sample data, touches it, and saves pictures.
@MainActor
final class ChartsTests: XCTestCase {
    private var app: XCUIApplication!

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    private func openCharts(_ look: String, _ language: String = "en") {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", "stats", "-appearance", look, "-AppleLanguages", "(\(language))"]
        app.launch()
        let link = app.navigationBars.buttons[language == "en" ? "Add a chart" : "添加图表"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 10))
        link.tap()
        XCTAssertTrue(chart("pace").waitForExistence(timeout: 5))
    }

    private func chart(_ id: String) -> XCUIElement { app.buttons["chart-\(id)"].firstMatch }

    private func visit(_ id: String, _ use: () -> Void = {}) {
        for _ in 0..<4 where !chart(id).exists || chart(id).frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        chart(id).tap()
        XCTAssertTrue(chart(id).waitForNonExistence(timeout: 5), "\(id) did not open")
        sleep(2)
        use()
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(chart(id).waitForExistence(timeout: 5))
    }

    func testEveryChartOpensInDarkAndChinese() {
        openCharts("dark")
        shoot("charts-list-dark")
        for id in ["pace", "flow", "map", "heat", "rhythm", "trend", "changes", "kept", "sizes"] { visit(id) { shoot("chart-\(id)-dark") } }
        openCharts("light", "zh-Hans")
        for id in ["flow", "rhythm"] { visit(id) { shoot("chart-\(id)-chinese") } }
    }

    func testKeepAChartOnTheStatisticsPage() {
        openCharts("light")
        let pin = app.buttons["pin-flow"].firstMatch
        XCTAssertEqual(pin.label, "Add to the Statistics page")
        pin.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == 'pin-flow' AND label BEGINSWITH 'Remove'")).firstMatch.waitForExistence(timeout: 5))
        shoot("charts-list")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Statistics"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("stats-top")
        let options = app.buttons["options-flow"].firstMatch
        for _ in 0..<8 where !options.exists || options.frame.maxY > app.frame.height - 400 { app.swipeUp(velocity: .slow) }
        sleep(1)
        shoot("stats-pinned")
        options.tap()
        app.buttons["Remove"].firstMatch.tap()
        XCTAssertTrue(options.waitForNonExistence(timeout: 5))
        let pace = app.buttons["open-pace"].firstMatch
        for _ in 0..<4 where !pace.exists { app.swipeDown(velocity: .slow) }
        pace.tap()
        XCTAssertTrue(app.navigationBars["Spending pace"].waitForExistence(timeout: 5))
    }

    func testChartsRespondToTouch() {
        openCharts("light")
        let middle = app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.5))
        visit("pace") {
            middle.press(forDuration: 0.6, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.3, dy: 0.5)))
            shoot("chart-pace")
        }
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
        visit("heat") {
            app.descendants(matching: .any)["heat-grid"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)).tap()
            sleep(1)
            shoot("chart-heat")
        }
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
