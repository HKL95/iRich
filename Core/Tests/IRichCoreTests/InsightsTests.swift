import XCTest
@testable import IRichCore

final class InsightsTests: XCTestCase {
    let cal = Calendar.current
    var db = Database.starter(baseCurrency: "SGD")
    var ledger: UUID { db.settings.defaultLedgerID }

    func day(_ y: Int, _ m: Int, _ d: Int, _ h: Int = 12) -> Date { cal.date(from: DateComponents(year: y, month: m, day: d, hour: h))! }

    @discardableResult
    func add(_ kind: TransactionKind, _ amount: Decimal, _ date: Date, _ category: String? = nil) -> UUID {
        var t = Transaction(ledgerID: ledger, kind: kind, amount: amount, currency: "SGD", date: date)
        t.accountID = db.accounts[0].id
        t.categoryID = category.map { name in db.categories.first { $0.name == name }!.id }
        db.save(t)
        return t.id
    }
    func month(_ m: Int) -> DateInterval { db.periods.interval(.month, containing: day(2026, m, 5)) }
    func entries(_ m: Int) -> [StatEntry] { db.entries(ledgerID: nil, in: month(m)) }

    func testPaceComparesTheSameDayAndForecasts() {
        add(.expense, 100, day(2026, 1, 2))
        add(.expense, 50, day(2026, 1, 31, 23))
        add(.expense, 80, day(2026, 2, 3))
        add(.expense, 999, day(2026, 2, 20)) // Still to come.
        let pace = db.spendingPace(ledgerID: nil, unit: .month, containing: day(2026, 2, 10), now: day(2026, 2, 10))
        XCTAssertEqual(pace.days.count, 28)
        XCTAssertEqual(pace.days[1].spent, 0)
        XCTAssertEqual(pace.days[9].spent, 80)
        XCTAssertNil(pace.days[10].spent)
        XCTAssertEqual(pace.days[0].before, 0)
        XCTAssertEqual(pace.days[9].before, 100)
        XCTAssertEqual(pace.beforeTotal, 150)
        XCTAssertEqual(pace.spent, 80)
        XCTAssertEqual(pace.likelyTotal, 130) // The empty months before January are not averaged in.
        let january = db.spendingPace(ledgerID: nil, unit: .month, containing: day(2026, 1, 10), now: day(2026, 2, 10))
        XCTAssertEqual(january.spent, 150)
        XCTAssertNil(january.likelyTotal)
        XCTAssertNil(january.days[0].before)
        XCTAssertEqual(db.spendingPace(ledgerID: nil, unit: .year, containing: day(2026, 2, 10), now: day(2026, 2, 10)).days.count, 365)
    }

    func testFlowBalances() {
        add(.income, 1000, day(2026, 1, 1), "Salary")
        add(.expense, 300, day(2026, 1, 2), "Groceries")
        let taxi = add(.expense, 50, day(2025, 12, 30), "Taxi")
        XCTAssertTrue(db.refund(taxi, amount: 20, to: db.accounts[0].id, date: day(2026, 1, 3)))
        var flow = db.moneyFlow(entries(1))
        XCTAssertEqual(flow.sources.map(\.amount), [1000, 20])
        XCTAssertEqual(flow.uses.map(\.kind), [.category, .leftOver])
        XCTAssertEqual(flow.uses.last?.amount, 720)
        add(.expense, 1000, day(2026, 1, 4), "Flights")
        flow = db.moneyFlow(entries(1))
        XCTAssertEqual(flow.sources.last?.kind, .fromSavings)
        XCTAssertEqual(flow.sources.reduce(0) { $0 + $1.amount }, flow.uses.reduce(0) { $0 + $1.amount })
        XCTAssertTrue(db.moneyFlow([]).sources.isEmpty)
    }

    func testFlowFoldsSmallCategoriesAndFits() {
        for (i, name) in ["Food", "Transport", "Shopping", "Home", "Health", "Entertainment", "Travel", "Education", "Family", "Gifts"].enumerated() {
            add(.expense, Decimal(1000 / (i * i + 1)), day(2026, 1, 2), name)
        }
        let flow = db.moneyFlow(entries(1), limit: 5)
        XCTAssertEqual(flow.uses.count, 6)
        XCTAssertEqual(flow.uses.last?.kind, .rest)
        let layout = flow.layout(height: 400, minimum: 36)
        XCTAssertEqual(layout.uses.count, 6)
        for (a, b) in zip(layout.uses, layout.uses.dropFirst()) { XCTAssertGreaterThanOrEqual(b.middle - a.middle, 35.9) }
        XCTAssertGreaterThanOrEqual(layout.uses[0].middle - layout.uses[0].height / 2, -0.01)
        XCTAssertLessThanOrEqual(layout.uses.last!.middle + 18, 400.01)
        XCTAssertEqual(layout.uses.reduce(0) { $0 + $1.height }, layout.centreHeight, accuracy: 0.01)
    }

    func testRhythm() {
        // 5 January 2026 is a Monday.
        add(.expense, 10, day(2026, 1, 5, 9))
        add(.expense, 20, day(2026, 1, 12, 21))
        add(.expense, 7, day(2026, 1, 6, 0))
        let r = db.spendingRhythm(entries(1), in: month(1), now: day(2026, 1, 15))
        XCTAssertEqual(r.weekdays.map(\.weekday), [2, 3, 4, 5, 6, 7, 1])
        XCTAssertEqual(r.weekdays[0].average, 15)
        XCTAssertEqual(r.weekdays[0].cells[2].amount, 10)
        XCTAssertEqual(r.weekdays[0].cells[5].count, 1)
        XCTAssertEqual(r.untimed, 1)
        XCTAssertEqual(r.weekdays[1].average, Decimal(7) / 2)
    }

    func testCategoryTrend() {
        add(.expense, 30, day(2026, 1, 5), "Groceries")
        add(.expense, 10, day(2026, 3, 5), "Coffee & snacks")
        for (i, name) in ["Transport", "Shopping", "Home"].enumerated() { add(.expense, Decimal(5 - i), day(2026, 2, 5), name) }
        let t = db.categoryTrend(ledgerID: nil, months: 3, top: 2, now: day(2026, 3, 9))
        XCTAssertEqual(t.months.count, 3)
        XCTAssertEqual(t.series.map(\.name), ["Food", "Transport", "Everything else"])
        XCTAssertEqual(t.series[0].values, [30, 0, 10])
        XCTAssertEqual(t.series[2].values, [0, 7, 0])
        XCTAssertEqual(t.series[0].average, Decimal(40) / 3)
        // The months before the first record are not averaged in.
        XCTAssertEqual(db.categoryTrend(ledgerID: nil, months: 12, top: 2, now: day(2026, 3, 9)).series[0].average, Decimal(40) / 3)
    }

    func testChangesCompareTheSameDays() {
        add(.expense, 40, day(2026, 1, 5), "Groceries")
        add(.expense, 500, day(2026, 1, 25), "Groceries")
        add(.expense, 9, day(2026, 1, 6), "Taxi")
        add(.expense, 60, day(2026, 2, 5), "Groceries")
        let now = db.categoryChanges(ledgerID: nil, unit: .month, containing: day(2026, 2, 10), now: day(2026, 2, 10))
        XCTAssertEqual(now.map(\.difference), [20, -9])
        XCTAssertEqual(now[1].slice.name, "Transport")
        let whole = db.categoryChanges(ledgerID: nil, unit: .month, containing: day(2026, 2, 10), now: day(2026, 3, 10))
        XCTAssertEqual(whole.first?.difference, -480)
    }

    func testPurchaseSizes() {
        XCTAssertNil(db.purchaseSizes([]))
        for amount in [3, 4, 8, 12, 15, 30, 60, 2000] { add(.expense, Decimal(amount), day(2026, 1, 5)) }
        let s = db.purchaseSizes(entries(1))!
        XCTAssertEqual(s.bins.reduce(0) { $0 + $1.count }, 8)
        XCTAssertEqual(s.median, Decimal(27) / 2)
        XCTAssertLessThanOrEqual(s.bins.count, 8)
        for bin in s.bins {
            for t in db.transactions where bin.transactionIDs.contains(t.id) {
                XCTAssertGreaterThanOrEqual(t.amount, bin.from)
                if let to = bin.to { XCTAssertLessThan(t.amount, to) }
            }
        }
    }

    func testPurchaseSizesWithOnePrice() {
        for _ in 0..<3 { add(.expense, 1_500_000, day(2026, 1, 5)) }
        let s = db.purchaseSizes(entries(1))!
        XCTAssertEqual(s.bins.map(\.count), [3, 0])
        XCTAssertEqual(s.bins[0].to, 2_000_000)
    }

    func testTreemapFillsTheRectangle() {
        let rect = CGRect(x: 0, y: 0, width: 300, height: 200), values = [6.0, 6, 4, 3, 2, 2, 1]
        let tiles = treemap(values, in: rect)
        XCTAssertEqual(tiles.count, values.count)
        for (tile, value) in zip(tiles, values) {
            XCTAssertEqual(Double(tile.width * tile.height), value / 24 * 60000, accuracy: 0.01)
            XCTAssertTrue(rect.insetBy(dx: -0.01, dy: -0.01).contains(tile))
            XCTAssertLessThan(max(tile.width / tile.height, tile.height / tile.width), 4)
        }
        XCTAssertEqual(treemap([], in: rect).count, 0)
        XCTAssertEqual(treemap([1], in: rect), [rect])
    }

    func testChartsForOneAccount() {
        let other = Account(name: "Other", type: .bank, currency: "SGD")
        db.accounts.append(other)
        add(.expense, 40, day(2026, 1, 5), "Groceries")
        var t = Transaction(ledgerID: ledger, kind: .expense, amount: 9, currency: "SGD", date: day(2026, 2, 5))
        t.accountID = other.id
        db.save(t)
        let now = day(2026, 2, 10)
        XCTAssertEqual(db.spendingPace(ledgerID: nil, accountID: other.id, unit: .month, containing: now, now: now).beforeTotal, 0)
        XCTAssertEqual(db.categoryChanges(ledgerID: nil, accountID: other.id, unit: .month, containing: now, now: now).map(\.difference), [9])
        let trend = db.categoryTrend(ledgerID: nil, accountID: other.id, months: 3, now: now)
        XCTAssertEqual(trend.series.map(\.average), [9])
        XCTAssertEqual(db.firstDay(ledgerID: nil, accountID: other.id), day(2026, 2, 5, 0))
    }

    func testHeatSteps() {
        XCTAssertEqual(heatSteps([0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10]), [3, 5, 7, 9])
        XCTAssertEqual(heatSteps([]), [])
    }
}
