import XCTest

/// Uses the app as a person would, with sample data, and saves a picture of each screen.
@MainActor
final class WalkthroughTests: XCTestCase {
    private var app: XCUIApplication!

    override func setUp() async throws {
        app = XCUIApplication()
        app.launchArguments = ["-demo", "-AppleLanguages", "(en)"]
    }

    private func shoot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder).appending(path: "\(name).png"))
    }

    private func open(_ screen: String) {
        app.launchArguments += ["-screen", screen]
        app.launch()
    }

    /// Leaves out the tab bar, whose buttons can cover a row.
    private func row(_ name: String) -> XCUIElement {
        // A row with a value after its name, such as a count, is labelled with both.
        let row = app.buttons.matching(NSPredicate(format: "label == %@ OR label BEGINSWITH %@", name, name + ",")).firstMatch
        for _ in 0..<4 where !row.exists || row.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        return row
    }

    func testEveryPageUnderMore() {
        continueAfterFailure = true
        open("more")
        for name in ["Budgets", "Recurring", "Claims", "Savings", "Installments", "Lent and borrowed", "Categories", "Tags", "Payees", "Ledgers",
                     "Templates", "Currencies", "Map", "Edit on a computer", "Import",
                     "Export", "Backups", "Sync and family", "Layout and look", "Passcode", "Reminders", "Preferences", "Shortcuts and links", "About"] {
            row(name).tap()
            XCTAssertTrue(app.navigationBars[name].waitForExistence(timeout: 5), "\(name) did not open")
            shoot("more-\(name)")
            app.navigationBars.buttons.firstMatch.tap()
            XCTAssertTrue(app.navigationBars["More"].waitForExistence(timeout: 5))
        }
    }

    func testSearchAndFavouritesInMore() {
        open("more")
        let search = app.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 5))
        search.tap()
        search.typeText("exchange")
        XCTAssertTrue(app.buttons["Currencies"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Claims"].exists)
        shoot("more-search")
        app.buttons["Currencies"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Currencies"].waitForExistence(timeout: 5))
        app.terminate()
        app.launch()
        app.buttons["Favourites"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Favourites"].waitForExistence(timeout: 5))
        app.buttons.containing(NSPredicate(format: "label CONTAINS 'Claims'")).element(boundBy: 0).tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Favourites"].waitForExistence(timeout: 5))
        XCTAssertEqual(app.buttons.matching(NSPredicate(format: "label == 'Claims'")).count, 2, "Claims is at the top and in its usual place")
        shoot("more-favourites")
    }

    func testAddFromEveryPageAndPickAMonth() {
        open("home")
        for name in ["Statistics", "Accounts", "More", "Records"] {
            app.tabBars.buttons[name].firstMatch.tap()
            app.buttons["Add record"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["New record"].waitForExistence(timeout: 5), "No new record from \(name)")
            app.buttons["Cancel"].firstMatch.tap()
            XCTAssertTrue(app.navigationBars["New record"].waitForNonExistence(timeout: 5))
            XCTAssertTrue(app.tabBars.buttons[name].firstMatch.isSelected, "\(name) should still be open")
        }
        app.buttons["month"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Previous year"].waitForExistence(timeout: 5))
        shoot("home-months")
        app.buttons["Previous year"].firstMatch.tap()
        app.buttons["Mar"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No records this month"].waitForExistence(timeout: 5))
        app.buttons["month"].firstMatch.tap()
        app.buttons["This month"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["No records this month"].waitForNonExistence(timeout: 5))
    }

    func testGroupedCategoryIcons() {
        open("home")
        app.buttons["Add record"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Coffee & snacks"].waitForExistence(timeout: 5), "Subcategories are in view without opening a category")
        shoot("icons-groups")
        app.buttons["Coffee & snacks"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Coffee & snacks"].firstMatch.isSelected)
        app.buttons["Home"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Utilities"].waitForExistence(timeout: 5))
        sleep(1)
        shoot("icons-jumped")
        for key in ["9", "9"] { app.buttons[key].firstMatch.tap() }
        app.buttons["Utilities"].firstMatch.tap()
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["-$99.00"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Utilities"].firstMatch.exists)
        app.terminate()
        app.launchArguments = ["-demo", "-AppleLanguages", "(en)", "-screen", "more"]
        app.launch()
        row("Categories").tap()
        app.buttons["Add category"].firstMatch.tap()
        let name = app.textFields["Name"].firstMatch
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Haircut")
        app.swipeUp(velocity: .slow)
        shoot("icons-editor")
        XCTAssertTrue(app.staticTexts["Food and drink"].waitForExistence(timeout: 5))
    }

    func testFoldADayAndPickABar() {
        open("home")
        let record = app.staticTexts["-$32.60"].firstMatch
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        let day = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Today'")).firstMatch
        day.tap()
        XCTAssertTrue(record.waitForNonExistence(timeout: 5), "Tapping a day's heading folds it")
        shoot("home-folded")
        day.tap()
        XCTAssertTrue(record.waitForExistence(timeout: 5))
        // The first day of the month has no records in the sample data.
        app.descendants(matching: .any)["daily-bars"].firstMatch.coordinate(withNormalizedOffset: CGVector(dx: 0.01, dy: 0.5)).tap()
        XCTAssertTrue(app.buttons["Show the whole month"].waitForExistence(timeout: 5))
        shoot("home-one-day")
        app.buttons["Show the whole month"].tap()
        XCTAssertTrue(app.buttons["Show the whole month"].waitForNonExistence(timeout: 5))
        app.buttons["Add record"].firstMatch.tap()
        let claim = app.descendants(matching: .any)["To claim"].firstMatch
        XCTAssertTrue(claim.waitForExistence(timeout: 5))
        claim.tap()
        sleep(1)
        shoot("entry-claim")
        app.buttons["date"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Date"].waitForExistence(timeout: 5))
        shoot("entry-date")
        app.navigationBars["Date"].buttons["Done"].tap()
        XCTAssertTrue(app.navigationBars["Date"].waitForNonExistence(timeout: 5))
    }

    func testFindAnUpdate() {
        open("more")
        row("About").tap()
        row("Check for updates").tap()
        let update = app.buttons["Update to iRich 0.1.999"].firstMatch
        XCTAssertTrue(update.waitForExistence(timeout: 5))
        update.tap()
        XCTAssertTrue(app.navigationBars["Update iRich?"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Update with SideStore"].waitForExistence(timeout: 5))
        shoot("flow-update")
        app.swipeUp()
        shoot("flow-update-install")
        app.swipeDown()
        let method = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Update method")).firstMatch
        for (choice, confirm) in [("BariStore", "Update with BariStore"), ("Manual download", "Download the IPA"), ("SideStore", "Update with SideStore")] {
            method.tap()
            app.buttons[choice].firstMatch.tap()
            XCTAssertTrue(app.buttons[confirm].waitForExistence(timeout: 5), "\(choice) was not picked")
            shoot("flow-update-\(choice)")
        }
        app.buttons["Later"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["About"].waitForExistence(timeout: 5))
    }

    func testImportFromICost() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "icost.csv")
        try """
        Date,Type,Amount,First-Level Category,Second-Level Category,Account 1,Account 2,Remark,Currency
        2026/03/01 09:00:00,Expense,-20.5,Meals,Lunch,Blue card,,Noodles,SGD
        2026/03/02 09:00:00,Repayment,20.5,Repayment,,Everyday Bank,Blue card,,SGD
        """.write(to: file, atomically: true, encoding: .utf8)
        app.launchArguments += ["-importTest", "YES", "-importFile", file.path]
        open("more")
        row("Import").tap()
        let save = app.buttons["Import 2 records"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        shoot("import-preview")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'New categories'")).firstMatch.tap()
        XCTAssertTrue(app.navigationBars["New categories"].waitForExistence(timeout: 5))
        shoot("import-categories")
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        save.tap()
        XCTAssertTrue(app.navigationBars["Match account balances"].waitForExistence(timeout: 10))
        // "Blue card" is a card that gets paid off, so what is typed counts as owed.
        let field = app.textFields["Amount owed"].firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("1,234.50")
        XCTAssertTrue(app.staticTexts["Will be -$1,234.50"].waitForExistence(timeout: 5))
        shoot("import-balances")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Now -$1,234.50"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["2 records imported."].waitForExistence(timeout: 5))
    }

    func testImportFromAStatement() throws {
        // A made-up card statement, laid out in columns as banks print them.
        let file = FileManager.default.temporaryDirectory.appending(path: "statement.pdf")
        let rows = [["ICICI Bank Credit Card Statement"], ["Statement Date: 15 Dec 2026"], ["Date", "Ref. Number", "Transaction Details", "Amount"],
                    ["18/11/2026", "74829104821", "NEFT PAYMENT RECEIVED - THANK YOU", "18,450.00 CR"],
                    ["20/11/2026", "74830291844", "SWIGGY INSTAMART BENGALURU IN", "1,245.00 DR"],
                    ["22/11/2026", "74832910455", "INDIAN OIL PETROL PUMP MUMBAI IN", "3,500.00 DR"]]
        let page = CGRect(x: 0, y: 0, width: 595, height: 842)
        try UIGraphicsPDFRenderer(bounds: page).writePDF(to: file) { context in
            context.beginPage()
            for (line, cells) in rows.enumerated() {
                for (column, text) in cells.enumerated() {
                    (text as NSString).draw(at: CGPoint(x: [30, 120, 220, 480][column], y: 50 + CGFloat(line) * 30),
                                            withAttributes: [.font: UIFont.systemFont(ofSize: 10)])
                }
            }
        }
        app.launchArguments += ["-importTest", "YES", "-statementFile", file.path]
        open("more")
        row("Import").tap()
        let save = app.buttons["Import 3 records"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 30), app.debugDescription)
        shoot("statement-review")
        save.tap()
        XCTAssertTrue(app.staticTexts["3 records imported."].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
    }

    func testImportFromAPictureOfAStatement() throws {
        // A made-up card statement as a picture, with the columns and small print of a real one.
        let lines = ["18/11/2026|74829104821|NEFT PAYMENT RECEIVED - THANK YOU|0|18,450.00 CR",
                     "20/11/2026|74830291844|SWIGGY INSTAMART BENGALURU IN|24|1,245.00 DR",
                     "22/11/2026|74832910455|INDIAN OIL PETROL PUMP JUHU MUMBAI IN|0|3,500.00 DR",
                     "22/11/2026|74832910456|FUEL SURCHARGE WAIVER|0|35.00 CR",
                     "25/11/2026|74836192033|AMAZON PAY INDIA E-COMMERCE HYDERABAD IN|180|8,999.00 DR",
                     "28/11/2026|74839481022|PVR INOX CINEMAS JUHU MUMBAI IN|32|1,640.00 DR",
                     "01/12/2026|74842019384|AIRTEL BROADBAND BILLDESK MUMBAI IN|30|1,499.00 DR",
                     "04/12/2026|74845920112|ZOMATO ONLINE ORDER GURGAON IN|16|842.50 DR",
                     "07/12/2026|74849102837|INDIGO AIRLINES TICKETING GURGAON IN|290|14,520.00 DR",
                     "10/12/2026|74852839104|NATURE'S BASKET BANDRA WEST MUMBAI IN|68|3,410.00 DR",
                     "12/12/2026|74855102938|UNIQLO INDIA PHOENIX PALLADIUM MUMBAI IN|164|8,195.00 DR",
                     "15/12/2026|74858291047|FUEL SURCHARGE - INDIAN OIL|0|35.00 DR",
                     "15/12/2026|74858291048|IGST @ 18% ON FEES & CHARGES|0|0.00 DR"]
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 1320, height: 900), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 1320, height: 900))
            func draw(_ text: String, _ x: CGFloat, _ y: CGFloat, size: CGFloat = 18) {
                (text as NSString).draw(at: CGPoint(x: x, y: y), withAttributes: [.font: UIFont.systemFont(ofSize: size), .foregroundColor: UIColor.black])
            }
            draw("ICICI Bank Credit Card Statement", 120, 30, size: 34)
            draw("Card Number: 4315 XXXX XXXX 8924", 730, 100)
            draw("Statement Date: 15 Dec 2026", 730, 125)
            draw("Payment Due Date: 02 Jan 2027", 730, 150)
            for (text, x) in [("Date", 110), ("Ref. Number", 256), ("Transaction Details", 425), ("Reward Pts", 920), ("Amount (₹)", 1100)] { draw(text, CGFloat(x), 210) }
            for (n, line) in lines.enumerated() {
                for (text, x) in zip(line.split(separator: "|"), [110, 256, 425, 955, 1100]) { draw(String(text), CGFloat(x), 260 + CGFloat(n) * 42) }
            }
        }
        let file = FileManager.default.temporaryDirectory.appending(path: "statement.png")
        try picture.write(to: file)
        app.launchArguments += ["-importTest", "YES", "-statementFile", file.path]
        open("more")
        row("Import").tap()
        let save = app.buttons["Import 12 records"].firstMatch
        let found = save.waitForExistence(timeout: 60)
        shoot("statement-picture")
        XCTAssertTrue(found, app.debugDescription)
    }

    func testImportABankFile() throws {
        let file = FileManager.default.temporaryDirectory.appending(path: "bank.ofx")
        try """
        OFXHEADER:100
        <OFX><STMTRS><CURDEF>SGD<BANKACCTFROM><ACCTID>001234567890</BANKACCTFROM>
        <STMTTRN><DTPOSTED>20260302<TRNAMT>-52.30<NAME>NTUC FAIRPRICE</STMTTRN>
        <STMTTRN><DTPOSTED>20260303<TRNAMT>3000.00<NAME>ACME SALARY</STMTTRN>
        </STMTRS></OFX>
        """.write(to: file, atomically: true, encoding: .utf8)
        app.launchArguments += ["-importTest", "YES", "-importFile", file.path]
        open("more")
        row("Import").tap()
        XCTAssertTrue(app.buttons["Import 2 records"].firstMatch.waitForExistence(timeout: 30), app.debugDescription)
        shoot("import-ofx")
    }

    func testAddACategoryRule() {
        open("more")
        row("Categories").tap()
        row("Category rules").tap()
        app.buttons["Add a rule"].firstMatch.tap()
        let words = app.textFields["Description contains"].firstMatch
        XCTAssertTrue(words.waitForExistence(timeout: 5), app.debugDescription)
        words.tap()
        words.typeText("grab")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["grab"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        shoot("category-rules")
    }

    func testDeleteAnIncomeCategoryAndMoveItsRecords() {
        open("more")
        row("Categories").tap()
        app.buttons["Income"].firstMatch.tap()
        let salary = app.staticTexts["Salary"].firstMatch
        XCTAssertTrue(salary.waitForExistence(timeout: 5))
        salary.swipeLeft(velocity: .slow)
        if app.buttons["Delete"].firstMatch.waitForExistence(timeout: 2) { app.buttons["Delete"].firstMatch.tap() }
        let page = app.navigationBars["Delete Salary?"]
        XCTAssertTrue(page.waitForExistence(timeout: 5), app.debugDescription)
        // The page must stay, not close again by itself.
        sleep(3)
        XCTAssertTrue(page.exists)
        app.buttons["Bonus"].firstMatch.tap()
        shoot("category-delete-move")
        app.buttons["Move and delete"].firstMatch.tap()
        XCTAssertTrue(page.waitForNonExistence(timeout: 5))
        XCTAssertTrue(salary.waitForNonExistence(timeout: 5), app.debugDescription)
    }

    func testMakeARecordRepeatWhileEnteringIt() {
        open("home")
        app.buttons["Add record"].firstMatch.tap()
        app.buttons["Food"].firstMatch.tap()
        app.buttons["9"].firstMatch.tap()
        app.buttons["repeat"].firstMatch.tap()
        app.buttons["Every month"].firstMatch.tap()
        shoot("entry-repeat")
        app.buttons["Save"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["It will repeat"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
    }

    func testAddAnExpenseAndOpenIt() {
        open("home")
        app.buttons["Add record"].firstMatch.tap()
        app.buttons["Food"].firstMatch.tap()
        for key in ["1", "2", "+", "3"] { app.buttons[key].firstMatch.tap() }
        XCTAssertTrue(app.staticTexts["= $15.00"].waitForExistence(timeout: 3) || app.buttons["="].exists)
        app.buttons["="].firstMatch.tap()
        shoot("flow-entry")
        app.buttons["Save"].firstMatch.tap()
        let saved = app.staticTexts["-$15.00"].firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        saved.tap()
        XCTAssertTrue(app.buttons["Edit"].waitForExistence(timeout: 5))
        shoot("flow-record")
        app.buttons["Share as a picture"].firstMatch.tap()
        sleep(3)
        shoot("flow-share")
    }

    func testSmartEntryReadsASentence() {
        open("home")
        app.buttons["Add record"].firstMatch.tap()
        app.buttons["Smart entry"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Smart entry"].waitForExistence(timeout: 5))
        let field = app.textViews.firstMatch.waitForExistence(timeout: 3) ? app.textViews.firstMatch : app.textFields.firstMatch
        field.tap()
        field.typeText("Lunch 12.50 yesterday")
        app.buttons["Fill in the record"].tap()
        XCTAssertTrue(app.staticTexts["12.5"].waitForExistence(timeout: 5) || app.staticTexts["12.50"].exists)
        shoot("flow-smart")
    }

    func testSettingsAreChosenByPicture() {
        open("more")
        row("Layout and look").tap()
        XCTAssertTrue(app.navigationBars["Layout and look"].waitForExistence(timeout: 5))
        let solid = app.buttons["Solid"].firstMatch
        XCTAssertTrue(solid.waitForExistence(timeout: 5))
        solid.tap()
        XCTAssertTrue(solid.isSelected)
        shoot("settings-look")
        let tabs = app.descendants(matching: .any)["tab-stats"].firstMatch
        for _ in 0..<8 where !tabs.exists || tabs.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        tabs.tap()
        XCTAssertTrue(tabs.isSelected)
        shoot("settings-look-bottom")
        let reset = app.buttons["Back to the standard layout"].firstMatch
        for _ in 0..<6 where !reset.exists || reset.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        reset.tap()
        app.buttons["Reset"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        row("Preferences").tap()
        XCTAssertTrue(app.navigationBars["Preferences"].waitForExistence(timeout: 5))
        shoot("settings-preferences")
        // The tiles that switch things report themselves as switches.
        let place = app.descendants(matching: .any)["Show the place"].firstMatch
        for _ in 0..<6 where !place.exists || place.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        place.tap()
        let sample = app.descendants(matching: .any)["sample-record"].firstMatch
        XCTAssertTrue(sample.label.contains("Coffee shop"), sample.label)
        place.tap()
        let day = app.buttons["month-day-25"].firstMatch
        for _ in 0..<6 where !day.exists || day.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        day.tap()
        XCTAssertTrue(day.isSelected)
        shoot("settings-preferences-month")
        app.buttons["month-day-1"].firstMatch.tap()
        app.navigationBars.buttons.firstMatch.tap()

        row("Reminders").tap()
        XCTAssertTrue(app.navigationBars["Reminders"].waitForExistence(timeout: 5))
        shoot("settings-reminders")
    }

    func testQuickSettings() {
        open("more")
        let dark = app.descendants(matching: .any)["quick-darkMode"].firstMatch
        XCTAssertTrue(dark.waitForExistence(timeout: 10))
        let hide = app.descendants(matching: .any)["quick-hideAmounts"].firstMatch
        hide.tap()
        XCTAssertEqual(hide.value as? String, "On")
        shoot("quick-settings")
        hide.tap()
        XCTAssertEqual(hide.value as? String, "Off")
        // Switching computer editing on shows the address and code at once.
        let computer = app.descendants(matching: .any)["quick-computer"].firstMatch
        computer.tap()
        XCTAssertTrue(app.navigationBars["Edit on a computer"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(computer.waitForExistence(timeout: 5))
        XCTAssertEqual(computer.value as? String, "On")
        computer.tap()
        XCTAssertEqual(computer.value as? String, "Off")
        app.buttons["Edit quick settings"].firstMatch.tap()
        let add = app.descendants(matching: .any)["add-showPlace"].firstMatch
        XCTAssertTrue(add.waitForExistence(timeout: 5))
        add.tap()
        XCTAssertTrue(app.descendants(matching: .any)["remove-showPlace"].firstMatch.waitForExistence(timeout: 5))
        shoot("quick-settings-edit")
        app.descendants(matching: .any)["remove-showPlace"].firstMatch.tap()
        app.buttons["Done"].firstMatch.tap()
        XCTAssertFalse(app.descendants(matching: .any)["quick-showPlace"].exists)
    }

    func testCustomiseTheRecordsPage() {
        open("home")
        app.buttons["Switch ledger"].firstMatch.tap()
        app.buttons["Layout and look"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Layout and look"].waitForExistence(timeout: 5))
        app.buttons["purple"].firstMatch.tap()
        shoot("layout-page")
        app.buttons["Done"].firstMatch.tap()
        let add = app.buttons["add-card"].firstMatch
        for _ in 0..<5 where !add.exists || add.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        add.tap()
        for card in ["categories", "accounts"] {
            let plus = app.buttons["add-page.\(card)"].firstMatch
            for _ in 0..<14 where !plus.exists || plus.frame.maxY > app.frame.height - 60 { app.swipeUp(velocity: .slow) }
            plus.tap()
        }
        app.buttons["Done"].firstMatch.tap()
        app.swipeUp(velocity: .slow)
        XCTAssertTrue(app.buttons.containing(NSPredicate(format: "label CONTAINS 'Everyday Bank'")).firstMatch.waitForExistence(timeout: 5))
        shoot("layout-home")
        // Moves to another month and back with a swipe and with the arrows.
        let month = app.buttons["Next month"].firstMatch
        for _ in 0..<4 where !month.exists || !month.isHittable { app.swipeDown(velocity: .slow) }
        app.buttons["Previous month"].firstMatch.tap()
        month.tap()
        // Leave the choices as they were for the next test.
        app.buttons["Switch ledger"].firstMatch.tap()
        app.buttons["Layout and look"].firstMatch.tap()
        let reset = app.buttons["Back to the standard layout"].firstMatch
        for _ in 0..<6 where !reset.exists || reset.frame.maxY > app.frame.height - 60 { app.swipeUp() }
        reset.tap()
        app.buttons["Reset"].firstMatch.tap()
    }

    private func enter(_ code: String) { for digit in code { app.buttons[String(digit)].firstMatch.tap() } }

    func testLockAndUnlock() {
        open("more")
        row("Passcode").tap()
        app.switches["Passcode"].firstMatch.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Choose a 6-digit passcode"].waitForExistence(timeout: 5))
        enter("123456")
        XCTAssertTrue(app.staticTexts["Enter it again"].waitForExistence(timeout: 5))
        enter("123456")
        XCTAssertTrue(app.buttons["Change passcode"].waitForExistence(timeout: 5))

        // Unlock with the passcode, after one wrong try. The Face ID prompt would cover the keys.
        app.switches["Face ID or Touch ID"].firstMatch.switches.firstMatch.tap()
        XCUIDevice.shared.press(.home)
        sleep(2)
        app.activate()
        XCTAssertTrue(app.staticTexts["Enter your passcode"].waitForExistence(timeout: 5))
        shoot("lock-passcode")
        enter("111111")
        XCTAssertTrue(app.staticTexts["Wrong passcode"].waitForExistence(timeout: 5))
        enter("123456")
        XCTAssertTrue(app.staticTexts["Wrong passcode"].waitForNonExistence(timeout: 3))
        XCTAssertTrue(app.buttons["Change passcode"].isHittable)
        app.switches["Face ID or Touch ID"].firstMatch.switches.firstMatch.tap()
    }

    func testUnlockWithFaceID() throws {
        open("more")
        row("Passcode").tap()
        app.switches["Passcode"].firstMatch.switches.firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Choose a 6-digit passcode"].waitForExistence(timeout: 5))
        enter("123456")
        XCTAssertTrue(app.staticTexts["Enter it again"].waitForExistence(timeout: 5))
        enter("123456")
        XCTAssertTrue(app.buttons["Change passcode"].waitForExistence(timeout: 5))
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        for round in 0..<3 {
            XCUIDevice.shared.press(.home)
            sleep(2)
            app.activate()
            for name in ["Allow", "OK"] where round == 0 && springboard.buttons[name].waitForExistence(timeout: 3) { springboard.buttons[name].tap(); break }
            sleep(2)
            if round == 1 { shoot("lock-face") }
            let name = CFNotificationName("com.apple.BiometricKit_Sim.pearl.match" as CFString)
            CFNotificationCenterPostNotification(CFNotificationCenterGetDarwinNotifyCenter(), name, nil, nil, true)
            guard app.buttons["Use Face ID or Touch ID"].firstMatch.waitForNonExistence(timeout: 6), !app.staticTexts["Enter your passcode"].exists else {
                shoot("lock-face-problem")
                throw XCTSkip("This simulator has no Face ID set up.")
            }
            XCTAssertTrue(app.buttons["Change passcode"].isHittable)
            sleep(1)
        }
    }

    func testStatisticsAndAccounts() {
        open("stats")
        app.swipeUp()
        shoot("stats-lower")
        row("Year in review").tap()
        XCTAssertTrue(app.navigationBars["Year in review"].waitForExistence(timeout: 5))
        shoot("stats-year")
        app.tabBars.buttons["Accounts"].tap()
        app.buttons["card-assets.worth"].firstMatch.tap()
        sleep(1)
        shoot("accounts-worth")
        app.navigationBars.buttons.firstMatch.tap()
        let card = app.buttons["account-Rewards Card"].firstMatch
        for _ in 0..<5 where !card.exists || card.frame.maxY > app.frame.height - 110 { app.swipeUp(velocity: .slow) }
        card.tap()
        sleep(1)
        shoot("accounts-card")
    }
}
