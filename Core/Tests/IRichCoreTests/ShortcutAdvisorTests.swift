import XCTest
@testable import IRichCore

final class ShortcutAdvisorTests: XCTestCase {
    private func record(_ db: Database, payee: String, amount: Decimal, category: UUID?, account: UUID?, daysAgo: Int = 1, ledger: UUID? = nil) -> Transaction {
        let date = Calendar.current.date(byAdding: .day, value: -daysAgo, to: Date())!
        var t = Transaction(ledgerID: ledger ?? db.settings.defaultLedgerID, kind: .expense, amount: amount, currency: "SGD", date: date)
        t.payee = payee
        t.categoryID = category
        t.accountID = account
        return t
    }

    func testRepeatedPayeeBecomesASuggestionWithTheMedianAmount() {
        var db = Database(baseCurrency: "SGD")
        let food = Category(kind: .expense, name: "Eating out", icon: "fork.knife", color: "teal")
        db.categories = [food]
        let card = Account(name: "Card", type: .creditCard, currency: "SGD")
        db.accounts = [card]
        db.transactions = [
            record(db, payee: "Kopi Corner", amount: 4, category: food.id, account: card.id, daysAgo: 1),
            record(db, payee: "Kopi Corner", amount: 5, category: food.id, account: card.id, daysAgo: 2),
            record(db, payee: "kopi corner ", amount: 9, category: food.id, account: card.id, daysAgo: 3),
            record(db, payee: "One-off", amount: 100, category: food.id, account: card.id, daysAgo: 4),
        ]
        let found = ShortcutAdvisor.suggestions(in: db, ledgerID: nil)
        XCTAssertEqual(found.count, 1)
        XCTAssertEqual(found.first?.name, "Kopi Corner")
        XCTAssertEqual(found.first?.count, 3)
        XCTAssertEqual(found.first?.transaction.amount, 5)
    }

    func testSuggestionsSkipWhatAlreadyHasATemplateAndOtherLedgers() {
        var db = Database(baseCurrency: "SGD")
        let card = Account(name: "Card", type: .creditCard, currency: "SGD")
        db.accounts = [card]
        let other = UUID(seed: "ledger.Other")
        db.transactions = (1...3).map { record(db, payee: "Gym", amount: 30, category: nil, account: card.id, daysAgo: $0) }
        db.transactions += (1...3).map { record(db, payee: "Cinema", amount: 15, category: nil, account: card.id, daysAgo: $0, ledger: other) }
        XCTAssertEqual(ShortcutAdvisor.suggestions(in: db, ledgerID: db.settings.defaultLedgerID).map(\.name), ["Gym"])
        db.templates = [Template(name: "Gym", transaction: db.transactions[0])]
        XCTAssertEqual(ShortcutAdvisor.suggestions(in: db, ledgerID: db.settings.defaultLedgerID), [])
    }

    func testRecurringRecordsAreNotSuggested() {
        var db = Database(baseCurrency: "SGD")
        db.transactions = (1...4).map {
            var t = record(db, payee: "Rent", amount: 900, category: nil, account: nil, daysAgo: $0)
            t.source = .recurring
            return t
        }
        XCTAssertEqual(ShortcutAdvisor.suggestions(in: db, ledgerID: nil), [])
    }

    func testAPhraseBecomesARecord() {
        var db = Database(baseCurrency: "SGD")
        let food = Category(kind: .expense, name: "Eating out", icon: "fork.knife", color: "teal")
        db.categories = [food]
        let draft = ShortcutAdvisor.draft(from: "lunch 12.5", in: db)
        XCTAssertEqual(draft?.transaction.amount, 12.5)
        XCTAssertEqual(draft?.transaction.kind, .expense)
        XCTAssertEqual(draft?.transaction.categoryID, food.id)
        XCTAssertNil(ShortcutAdvisor.draft(from: "lunch", in: db))
        XCTAssertNil(ShortcutAdvisor.draft(from: "   ", in: db))
    }

    func testAccountsAreShortListedToTheLedger() {
        var db = Database(baseCurrency: "SGD")
        let home = db.settings.defaultLedgerID
        let work = UUID(seed: "ledger.Work")
        var everywhere = Account(name: "Cash", type: .cash, currency: "SGD")
        everywhere.ledgerIDs = nil
        var onlyWork = Account(name: "Corp card", type: .creditCard, currency: "USD")
        onlyWork.ledgerIDs = [work]
        var archived = Account(name: "Old", type: .cash, currency: "SGD")
        archived.archived = true
        db.accounts = [everywhere, onlyWork, archived]
        XCTAssertEqual(ShortcutAdvisor.accounts(in: home, db).map(\.name), ["Cash"])
        XCTAssertEqual(ShortcutAdvisor.accounts(in: work, db).map(\.name), ["Cash", "Corp card"])
        XCTAssertEqual(ShortcutAdvisor.accounts(in: nil, db).map(\.name), ["Cash", "Corp card"])
    }
}
