import XCTest
@testable import IRichCore

/// Made-up records in the layouts other money apps export.
final class OtherAppsTests: XCTestCase {
    var db = Database.starter(baseCurrency: "SGD")

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 0, _ min: Int = 0, _ s: Int = 0) -> Date {
        db.periods.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h, minute: min, second: s))!
    }

    func balance(_ name: String) -> Decimal { db.balance(db.accounts.first { $0.name == name }!.id) }

    @discardableResult
    func take(_ text: String) throws -> ImportPreview {
        let preview = try db.previewImport(text)
        var options = ImportOptions()
        options.balances = preview.balances
        db.importRows(preview.rows, options)
        return preview
    }

    func testMoneyManager() throws {
        let preview = try take("""
        Date\tAccount\tCategory\tSubcategory\tNote\tSGD\tIncome/Expense\tTag\tDescription\tAmount\tCurrency\tAccount
        03/04/2026 09:05:07\tCash\tFood\tLunch\tNoodles\t5\tExpense\t\twith egg\t5\tSGD\t5
        03/13/2026 10:00:00\tBank\tCash\t\t\t100\tTransfer-Out\t\t\t100\tSGD\t100
        03/13/2026 10:00:00\tCash\tBank\t\t\t100\tTransfer-In\t\t\t100\tSGD\t100
        03/14/2026 10:00:00\tBank\tModified Bal.\t\t\t500\tIncome\t\t\t500\tSGD\t500
        """)
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.expense, .transfer, .income])
        XCTAssertEqual(preview.rows[0].transaction.date, date(2026, 3, 4, 9, 5, 7))
        XCTAssertEqual(preview.rows[0].transaction.note, "Noodles · with egg")
        XCTAssertEqual(preview.skipped.count, 0)
        XCTAssertEqual(balance("Cash"), 95)
        XCTAssertEqual(balance("Bank"), 400)
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).income, 0)
        XCTAssertFalse(db.categories.contains { $0.name == "Modified Bal." })
    }

    func testWallet() throws {
        let preview = try take("""
        account;category;currency;amount;ref_currency_amount;type;payment_type;note;date;transfer;payee;labels
        Cash;Restaurant;SGD;-12,50;-12,50;Expenses;CASH;Dinner;2026-03-01T12:00:00.000Z;false;Stall;work, team
        DBS;TRANSFER;SGD;-100;-100;Expenses;TRANSFER;;2026-03-02T08:00:00.000Z;true;;
        Ringgit;TRANSFER;MYR;330;100;Income;TRANSFER;;2026-03-02T08:00:00.000Z;true;;
        """)
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.expense, .transfer])
        XCTAssertEqual(preview.rows[0].transaction.amount, Decimal(string: "12.5")!)
        XCTAssertEqual(preview.rows[0].transaction.tags, ["work", "team"])
        XCTAssertEqual(preview.rows[0].transaction.date, Date(timeIntervalSince1970: 1_772_366_400))
        XCTAssertEqual(preview.rows[1].toAccountName, "Ringgit")
        XCTAssertEqual(preview.rows[1].transaction.toAmount, 330)
    }

    func testSpendee() throws {
        let preview = try take("""
        "Date","Wallet","Type","Category name","Amount","Currency","Note","Labels","Author"
        "2026-03-01T12:00:00+08:00","Cash","Expense","Food","-12.50","SGD","","","Me"
        "2026-03-02T12:00:00+08:00","Bank","Outgoing Transfer","Transfer","-40","SGD","","","Me"
        "2026-03-02T12:00:00+08:00","Cash","Incoming Transfer","Transfer","40","SGD","","","Me"
        "2026-03-03T12:00:00+08:00","Cash","Incoming Transfer","Transfer","7","SGD","","","Me"
        """)
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.expense, .transfer, .income])
        XCTAssertEqual(balance("Bank"), -40)
        XCTAssertEqual(balance("Cash"), Decimal(string: "34.5")!)
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).income, 0)
    }

    func testMoneyWizWithBalances() throws {
        let preview = try take("""
        sep=,
        "Name","Current balance","Account","Transfers","Description","Payee","Category","Date","Time","Amount","Currency","Check #","Tags"
        "Cash","300.00","SGD","","","","","","","","","",""
        "","","Cash","","Lunch","","Food ► Eating out","25/03/2026","13:30","-10.00","SGD","",""
        "","","Cash","Bank","ATM","","","26/03/2026","09:00","50.00","SGD","",""
        "Bank","1,000.00","SGD","","","","","","","","","",""
        "","","Bank","Cash","ATM","","","26/03/2026","09:00","-50.00","SGD","",""
        "","","Bank","","Pay","Boss","Salary","01/04/2026","09:00","900.00","SGD","",""
        """)
        XCTAssertEqual(preview.skipped.count, 0)
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.expense, .transfer, .income])
        XCTAssertEqual(preview.rows.filter { $0.transaction.kind == .transfer }.count, 1)
        XCTAssertEqual(preview.rows[0].transaction.date, date(2026, 3, 25, 13, 30))
        XCTAssertEqual(preview.rows[0].parentName, "Food")
        XCTAssertEqual(balance("Cash"), 300)
        XCTAssertEqual(balance("Bank"), 1000)
    }

    func testYNAB() throws {
        let preview = try take("""
        "Account","Flag","Date","Payee","Category Group/Category","Category Group","Category","Memo","Outflow","Inflow","Cleared"
        "Checking","","10/01/2026","Starting Balance","Inflow: Ready to Assign","Inflow","Ready to Assign","",$0.00,"$1,500.00","Cleared"
        "Checking","","10/15/2026","Grocer","Living: Food","Living","Food","",$34.56,$0.00,"Cleared"
        "Checking","","10/16/2026","Transfer : Savings","","","","",$100.00,$0.00,"Cleared"
        "Savings","","10/16/2026","Transfer : Checking","","","","",$0.00,$100.00,"Cleared"
        """)
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.income, .expense, .transfer])
        XCTAssertEqual(preview.rows[1].transaction.date, date(2026, 10, 15))
        XCTAssertEqual(db.categoryPath(db.transactions[1].categoryID), "Living › Food")
        XCTAssertEqual(balance("Checking"), Decimal(string: "1365.44")!)
        XCTAssertEqual(balance("Savings"), 100)
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).income, 0)
    }

    func testBankStatementAndSignedAmounts() throws {
        let bank = try db.previewImport("Transaction Date,Description,Debit Amount,Credit Amount\n01 Mar 2026,Coffee,4.50,\n02 Mar 2026,Pay,,3000\n")
        XCTAssertEqual(bank.rows.map(\.transaction.kind), [.expense, .income])
        XCTAssertEqual(bank.rows.map(\.transaction.amount), [Decimal(string: "4.5")!, 3000])
        let signed = try db.previewImport("Date,Merchant,Amount\n2026-03-01,Shop,-5\n2026-03-02,Boss,100\n")
        XCTAssertEqual(signed.rows.map(\.transaction.kind), [.expense, .income])
    }

    func testQianjiAndSuishouji() throws {
        let preview = try db.previewImport("时间,分类,二级分类,类型,金额,账户1,账户2,备注,手续费,优惠券,标签\n2026/4/8 22:15,餐饮,晚餐,报销,30,现金,,,,5,出差\n2026/4/9,,,还款,100,银行,信用卡,,,,")
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.expense, .transfer])
        XCTAssertEqual(preview.rows[0].transaction.claim, .pending)
        XCTAssertEqual(preview.rows[0].transaction.discount, 5)
        let other = try db.previewImport("交易类型,日期,分类,子分类,账户1,账户2,账户币种,金额,商家,备注\n支出,2026-04-01 10:00:00,食品,早餐,现金,,CNY,8,,\n余额变更,2026-04-02 10:00:00,,,现金,,CNY,50,,")
        XCTAssertEqual(other.rows.map(\.transaction.currency), ["CNY", "CNY"])
        XCTAssertTrue(other.rows[1].transaction.excludeFromStats)
    }

    /// Each export is read back with the same balances, which shows its columns and dates hold together.
    func testExportsComeBack() throws {
        try take("""
        Date,Type,Amount,Fee,Category,Subcategory,Account,To account,Payee,Note,Currency,Tags
        2026-03-01 12:30:00,Expense,12.5,,Food,Lunch,Cash,,Stall,"Noodles, large",SGD,work
        2026-03-13 09:00:00,Income,900,,Salary,,Bank,,,,SGD,
        2026-03-14 09:00:00,Transfer,100,2,,,Bank,Cash,,,SGD,
        """)
        for target in ExportTarget.allCases {
            for excel in target.allowsExcel ? [true, false] : [false] {
                let file = db.exportFile(db.transactions, for: target, excel: excel)
                var copy = Database.starter(baseCurrency: "SGD")
                let preview = excel ? try copy.previewImport(sheets: XLSX.read(file.data)) : try copy.previewImport(String(decoding: file.data, as: UTF8.self))
                XCTAssertEqual(preview.skipped.count, 0, "\(target)")
                copy.importRows(preview.rows)
                for name in ["Cash", "Bank"] {
                    XCTAssertEqual(copy.balance(copy.accounts.first { $0.name == name }!.id), balance(name), "\(target) \(excel) \(name)")
                }
            }
        }
    }

    func testNumbersAndDates() {
        XCTAssertEqual(["1,234.50", "1.234,50", "1,234", "S$ -12,5", "1.5E3"].map(Database.number), ["1234.5", "1234.5", "1234", "-12.5", "1500"].map { Decimal(string: $0)! })
        XCTAssertEqual(NumericDate.read("3/4/26 9:05 PM", monthFirst: true, calendar: db.periods.calendar), date(2026, 3, 4, 21, 5))
        XCTAssertNil(NumericDate.read("30/02/2026", monthFirst: false, calendar: db.periods.calendar))
        XCTAssertNil(NumericDate.isMonthFirst(["01/02/2026"]))
    }
}
