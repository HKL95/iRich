import XCTest
@testable import IRichCore

final class BankFilesTests: XCTestCase {
    var db = Database.starter(baseCurrency: "SGD")

    func testOFX() throws {
        let ofx = """
        OFXHEADER:100
        DATA:OFXSGML

        <OFX><SIGNONMSGSRSV1><SONRS><FI><ORG>DBS</FI></SONRS></SIGNONMSGSRSV1>
        <BANKMSGSRSV1><STMTTRNRS><STMTRS><CURDEF>SGD
        <BANKACCTFROM><ACCTID>001234567890</BANKACCTFROM><BANKTRANLIST>
        <STMTTRN><TRNTYPE>DEBIT<DTPOSTED>20261203120000[+8]<TRNAMT>-52.30<FITID>1<NAME>NTUC FAIRPRICE<MEMO>TAMPINES &amp; MORE</STMTTRN>
        <STMTTRN><TRNTYPE>CREDIT<DTPOSTED>20261225<TRNAMT>3000.00<FITID>2<NAME>ACME SALARY</STMTTRN>
        </BANKTRANLIST><LEDGERBAL><BALAMT>4200.50<DTASOF>20261231</LEDGERBAL></STMTRS></STMTTRNRS></BANKMSGSRSV1></OFX>
        """
        let preview = try db.previewImport(ofx)
        XCTAssertEqual(preview.rows.map(\.transaction.amount), [Decimal(string: "52.3")!, 3000])
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.expense, .income])
        XCTAssertEqual(preview.rows[0].accountName, "DBS 7890")
        XCTAssertEqual(preview.rows[0].transaction.payee, "NTUC FAIRPRICE")
        XCTAssertEqual(preview.rows[0].transaction.note, "TAMPINES & MORE")
        XCTAssertEqual(preview.rows[0].categoryName, "Groceries")
        XCTAssertEqual(preview.balances["dbs 7890"], Decimal(string: "4200.5"))
        db.importRows(preview.rows)
        XCTAssertTrue(try db.previewImport(ofx).rows.allSatisfy(\.isDuplicate))
    }

    func testOnlyDepositsStayIncome() throws {
        let ofx = "<OFX><STMTRS><CURDEF>USD<STMTTRN><DTPOSTED>20261201<TRNAMT>10.00<NAME>Interest</STMTTRN></STMTRS></OFX>"
        XCTAssertEqual(try db.previewImport(ofx).rows.map(\.transaction.kind), [.income])
    }

    func testQIF() throws {
        let qif = """
        !Account
        NMy Card
        TCCard
        ^
        !Type:CCard
        D12/31'26
        T-1,045.50
        PCorner shop
        LFood:Groceries
        ^
        D12/01/2026
        T-30.00
        PTwo things
        SFood
        $-20.00
        STransport
        EBus
        $-10.00
        ^
        D12/02/2026
        T500.00
        PPayment
        L[Everyday Bank]
        ^
        """
        let rows = try db.previewImport(qif).rows
        XCTAssertEqual(rows.map(\.transaction.amount), [Decimal(string: "1045.5")!, 20, 10, 500])
        XCTAssertEqual(rows[0].accountName, "My Card")
        XCTAssertEqual(rows[0].categoryName, "Groceries")
        XCTAssertEqual(rows[0].parentName, "Food")
        XCTAssertEqual(db.periods.calendar.dateComponents([.year, .month, .day], from: rows[0].transaction.date), DateComponents(year: 2026, month: 12, day: 31))
        XCTAssertEqual(rows[2].categoryName, "Transport")
        XCTAssertEqual(rows[3].transaction.kind, .transfer)
        XCTAssertEqual(rows[3].accountName, "Everyday Bank")
        XCTAssertEqual(rows[3].toAccountName, "My Card")
    }

    func testRulesComeFirstAndCorrectionsAreRemembered() throws {
        let taxi = Database.starterID("Taxi", .expense), eating = Database.starterID("Eating out", .expense), fun = Database.starterID("Games", .expense)
        XCTAssertEqual(db.guessCategory(for: "GRAB *RIDE 8812", kind: .expense, memory: PayeeMemory(db)), taxi)
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: .expense, amount: 9, currency: "SGD", date: Date())
        t.payee = "GRAB FOOD 12"
        t.categoryID = eating
        db.transactions.append(t)
        // The same shop name, though the rest differs.
        XCTAssertEqual(db.guessCategory(for: "Grab *Ride 8812", kind: .expense, memory: PayeeMemory(db)), eating)
        db.saveRule(CategoryRule(text: "grab", categoryID: fun))
        XCTAssertEqual(db.guessCategory(for: "GRAB *RIDE 8812", kind: .expense, memory: PayeeMemory(db)), fun)
        XCTAssertNil(db.ruleCategory(for: "GRAB *RIDE 8812", kind: .income))
        XCTAssertEqual(db.previewStatement(["01 Dec 2026 GRAB 5.00"]).rows.first?.transaction.categoryID, fun)
        // A rule follows its category when that is merged, and goes when it is simply deleted.
        db.mergeCategory(fun, into: taxi)
        XCTAssertEqual(db.categoryRules?.first?.categoryID, taxi)
        db.mergeCategory(taxi, into: nil)
        XCTAssertEqual(db.categoryRules ?? [], [])
    }

    func testRulesSync() {
        var mine = db, log = SyncLog(), theirs = db, theirLog = SyncLog()
        theirs.saveRule(CategoryRule(text: "netflix", categoryID: Database.starterID("Subscriptions", .expense)))
        theirLog.record(from: db, to: theirs)
        mine.merge(theirs, theirLog, log: &log)
        XCTAssertEqual(mine.categoryRules?.map(\.text), ["netflix"])
    }
}
