import XCTest

/// Chooses wallpapers as a person would, and takes pictures of the pages on top of them.
@MainActor
final class WallpaperTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws { continueAfterFailure = false }

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    /// - Parameter layout: Choices for this start only, as the app saves them.
    private func open(_ screen: String, look: String = "system", language: String = "en", layout: String? = nil) {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-screen", screen, "-appearance", look, "-AppleLanguages", "(\(language))"]
        if let layout { app.launchArguments += ["-layout", "<" + Data(layout.utf8).map { String(format: "%02x", $0) }.joined() + ">"] }
        app.launch()
    }

    private func openWallpaper() {
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("wallpaper")
        app.buttons["Layout and look"].firstMatch.tap()
        find("wallpaper").tap()
        XCTAssertTrue(app.navigationBars["Wallpaper"].waitForExistence(timeout: 5))
    }

    @discardableResult
    private func find(_ id: String) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        for _ in 0..<8 where !element.exists || !element.isHittable || element.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(element.exists, id)
        return element
    }

    func testPagesOverEffects() {
        for (look, effect, colours) in [("dark", "aurora", "ocean"), ("light", "liquid", "rose")] {
            open("home", look: look, layout: #"{"backdrop":"effect","wallpaper":{"effect":"\#(effect)","colours":"\#(colours)"}}"#)
            for name in ["Records", "Statistics", "Accounts", "More"] {
                app.tabBars.buttons[name].firstMatch.tap()
                sleep(2)
                shoot("wallpaper-\(look)-\(name)")
                if name == "Records" { app.swipeUp(); sleep(1); shoot("wallpaper-\(look)-Records-list") }
            }
            // A page that is pushed, a card gallery and the sheet for a new record stand on the same wallpaper.
            let currencies = app.buttons["Currencies"].firstMatch
            for _ in 0..<4 where !currencies.isHittable { app.swipeDown(velocity: .slow) }
            currencies.tap()
            sleep(2)
            shoot("wallpaper-\(look)-pushed")
            app.navigationBars.buttons.firstMatch.tap()
            app.buttons["Add record"].firstMatch.tap()
            sleep(2)
            shoot("wallpaper-\(look)-new-record")
            app.buttons["Cancel"].firstMatch.tap()
        }
    }

    func testSettingsAndLockScreenOverAnEffect() {
        open("more", look: "dark", layout: #"{"backdrop":"effect","wallpaper":{"effect":"silk","colours":"violet"}}"#)
        for name in ["Layout and look", "Preferences", "Passcode"] {
            let page = app.buttons[name].firstMatch
            for _ in 0..<6 where !page.exists || page.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
            page.tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5))
            sleep(1)
            shoot("wallpaper-\(name)")
            if name != "Passcode" {
                app.swipeUp()
                sleep(1)
                shoot("wallpaper-\(name)-scrolled")
                app.navigationBars.buttons.firstMatch.tap()
            }
        }
        let toggle = app.switches["Passcode"].firstMatch.switches.firstMatch, prompt = app.staticTexts["Choose a 6-digit passcode"]
        toggle.tap()
        // A tap can get lost while the page is still settling.
        if !prompt.waitForExistence(timeout: 5) {
            shoot("wallpaper-passcode-tap-lost")
            toggle.tap()
        }
        XCTAssertTrue(prompt.waitForExistence(timeout: 5))
        for _ in 0..<2 { for digit in "123456" { app.buttons[String(digit)].firstMatch.tap() } }
        XCTAssertTrue(app.buttons["Change passcode"].waitForExistence(timeout: 5))
        app.switches["Face ID or Touch ID"].firstMatch.switches.firstMatch.tap()
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.staticTexts["Enter your passcode"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("wallpaper-lock")
    }

    func testChooseAnEffect() {
        open("more")
        openWallpaper()
        sleep(2)
        shoot("wallpaper-page")
        app.buttons["wallpaper-silk"].firstMatch.tap()
        XCTAssertTrue(app.buttons["wallpaper-silk"].firstMatch.isSelected)
        find("palette-violet").tap()
        XCTAssertTrue(app.buttons["palette-violet"].firstMatch.isSelected)
        app.buttons["Lively"].firstMatch.tap()
        sleep(1)
        shoot("wallpaper-options")
        // It is still there the next time.
        open("more", look: "dark", language: "zh-Hans")
        sleep(2)
        shoot("wallpaper-chinese")
        open("more")
        openWallpaper()
        XCTAssertTrue(app.buttons["wallpaper-silk"].firstMatch.isSelected)
        app.buttons["wallpaper-standard"].firstMatch.tap()
        XCTAssertTrue(app.buttons["wallpaper-standard"].firstMatch.isSelected)
        XCTAssertFalse(app.buttons["Lively"].exists)
    }

    func testOwnPicture() {
        open("more")
        openWallpaper()
        find("add-wallpaper").tap()
        // The iPhone's own picture chooser, with the simulator's sample pictures.
        let photos = app.images.matching(NSPredicate(format: "identifier == 'PXGGridLayout-Info'"))
        // On a new simulator the chooser sometimes stays empty the first time, so it gets one more go.
        if !photos.firstMatch.waitForExistence(timeout: 60) {
            shoot("wallpaper-photos-empty")
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.096, dy: 0.165)).tap()
            sleep(3)
            find("add-wallpaper").tap()
        }
        XCTAssertTrue(photos.firstMatch.waitForExistence(timeout: 60), app.debugDescription)
        sleep(2)
        shoot("wallpaper-photos")
        // The chooser runs outside the app, so its parts count as out of reach. Touching their place on screen works.
        let middle = CGVector(dx: 0.5, dy: 0.5)
        photos.element(boundBy: 0).coordinate(withNormalizedOffset: middle).tap()
        photos.element(boundBy: 1).coordinate(withNormalizedOffset: middle).tap()
        sleep(1)
        shoot("wallpaper-photos-chosen")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.904, dy: 0.165)).tap()
        let mine = app.buttons.matching(identifier: "wallpaper-picture")
        for i in 0..<60 where mine.count < 2 {
            if i == 5 { shoot("wallpaper-own-adding") }
            sleep(1)
        }
        shoot("wallpaper-own")
        XCTAssertEqual(mine.count, 2, app.alerts.firstMatch.exists ? "Refused" : app.debugDescription)
        find("Blur")
        shoot("wallpaper-own-options")
        app.tabBars.buttons["Records"].firstMatch.tap()
        sleep(2)
        shoot("wallpaper-own-Records")
        app.tabBars.buttons["Statistics"].firstMatch.tap()
        sleep(2)
        shoot("wallpaper-own-Statistics")
        app.tabBars.buttons["More"].firstMatch.tap()
        // Remove them again, which brings the plain background back.
        for left in [1, 0] {
            let one = app.buttons.matching(identifier: "wallpaper-picture").firstMatch
            for _ in 0..<4 where !one.isHittable { app.swipeDown(velocity: .slow) }
            one.press(forDuration: 1.2)
            app.buttons["Remove"].firstMatch.tap()
            for _ in 0..<10 where mine.count > left { sleep(1) }
            XCTAssertEqual(mine.count, left)
        }
    }
}
