import XCTest
@testable import IRichCore

/// The quick versions of the sums must agree with adding up every movement one by one.
final class SpeedTests: XCTestCase {
    private var db = Database.starter(baseCurrency: "SGD")
    private let now = Date(timeIntervalSince1970: 1_790_000_000)

    override func setUp() {
        db.settings.rates = ["USD": Decimal(string: "1.29")!]
        var card = Account(name: "Card", type: .creditCard, currency: "SGD")
        card.statementDay = 12; card.dueDay = 5
        var usd = Account(name: "Broker", type: .investment, currency: "USD")
        usd.openingBalance = 500
        db.accounts += [card, usd]
        let ids = db.accounts.map(\.id)
        for i in 0..<600 {
            var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: TransactionKind.allCases[i % 3], amount: Decimal(i % 47 + 1),
                                currency: i % 5 == 0 ? "USD" : "SGD", date: now.addingTimeInterval(-Double((i * 7919) % 600) * 40_000))
            t.accountID = ids[i % ids.count]
            if t.kind == .transfer { t.toAccountID = ids[(i + 1) % ids.count]; t.fee = 1 }
            db.transactions.append(t)
        }
    }

    private func slowBalance(_ id: UUID, _ date: Date) -> Decimal {
        db.transactions.filter { $0.date <= date }.flatMap { db.movements(of: $0) }.filter { $0.account == id }.reduce(db.account(id)!.openingBalance) { $0 + $1.amount }
    }

    func testBalancesAgree() {
        for date in [now, now.addingTimeInterval(-9_000_000)] {
            for a in db.accounts {
                XCTAssertEqual(db.balance(a.id, asOf: date), slowBalance(a.id, date))
                XCTAssertEqual(db.balances(asOf: date)[a.id], slowBalance(a.id, date))
            }
        }
    }

    func testCreditStatusAgrees() {
        let card = db.accounts.first { $0.type == .creditCard }!.id
        let s = db.creditStatus(card, now: now)!
        let close = db.periods.add(.day, 1, to: s.lastStatement)
        let paid = db.transactions.filter { $0.date >= close && $0.date <= now }.flatMap { db.movements(of: $0) }
            .filter { $0.account == card && $0.amount > 0 }.reduce(Decimal(0)) { $0 + $1.amount }
        XCTAssertEqual(s.statementDue, max(0, -slowBalance(card, close.addingTimeInterval(-0.001)) - paid))
        XCTAssertEqual(s.outstanding, max(0, -slowBalance(card, now)))
    }

    func testNetWorthHistoryAgrees() {
        let history = db.netWorthHistory(.month, count: 12, now: now)
        XCTAssertEqual(history.count, 12)
        for point in history {
            let end = min(db.periods.interval(.month, containing: point.date).end.addingTimeInterval(-0.001), now)
            XCTAssertEqual(point.value, db.accounts.reduce(Decimal(0)) { $0 + db.toBase(slowBalance($1.id, end), $1.currency) })
        }
    }

    func testDayGroupsAgree() {
        // Out of order on purpose.
        let groups = db.dayGroups(db.transactions)
        XCTAssertEqual(groups.map(\.id), Set(db.transactions.map { Calendar.current.startOfDay(for: $0.date) }).sorted(by: >))
        XCTAssertEqual(groups.reduce(0) { $0 + $1.items.count }, db.transactions.count)
        for group in groups {
            XCTAssertTrue(group.items.allSatisfy { Calendar.current.isDate($0.date, inSameDayAs: group.id) })
            let ids = Set(group.items.map(\.id))
            XCTAssertEqual(group.totals, db.totals(db.entries(ledgerID: nil).filter { ids.contains($0.transactionID) }))
        }
    }
}
