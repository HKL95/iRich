import XCTest
@testable import IRichCore

final class AssetsTests: XCTestCase {
    private func type(_ name: String, repaid: Bool = false) -> AccountType? { AccountGuess(name, isRepaid: repaid).type }

    func testNamesGiveTheRightType() {
        let expected: [(String, AccountType?)] = [
            ("DBS Visa Debit Card", .bank), ("UOB", .bank), ("Citi Rewards card", .creditCard), ("Amex Platinum", .creditCard),
            ("Trust • SG", .bank), ("Trust Invest", .investment), ("Unit trust", .investment), ("Moomoo", .investment),
            ("Wise", .eWallet), ("GrabPay Wallet", .eWallet), ("CPF (OA)", .savings), ("My pension", .savings),
            ("Car loan", .payable), ("Income Tax", .payable), ("PTPTN", .payable), ("EZ-Link", .prepaid),
            ("SGD", .cash), ("Korean Won", .cash), ("US Dollars", .cash), ("Petty cash", .cash),
            ("招商信用卡", .creditCard), ("中国银行", .bank), ("微信", .eWallet), ("支付宝", .eWallet), ("现金", .cash),
            // Words inside other words don't count, and neither does a name that says nothing.
            ("Otherwise", nil), ("Taxi float", nil), ("Holiday", nil), ("Singtel", nil),
        ]
        for (name, wanted) in expected { XCTAssertEqual(type(name), wanted, name) }
        XCTAssertEqual(type("HSBC", repaid: true), .creditCard)
        XCTAssertEqual(type("DBS Visa Debit Card", repaid: true), .bank)
        XCTAssertEqual(type("Singtel", repaid: true), .payable)
        XCTAssertEqual(AccountGuess("CPF (OA)").group, "Retirement")
    }

    func testBrands() {
        XCTAssertEqual(Set(Brand.all.map(\.id)).count, Brand.all.count)
        XCTAssertEqual(Brand.match("OCBC 360 • SG")?.id, "ocbc")
        XCTAssertEqual(Brand.match("Rakuten Bank")?.id, "rakutenbank")
        XCTAssertNil(Brand.match("Family trust"))
        XCTAssertNil(Brand.match("Trust fund"))
        XCTAssertEqual("brand:ocbc".iconBrand?.short, "OCBC")
        XCTAssertFalse("brand:ocbc".isSymbolIcon)
        XCTAssertTrue("creditcard".isSymbolIcon)
        XCTAssertEqual(Brand.find("ocbc")?.nearestColor, "red")
        XCTAssertEqual(Brand.find("wise")?.isLight, true)
        XCTAssertEqual(Brand.find("uob")?.isLight, false)
    }

    func testSortingLeavesBalancesAndTheUsersChoicesAlone() {
        var db = Database(baseCurrency: "SGD")
        var bank = Account(name: "UOB One", type: .other, currency: "SGD", color: "gray")
        bank.openingBalance = 50
        var chosen = Account(name: "DBS", type: .other, currency: "SGD", color: "gray")
        chosen.icon = "star"
        let coloured = Account(name: "HSBC", type: .other, currency: "SGD", color: "blue")
        let card = Account(name: "HSBC Live", type: .payable, currency: "SGD", color: "gray")
        var grouped = Account(name: "Citi", type: .other, currency: "SGD", color: "gray")
        grouped.group = "Family"
        db.accounts = [bank, chosen, coloured, card, grouped]
        let before = db.balances()
        XCTAssertEqual(db.sortAccounts(), [bank.id, card.id, grouped.id])
        XCTAssertEqual(db.accounts.map(\.type), [.bank, .other, .other, .creditCard, .bank])
        XCTAssertEqual(db.accounts.map(\.icon), ["brand:uob", "star", AccountType.other.icon, "brand:hsbc", "brand:citi"])
        XCTAssertEqual(db.accounts[4].heading, "Family")
        XCTAssertEqual(db.balances(), before)
        XCTAssertEqual(db.sortAccounts(), [])
    }

    func testImportedAccountsArriveSorted() throws {
        var db = Database(baseCurrency: "SGD")
        let text = """
        Date,Type,Amount,Category,Account 1,Account 2,Currency
        2026-03-01,Expense,-20,Food,OCBC,,SGD
        2026-03-02,Transfer,5,,OCBC,EPF,SGD
        2026-03-03,Expense,-1,Food,Mystery,,SGD
        """
        db.importRows(try db.previewImport(text).rows)
        XCTAssertEqual(db.accounts.map(\.type), [.bank, .savings, .other])
        XCTAssertEqual(db.accounts.map(\.icon), ["brand:ocbc", "brand:epf", AccountType.other.icon])
        XCTAssertEqual(db.accounts.map(\.group), ["", "Retirement", ""])
    }

    private func sample() -> (Database, Date, [UUID]) {
        var db = Database(baseCurrency: "SGD")
        db.settings.rates = ["USD": 2]
        var bank = Account(name: "Bank", type: .bank, currency: "SGD"), stocks = Account(name: "Stocks", type: .investment, currency: "USD")
        var card = Account(name: "Card", type: .creditCard, currency: "SGD"), away = Account(name: "Away", type: .bank, currency: "SGD")
        (bank.openingBalance, stocks.openingBalance, card.openingBalance, away.openingBalance) = (100, 100, -40, 999)
        away.excludeFromNetWorth = true
        db.accounts = [bank, stocks, card, away]
        let now = Calendar.current.date(from: DateComponents(year: 2026, month: 5, day: 20, hour: 12))!
        for (month, amount) in [(3, 50), (5, 150)] {
            var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: .income, amount: Decimal(amount), currency: "SGD", date: Calendar.current.date(from: DateComponents(year: 2026, month: month, day: 10))!)
            t.accountID = bank.id
            db.transactions.append(t)
        }
        return (db, now, [bank.id, stocks.id, card.id])
    }

    func testPartsAndHistory() {
        let (db, now, ids) = sample()
        let parts = db.assetParts(by: .heading, now: now)
        XCTAssertEqual(parts.map(\.amount), [300, 200])
        XCTAssertEqual(parts.map(\.type), [.bank, .investment])
        XCTAssertEqual(parts.map(\.share), [0.6, 0.4])
        XCTAssertEqual(db.assetParts(by: .currency, now: now).map(\.name), ["SGD", "USD"])
        let folded = db.assetParts(by: .account, limit: 1, now: now)
        XCTAssertEqual(folded.map(\.amount), [500])
        XCTAssertTrue(folded[0].isRest)

        let history = db.assetHistory(by: .account, months: 4, now: now)
        XCTAssertEqual(history.points.map { $0.amounts[0] }, [100, 150, 150, 300])
        XCTAssertEqual(history.points.map { $0.amounts[1] }, [200, 200, 200, 200])
        let worth = db.worthHistory(months: 4, now: now)
        XCTAssertEqual(worth.map(\.worth.total), [260, 310, 310, 460])
        XCTAssertEqual(worth.map(\.worth.total), db.netWorthHistory(.month, count: 4, now: now).map(\.value))
        XCTAssertEqual(db.accountChanges(months: 1, now: now), [AccountChange(id: ids[0], amount: 150, now: 300)])
        XCTAssertEqual(db.balanceHistory(ids[0], months: 2, now: now).map(\.value), [150, 300])
        XCTAssertEqual(Database(baseCurrency: "SGD").assetHistory(by: .heading, months: 3).parts, [])
    }

    func testAppIcons() {
        let answer = Data("""
        {"resultCount":3,"results":[{"trackName":"Coin sorter","sellerName":"Someone","artworkUrl512":"https://a/1.jpg"},
        {"trackName":"OCBC Business","sellerName":"Someone","artworkUrl512":"https://a/2.jpg"},{"trackName":"OCBC Singapore","sellerName":"OCBC Bank","artworkUrl512":"https://a/3.jpg"}]}
        """.utf8)
        XCTAssertEqual(SiteIcon.appIcon(in: answer, for: Brand.find("ocbc")!)?.absoluteString, "https://a/3.jpg")
        XCTAssertNil(SiteIcon.appIcon(in: answer, for: Brand.find("uob")!))
        XCTAssertNil(SiteIcon.appIcon(in: Data("no".utf8), for: Brand.find("uob")!))
        XCTAssertEqual(SiteIcon.appSearch(Brand.find("maybank")!)?.query()?.contains("country=my"), true)
    }

    func testSiteIcons() {
        let html = """
        <head><link rel="icon" href="/favicon.ico"><LINK REL='apple-touch-icon' sizes="180x180" href='/touch.png?a=1&amp;b=2'>
        <link href=https://cdn.example.com/big.png rel=icon sizes=512x512><link rel="mask-icon" href="/mask.png"><link rel="icon" type="image/svg+xml" href="/a.svg">
        <link rel="stylesheet" href="/icon.css"></head>
        """
        XCTAssertEqual(SiteIcon.links(in: html, page: URL(string: "https://www.example.com/en/")!).map(\.absoluteString),
                       ["https://cdn.example.com/big.png", "https://www.example.com/touch.png?a=1&b=2", "https://www.example.com/apple-touch-icon.png", "https://www.example.com/favicon.ico"])
    }
}
