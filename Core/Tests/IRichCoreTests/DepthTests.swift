import XCTest
@testable import IRichCore

/// The features that bring iRich up to iCost's depth.
final class DepthTests: XCTestCase {
    let cal = Calendar.current
    var db = Database.starter(baseCurrency: "SGD")
    var ledger: UUID { db.settings.defaultLedgerID }
    var cash: UUID { db.accounts[0].id }

    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    @discardableResult
    func add(_ kind: TransactionKind, _ amount: Decimal, _ date: Date, _ change: (inout Transaction) -> Void = { _ in }) -> UUID {
        var t = Transaction(ledgerID: ledger, kind: kind, amount: amount, currency: "SGD", date: date)
        t.accountID = cash
        change(&t)
        db.save(t)
        return t.id
    }
    func addAccount(_ name: String, _ type: AccountType, currency: String = "SGD", _ change: (inout Account) -> Void = { _ in }) -> UUID {
        var a = Account(name: name, type: type, currency: currency)
        change(&a)
        db.accounts.append(a)
        return a.id
    }

    func testOlderFilesStillOpen() throws {
        add(.expense, 5, day(2026, 1, 1))
        db.savings = [SavingGoal(name: "Trip", currency: "SGD", mode: .flexible, startDate: day(2026, 1, 1), amount: 10)]
        var json = try JSONSerialization.jsonObject(with: db.encoded()) as! [String: Any]
        json["tagStyles"] = nil
        let old = try Database.decode(JSONSerialization.data(withJSONObject: json))
        XCTAssertNil(old.tagStyles)
        XCTAssertEqual(old.transactions, db.transactions)
    }

    func testTagsRenameJoinAndDelete() {
        let a = add(.expense, 1, day(2026, 1, 1)) { $0.tags = ["trip", "work"] }
        let b = add(.expense, 1, day(2026, 1, 2)) { $0.tags = ["Trip"] }
        var style = TagStyle(name: "trip")
        style.color = "red"; style.group = "Travel"
        db.saveTag(style)
        db.renameTag("trip", to: "holiday")
        XCTAssertEqual(db.transaction(a)?.tags, ["holiday", "work"])
        XCTAssertEqual(db.tagStyle("holiday").color, "red")
        XCTAssertEqual(db.tagStyle("holiday").id, TagStyle(name: "holiday").id)
        db.renameTag("holiday", to: "Trip")
        db.renameTag("work", to: "Trip")
        XCTAssertEqual(db.transaction(a)?.tags, ["Trip"], "Joining tags leaves no doubles")
        var hidden = db.tagStyle("Trip")
        hidden.archived = true
        db.saveTag(hidden)
        XCTAssertEqual(db.offeredTags, [])
        db.deleteTag("Trip")
        XCTAssertEqual(db.transaction(b)?.tags, [])
        XCTAssertEqual(db.arrangedTags, [])
    }

    func testTagStylesSync() {
        var a = db, b = db, logA = SyncLog(), logB = SyncLog()
        let old = a
        a.saveTag(TagStyle(name: "work"))
        logA.record(from: old, to: a, now: day(2026, 1, 1))
        b.merge(a, logA, log: &logB)
        XCTAssertEqual(b.tagStyles, a.tagStyles)
        let before = b
        b.deleteTag("work")
        logB.record(from: before, to: b, now: day(2026, 1, 2))
        a.merge(b, logB, log: &logA)
        XCTAssertNil(a.tagStyles)
    }

    func testBatchChangeSkipsLinkedRecords() {
        let card = addAccount("Card", .creditCard)
        let food = db.categories.first { $0.name == "Food" }!.id, salary = db.categories.first { $0.name == "Salary" }!.id
        let plain = add(.expense, 10, day(2026, 1, 5, 9)) { $0.note = "Lunch"; $0.tags = ["old"] }
        let pay = add(.income, 100, day(2026, 1, 5)) { $0.categoryID = salary }
        let move = add(.transfer, 5, day(2026, 1, 5)) { $0.toAccountID = card }
        let refunded = add(.expense, 20, day(2026, 1, 6))
        db.refund(refunded, amount: 5, to: cash, date: day(2026, 1, 7))
        let refund = db.transactions.first { $0.refundOf == refunded }!
        var change = BatchChange()
        change.accountID = card; change.categoryID = food; change.day = day(2026, 2, 1, 0); change.note = "team"; change.addsToNote = true
        change.addTag = "new"; change.removeTag = "old"; change.toClaim = true; change.currency = "MYR"; change.excludeFromBudget = true
        let result = db.apply(change, to: Set(db.transactions.map(\.id)))
        XCTAssertEqual(result.skipped, 1)
        XCTAssertEqual(result.changed, 4)
        let t = db.transaction(plain)!
        XCTAssertEqual(t.accountID, card)
        XCTAssertEqual(t.categoryID, food)
        XCTAssertEqual(t.date, day(2026, 2, 1, 9), "The time of day stays")
        XCTAssertEqual(t.note, "Lunch team")
        XCTAssertEqual(t.tags, ["new"])
        XCTAssertEqual(t.claim, .pending)
        XCTAssertEqual(t.currency, "MYR")
        XCTAssertEqual(db.transaction(pay)?.categoryID, salary)
        XCTAssertEqual(db.transaction(pay)?.claim, ClaimState.none)
        XCTAssertEqual(db.transaction(move)?.accountID, cash)
        XCTAssertEqual(db.transaction(refunded)?.currency, "SGD", "A refunded record keeps its currency")
        XCTAssertEqual(db.transaction(refund.id), refund)
    }

    func testPayingFromSeveralAccounts() {
        let card = addAccount("Card", .creditCard)
        var t = Transaction(ledgerID: ledger, kind: .expense, amount: 100, currency: "SGD", date: day(2026, 1, 1))
        t.discount = 10
        XCTAssertFalse(db.saveSplit(t, parts: [(cash, 40), (card, 60)]), "Parts have to match what was paid")
        XCTAssertTrue(db.saveSplit(t, parts: [(cash, 40), (card, 50)]))
        XCTAssertEqual(db.balance(cash), -40)
        XCTAssertEqual(db.balance(card), -50)
        XCTAssertEqual(db.totals(ledgerID: ledger, in: nil).expense, 90)
        XCTAssertEqual(db.otherParts(of: db.transactions[0]).map(\.accountID), [card])
    }

    func testOnePaymentForSeveralClaims() {
        let first = add(.expense, 30, day(2026, 1, 1)) { $0.claim = .pending }
        let second = add(.expense, 50, day(2026, 1, 2)) { $0.claim = .pending }
        XCTAssertEqual(db.settleClaims([first, second], received: 60, to: cash, date: day(2026, 2, 1)), 2)
        XCTAssertEqual(db.pendingClaims.map(\.net), [20])
        XCTAssertEqual(db.balance(cash), -20)
        let rest = db.pendingClaims[0].id
        db.settleClaims([rest], received: 25, to: cash, date: day(2026, 2, 2))
        XCTAssertEqual(db.balance(cash), 5)
        XCTAssertEqual(db.totals(ledgerID: ledger, in: nil).income, 5, "The extra counts as income")
    }

    func testTypedAccountAmountIsKept() throws {
        db.settings.rates = ["USD": Decimal(string: "1.3")!]
        let id = add(.expense, 10, day(2026, 1, 1)) { $0.currency = "USD" }
        var t = db.transaction(id)!
        t.amount = 20
        t.accountAmount = 27
        t = try db.checked(t)
        db.save(t)
        XCTAssertEqual(db.balance(cash), -27)
        t.amount = 10
        XCTAssertNil(try db.checked(t).accountAmount, "An old figure doesn't fit a new amount")
    }

    func testAccountsAndCategoriesForOneLedger() {
        let other = Ledger(name: "Trip")
        db.ledgers.append(other)
        let id = addAccount("Trip cash", .cash) { $0.ledgerIDs = [other.id] }
        XCTAssertFalse(db.openAccounts(in: ledger).contains { $0.id == id })
        XCTAssertTrue(db.openAccounts(in: other.id).contains { $0.id == id })
        db.categories[0].ledgerIDs = [other.id]
        XCTAssertFalse(db.topCategories(.expense, in: ledger).contains { $0.id == db.categories[0].id })
        XCTAssertTrue(db.topCategories(.expense).contains { $0.id == db.categories[0].id })
        db.deleteLedger(other.id)
        XCTAssertNil(db.account(id)?.ledgerIDs, "Nothing disappears with its ledger")
    }

    func testStatementsOfACard() {
        let card = addAccount("Card", .creditCard) { $0.statementDay = 31; $0.dueDay = 15 }
        add(.expense, 10, day(2026, 1, 31, 23)) { $0.accountID = card }
        add(.expense, 20, day(2026, 2, 1, 0)) { $0.accountID = card }
        add(.expense, 5, day(2026, 2, 28, 20)) { $0.accountID = card }
        add(.transfer, 10, day(2026, 3, 1, 1)) { $0.toAccountID = card }
        let list = db.accountPeriods(card, now: day(2026, 4, 2))
        XCTAssertEqual(list.map(\.interval.start), [day(2026, 4, 1, 0), day(2026, 3, 1, 0), day(2026, 2, 1, 0), day(2026, 1, 1, 0)])
        XCTAssertEqual(list.map(\.moneyOut), [0, 0, 25, 10])
        XCTAssertEqual(list.map(\.moneyIn), [0, 10, 0, 0])
        XCTAssertEqual(list.map(\.closing), [-25, -25, -35, -10])
        for n in 1...30 {
            db.accounts[db.accounts.count - 1].statementDay = n
            let all = db.accountPeriods(card, now: day(2027, 3, 1))
            XCTAssertEqual(all.reduce(0) { $0 + $1.count }, 4)
            for (newer, older) in zip(all, all.dropFirst()) { XCTAssertEqual(newer.interval.start, older.interval.end) }
        }
    }

    func testSharedCardAllowance() {
        let id = addAccount("Mum's card", .allowance) { $0.creditLimit = 500; $0.statementDay = 10 }
        add(.expense, 100, day(2026, 3, 9)) { $0.accountID = id }
        add(.expense, 40, day(2026, 3, 10, 0)) { $0.accountID = id }
        let now = db.allowance(id, now: day(2026, 3, 20))!
        XCTAssertEqual(now.spent, 40)
        XCTAssertEqual(now.left, 460)
        XCTAssertEqual(now.resets, day(2026, 4, 10, 0))
        XCTAssertEqual(db.allowance(id, now: day(2026, 3, 9))!.spent, 100)
        XCTAssertEqual(db.netWorth().total, 0, "Someone else pays, so it isn't your debt")
    }

    func testLendingAndBorrowing() {
        let ben = db.lend(100, isBorrowed: false, person: "Ben", account: cash, date: day(2026, 1, 1), settleBy: day(2026, 3, 1))!
        XCTAssertEqual(db.lend(20, isBorrowed: false, person: "ben ", account: cash, date: day(2026, 1, 2)), ben, "The same person keeps one account")
        XCTAssertEqual(db.balance(ben), 120)
        XCTAssertEqual(db.balance(cash), -120)
        XCTAssertEqual(db.netWorth().total, 0)
        XCTAssertEqual(db.upcoming(until: day(2026, 4, 1), now: day(2026, 2, 1)).map(\.amount), [120])
        db.repay(ben, amount: 100, interest: 3, account: cash, date: day(2026, 2, 1))
        XCTAssertEqual(db.totals(ledgerID: ledger, in: nil).income, 3)
        XCTAssertEqual(db.balance(ben), 20)
        db.forgive(ben, date: day(2026, 2, 2))
        XCTAssertEqual(db.balance(ben), 0)
        XCTAssertEqual(db.totals(ledgerID: ledger, in: nil).expense, 20)
        let ann = db.lend(50, isBorrowed: true, person: "Ann", account: cash, date: day(2026, 1, 1))!
        XCTAssertEqual(db.balance(ann), -50)
        db.repay(ann, amount: 50, account: cash, date: day(2026, 2, 1))
        XCTAssertEqual(db.balance(ann), 0)
        XCTAssertEqual(db.balance(cash), -17)
    }

    func testCardBillInInstalments() {
        for debt in DebtRecognition.allCases {
            db = .starter(baseCurrency: "SGD")
            let card = addAccount("Card", .creditCard)
            add(.expense, 1200, day(2026, 1, 1)) { $0.accountID = card }
            var plan = InstallmentPlan(name: "Laptop", ledgerID: ledger, currency: "SGD", principal: 1200, periods: 12, firstDate: day(2026, 2, 1, 0))
            plan.accountID = card; plan.totalInterest = 12; plan.isCardBill = true; plan.debt = debt
            db.saveInstallment(plan, now: day(2026, 1, 10))
            XCTAssertEqual(db.balance(card), debt == .perPeriod ? 0 : -1200)
            db.postDue(now: day(2026, 2, 2))
            XCTAssertEqual(db.balance(card), debt == .perPeriod ? -101 : -1201)
            db.postDue(now: day(2027, 6, 1))
            XCTAssertEqual(db.balance(card), -1212)
            XCTAssertEqual(db.totals(ledgerID: ledger, in: nil).expense, 1212, "The purchase itself is counted once")
        }
    }

    func testRecurringNowSkipAndUpcoming() {
        var t = Transaction(ledgerID: ledger, kind: .expense, amount: 9, currency: "SGD", date: day(2026, 1, 1))
        t.accountID = cash
        let rule = Recurring(name: "Music", template: t, unit: .month, startDate: day(2026, 1, 10))
        db.recurring = [rule]
        db.postDue(now: day(2026, 1, 11))
        XCTAssertEqual(db.upcoming(until: day(2026, 3, 31), now: day(2026, 1, 11)).map(\.date), [day(2026, 2, 10), day(2026, 3, 10)])
        db.postNow(rule.id, now: day(2026, 1, 20))
        XCTAssertEqual(db.transactions.count, 2)
        db.skipNext(rule.id)
        db.postDue(now: day(2026, 4, 11))
        XCTAssertEqual(db.transactions.map(\.date), [day(2026, 1, 10), day(2026, 1, 20), day(2026, 4, 10)])
    }

    func testBudgetHistoryAndDailyAmount() {
        let budget = Budget(ledgerID: ledger, period: .month, amount: 300, startDate: day(2026, 1, 1))
        db.budgets = [budget]
        add(.expense, 120, day(2026, 3, 5))
        add(.expense, 50, day(2026, 2, 5))
        let list = db.budgetHistory(budget, count: 3, now: day(2026, 3, 13))
        XCTAssertEqual(list.map(\.spent), [120, 50, 0])
        XCTAssertEqual(list[0].daysLeft(now: day(2026, 3, 13)), 19)
        XCTAssertEqual(list[0].perDay(now: day(2026, 3, 13)), Decimal(string: "9.47"))
        XCTAssertNil(list[1].perDay(now: day(2026, 3, 13)))
    }

    func testSavingsWithdrawal() {
        let pot = addAccount("Pot", .savings)
        var goal = SavingGoal(name: "Trip", currency: "SGD", mode: .flexible, startDate: day(2026, 1, 1), amount: 100)
        goal.accountID = pot
        db.savings = [goal]
        db.deposit(80, to: goal.id, step: nil, from: cash, date: day(2026, 1, 2), note: "Bonus")
        db.withdraw(90, from: goal.id, to: cash)
        XCTAssertEqual(db.savings[0].saved, 80, "You can't take out more than there is")
        db.withdraw(30, from: goal.id, to: cash, date: day(2026, 1, 3))
        XCTAssertEqual(db.savings[0].saved, 50)
        XCTAssertEqual(db.balance(pot), 50)
        XCTAssertEqual(db.savings[0].deposits[0].note, "Bonus")
        db.removeDeposit(db.savings[0].deposits[1].id, from: goal.id)
        XCTAssertEqual(db.balance(pot), 80)
    }

    func testMoreFilters() {
        add(.expense, 3, day(2026, 1, 1)) { $0.tags = ["a", "b"]; $0.note = "x" }
        add(.expense, 9, day(2026, 1, 2)) { $0.tags = ["a"]; $0.accountID = nil }
        add(.expense, 5, day(2026, 1, 3)) { $0.claim = .pending; $0.currency = "MYR" }
        func found(_ change: (inout SearchFilter) -> Void) -> [Decimal] { var f = SearchFilter(); change(&f); return db.search(f).map(\.amount) }
        XCTAssertEqual(found { $0.tags = ["a", "b"] }, [9, 3])
        XCTAssertEqual(found { $0.tags = ["a", "b"]; $0.needsEveryTag = true }, [3])
        XCTAssertEqual(found { $0.noAccount = true }, [9])
        XCTAssertEqual(found { $0.claim = .pending }, [5])
        XCTAssertEqual(found { $0.currency = "SGD"; $0.order = .largest }, [9, 3])
        XCTAssertEqual(found { $0.order = .smallest }, [3, 5, 9])
        XCTAssertEqual(found { $0.order = .oldest }, [3, 9, 5])
    }

    func testPlacesOnTheMap() {
        let a = add(.expense, 10, day(2026, 1, 1)) { $0.place = "Market" }
        let b = add(.expense, 5, day(2026, 1, 2)) { $0.place = "Market" }
        add(.expense, 7, day(2026, 1, 3)) { $0.place = "Far"; $0.latitude = 3.1; $0.longitude = 101.6 }
        XCTAssertEqual(db.placesWithoutPosition, ["Market"])
        db.setPosition(of: "Market", latitude: 1.301, longitude: 103.801)
        XCTAssertEqual(db.placesWithoutPosition, [])
        let groups = db.placeGroups(db.transactions, size: 0.1)
        XCTAssertEqual(groups.count, 2)
        XCTAssertEqual(groups.first { $0.name == "Market" }.map { ($0.spent, Set($0.ids)) }?.1, [a, b])
    }

    func testNoteSuggestionsPreferTheCategory() {
        let food = db.categories.first { $0.name == "Food" }!.id
        for _ in 0..<3 { add(.expense, 1, day(2026, 1, 1)) { $0.note = "Bus" } }
        add(.expense, 1, day(2026, 1, 1)) { $0.note = "Noodles"; $0.categoryID = food }
        XCTAssertEqual(db.noteSuggestions(for: food, matching: ""), ["Noodles", "Bus"])
        XCTAssertEqual(db.noteSuggestions(for: nil, matching: "bu"), ["Bus"])
    }

    func testWidgetFiguresForEachLedger() {
        let other = Ledger(name: "Trip")
        db.ledgers.append(other)
        add(.expense, 10, day(2026, 3, 5))
        add(.expense, 25, day(2026, 3, 5)) { $0.ledgerID = other.id }
        let s = WidgetSnapshot(db, now: day(2026, 3, 5, 20))
        XCTAssertEqual(s.monthExpense, 10)
        XCTAssertEqual(s.showing(other.id).monthExpense, 25)
        XCTAssertEqual(s.showing(UUID()).todayExpense, 10)
    }

    func testIcons() {
        XCTAssertTrue("🍜".isEmojiIcon)
        XCTAssertFalse("fork.knife".isEmojiIcon)
        db.categories[0].icon = "photo:abc.jpg"
        XCTAssertEqual(db.allPhotos, ["abc.jpg"])
    }
}
