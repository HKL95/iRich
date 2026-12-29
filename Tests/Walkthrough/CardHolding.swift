import XCTest

/// Cards carry no buttons: holding one starts arranging, and tapping it there opens its options.
@MainActor
extension XCUIApplication {
    /// Brings the card's title to where it can be held.
    private func reach(_ element: XCUIElement) {
        for _ in 0..<14 where !element.exists || !element.isHittable || element.frame.maxY > frame.height - 120 { swipeUp(velocity: .slow) }
        for _ in 0..<14 where !element.exists || !element.isHittable { swipeDown(velocity: .slow) }
    }

    func holdCard(_ kind: String) {
        let title = buttons["title-\(kind)"].firstMatch
        reach(title)
        title.press(forDuration: 0.9)
        XCTAssertTrue(buttons["arrange-done"].waitForExistence(timeout: 5), "Holding \(kind) starts arranging")
        sleep(1)
    }

    /// Opens the card's options. `finishEditing` closes them again.
    func editCard(_ kind: String) {
        holdCard(kind)
        let card = descendants(matching: .any)["arranged-\(kind)"].firstMatch
        for _ in 0..<10 where card.frame.minY > frame.height - 240 { swipeUp(velocity: .slow) }
        for _ in 0..<10 where card.frame.minY < 110 { swipeDown(velocity: .slow) }
        // Near the top and in the middle: clear of the minus sign and of the bar at the bottom.
        card.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: card.frame.width / 2, dy: 30)).tap()
        XCTAssertTrue(navigationBars["Edit card"].waitForExistence(timeout: 5), kind)
    }

    func finishEditing() {
        navigationBars["Edit card"].buttons["Done"].firstMatch.tap()
        XCTAssertTrue(navigationBars["Edit card"].waitForNonExistence(timeout: 5))
        buttons["arrange-done"].firstMatch.tap()
        XCTAssertTrue(buttons["arrange-done"].waitForNonExistence(timeout: 5))
    }

    /// In the card's options.
    func showOnlyTheTitle() {
        let choice = switches["Show only the title"].firstMatch
        XCTAssertTrue(choice.waitForExistence(timeout: 5))
        choice.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
    }

    func removeCard(_ kind: String) {
        holdCard(kind)
        let minus = buttons["take-\(kind)"].firstMatch
        for _ in 0..<10 where minus.frame.maxY > frame.height - 180 { swipeUp(velocity: .slow) }
        for _ in 0..<10 where minus.frame.minY < 100 { swipeDown(velocity: .slow) }
        minus.tap()
        XCTAssertTrue(minus.waitForNonExistence(timeout: 5), kind)
        buttons["arrange-done"].firstMatch.tap()
        XCTAssertTrue(buttons["title-\(kind)"].waitForNonExistence(timeout: 5), kind)
    }
}
