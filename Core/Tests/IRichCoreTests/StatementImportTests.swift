import XCTest
@testable import IRichCore

final class StatementImportTests: XCTestCase {
    var db = Database.starter(baseCurrency: "SGD")

    func date(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        db.periods.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }

    var now: Date { date(2027, 1, 1) }

    func category(_ name: String) -> UUID? { db.categories.first { $0.name == name }?.id }

    /// A card statement, made up, laid out like the ones banks in India send.
    let card = """
    ICICI Bank Credit Card Statement
    ICICI Bank Coral Visa Credit Card • Monthly Billing Statement
    Cardholder Name: A SAMPLE\tCard Number: 4315 XXXX XXXX 8924
    Address: 1 Sample Road\tStatement Date: 15 Dec 2026
    Statement Period: 16 Nov 2026 to 15 Dec 2026
    Payment Due Date: 02 Jan 2027
    Credit Limit: ₹ 2,50,000.00
    Previous Balance\tPayments / Credits\tPurchases & Charges\tTotal Amount Due
    ₹ 18,450.00\t₹ 18,450.00 CR\t₹ 43,815.50\t₹ 43,815.50
    Opening Balance\tEarned This Month\tClosing Reward Points
    3,420\t876\t4,296
    Date\tRef. Number\tTransaction Details\tReward Pts\tAmount (₹)
    18/11/2026\t74829104821\tNEFT PAYMENT RECEIVED - THANK YOU\t0\t18,450.00 CR
    20/11/2026\t74830291844\tSWIGGY INSTAMART BENGALURU IN\t24\t1,245.00 DR
    22/11/2026\t74832910455\tINDIAN OIL PETROL PUMP JUHU MUMBAI IN\t0\t3,500.00 DR
    22/11/2026\t74832910456\tFUEL SURCHARGE WAIVER\t0\t35.00 CR
    25/11/2026\t74836192033\tAMAZON PAY INDIA E-COMMERCE HYDERABAD IN\t180\t8,999.00 DR
    28/11/2026\t74839481022\tPVR INOX CINEMAS JUHU MUMBAI IN\t32\t1,640.00 DR
    01/12/2026\t74842019384\tAIRTEL BROADBAND BILLDESK MUMBAI IN\t30\t1,499.00 DR
    04/12/2026\t74845920112\tZOMATO ONLINE ORDER GURGAON IN\t16\t842.50 DR
    07/12/2026\t74849102837\tINDIGO AIRLINES TICKETING GURGAON IN\t290\t14,520.00 DR
    10/12/2026\t74852839104\tNATURE'S BASKET BANDRA WEST MUMBAI IN\t68\t3,410.00 DR
    12/12/2026\t74855102938\tUNIQLO INDIA PHOENIX PALLADIUM MUMBAI IN\t164\t8,195.00 DR
    15/12/2026\t74858291047\tFUEL SURCHARGE - INDIAN OIL\t0\t35.00 DR
    15/12/2026\t74858291048\tIGST @ 18% ON FEES & CHARGES\t0\t0.00 DR
    Important Notice: Making only the Minimum Amount Due every month will result in interest.
    """

    func testCardStatement() {
        let preview = db.previewStatement(card.components(separatedBy: "\n"), now: now)
        XCTAssertEqual(preview.rows.count, 12)
        XCTAssertEqual(preview.skipped.count, 1)
        XCTAssertTrue(preview.isCreditCard)
        XCTAssertTrue(preview.accountName.contains("ICICI"), preview.accountName)
        XCTAssertTrue(preview.accountName.contains("8924"), preview.accountName)
        XCTAssertEqual(preview.rows.map(\.transaction.amount), [18450, 1245, 3500, 35, 8999, 1640, 1499, Decimal(string: "842.5")!, 14520, 3410, 8195, 35])
        XCTAssertEqual(preview.rows.map(\.transaction.currency), Array(repeating: "INR", count: 12))
        XCTAssertEqual(preview.rows.map { $0.transaction.kind == .income }, [true, false, false, true, false, false, false, false, false, false, false, false])
        XCTAssertEqual(preview.rows.map(\.isCardPayment), [true] + Array(repeating: false, count: 11))
        XCTAssertEqual(preview.rows[1].transaction.payee, "SWIGGY INSTAMART BENGALURU IN")
        XCTAssertEqual(preview.rows[1].transaction.date, date(2026, 11, 20))
        XCTAssertEqual(preview.rows[1].transaction.categoryID, category("Groceries"))
        XCTAssertEqual(preview.rows[2].transaction.categoryID, category("Fuel & parking"))
        XCTAssertEqual(preview.rows[5].transaction.categoryID, category("Movies & shows"))
        XCTAssertEqual(preview.rows[6].transaction.categoryID, category("Phone & internet"))
        XCTAssertEqual(preview.rows[7].transaction.categoryID, category("Eating out"))
        XCTAssertEqual(preview.rows[8].transaction.categoryID, category("Flights"))
        XCTAssertEqual(preview.rows[10].transaction.categoryID, category("Clothes"))
    }

    func testSaveCardStatement() {
        var preview = db.previewStatement(card.components(separatedBy: "\n"), now: now)
        let before = db.transactions.count
        preview.rows[1].transaction.categoryID = category("Eating out")
        db.importStatement(preview.rows, into: preview.accountName, type: .creditCard, payingFrom: "Everyday Bank")
        XCTAssertEqual(db.transactions.count, before + 12)
        let account = db.accounts.first { $0.name == preview.accountName }
        XCTAssertEqual(account?.type, .creditCard)
        XCTAssertEqual(account?.currency, "INR")
        let payment = db.transactions.first { $0.amount == 18450 }
        XCTAssertEqual(payment?.kind, .transfer)
        XCTAssertEqual(payment?.toAccountID, account?.id)
        XCTAssertEqual(db.transactions.first { $0.amount == 1245 }?.categoryID, category("Eating out"))
        // Reading it again marks every line as one already here.
        XCTAssertTrue(db.previewStatement(card.components(separatedBy: "\n"), now: now).rows.allSatisfy(\.isDuplicate))
    }

    func testIndianStatementWithoutTheRupeeSign() {
        // As text recognition gives it, with the sign lost.
        let rows = db.previewStatement(card.replacingOccurrences(of: "₹", with: "").components(separatedBy: "\n"), now: now).rows
        XCTAssertEqual(rows.count, 12)
        XCTAssertTrue(rows.allSatisfy { $0.transaction.currency == "INR" })
    }

    func testBankStatementWithRunningBalance() {
        let lines = [
            "DBS Bank Statement of Account", "Date\tDescription\tWithdrawal\tDeposit\tBalance", "Balance brought forward\t1,000.00",
            "02 Dec\tGIRO ACME PTE LTD\t3,000.00\t4,000.00", "03 Dec\tNTUC FAIRPRICE\t52.30\t3,947.70",
            "TAMPINES MALL", "05 Dec\tPAYNOW JOHN\t47.70\t3,900.00",
        ]
        let rows = db.previewStatement(lines, now: now).rows
        XCTAssertEqual(rows.map(\.transaction.amount), [3000, Decimal(string: "52.3")!, Decimal(string: "47.7")!])
        XCTAssertEqual(rows.map { $0.transaction.kind == .income }, [true, false, false])
        XCTAssertEqual(rows[1].transaction.payee, "NTUC FAIRPRICE TAMPINES MALL")
        // No year is printed, so it is the latest one that isn't in the future.
        XCTAssertEqual(rows[0].transaction.date, date(2026, 12, 2))
    }

    func testAppScreenshotGroupedByDay() {
        let rows = db.previewStatement(["Transactions", "30 Dec 2026", "Starbucks\t-S$6.80", "Salary\t+S$4,000.00", "29 Dec 2026", "Grab", "-S$12.40"], now: now).rows
        XCTAssertEqual(rows.map(\.transaction.amount), [Decimal(string: "6.8")!, 4000, Decimal(string: "12.4")!])
        XCTAssertEqual(rows.map(\.transaction.payee), ["Starbucks", "Salary", "Grab"])
        XCTAssertEqual(rows[1].transaction.kind, .income)
        XCTAssertEqual(rows[2].transaction.date, date(2026, 12, 29))
    }

    func testBankMessage() {
        let rows = db.previewStatement(["INR 1,245.00 spent on your ICICI Bank Card XX8924 on 20-Nov-26 at SWIGGY. Avl Limit: INR 2,06,184.50."], now: now).rows
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(rows.first?.transaction.amount, 1245)
        XCTAssertEqual(rows.first?.transaction.currency, "INR")
        XCTAssertEqual(rows.first?.transaction.payee, "SWIGGY")
        XCTAssertEqual(rows.first?.transaction.date, date(2026, 11, 20))
    }

    func testReceiptAndNothing() {
        XCTAssertEqual(db.previewStatement(["FAIRPRICE", "Milk 3.20", "Bread 2.50", "TOTAL 5.70"], now: now).rows.map(\.transaction.amount), [Decimal(string: "5.7")!])
        XCTAssertTrue(db.previewStatement(["Hello there"], now: now).rows.isEmpty)
    }

    func testRowsFromPositions() {
        let words = [StatementWord("1,245.00", x: 500, y: 101, width: 60, height: 10), StatementWord("20/11/2026", x: 10, y: 100, width: 60, height: 10),
                     StatementWord("SWIGGY", x: 74, y: 100, width: 50, height: 10), StatementWord("next", x: 10, y: 130, width: 20, height: 10)]
        XCTAssertEqual(StatementWord.lines(words), ["20/11/2026 SWIGGY\t1,245.00", "next"])
    }
}
