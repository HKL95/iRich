import XCTest
@testable import IRichCore

final class CoreTests: XCTestCase {
    let cal = Calendar.current
    var db = Database.starter(baseCurrency: "SGD")
    var ledger: UUID { db.settings.defaultLedgerID }
    var cash: UUID { db.accounts[0].id }

    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date {
        cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))!
    }
    func category(_ name: String) -> UUID { db.categories.first { $0.name == name }!.id }

    @discardableResult
    func add(_ kind: TransactionKind, _ amount: Decimal, _ date: Date, category: String? = nil, _ change: (inout Transaction) -> Void = { _ in }) -> Transaction {
        var t = Transaction(ledgerID: ledger, kind: kind, amount: amount, currency: "SGD", date: date)
        t.accountID = cash
        t.categoryID = category.map(self.category)
        change(&t)
        db.save(t)
        return t
    }
    func addAccount(_ name: String, _ type: AccountType, currency: String = "SGD", _ change: (inout Account) -> Void = { _ in }) -> UUID {
        var a = Account(name: name, type: type, currency: currency)
        change(&a)
        db.accounts.append(a)
        return a.id
    }

    // MARK: Storage

    func testFileKeepsExactAmounts() throws {
        for value in ["0.1", "19.99", "1234567.89", "0.0001", "33.33"] { add(.expense, Decimal(string: value)!, day(2026, 1, 1)) }
        let copy = try Database.decode(db.encoded())
        XCTAssertEqual(copy.transactions, db.transactions)
        XCTAssertEqual(copy.accounts, db.accounts)
        XCTAssertEqual(copy.categories, db.categories)
    }

    func testNewerFileIsRefused() throws {
        db.version = 99
        XCTAssertThrowsError(try Database.decode(db.encoded()))
    }

    // MARK: Periods

    func testMonthStartDay() {
        db.settings.monthStartDay = 25
        let p = db.periods
        XCTAssertEqual(p.interval(.month, containing: day(2026, 3, 24)).start, day(2026, 2, 25, 0))
        XCTAssertEqual(p.interval(.month, containing: day(2026, 3, 25)).start, day(2026, 3, 25, 0))
        XCTAssertEqual(p.interval(.month, containing: day(2026, 1, 3)).start, day(2025, 12, 25, 0))
        XCTAssertEqual(p.interval(.year, containing: day(2026, 1, 10)).start, day(2025, 1, 25, 0))
    }

    // MARK: Balances

    func testBalancesWithFeesDiscountsAndCurrencies() {
        db.settings.rates = ["USD": Decimal(string: "1.3")!]
        let usd = addAccount("US", .bank, currency: "USD")
        add(.income, 1000, day(2026, 1, 1))
        add(.expense, 100, day(2026, 1, 2)) { $0.discount = 10 }
        add(.transfer, 130, day(2026, 1, 3)) { $0.toAccountID = usd; $0.fee = 2 }
        XCTAssertEqual(db.balance(cash), 778)
        XCTAssertEqual(db.balance(usd), 100)
        add(.transfer, 130, day(2026, 1, 4)) { $0.toAccountID = usd; $0.toAmount = 99 }
        XCTAssertEqual(db.balance(usd), 199)
        XCTAssertEqual(db.netWorth().total, 648 + Decimal(string: "258.7")!)
    }

    func testMovementsAgreeWithBalances() {
        db.settings.rates = ["USD": Decimal(string: "1.3")!]
        let usd = addAccount("US", .bank, currency: "USD")
        add(.expense, 50, day(2026, 1, 1)) { $0.accountID = usd }
        add(.transfer, 70, day(2026, 1, 2)) { $0.toAccountID = usd; $0.fee = 1; $0.discount = 3 }
        add(.income, 20, day(2026, 1, 3)) { $0.accountAmount = 15; $0.accountID = usd }
        var sums: [UUID: Decimal] = [cash: 0, usd: 0]
        for t in db.transactions { for m in db.movements(of: t) { sums[m.account]! += m.amount } }
        XCTAssertEqual(sums, db.balances())
    }

    func testCreditCardStatement() {
        let card = addAccount("Visa", .creditCard) { $0.statementDay = 10; $0.dueDay = 28; $0.creditLimit = 5000 }
        add(.expense, 300, day(2026, 3, 5)) { $0.accountID = card }
        add(.expense, 50, day(2026, 3, 10, 23)) { $0.accountID = card }
        add(.expense, 70, day(2026, 3, 11, 0)) { $0.accountID = card }
        add(.transfer, 100, day(2026, 3, 12)) { $0.toAccountID = card }
        let s = db.creditStatus(card, now: day(2026, 3, 15))!
        XCTAssertEqual(s.outstanding, 320)
        XCTAssertEqual(s.statementDue, 250)
        XCTAssertEqual(s.dueDate, day(2026, 3, 28, 0))
        XCTAssertEqual(s.available, 4680)
        // On the statement day itself the previous statement still applies.
        XCTAssertEqual(db.creditStatus(card, now: day(2026, 3, 10))!.lastStatement, day(2026, 2, 10, 0))
    }

    func testStatementOnThe31stInShortMonths() {
        let card = addAccount("Amex", .creditCard) { $0.statementDay = 31; $0.dueDay = 15 }
        let s = db.creditStatus(card, now: day(2026, 3, 5))!
        XCTAssertEqual(s.lastStatement, day(2026, 2, 28, 0))
        XCTAssertEqual(s.dueDate, day(2026, 3, 15, 0))
    }

    func testReconcile() {
        add(.income, 100, day(2026, 1, 1))
        db.reconcile(cash, actual: 80, countInStats: false)
        XCTAssertEqual(db.balance(cash), 80)
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).expense, 0)
        XCTAssertNil(db.reconcile(cash, actual: 80, countInStats: false))
    }

    // MARK: Statistics and budgets

    func testStatsRollUpAndRefunds() {
        let coffee = add(.expense, 10, day(2026, 1, 1), category: "Coffee & snacks")
        add(.expense, 30, day(2026, 1, 2), category: "Groceries")
        add(.expense, 5, day(2026, 1, 3), category: "Taxi")
        XCTAssertTrue(db.refund(coffee.id, amount: 4, to: cash, date: day(2026, 1, 4)))
        XCTAssertFalse(db.refund(coffee.id, amount: 7, to: cash))
        let e = db.entries(ledgerID: ledger)
        XCTAssertEqual(db.totals(e).expense, 41)
        XCTAssertEqual(db.totals(e).income, 0)
        let top = db.slices(e, income: false, by: .category)
        XCTAssertEqual(top.map(\.name), ["Food", "Transport"])
        XCTAssertEqual(top[0].amount, 36)
        XCTAssertEqual(db.balance(cash), -41)
    }

    func testTrendBuckets() {
        add(.expense, 10, day(2026, 1, 31))
        add(.income, 20, day(2026, 3, 1))
        let year = db.periods.interval(.year, containing: day(2026, 5, 1))
        let points = db.trend(db.entries(ledgerID: nil), in: year, by: .month)
        XCTAssertEqual(points.count, 12)
        XCTAssertEqual(points[0].expense, 10)
        XCTAssertEqual(points[2].income, 20)
    }

    func testBudgetCarryForward() {
        var b = Budget(ledgerID: ledger, categoryID: category("Food"), period: .month, amount: 100, carryForward: true, startDate: day(2026, 1, 15))
        add(.expense, 60, day(2026, 1, 20), category: "Groceries")
        add(.expense, 130, day(2026, 2, 3), category: "Food")
        add(.expense, 25, day(2026, 3, 3), category: "Food")
        add(.expense, 999, day(2026, 3, 3), category: "Taxi")
        add(.expense, 999, day(2026, 3, 3), category: "Food") { $0.excludeFromBudget = true }
        let s = db.budgetStatus(b, on: day(2026, 3, 10))
        XCTAssertEqual(s.carried, 10)
        XCTAssertEqual(s.spent, 25)
        XCTAssertEqual(s.remaining, 85)
        b.carryForward = false
        XCTAssertEqual(db.budgetStatus(b, on: day(2026, 3, 10)).remaining, 75)
    }

    // MARK: Schedules

    func testRecurringKeepsTheMonthEndAndNeverDoubles() {
        var t = Transaction(ledgerID: ledger, kind: .expense, amount: 9, currency: "SGD", date: day(2026, 1, 31))
        t.accountID = cash
        db.recurring = [Recurring(name: "Sub", template: t, unit: .month, startDate: day(2026, 1, 31))]
        XCTAssertEqual(db.postDue(now: day(2026, 4, 1)), 3)
        XCTAssertEqual(db.postDue(now: day(2026, 4, 1)), 0)
        XCTAssertEqual(db.transactions.map { cal.component(.day, from: $0.date) }, [31, 28, 31])
        db.deleteAccount(cash)
        XCTAssertEqual(db.postDue(now: day(2026, 5, 1)), 0)
    }

    func testRecurringStopsAtLimit() {
        let t = Transaction(ledgerID: ledger, kind: .expense, amount: 9, currency: "SGD", date: day(2026, 1, 1))
        var r = Recurring(name: "R", template: t, unit: .week, every: 2, startDate: day(2026, 1, 1))
        r.maxCount = 3
        db.recurring = [r]
        XCTAssertEqual(db.postDue(now: day(2026, 12, 1)), 3)
    }

    func testInstallmentTotalsMatchEitherWay() {
        for debt in DebtRecognition.allCases {
            db = .starter(baseCurrency: "SGD")
            let card = addAccount("Visa", .creditCard)
            var plan = InstallmentPlan(name: "Phone", ledgerID: ledger, currency: "SGD", principal: 1000, periods: 3, firstDate: day(2026, 1, 5))
            plan.accountID = card
            plan.totalInterest = 10
            plan.debt = debt
            db.saveInstallment(plan, now: day(2026, 1, 4))
            XCTAssertEqual(db.balance(card), debt == .upfront ? -1000 : 0)
            db.postDue(now: day(2026, 6, 1))
            XCTAssertEqual(db.balance(card), -1010)
            XCTAssertEqual(db.totals(ledgerID: nil, in: nil).expense, 1010)
            // Saving again rebuilds the bills instead of adding more.
            db.saveInstallment(plan, now: day(2026, 6, 1))
            XCTAssertEqual(db.balance(card), -1010)
        }
    }

    func testInstallmentAlreadyPartPaid() {
        let card = addAccount("Visa", .creditCard)
        var plan = InstallmentPlan(name: "TV", ledgerID: ledger, currency: "SGD", principal: 1200, periods: 12, firstDate: day(2026, 1, 5))
        plan.accountID = card
        plan.postedPeriods = 4
        plan.debt = .upfront
        db.saveInstallment(plan, now: day(2026, 4, 10))
        XCTAssertEqual(db.balance(card), -800)
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).expense, 0)
    }

    func testLoanSchedules() {
        for method in RepaymentMethod.allCases {
            let loan = LoanTerms(principal: 12000, annualRate: 6, periods: 12, firstRepayment: day(2026, 1, 31), method: method, ledgerID: ledger)
            let parts = loan.schedule(db.periods)
            XCTAssertEqual(parts.reduce(0) { $0 + $1.principal }, 12000, "\(method)")
            XCTAssertEqual(parts.last!.remaining, 0)
        }
        let loan = LoanTerms(principal: 12000, annualRate: 6, periods: 12, firstRepayment: day(2026, 1, 31), method: .equalPayment, ledgerID: ledger)
        // Standard annuity figure for 12,000 at 6% over a year.
        XCTAssertEqual(loan.schedule(db.periods)[0].total, Decimal(string: "1032.80")!)
        XCTAssertEqual(loan.schedule(db.periods)[0].interest, 60)
    }

    func testLoanRateChange() {
        var loan = LoanTerms(principal: 12000, annualRate: 6, periods: 12, firstRepayment: day(2026, 1, 1), method: .equalPayment, ledgerID: ledger)
        loan.rateChanges = [RateChange(effective: day(2026, 7, 1, 0), rate: 0)]
        let parts = loan.schedule(db.periods)
        XCTAssertGreaterThan(parts[5].interest, 0)
        XCTAssertEqual(parts[6].interest, 0)
        XCTAssertEqual(parts.last!.remaining, 0)
    }

    func testLoanAccountIsPaidOff() {
        for receives in [false, true] {
            db = .starter(baseCurrency: "SGD")
            var a = Account(name: "Car", type: .loan, currency: "SGD")
            a.loan = LoanTerms(principal: 1200, annualRate: 12, periods: 12, firstRepayment: day(2026, 1, 1), method: .equalPrincipal, ledgerID: ledger)
            a.loan!.paidPeriods = 2
            a.loan!.payFromAccountID = cash
            if receives { a.loan!.receivingAccountID = cash }
            db.saveLoan(a, now: day(2026, 2, 15))
            XCTAssertEqual(db.balance(a.id), -1000)
            db.postDue(now: day(2027, 1, 1))
            XCTAssertEqual(db.balance(a.id), 0)
            XCTAssertEqual(db.transactions.filter { $0.kind == .expense }.count, 10)
        }
    }

    func testSavingsPlan() {
        var goal = SavingGoal(name: "Trip", currency: "SGD", mode: .weeks52, startDate: day(2026, 1, 1), amount: 10)
        goal.increment = 10
        let bank = addAccount("Pot", .savings)
        goal.accountID = bank
        db.savings = [goal]
        XCTAssertEqual(goal.target, 13780)
        db.deposit(10, to: goal.id, step: 0, from: cash)
        db.deposit(10, to: goal.id, step: 0, from: cash)
        XCTAssertEqual(db.savings[0].saved, 10)
        XCTAssertEqual(db.balance(bank), 10)
        db.delete([db.transactions[0].id])
        XCTAssertEqual(db.savings[0].saved, 0)
    }

    // MARK: Reimbursement

    func testClaimShortPaidAsExpense() {
        let t = add(.expense, 100, day(2026, 1, 1), category: "Hotels") { $0.claim = .pending }
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).expense, 0)
        XCTAssertTrue(db.settleClaim(t.id, received: 80, to: cash, shortfall: .recordExpense, date: day(2026, 1, 9)))
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).expense, 20)
        XCTAssertEqual(db.balance(cash), -20)
        XCTAssertTrue(db.pendingClaims.isEmpty)
        // Undoing the repayment reopens the claim and removes the difference.
        db.delete([db.transactions.first { $0.source == .claimPayment }!.id])
        XCTAssertEqual(db.pendingClaims.map(\.id), [t.id])
        XCTAssertEqual(db.transactions.count, 1)
    }

    func testClaimShortPaidKeepsRestPending() {
        let t = add(.expense, 100, day(2026, 1, 1)) { $0.claim = .pending; $0.discount = 10 }
        db.settleClaim(t.id, received: 60, to: cash, shortfall: .keepPending, date: day(2026, 1, 9))
        XCTAssertEqual(db.pendingClaims.map(\.net), [30])
        XCTAssertEqual(db.balance(cash), -30)
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).expense, 0)
    }

    func testClaimOverPaid() {
        let t = add(.expense, 100, day(2026, 1, 1)) { $0.claim = .pending }
        db.settleClaim(t.id, received: 120, to: cash, shortfall: .keepPending, date: day(2026, 1, 9))
        XCTAssertEqual(db.totals(ledgerID: nil, in: nil).income, 20)
        XCTAssertEqual(db.balance(cash), 20)
    }

    // MARK: Housekeeping

    func testMergeCategoryMovesEverything() {
        add(.expense, 5, day(2026, 1, 1), category: "Taxi")
        let transport = category("Transport"), travel = category("Travel")
        db.mergeCategory(transport, into: travel)
        XCTAssertNil(db.category(transport))
        XCTAssertEqual(db.category(category("Taxi"))?.parentID, travel)
        db.mergeCategory(category("Taxi"), into: travel)
        XCTAssertEqual(db.transactions[0].categoryID, travel)
    }

    func testLedgerCopyAndDelete() {
        let a = add(.expense, 5, day(2026, 1, 1))
        db.refund(a.id, amount: 2, to: cash)
        let copy = db.copyLedger(ledger, name: "Copy", withTransactions: true)!
        XCTAssertEqual(db.totals(ledgerID: copy, in: nil).expense, 3)
        XCTAssertEqual(db.balance(cash), -3)
        XCTAssertTrue(db.deleteLedger(copy))
        XCTAssertFalse(db.deleteLedger(ledger))
        XCTAssertEqual(db.transactions.count, 2)
    }

    func testSearch() {
        add(.expense, 5, day(2026, 1, 1), category: "Taxi") { $0.note = "Airport run"; $0.tags = ["trip"] }
        add(.expense, 50, day(2026, 1, 2), category: "Groceries")
        var f = SearchFilter()
        f.text = "airport taxi"
        XCTAssertEqual(db.search(f).count, 1)
        f = SearchFilter(); f.minAmount = 10
        XCTAssertEqual(db.search(f).count, 1)
        f = SearchFilter(); f.categoryID = category("Transport")
        XCTAssertEqual(db.search(f).count, 1)
    }

    func testCalculator() {
        func run(_ keys: String) -> Decimal? {
            var c = Calculator()
            keys.forEach { c.press($0) }
            return c.value
        }
        XCTAssertEqual(run("12.5+3×2"), Decimal(string: "18.5"))
        XCTAssertEqual(run("10−2−3"), 5)
        XCTAssertEqual(run("007"), 7)
        XCTAssertEqual(run("5+×2"), 10)
        XCTAssertEqual(run(".5+"), Decimal(string: "0.5"))
        XCTAssertNil(run("5÷0"))
        XCTAssertEqual(run("1.2.3"), Decimal(string: "1.23"))
    }

    // MARK: Smart entry

    func testSmartText() {
        let now = day(2026, 6, 17)
        let dbs = addAccount("DBS", .bank), pot = addAccount("DBS Savings", .savings)
        func p(_ s: String) -> Transaction { SmartEntry.parse(s, in: db, now: now)! }
        var t = p("Lunch 12.50 yesterday with DBS")
        XCTAssertEqual(t.amount, Decimal(string: "12.5"))
        XCTAssertEqual(t.categoryID, category("Eating out"))
        XCTAssertEqual(t.accountID, dbs)
        XCTAssertTrue(cal.isDate(t.date, inSameDayAs: day(2026, 6, 16)))
        t = p("salary 5,000")
        XCTAssertEqual(t.kind, .income)
        XCTAssertEqual(t.amount, 5000)
        t = p("transfer 200 from DBS Savings to DBS")
        XCTAssertEqual(t.kind, .transfer)
        XCTAssertEqual([t.accountID, t.toAccountID], [pot, dbs])
        XCTAssertEqual(p("2 coffees 9.80").amount, Decimal(string: "9.8"))
        XCTAssertEqual(p("taxi US$30 at 18:45 on 12/06/2026").amount, 30)
        XCTAssertEqual(p("taxi US$30").currency, "USD")
        t = p("昨天午饭35元")
        XCTAssertEqual(t.amount, 35)
        XCTAssertEqual(t.categoryID, category("Eating out"))
        XCTAssertNil(SmartEntry.parse("hello", in: db))
    }

    func testReceipt() {
        let t = SmartEntry.parseReceipt(["FairPrice Finest", "12/06/2026 18:45", "Milk 6.50", "Beef 24.90", "Subtotal 31.40", "TOTAL", "31.40", "Cash 50.00", "Change 18.60"],
                                        in: db, now: day(2026, 6, 17))!
        XCTAssertEqual(t.amount, Decimal(string: "31.4"))
        XCTAssertEqual(t.payee, "FairPrice Finest")
        XCTAssertEqual(t.categoryID, category("Groceries"))
        XCTAssertTrue(cal.isDate(t.date, inSameDayAs: day(2026, 6, 12)))
    }

    func testLinks() {
        let url = URL(string: "irich://expense?amount=35.9&category=taxi&date=2026.02.03&time=08:30&tag=a%23b&claim=1")!
        guard case .draft(let t)? = Links.action(for: url, in: db) else { return XCTFail() }
        XCTAssertEqual(t.amount, Decimal(string: "35.9"))
        XCTAssertEqual(t.categoryID, category("Taxi"))
        XCTAssertEqual(t.tags, ["a", "b"])
        XCTAssertEqual(t.claim, .pending)
        XCTAssertEqual(t.date, cal.date(from: DateComponents(year: 2026, month: 2, day: 3, hour: 8, minute: 30)))
        XCTAssertNil(Links.action(for: URL(string: "https://expense?amount=1")!, in: db))
    }

    // MARK: Files

    func testExportThenImportRoundTrip() throws {
        add(.expense, 12, day(2026, 1, 1), category: "Taxi") { $0.note = "a \"quoted\", note\nsecond line"; $0.tags = ["x", "y"] }
        add(.income, 100, day(2026, 1, 2), category: "Salary")
        let text = CSV.write(db.exportRows(db.transactions))
        XCTAssertEqual(try db.previewImport(text).rows.filter(\.isDuplicate).count, 2)
        var fresh = Database.starter(baseCurrency: "SGD")
        let preview = try fresh.previewImport(text)
        XCTAssertEqual(preview.skipped.count, 0)
        fresh.importRows(preview.rows)
        XCTAssertEqual(fresh.balance(fresh.accounts[0].id), 88)
        XCTAssertEqual(fresh.accounts.count, 1)
        XCTAssertEqual(fresh.categories.count, db.categories.count)
        let taxi = fresh.transactions.first { $0.kind == .expense }!
        XCTAssertEqual(taxi.note, "a \"quoted\", note\nsecond line")
        XCTAssertEqual(fresh.categoryPath(taxi.categoryID), "Transport › Taxi")
    }

    func testWeChatBill() throws {
        let text = """
        微信支付账单明细,,,,,,,,,,
        ----------------------微信支付账单明细列表--------------------,,,,,,,,,,
        交易时间,交易类型,交易对方,商品,收/支,金额(元),支付方式,当前状态,交易单号,商户单号,备注
        2026-03-01 12:01:02,商户消费,面馆,"午餐",支出,¥28.00,零钱,支付成功,1,2,"/"
        2026-03-02 12:01:02,微信红包,小明,"/",收入,¥8.88,零钱,已存入零钱,1,2,"/"
        2026-03-03 12:01:02,零钱提现,银行,"/",/,¥100.00,银行,提现已到账,1,2,"/"
        """
        let preview = try db.previewImport(text)
        XCTAssertEqual(preview.rows.map(\.transaction.kind), [.expense, .income])
        XCTAssertEqual(preview.rows[0].transaction.amount, 28)
        XCTAssertEqual(preview.rows[0].transaction.payee, "面馆")
        XCTAssertEqual(preview.skipped.map(\.line), [6])
        XCTAssertThrowsError(try db.previewImport("hello,world\n1,2"))
    }

    func testWorkbook() throws {
        XCTAssertEqual(Zip.crc(Data("123456789".utf8)), 0xCBF4_3926)
        XCTAssertEqual([0, 25, 26, 701, 702].map(XLSX.column), ["A", "Z", "AA", "ZZ", "AAA"])
        let data = XLSX.write([["Date", "Amount"], ["2026 <&>", "12.5"]], numberColumns: [1])
        if let path = ProcessInfo.processInfo.environment["XLSX_OUT"] { try data.write(to: URL(fileURLWithPath: path)) }
        XCTAssertEqual(data.prefix(2), Data("PK".utf8))
    }

    func testWidgetSnapshot() {
        let card = addAccount("Visa", .creditCard) { $0.statementDay = 10; $0.dueDay = 28 }
        db.budgets = [Budget(ledgerID: ledger, period: .month, amount: 500, startDate: day(2026, 3, 1))]
        add(.expense, 100, day(2026, 3, 5)) { $0.accountID = card }
        add(.expense, 20, day(2026, 3, 15, 9))
        let s = WidgetSnapshot(db, now: day(2026, 3, 15))
        XCTAssertEqual([s.todayExpense, s.monthExpense, s.budgetLeft], [20, 120, 380])
        XCTAssertEqual(s.payables.map(\.amount), [100])
    }
}
