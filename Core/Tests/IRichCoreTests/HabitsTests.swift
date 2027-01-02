import XCTest
@testable import IRichCore

final class HabitsTests: XCTestCase {
    var db = Database.starter(baseCurrency: "SGD")
    var now: Date { date(2027, 1, 20) }
    var food: UUID { Database.starterID("Coffee & snacks", .expense) }

    func date(_ y: Int, _ m: Int, _ d: Int) -> Date { db.periods.calendar.date(from: DateComponents(year: y, month: m, day: d, hour: 12))! }

    func record(_ amount: Decimal, _ day: Date, payee: String, account: UUID? = nil) -> Transaction {
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: .expense, amount: amount, currency: "SGD", date: day)
        t.payee = payee
        t.categoryID = food
        t.accountID = account ?? db.accounts[0].id
        return t
    }

    func testQuickPicksAndUsualAccount() {
        db.transactions = [record(6, date(2027, 1, 2), payee: "Bean Bar"), record(6, date(2027, 1, 3), payee: "Bean Bar"), record(9, date(2027, 1, 4), payee: "Once")]
        let picks = db.quickPicks(.expense, ledgerID: db.settings.defaultLedgerID, now: now)
        XCTAssertEqual(picks.map(\.count), [2])
        XCTAssertEqual(picks.first?.transaction.amount, 6)
        XCTAssertEqual(db.usualAccount(for: food, currency: "SGD", now: now), db.accounts[0].id)
        XCTAssertNil(db.usualAccount(for: food, currency: "USD", now: now))
    }

    func testFindsWhatComesRoundEveryMonth() {
        db.transactions = [10, 11, 12].map { record(Decimal(18), date(2026, $0, 15), payee: "Streamly") }
            + [record(3, date(2027, 1, 1), payee: "Random"), record(30, date(2027, 1, 2), payee: "Random"), record(7, date(2027, 1, 19), payee: "Random")]
        let found = db.habits(now: now.addingTimeInterval(-5 * 86400))
        XCTAssertEqual(found.map(\.transaction.payee), ["Streamly"])
        XCTAssertEqual(found.first?.unit, .month)
        // Long gone quiet, so it is no longer offered.
        XCTAssertTrue(db.habits(now: date(2027, 6, 1)).isEmpty)
    }

    func testOneRuleDoesNotHideAnotherSubscription() {
        db.transactions = [10, 11, 12].flatMap { [record(18, date(2026, $0, 15), payee: "Streamly"), record(9, date(2026, $0, 16), payee: "Tunes")] }
        db.repeatRecord(db.transactions[0], unit: .month, now: date(2027, 1, 1))
        XCTAssertEqual(db.habits(now: date(2027, 1, 10)).map(\.transaction.payee), ["Tunes"])
    }

    func testRepeatingARecordAddsOnlyWhatIsStillToCome() {
        let old = record(18, date(2026, 10, 15), payee: "Streamly")
        db.transactions = [old]
        db.repeatRecord(old, unit: .month, now: now)
        XCTAssertEqual(db.transactions.count, 1)
        XCTAssertEqual(db.transactions[0].source, .recurring)
        XCTAssertEqual(db.recurring.count, 1)
        XCTAssertEqual(db.recurring[0].date(at: db.recurring[0].nextIndex, db.periods), date(2027, 2, 15))
        XCTAssertEqual(db.postDue(now: now), 0)
        XCTAssertEqual(db.postDue(now: date(2027, 2, 16)), 1)
        XCTAssertTrue(db.habits(now: now).isEmpty)
    }
}
