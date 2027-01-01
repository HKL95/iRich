import XCTest
@testable import IRichCore

final class PlanningTests: XCTestCase {
    var db = Database.starter(baseCurrency: "SGD")
    var ledger: UUID { db.settings.defaultLedgerID }

    func day(_ y: Int, _ m: Int, _ d: Int) -> Date { Calendar.current.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }
    func category(_ name: String) -> UUID { db.categories.first { $0.name == name }!.id }
    func spend(_ amount: Decimal, _ date: Date, _ name: String) {
        var t = IRichCore.Transaction(ledgerID: ledger, kind: .expense, amount: amount, currency: "SGD", date: date)
        t.accountID = db.accounts[0].id
        t.categoryID = category(name)
        db.save(t)
    }

    func testPaceAndProjection() {
        let status = BudgetStatus(interval: DateInterval(start: day(2026, 3, 1), end: day(2026, 3, 11)), spent: 60, carried: 0, limit: 100)
        XCTAssertEqual(status.elapsed(now: day(2026, 3, 6)), 0.5, accuracy: 0.001)
        XCTAssertTrue(status.isOverPace(now: day(2026, 3, 6)))
        XCTAssertFalse(status.isOverPace(now: day(2026, 3, 9)))
        XCTAssertEqual(status.projected(now: day(2026, 3, 6)), 120)
        XCTAssertNil(status.projected(now: day(2026, 3, 1)))
    }

    func testSuggestsBudgetsFromEarlierMonths() {
        spend(100, day(2026, 1, 10), "Groceries")
        spend(205, day(2026, 2, 10), "Food")
        spend(40, day(2026, 2, 11), "Taxi")
        spend(999, day(2026, 3, 2), "Taxi")
        let found = db.budgetSuggestions(ledgerID: ledger, now: day(2026, 3, 15))
        XCTAssertEqual(found.map(\.categoryID), [nil, category("Food"), category("Transport")])
        XCTAssertEqual(found.map(\.amount), [180, 160, 20])
        XCTAssertEqual(db.usualMonthlySpending(ledgerID: ledger, now: day(2026, 3, 15)), Decimal(string: "172.5"))
        db.budgets = [Budget(ledgerID: ledger, period: .month, amount: 500, startDate: day(2026, 1, 1))]
        XCTAssertNil(db.budgetSuggestions(ledgerID: ledger, now: day(2026, 3, 15)).first { $0.categoryID == nil })
    }

    func testSavingPace() {
        var goal = SavingGoal(name: "Trip", currency: "SGD", mode: .fixed, startDate: day(2026, 1, 1), amount: 100)
        goal.steps = 4
        goal.deposits = [SavingDeposit(step: 0, amount: 100, date: day(2026, 1, 1))]
        let pace = goal.pace(db.periods, now: day(2026, 2, 15))
        XCTAssertEqual(pace.due, 200)
        XCTAssertEqual(pace.behind, 100)
        XCTAssertEqual(pace.left, 300)
        XCTAssertEqual(pace.nextStep, 1)
        XCTAssertEqual(pace.monthly, 150)
    }
}
