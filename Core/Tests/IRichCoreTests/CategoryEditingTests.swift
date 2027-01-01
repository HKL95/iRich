import XCTest
@testable import IRichCore

final class CategoryEditingTests: XCTestCase {
    private func make() -> (Database, [String: UUID]) {
        var db = Database(baseCurrency: "SGD"), ids: [String: UUID] = [:]
        func add(_ name: String, _ parent: String?, _ order: Int) {
            let c = Category(kind: .expense, name: name, icon: "tag", color: "blue", parentID: parent.flatMap { ids[$0] }, order: order)
            db.categories.append(c); ids[name] = c.id
        }
        add("Food", nil, 0); add("Lunch", "Food", 0); add("Coffee", "Food", 1)
        add("Home", nil, 1); add("Rent", "Home", 0)
        add("Gifts", nil, 2)
        for name in ["Lunch", "Food", "Rent"] {
            var t = Transaction(ledgerID: db.ledgers[0].id, kind: .expense, amount: 1, currency: "SGD", date: Date())
            t.categoryID = ids[name]
            db.transactions.append(t)
        }
        return (db, ids)
    }

    private func tree(_ db: Database) -> [String] {
        db.topCategories(.expense).flatMap { main in [main.name] + db.children(of: main.id).map { "- " + $0.name } }
    }

    func testADeletedSubcategoryLeavesItsRecordsToTheMainOne() {
        var (db, ids) = make()
        db.removeCategories([ids["Lunch"]!])
        XCTAssertEqual(db.transactions.map(\.categoryID), [ids["Food"], ids["Food"], ids["Rent"]])
        XCTAssertEqual(tree(db), ["Food", "- Coffee", "Home", "- Rent", "Gifts"])
    }

    func testDeletingSeveralAtOnce() {
        var (db, ids) = make()
        db.removeCategories([ids["Food"]!, ids["Lunch"]!, ids["Home"]!])
        // Coffee and Rent weren't chosen, so they stay, as main categories.
        XCTAssertEqual(tree(db), ["Gifts", "Coffee", "Rent"])
        XCTAssertEqual(db.transactions.map(\.categoryID), [nil, nil, ids["Rent"]])
        XCTAssertEqual(db.transactions.count, 3)
    }

    func testMovingUnderAnotherAndOut() {
        var (db, ids) = make()
        db.moveCategories([ids["Food"]!, ids["Lunch"]!], under: ids["Gifts"])
        XCTAssertEqual(tree(db), ["Home", "- Rent", "Gifts", "- Food", "- Lunch", "- Coffee"])
        db.moveCategories([ids["Coffee"]!], under: nil)
        XCTAssertEqual(tree(db), ["Home", "- Rent", "Gifts", "- Food", "- Lunch", "Coffee"])
    }

    func testDragging() {
        var (db, ids) = make()
        func list(_ names: String...) -> [UUID] { names.map { ids[$0]! } }
        // Coffee dragged above Lunch.
        db.arrangeCategories(list("Food", "Coffee", "Lunch", "Home", "Gifts"), moved: ids["Coffee"]!)
        XCTAssertEqual(tree(db), ["Food", "- Coffee", "- Lunch", "Home", "- Rent", "Gifts"])
        // Lunch dragged into Home, which is folded.
        db.arrangeCategories(list("Food", "Coffee", "Home", "Lunch", "Gifts"), moved: ids["Lunch"]!)
        XCTAssertEqual(tree(db), ["Food", "- Coffee", "Home", "- Rent", "- Lunch", "Gifts"])
        // A main category dragged to the top keeps its own subcategories.
        db.arrangeCategories(list("Gifts", "Food", "Coffee", "Home"), moved: ids["Gifts"]!)
        XCTAssertEqual(tree(db), ["Gifts", "Food", "- Coffee", "Home", "- Rent", "- Lunch"])
    }

    func testDeletingACategoryMovesItsRecords() {
        var db = Database.starter(baseCurrency: "SGD")
        let salary = db.categories.first { $0.name == "Salary" }!.id, bonus = db.categories.first { $0.name == "Bonus" }!.id
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: .income, amount: 10, currency: "SGD", date: Date())
        t.categoryID = salary
        db.transactions.append(t)
        db.deleteCategory(salary, movingRecordsTo: bonus)
        XCTAssertNil(db.category(salary))
        XCTAssertEqual(db.transactions.last?.categoryID, bonus)
    }

    func testDeletingAMainCategoryAndItsSubcategories() {
        var db = Database.starter(baseCurrency: "SGD")
        let food = Database.starterID("Food", .expense), other = Database.starterID("Other", .expense), lunch = Database.starterID("Eating out", .expense)
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: .expense, amount: 10, currency: "SGD", date: Date())
        t.categoryID = lunch
        db.transactions.append(t)
        var kept = db
        db.deleteCategory(food, movingRecordsTo: other)
        XCTAssertNil(db.category(lunch))
        XCTAssertEqual(db.transactions.last?.categoryID, other)
        kept.deleteCategory(food, movingRecordsTo: other, keepingSubcategories: true)
        XCTAssertNil(kept.category(lunch)?.parentID)
        XCTAssertEqual(kept.transactions.last?.categoryID, lunch)
    }
}
