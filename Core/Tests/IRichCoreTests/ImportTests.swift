import XCTest
@testable import IRichCore

final class ImportTests: XCTestCase {
    var db = Database.starter(baseCurrency: "SGD")

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ s: Int = 0) -> Date {
        db.periods.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    /// A compressed workbook with the columns of iCost's import template, made with openpyxl.
    static let workbook = Data(base64Encoded: """
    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
    """, options: .ignoreUnknownCharacters)!

    func testICostWorkbook() throws {
        XCTAssertTrue(XLSX.isWorkbook(Self.workbook))
        let preview = try db.previewImport(sheets: XLSX.read(Self.workbook))
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.expense, .income, .transfer])
        XCTAssertEqual(preview.rows.map(\.transaction.date), [date(2026, 3, 1, 12, 30, 15), date(2026, 3, 2, 9, 5), date(2026, 3, 3, 8)])
        XCTAssertEqual(preview.rows.map(\.transaction.amount), [Decimal(string: "28.1")!, 5400, Decimal(string: "0.3")!])
        XCTAssertEqual(preview.rows[0].transaction.tags, ["工作", "午饭"])
        XCTAssertEqual(preview.rows[0].transaction.note, "面 & 汤")
        // Rows iRich can't place are shown to the user, not dropped quietly.
        XCTAssertEqual(preview.skipped.map(\.line), [6])
        XCTAssertTrue(preview.skipped[0].text.contains("to a friend"))
        XCTAssertEqual(db.importAccounts(in: preview.rows).filter(\.isNew).map(\.name), ["招商信用卡", "DBS Bank", "现金"])

        db.importRows(preview.rows)
        let lunch = db.transactions[0], move = db.transactions[2]
        XCTAssertEqual(db.categoryPath(lunch.categoryID), "餐饮 › 午餐")
        XCTAssertEqual(db.account(lunch.accountID)?.type, .creditCard)
        XCTAssertEqual(db.account(lunch.accountID)?.currency, "CNY")
        XCTAssertEqual(db.account(move.toAccountID)?.name, "现金")
        XCTAssertNil(move.categoryID)
        XCTAssertEqual(try db.previewImport(sheets: XLSX.read(Self.workbook)).rows.filter(\.isDuplicate).count, 3)
    }

    func testEnglishICostTemplate() throws {
        let text = """
        Date,Type,Amount,Primary Category,Secondary Category,Account 1,Account 2,Note,Currency,Tags
        2026-03-01 12:30:00,Expense,12.5,Food,Coffee & snacks,Cash,,Latte,SGD,#cafe
        2026-03-02 12:30:00,Transfer,50,,,DBS,Cash,,SGD,
        2026-03-03 12:30:00,Expense,5,Food,,Cash,,,Dollars,
        """
        let preview = try db.previewImport(text)
        XCTAssertEqual(preview.skipped.map(\.line), [4])
        db.importRows(preview.rows)
        XCTAssertEqual(db.categoryPath(db.transactions[0].categoryID), "Food › Coffee & snacks")
        XCTAssertEqual(db.balance(db.accounts[0].id), Decimal(string: "37.5")!)
    }

    func testParentIsNeverASubcategory() throws {
        // "Taxi" is already a subcategory of Transport.
        db.importRows(try db.previewImport("Date,Type,Amount,Category,Subcategory\n2026-03-01,Expense,5,Taxi,Airport").rows)
        let airport = db.category(db.transactions[0].categoryID)!
        XCTAssertNil(db.category(airport.parentID)!.parentID)
        db.importRows(try db.previewImport("Date,Type,Amount,Category\n2026-03-01,Expense,5,Groceries").rows)
        XCTAssertEqual(db.categoryPath(db.transactions[1].categoryID), "Food › Groceries")
    }

    func testDuplicatesAreCounted() throws {
        let one = "Date,Type,Amount\n2026-03-01,Expense,5\n", two = one + "2026-03-01,Expense,5\n"
        db.importRows(try db.previewImport(one).rows)
        XCTAssertEqual(try db.previewImport(two).rows.map(\.isDuplicate), [true, false])
    }

    func testAccountTakesItsUsualCurrency() throws {
        let text = "Date,Type,Amount,Account,Currency\n2026-03-01,Expense,5,DBS,JPY\n2026-03-02,Expense,5,DBS,SGD\n2026-03-03,Expense,5,DBS,SGD"
        db.importRows(try db.previewImport(text).rows)
        XCTAssertEqual(db.accounts.last?.currency, "SGD")
    }

    func testLedgersAndUndo() throws {
        let before = db
        let text = "Date,Type,Amount,Category,Subcategory,Account,Ledger\n2026-03-01,Expense,5,Pets,Toys,DBS,Trip\n2026-03-02,Expense,6,Pets,Food,DBS,"
        let other = Ledger(name: "Family")
        db.ledgers.append(other)
        var options = ImportOptions()
        options.ledgerID = other.id
        let result = db.importRows(try db.previewImport(text).rows, options)
        XCTAssertEqual(db.ledger(db.transactions[0].ledgerID)?.name, "Trip")
        XCTAssertEqual(db.transactions[1].ledgerID, other.id)

        var edited = db
        // A record added since then keeps the category, its parent and the account it uses.
        var kept = db.transactions[0]
        kept.id = UUID()
        kept.ledgerID = other.id
        edited.save(kept)
        edited.undoImport(result)
        XCTAssertEqual(edited.transactions, [kept])
        XCTAssertEqual(edited.categoryPath(kept.categoryID), "Pets › Toys")
        XCTAssertNotNil(edited.account(kept.accountID))
        XCTAssertEqual(edited.ledgers.count, 2)

        db.undoImport(result)
        XCTAssertEqual(db.transactions, [])
        XCTAssertEqual(db.categories, before.categories)
        XCTAssertEqual(db.accounts, before.accounts)
        XCTAssertEqual(db.ledgers, before.ledgers + [other])
    }

    func testReadsItsOwnWorkbookAndRefusesOthers() throws {
        let rows = [["Date", "Amount", "", "Note"], ["2026 <&>", "12.5", "", "x"]]
        XCTAssertEqual(try XLSX.read(XLSX.write(rows, numberColumns: [1])), [rows])
        XCTAssertThrowsError(try XLSX.read(Data([0xD0, 0xCF, 0x11, 0xE0, 0, 0])))
        XCTAssertFalse(XLSX.isWorkbook(Data("Date,Amount".utf8)))
        // Damaged files must fail, not crash.
        for cut in stride(from: 0, to: Self.workbook.count, by: 97) {
            XCTAssertThrowsError(try XLSX.read(Data(Self.workbook.prefix(cut))))
            var bad = Self.workbook
            for i in cut..<min(cut + 6, bad.count) { bad[i] ^= 0x5A }
            _ = try? XLSX.read(bad)
        }
    }

    // MARK: iCost's export, with made-up records in the layout of a real one

    static let exported = """
    Date,Type,Amount,First-Level Category,Second-Level Category,Account 1,Account 2,Remark,Currency,Tag,Ledger,Address,Refund,Discount,Fee
    2026/03/01 09:00:00,Income,1000,Pay ,Basic ,My Bank,,,SGD,,Daily,,,,
    2026/03/02 09:00:00,Expense,-20.5,Meals ,,Blue card,,Lunch,SGD,,Daily,1 Some Road,,,
    2026/03/03 09:00:00,Claimed,30,Rides ,,Blue card,,,SGD,,Daily,,,,
    2026/03/04 09:00:00,Claimed,20,Rides ,,Blue card,,,SGD,,Daily,,,,
    2026/03/05 09:00:00,Pending,7,Rides ,,Blue card,,,SGD,,Daily,,,,
    2026/03/06 09:00:00,Claim (Recorded),45,Rides ,,My Bank,,,SGD,,Daily,,,,
    2026/03/06 09:00:00,Claim Outcome,-5,Rides ,,My Bank,,,SGD,,Daily,,,,
    2026/03/07 09:00:00,Claim Income,3,Rides ,,My Bank,,,SGD,,Daily,,,,
    2026/03/08 09:00:00,Repayment,28.889999999999997,Repayment,,My Bank,Blue card,,SGD,,Daily,,,,
    2026/03/09 09:00:00,Transfer,100,Transfer,,My Bank,Ringgit,,SGD,,Trip,,,,
    2026/03/10 09:00:00,Expense,-10,Meals ,,Ringgit,,,MYR,,Trip,,,,
    2026/03/11 09:00:00,Expense,-0,Meals ,,Blue card,,Free,SGD,,Daily,,,,
    """

    func balance(_ name: String) -> Decimal { db.balance(db.accounts.first { $0.name == name }!.id) }

    func testICostExportBalances() throws {
        let preview = try db.previewImport(Self.exported)
        XCTAssertEqual(preview.skipped.map(\.line), [13])
        var options = ImportOptions()
        options.rates = RateHistory(["2026-03-06": ["MYR": Decimal(string: "0.25")!], "2026-03-20": ["MYR": 1]])
        options.accounts = db.importAccounts(in: preview.rows)
        XCTAssertEqual(options.accounts.map(\.currency), ["SGD", "SGD", "MYR"])
        XCTAssertEqual(options.accounts.map(\.type), [.bank, .creditCard, .other])
        db.importRows(preview.rows, options)

        // The shortfall and surplus are already part of what was received.
        XCTAssertEqual(balance("My Bank"), Decimal(string: "916.11")!)
        XCTAssertEqual(balance("Blue card"), Decimal(string: "-48.61")!)
        XCTAssertEqual(balance("Ringgit"), 390)
        // Later rates leave old transfers alone.
        db.settings.rates["MYR"] = 2
        XCTAssertEqual(balance("Ringgit"), 390)

        XCTAssertEqual(db.pendingClaims.map(\.amount), [7])
        let daily = db.ledgers.first { $0.name == "Daily" }!.id
        let totals = db.totals(ledgerID: daily, in: nil)
        XCTAssertEqual([totals.income, totals.expense], [1003, Decimal(string: "25.5")!])
        // Nothing ties a payment to an imported claim, so it can still be corrected.
        let settled = db.transactions.first { $0.claim == .settled }!
        XCTAssertNoThrow(try db.checked(settled))
        // The payment names no category, or "Rides" would turn into an income category.
        XCTAssertFalse(db.categories.contains { $0.kind == .income && $0.name == "Rides" })
    }

    func testMatchBalance() throws {
        db.importRows(try db.previewImport(Self.exported).rows)
        let card = db.accounts.first { $0.name == "Blue card" }!.id, count = db.transactions.count
        db.matchBalance(card, to: Decimal(string: "-500.25")!)
        XCTAssertEqual(db.balance(card), Decimal(string: "-500.25")!)
        XCTAssertEqual(db.transactions.count, count)
        // Clearing every record and importing again gives the same totals.
        db.transactions = []
        db.importRows(try db.previewImport(Self.exported).rows)
        XCTAssertEqual(db.balance(card), Decimal(string: "-500.25")!)
    }

    /// iCost doesn't let records added for days before an account existed change its balance.
    func testOlderRecordsDoNotMoveAMatchedBalance() throws {
        let text = """
        Date,Type,Amount,Account 1,Account 2,Currency
        2025/01/28 21:00:00,Income,4000,Bank,,SGD
        2025/02/28 21:00:00,Income,4000,Bank,,SGD
        2025/03/10 08:15:31,Expense,-50,Bank,,SGD
        2025/03/12 09:00:00,Transfer,100,Bank,Purse,SGD
        """
        db.importRows(try db.previewImport(text).rows)
        XCTAssertEqual(db.suggestedStart, date(2025, 3, 10))
        let bank = db.accounts.first { $0.name == "Bank" }!.id, purse = db.accounts.first { $0.name == "Purse" }!.id
        db.matchBalance(bank, to: 850, countingFrom: db.suggestedStart)
        db.matchBalance(purse, to: 130, countingFrom: db.suggestedStart)

        XCTAssertEqual(db.account(bank)?.openingBalance, 1000)
        XCTAssertNil(db.account(purse)?.startDate)
        XCTAssertEqual(db.balance(bank), 850)
        XCTAssertEqual(db.balances()[bank], 850)
        // No jump of several thousand in the months before.
        XCTAssertEqual(db.netWorth(at: [date(2025, 2, 1), date(2025, 3, 11), date(2025, 4, 1)]).map(\.total), [1030, 980, 980])
        XCTAssertEqual(db.accountPeriods(bank, now: date(2025, 3, 20)).map(\.closing), [850, 1000, 1000])
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).income, 8000)
        // Counting everything again works too, and an old file without the field still opens.
        db.matchBalance(bank, to: 850)
        XCTAssertEqual([db.account(bank)!.openingBalance, db.balance(bank)], [-7000, 850])
        XCTAssertNil(try Database.decode(db.encoded()).account(bank)?.startDate)
    }

    func testAsksAboutMissingCategories() throws {
        let rows = try db.previewImport(Self.exported).rows
        let missing = db.missingCategories(in: rows)
        XCTAssertEqual(missing.map { "\($0.parentName)>\($0.name)" }, [">Meals", ">Rides", ">Pay", "Pay>Basic"])
        XCTAssertEqual(missing.map(\.count), [2, 4, 0, 1])
        var options = ImportOptions()
        let food = db.categories.first { $0.name == "Food" }!.id, bonus = db.categories.first { $0.name == "Bonus" }!.id
        options.categories = [missing[0].id: food, missing[2].id: bonus]
        db.importRows(rows, options)
        XCTAssertFalse(db.categories.contains { $0.name == "Meals" || $0.name == "Pay" })
        XCTAssertEqual(db.categoryPath(db.transactions[0].categoryID), "Bonus › Basic")
        XCTAssertEqual(db.transactions[1].categoryID, food)
        XCTAssertEqual(db.missingCategories(in: rows).map(\.name), ["Meals", "Pay", "Basic"])
    }

    /// The first version of the importer dropped the categories and claims, and gave accounts the wrong currency.
    func testImportingAgainRepairsAnEarlierImport() throws {
        for line in [(TransactionKind.expense, Decimal(string: "20.5")!, 2, "Blue card", "Lunch", "SGD"), (.expense, 10, 10, "Ringgit", "", "MYR")] {
            if !db.accounts.contains(where: { $0.name == line.3 }) { db.accounts.append(Account(name: line.3, type: .other, currency: "SGD")) }
            var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: line.0, amount: line.1, currency: line.5, date: date(2026, 3, line.2, 9))
            t.accountID = db.accounts.last!.id
            t.note = line.4
            t.source = .imported
            db.transactions.append(t)
        }
        db.transactions[1].tags = ["mine"]
        let before = db
        let preview = try db.previewImport(Self.exported)
        XCTAssertEqual(preview.rows.filter(\.isDuplicate).count, 2)
        XCTAssertEqual(preview.rows.compactMap(\.completes), before.transactions.map(\.id))
        var options = ImportOptions()
        options.rates = RateHistory(["2026-03-06": ["MYR": Decimal(string: "0.25")!]])
        options.accounts = db.importAccounts(in: preview.rows)
        let result = db.importRows(preview.rows, options)

        XCTAssertEqual(db.transactions.count, preview.rows.count)
        XCTAssertEqual(db.categoryPath(db.transactions[0].categoryID), "Meals")
        XCTAssertEqual(db.transactions[0].place, "1 Some Road")
        XCTAssertEqual(db.transactions[1].tags, ["mine"])
        XCTAssertEqual(db.accounts.first { $0.name == "Ringgit" }?.currency, "MYR")
        XCTAssertEqual(balance("Ringgit"), 390)
        XCTAssertEqual(balance("Blue card"), Decimal(string: "-48.61")!)
        XCTAssertEqual(try db.previewImport(Self.exported).rows.compactMap(\.completes), [])

        db.undoImport(result)
        XCTAssertEqual(db.transactions, before.transactions)
        XCTAssertEqual(db.accounts, before.accounts)
        XCTAssertEqual(db.categories, before.categories)
    }
}
