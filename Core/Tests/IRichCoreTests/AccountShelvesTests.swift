import XCTest
@testable import IRichCore

final class AccountShelvesTests: XCTestCase {
    private func make() -> (Database, [String: UUID]) {
        var db = Database(baseCurrency: "SGD"), ids: [String: UUID] = [:]
        for (n, (name, type, group)) in [("Cash", AccountType.cash, ""), ("A", .bank, ""), ("B", .bank, ""), ("W", .eWallet, "Travel")].enumerated() {
            var account = Account(name: name, type: type, currency: "SGD")
            account.group = group; account.order = n
            db.accounts.append(account); ids[name] = account.id
        }
        return (db, ids)
    }

    private func names(_ db: Database) -> [[String]] { db.shelves.map { [$0.heading] + $0.ids.map { db.account($0)!.name } } }

    func testAnAccountJoinsTheTypeItIsDroppedUnder() {
        var (db, ids) = make()
        let shelves = db.shelves, rows = shelves.rows
        // A to the end of Travel.
        let left = db.shelve(shelves.moving(row: rows.firstIndex(of: .account(ids["A"]!))!, to: rows.count))
        XCTAssertTrue(left.isEmpty)
        XCTAssertEqual(db.account(ids["A"]!)!.group, "Travel")
        XCTAssertEqual(names(db).last, ["Travel", "W", "A"])
        // And back to a type iRich comes with.
        let after = db.shelves, afterRows = after.rows
        db.shelve(after.moving(row: afterRows.firstIndex(of: .account(ids["A"]!))!, to: afterRows.firstIndex(of: .account(ids["B"]!))!))
        XCTAssertEqual(db.account(ids["A"]!)!.group, "")
        XCTAssertEqual(names(db)[1], [AccountType.bank.title, "A", "B"])
    }

    func testATypeTakesItsAccountsWithIt() {
        var (db, _) = make()
        let shelves = db.shelves
        db.shelve(shelves.moving(row: shelves.rows.firstIndex(of: .type("Travel"))!, to: 0))
        XCTAssertEqual(names(db), [["Travel", "W"], [AccountType.cash.title, "Cash"], [AccountType.bank.title, "A", "B"]])
    }

    func testOrderInsideATypeAndAboveTheFirst() {
        var (db, ids) = make()
        let shelves = db.shelves, rows = shelves.rows
        db.shelve(shelves.moving(row: rows.firstIndex(of: .account(ids["B"]!))!, to: rows.firstIndex(of: .account(ids["A"]!))!))
        XCTAssertEqual(names(db)[1], [AccountType.bank.title, "B", "A"])
        let again = db.shelves
        db.shelve(again.moving(row: again.rows.firstIndex(of: .account(ids["W"]!))!, to: 0))
        XCTAssertEqual(names(db)[0], [AccountType.cash.title, "W", "Cash"])
    }

    func testEachLedgerKeepsItsOwnOrder() {
        var (db, ids) = make()
        db.ledgers = [Ledger(name: "Home"), Ledger(name: "Work")]
        let home = db.ledgers[0].id, work = db.ledgers[1].id
        func order(_ ledger: UUID?) -> [String] { db.openAccounts(in: ledger).map(\.name) }
        db.arrange([ids["B"]!, ids["A"]!], in: work)
        XCTAssertEqual(order(work), ["Cash", "B", "A", "W"])
        XCTAssertEqual(order(home), ["Cash", "A", "B", "W"])
        XCTAssertEqual(order(nil), ["Cash", "A", "B", "W"])
        // Changing the shared order leaves both ledgers as they were.
        db.arrange([ids["W"]!, ids["Cash"]!, ids["A"]!, ids["B"]!], in: nil)
        XCTAssertEqual(order(nil), ["W", "Cash", "A", "B"])
        XCTAssertEqual(order(home), ["Cash", "A", "B", "W"])
        XCTAssertEqual(order(work), ["Cash", "B", "A", "W"])
        // Types move within a ledger in the same way.
        let shelves = db.scoped(to: home).shelves
        db.shelve(shelves.moving(row: shelves.rows.firstIndex(of: .type("Travel"))!, to: 0), in: home)
        XCTAssertEqual(order(home), ["W", "Cash", "A", "B"])
        XCTAssertEqual(order(work), ["Cash", "B", "A", "W"])
        // An account made later goes to the end.
        var new = Account(name: "New", type: .bank, currency: "SGD")
        new.order = -1
        db.accounts.append(new)
        XCTAssertEqual(order(work).last, "New")
    }

    func testAnEmptyTypeOfYourOwnIsListed() {
        var (db, _) = make()
        db.saveKind(AccountKind(name: "Family"))
        XCTAssertEqual(db.shelves.last, AccountShelf(heading: "Family", ids: []))
    }
}
