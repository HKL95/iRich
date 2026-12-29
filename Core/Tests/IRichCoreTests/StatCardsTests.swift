import XCTest
@testable import IRichCore

final class StatCardsTests: XCTestCase {
    let cal = Calendar.current
    var db = Database.starter(baseCurrency: "SGD")

    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    @discardableResult
    func add(_ kind: TransactionKind, _ amount: Decimal, _ date: Date, _ category: String? = nil) -> UUID {
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: kind, amount: amount, currency: "SGD", date: date)
        t.accountID = db.accounts[0].id
        t.categoryID = category.map { name in db.categories.first { $0.name == name }!.id }
        db.save(t)
        return t.id
    }
    func month(_ m: Int) -> DateInterval { db.periods.interval(.month, containing: day(2026, m, 5)) }
    func entries(_ m: Int) -> [StatEntry] { db.entries(ledgerID: nil, in: month(m)) }

    func testRunningBalanceStopsToday() {
        add(.income, 100, day(2026, 1, 1))
        add(.expense, 30, day(2026, 1, 3))
        add(.expense, 500, day(2026, 1, 20))
        let points = db.runningBalance(entries(1), in: month(1), by: .day, now: day(2026, 1, 5))
        XCTAssertEqual(points.map(\.value), [100, 100, 70, 70, 70])
    }

    func testYearOnYear() {
        add(.expense, 40, day(2025, 2, 3))
        add(.expense, 60, day(2026, 2, 3))
        let months = db.yearOnYear(ledgerID: nil, containing: day(2026, 3, 1), now: day(2026, 3, 10))
        XCTAssertEqual(months.count, 12)
        XCTAssertEqual(months[1].now, 60)
        XCTAssertEqual(months[1].before, 40)
        XCTAssertEqual(months[2].now, 0)
        XCTAssertNil(months[3].now)
    }

    func testLargestLeavesOutRefundsAndIncome() {
        add(.income, 999, day(2026, 1, 1))
        let a = add(.expense, 50, day(2026, 1, 2)), b = add(.expense, 80, day(2026, 1, 3))
        XCTAssertTrue(db.refund(a, amount: 10, to: db.accounts[0].id, date: day(2026, 1, 4)))
        XCTAssertEqual(db.largest(entries(1), limit: 5).map(\.transactionID), [b, a])
        XCTAssertEqual(db.largest(entries(1), limit: 1).count, 1)
    }

    func testBalanceStepsReachWhatIsLeft() {
        XCTAssertTrue(db.balanceSteps([]).isEmpty)
        add(.income, 1000, day(2026, 1, 1), "Salary")
        add(.expense, 300, day(2026, 1, 2), "Groceries")
        add(.expense, 900, day(2026, 1, 3), "Flights")
        var steps = db.balanceSteps(entries(1))
        XCTAssertEqual(steps.first?.kind, .income)
        XCTAssertEqual(steps.last?.amount, -200)
        for (a, b) in zip(steps.dropFirst(), steps.dropFirst(2)) where b.kind != .left { XCTAssertEqual(a.to, b.from) }
        add(.expense, 5, day(2026, 1, 4), "Taxi")
        steps = db.balanceSteps(entries(1), limit: 1)
        XCTAssertEqual(steps.map(\.kind), [.income, .category, .rest, .left])
        XCTAssertEqual(steps[2].amount, 305)
        XCTAssertEqual(steps.last?.amount, db.totals(entries(1)).balance)
    }

    func testShapeHoldsBothPeriods() {
        add(.expense, 10, day(2026, 1, 2), "Groceries")
        add(.expense, 20, day(2026, 2, 2), "Taxi")
        let shape = db.spendingShape(entries(2), before: entries(1))
        XCTAssertEqual(shape.count, 2)
        XCTAssertEqual(Set(shape.map(\.now)), [0, 20])
        XCTAssertEqual(shape, db.spendingShape(entries(2), before: entries(1)))
    }

    func testFigures() {
        add(.income, 200, day(2026, 1, 1))
        add(.expense, 30, day(2026, 1, 2))
        add(.expense, 20, day(2026, 1, 2, 15))
        let list = entries(1), since = cal.startOfDay(for: day(2026, 1, 1)), now = day(2026, 1, 5)
        func value(_ f: StatFigure) -> Decimal? { db.figure(f, list, in: month(1), since: since, now: now) }
        XCTAssertEqual(value(.balance), 150)
        XCTAssertEqual(value(.savings), 0.75)
        XCTAssertEqual(value(.daily), 10)
        XCTAssertEqual(value(.count), 3)
        XCTAssertEqual(value(.average), 25)
        XCTAssertEqual(value(.quiet), 4)
        XCTAssertNil(db.figure(.savings, [], in: month(1), since: since, now: now))
    }
}
