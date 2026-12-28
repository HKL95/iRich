import XCTest

/// Looks for iRich inside Apple's Shortcuts app, using whichever copy of iRich is installed.
@MainActor
final class ShortcutsAppTests: XCTestCase {
    private let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")

    private func look(_ name: String) {
        if let folder = ProcessInfo.processInfo.environment["SHOTS"] {
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
        }
        let labels = shortcuts.descendants(matching: .any).allElementsBoundByIndex.prefix(150).map(\.label).filter { !$0.isEmpty }
        print("SEEN \(name):", labels.joined(separator: " | "))
    }

    func testActionsAreListed() {
        shortcuts.launch()
        sleep(5)
        look("1-open")
        for name in ["Continue", "Get Started", "Not Now", "OK"] where shortcuts.buttons[name].exists { shortcuts.buttons[name].tap(); sleep(2) }
        look("2-library")
        for name in ["Create Shortcut", "New Shortcut", "Add", "plus"] where shortcuts.buttons[name].firstMatch.exists {
            shortcuts.buttons[name].firstMatch.tap()
            break
        }
        sleep(4)
        look("3-editor")
        let field = shortcuts.searchFields.firstMatch.exists ? shortcuts.searchFields.firstMatch : shortcuts.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5), "No search field for actions")
        field.tap()
        field.typeText("iRich")
        sleep(4)
        look("4-search")
        let found = shortcuts.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS[c] 'Add Expense'")).firstMatch
        XCTAssertTrue(found.waitForExistence(timeout: 8), "iRich has no actions in the Shortcuts app")
    }
}
