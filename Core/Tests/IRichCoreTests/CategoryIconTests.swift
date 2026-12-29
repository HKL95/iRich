import XCTest
@testable import IRichCore

final class CategoryIconTests: XCTestCase {
    func testNamesFindTheirIcon() {
        for (name, icon) in ["Coffee & snacks": "cup.and.saucer", "Groceries": "cart", "Fuel & parking": "fuelpump", "Pet food": "pawprint", "Fast food": "takeoutbag.and.cup.and.straw",
                             "Movies & shows": "film", "Rent & mortgage": "key", "打车": "car", "早餐": "sun.horizon", "水电燃气": "bolt", "水果": "carrot", "GAMES": "gamecontroller",
                             "Public transport": "bus", "Other": "ellipsis.circle"] {
            XCTAssertEqual(CategoryIcon.match(name), icon, name)
        }
        // Part of a longer word is not a match.
        XCTAssertNil(CategoryIcon.match("Scar"))
        XCTAssertNil(CategoryIcon.match("Zzz"))
        XCTAssertNil(CategoryIcon.match(""))
    }

    func testOnlyIconsNobodyChoseAreChanged() {
        var db = Database(baseCurrency: "SGD")
        let food = Category(kind: .expense, name: "Meals", icon: "fork.knife", color: "orange")
        let coffee = Category(kind: .expense, name: "Coffee", icon: "fork.knife", color: "orange", parentID: food.id)
        let cake = Category(kind: .expense, name: "Cake", icon: "star", color: "orange", parentID: food.id)
        let taxi = Category(kind: .expense, name: "Taxi", icon: "tag", color: "blue")
        let plain = Category(kind: .expense, name: "Zzz", icon: "tag", color: "blue")
        db.categories = [food, coffee, cake, taxi, plain]
        db.matchCategoryIcons()
        XCTAssertEqual(db.categories.map(\.icon), ["fork.knife", "cup.and.saucer", "star", "car", "tag"])
        XCTAssertTrue(db.categoriesToMatch.isEmpty)
    }

    func testSubcategoriesStartWithTheirOwnIcon() {
        for chinese in [false, true] {
            let db = Database.starter(baseCurrency: "SGD", chinese: chinese)
            XCTAssertTrue(db.categoriesToMatch.isEmpty)
            let coffee = db.category(Database.starterID("Coffee & snacks", .expense))
            XCTAssertEqual(coffee?.icon, "cup.and.saucer")
        }
    }
}
