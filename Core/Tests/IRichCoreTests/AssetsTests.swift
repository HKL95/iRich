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

    func testSplitConvertsEveryCurrency() {
        var db = Database(baseCurrency: "SGD")
        db.settings.rates = ["USD": Decimal(string: "1.29")!, "MYR": Decimal(string: "0.31")!]
        func add(_ name: String, _ currency: String, _ amount: Decimal, _ type: AccountType = .bank) -> UUID {
            let account = Account(name: name, type: type, currency: currency)
            db.accounts.append(account)
            db.accounts[db.accounts.count - 1].openingBalance = amount
            return account.id
        }
        let home = add("Home", "SGD", 1000), ringgit = add("Ringgit", "MYR", 5200), dollars = add("Dollars", "USD", 100, .investment)
        let yen = add("Yen", "JPY", 90000), card = add("Card", "USD", -50, .creditCard), secret = add("Aside", "SGD", 70)
        db.accounts[db.accounts.count - 1].excludeFromNetWorth = true

        let split = db.split(db.accounts, by: .heading, balances: db.balances())
        XCTAssertEqual(split.parts.map(\.amount), [2612, 129])
        XCTAssertEqual(split.parts[0].accounts, [home, ringgit])
        XCTAssertEqual(split.total, 2741)
        XCTAssertEqual(split.parts.map(\.share).reduce(0, +), 1, accuracy: 0.0001)
        // Yen has no rate here. 90,000 must not turn into the biggest slice.
        XCTAssertEqual(split.unrated, [yen])
        XCTAssertEqual(split.uncounted, [secret])

        XCTAssertEqual(db.split(db.accounts, by: .account, balances: db.balances()).parts.map(\.accounts), [[ringgit], [home], [dollars]])
        XCTAssertEqual(db.split(db.accounts, by: .currency, balances: db.balances()).parts.map(\.name), ["MYR", "SGD", "USD"])
        let owed = db.split(db.accounts, by: .heading, side: .owed, balances: db.balances())
        XCTAssertEqual(owed.parts.map(\.amount), [Decimal(string: "64.5")!])
        XCTAssertEqual(owed.parts[0].accounts, [card])
        // A new rate moves the slices at once.
        db.settings.rates["JPY"] = Decimal(string: "0.0085")!
        XCTAssertEqual(db.split(db.accounts, by: .heading, balances: db.balances()).total, 3506)
        XCTAssertEqual(db.split([], by: .heading, balances: [:]).parts, [])
    }

    func testAccountsByLedger() {
        var db = Database(baseCurrency: "SGD")
        db.ledgers = [Ledger(name: "Home"), Ledger(name: "Work")]
        let home = db.ledgers[0].id, work = db.ledgers[1].id
        var own = Account(name: "Own", type: .bank, currency: "SGD"), office = Account(name: "Office", type: .bank, currency: "SGD")
        own.openingBalance = 100; office.openingBalance = 40
        db.accounts = [own, office]
        XCTAssertEqual(db.scoped(to: work).accounts.count, 2)
        db.show(account: own.id, in: work, false)
        XCTAssertEqual(db.accounts[0].ledgerIDs, [home])
        XCTAssertEqual(db.scoped(to: work).netWorth().total, 40)
        XCTAssertEqual(db.scoped(to: home).netWorth().total, 140)
        XCTAssertEqual(db.scoped(to: nil).netWorth().total, 140)
        db.show(account: own.id, in: home, false)
        XCTAssertEqual(db.accounts[0].ledgerIDs, [])
        XCTAssertEqual(db.scoped(to: home).accounts.map(\.name), ["Office"])
        db.show(account: own.id, in: home, true)
        db.show(account: own.id, in: work, true)
        XCTAssertNil(db.accounts[0].ledgerIDs)
    }

    func testMoreCharts() {
        var (db, now, ids) = sample()
        XCTAssertEqual(db.assetParts(by: .heading, side: .owed, now: now).map(\.amount), [40])
        let bars = db.assetBalances(by: .heading, now: now)
        XCTAssertEqual(bars.map(\.amount), [300, 200, -40])
        XCTAssertEqual(bars[0].share, 1)
        XCTAssertEqual(db.assetBalances(by: .account, sort: .name, now: now).map(\.name), ["Bank", "Card", "Stocks"])
        XCTAssertEqual(db.worthChanges(months: 3, now: now).map(\.value), [50, 0, 150])
        XCTAssertEqual(db.accountTrends(months: 2, now: now)[ids[0]], [150, 300])
        XCTAssertEqual(db.accountTrends(months: 2, now: now).count, 4, "Accounts outside net worth have a trend too")

        // A transfer inside one part isn't a flow, but between two it is one for each.
        var second = Account(name: "Second", type: .bank, currency: "SGD")
        second.order = 5
        db.accounts.append(second)
        for (to, amount) in [(second.id, 30), (ids[1], 20)] {
            var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: .transfer, amount: Decimal(amount), currency: "SGD", date: now)
            (t.accountID, t.toAccountID) = (ids[0], to)
            db.transactions.append(t)
        }
        let flows = db.assetFlows(by: .heading, months: 1, now: now)
        XCTAssertEqual(flows.map(\.received), [150, 20])
        XCTAssertEqual(flows.map(\.spent), [20, 0])
        XCTAssertEqual(db.assetFlows(by: .account, months: 1, now: now).first { $0.name == "Bank" }?.spent, 50)
        XCTAssertEqual(db.arranged(db.accounts, by: .name).map(\.name), ["Away", "Bank", "Card", "Second", "Stocks"])
        XCTAssertEqual(db.arranged(db.accounts, by: .amount).first?.name, "Away")

        db.accounts[2].creditLimit = 100
        XCTAssertEqual(db.creditUse().map(\.share), [0.4])
        db.accounts[0].icon = "brand:ocbc"
        XCTAssertEqual(db.assetParts(by: .bank, now: now).map(\.name).sorted(), ["OCBC", "Without a bank"])
    }

    func testBlocksFillTheirSpace() {
        let shares = [0.5, 0.3, 0.15, 0.05], blocks = Blocks.layout(shares, width: 200, height: 100)
        XCTAssertEqual(blocks.count, 4)
        for (share, block) in zip(shares, blocks) { XCTAssertEqual(block.width * block.height, share * 20000, accuracy: 0.01) }
        XCTAssertEqual(Blocks.layout([], width: 10, height: 10), [])
    }

    func testTypesTheUserMakes() throws {
        var (db, _, ids) = sample()
        let before = db.balances()
        db.saveKind(AccountKind(name: "Overseas", icon: "globe", color: "teal", worksLike: .savings))
        XCTAssertEqual(db.move([ids[0], ids[1]], to: .kind("Overseas")), [])
        XCTAssertEqual(db.accounts.map(\.heading), ["Overseas", "Overseas", "Credit card", "Bank account"])
        XCTAssertEqual(db.accounts[0].type, .savings)
        XCTAssertEqual(db.accounts[0].icon, AccountType.savings.icon)
        // Renaming takes the accounts along.
        db.saveKind(AccountKind(name: "Abroad", icon: "globe", color: "teal"), old: "Overseas")
        XCTAssertEqual(db.accounts[1].group, "Abroad")
        XCTAssertEqual(db.kinds.map(\.name), ["Abroad"])
        // A card with a limit keeps working as a card.
        db.accounts[2].creditLimit = 500
        db.saveKind(AccountKind(name: "Daily", worksLike: .cash))
        XCTAssertEqual(db.move([ids[2]], to: .kind("Daily")), [])
        XCTAssertEqual(db.accounts[2].type, .creditCard)
        XCTAssertEqual(db.move([ids[2]], to: .type(.cash)).map(\.id), [ids[2]])
        XCTAssertEqual(db.accounts[2].heading, "Daily")
        db.arrangeHeadings(["Daily", "Bank account", "Abroad"])
        XCTAssertEqual(db.accounts.sorted { $0.order < $1.order }.map(\.name), ["Card", "Away", "Bank", "Stocks"])
        db.deleteKind("Abroad")
        XCTAssertEqual(db.accounts[0].heading, "Savings")
        XCTAssertEqual(db.balances(), before)
        XCTAssertEqual(try Database.decode(db.encoded()).accountKinds, db.accountKinds)
        // A group typed into an older version shows up as a type.
        db.accounts[1].group = "Family"
        XCTAssertEqual(db.kinds.map(\.name), ["Daily", "Family"])
    }

    func testAppIcons() {
        let answer = Data("""
        {"resultCount":3,"results":[{"trackName":"Coin sorter","sellerName":"Someone","artworkUrl512":"https://a/1.jpg"},
        {"trackName":"OCBC Business","sellerName":"Someone","artworkUrl512":"https://a/2.jpg"},{"trackName":"OCBC Singapore","sellerName":"OCBC Bank","artworkUrl512":"https://a/3.jpg"}]}
        """.utf8)
        XCTAssertEqual(SiteIcon.appIcon(in: answer, for: Brand.find("ocbc")!)?.absoluteString, "https://a/3.jpg")
        XCTAssertNil(SiteIcon.appIcon(in: answer, for: Brand.find("uob")!))
        XCTAssertEqual(SiteIcon.apps(in: answer).map(\.name), ["Coin sorter", "OCBC Business", "OCBC Singapore"])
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
