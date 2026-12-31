import AppIntents
import IRichCore
import UIKit
import XCTest
@testable import iRich

/// Runs every Shortcuts action the way the Shortcuts app does, then checks what was recorded.
@MainActor
final class ShortcutsTests: XCTestCase {
    private var store: Store { .shared }
    private var newest: IRichCore.Transaction { store.db.transactions.last! }

    override func setUp() async throws { store.change { $0 = Demo.database() } }

    private func account(_ name: String) async throws -> AccountEntity {
        let found = try await AccountQuery().entities(matching: name)
        return try XCTUnwrap(found.first)
    }

    func testEverySuggestedIconExists() {
        for symbol in CategoryIcon.symbols { XCTAssertNotNil(UIImage(systemName: symbol), symbol) }
    }

    func testExpenseWithDetails() async throws {
        let intent = AddExpenseIntent()
        intent.amount = 18.4
        intent.account = try await account("Rewards Card")
        intent.category = try await CategoryQuery().entities(matching: "Transport").first
        intent.payee = "Taxi"
        intent.note = "Airport"
        intent.date = nil
        _ = try await intent.perform()
        XCTAssertEqual(newest.amount, Decimal(string: "18.4"))
        XCTAssertEqual(newest.kind, .expense)
        XCTAssertEqual(store.db.account(newest.accountID)?.name, "Rewards Card")
        XCTAssertEqual(store.db.category(newest.categoryID)?.name, "Transport")
        XCTAssertEqual(newest.payee, "Taxi")
    }

    func testIncomeAndZeroAmount() async throws {
        let intent = AddIncomeIntent()
        intent.amount = 250
        intent.category = nil; intent.account = nil; intent.payee = nil; intent.note = nil; intent.date = nil
        _ = try await intent.perform()
        XCTAssertEqual(newest.kind, .income)
        let count = store.db.transactions.count
        intent.amount = 0
        do { _ = try await intent.perform(); XCTFail("Zero was accepted") } catch {}
        XCTAssertEqual(store.db.transactions.count, count)
    }

    func testTransferMovesTheBalance() async throws {
        let intent = AddTransferIntent()
        intent.from = try await account("Everyday Bank")
        intent.to = try await account("Rainy Day")
        intent.amount = 100
        intent.note = nil
        let before = store.db.balance(intent.to.id)
        _ = try await intent.perform()
        XCTAssertEqual(store.db.balance(intent.to.id), before + 100)
    }

    func testApplePayPayment() async throws {
        let intent = RecordPaymentIntent()
        intent.amount = "S$12.50"
        intent.merchant = "Noodle House"
        intent.card = "Rewards Card"
        _ = try await intent.perform()
        XCTAssertEqual(newest.amount, Decimal(string: "12.5"))
        XCTAssertEqual(newest.payee, "Noodle House")
        XCTAssertEqual(store.db.account(newest.accountID)?.name, "Rewards Card")
        XCTAssertNotNil(newest.categoryID)
    }

    func testTextInEnglishAndChinese() async throws {
        let intent = RecordTextIntent()
        intent.text = "lunch 12.50 yesterday"
        _ = try await intent.perform()
        XCTAssertEqual(newest.amount, Decimal(string: "12.5"))
        intent.text = "昨天午饭35元"
        _ = try await intent.perform()
        XCTAssertEqual(newest.amount, 35)
    }

    func testReceiptPicture() async throws {
        let picture = UIGraphicsImageRenderer(size: CGSize(width: 700, height: 500)).pngData { context in
            UIColor.white.setFill()
            context.fill(CGRect(x: 0, y: 0, width: 700, height: 500))
            for (i, line) in ["Corner Market", "Milk 3.20", "Rice 20.20", "TOTAL 23.40"].enumerated() {
                (line as NSString).draw(at: CGPoint(x: 40, y: 40 + i * 100), withAttributes: [.font: UIFont.systemFont(ofSize: 48)])
            }
        }
        let intent = RecordPictureIntent()
        intent.picture = IntentFile(data: picture, filename: "receipt.png", type: .png)
        _ = try await intent.perform()
        XCTAssertEqual(newest.amount, Decimal(string: "23.4"))
    }

    func testTemplate() async throws {
        let sample = store.db.transactions.first { $0.kind == .expense }!
        store.change { $0.templates = [Template(name: "Coffee", transaction: sample)] }
        let templates = try await TemplateQuery().suggestedEntities()
        let intent = UseTemplateIntent()
        intent.template = try XCTUnwrap(templates.first)
        _ = try await intent.perform()
        XCTAssertEqual(newest.amount, sample.amount)
        XCTAssertTrue(Calendar.current.isDateInToday(newest.date))
    }

    func testQuestions() async throws {
        let total = GetTotalIntent()
        total.figure = .expense; total.span = .month; total.category = nil
        let spent = try await total.perform().value
        XCTAssertGreaterThan(try XCTUnwrap(spent), 0)

        let balance = GetBalanceIntent()
        balance.account = try await account("Everyday Bank")
        let held = try await balance.perform().value
        XCTAssertEqual(try XCTUnwrap(held), store.db.balance(balance.account!.id).double, accuracy: 0.001)

        let budget = GetBudgetIntent()
        budget.category = nil
        let left = try await budget.perform().value
        XCTAssertNotNil(left)
    }

    func testOpenScreen() async throws {
        let intent = OpenScreenIntent()
        intent.screen = .stats
        store.pendingLink = nil
        _ = try await intent.perform()
    }

    func testFindChangeAndDelete() async throws {
        // Everything Find Record does: filter, sort and limit.
        let query = RecordQuery()
        let food = [RecordTest { $0.category.localizedCaseInsensitiveContains("Food") }, RecordTest { $0.amount >= 20 }]
        let found = try await query.entities(matching: food, mode: .and, sortedBy: [], limit: 3)
        XCTAssertEqual(found.count, 3)
        XCTAssertGreaterThanOrEqual(found[0].date, found[1].date)
        var sorted = found
        RecordQuery.sort(&sorted, by: \RecordEntity.$amount, up: true)
        XCTAssertEqual(sorted.map(\.amount), found.map(\.amount).sorted())
        XCTAssertTrue(found.allSatisfy { $0.category.contains("Food") && $0.amount >= 20 })

        let change = ChangeRecordsIntent()
        change.records = found
        change.addTags = ["#trip", "trip"]
        change.note = "Checked"
        let changed = try await change.perform().value
        XCTAssertEqual(changed?.count, 3)
        XCTAssertTrue(found.allSatisfy { store.db.transaction($0.id)?.tags.filter { $0 == "trip" }.count == 1 })

        let delete = DeleteRecordsIntent()
        delete.records = found
        delete.ask = false
        let count = store.db.transactions.count
        _ = try await delete.perform()
        XCTAssertEqual(store.db.transactions.count, count - 3)
    }

    func testDeleteAllRecordsKeepsTheRestAndACopy() throws {
        let before = store.db
        XCTAssertEqual(try store.deleteAllRecords(in: UUID()), 0)
        XCTAssertEqual(try store.deleteAllRecords(), before.transactions.count)
        XCTAssertTrue(store.db.transactions.isEmpty)
        XCTAssertEqual(store.db.accounts.map(\.id), before.accounts.map(\.id))
        XCTAssertEqual(store.db.categories.count, before.categories.count)
        XCTAssertEqual(store.db.budgets.count, before.budgets.count)
        for account in store.db.accounts { XCTAssertEqual(store.db.balance(account.id), account.openingBalance) }
        // Recurring records that were already made don't come back.
        store.change { $0.postDue() }
        XCTAssertTrue(store.db.transactions.isEmpty)

        let copy = try XCTUnwrap(Store.localBackups().first { $0.lastPathComponent.hasSuffix("before-delete.irich") })
        XCTAssertEqual(try Backup.read(copy).database.transactions.count, before.transactions.count)
    }

    func testExtraDetails() async throws {
        let intent = AddExpenseIntent()
        intent.amount = 40
        intent.discount = 5
        intent.currency = "usd"
        intent.tags = ["Work", "#Work", " Trip "]
        intent.claim = true
        intent.payee = "Hotel"
        let record = try await intent.perform().value
        XCTAssertEqual(record??.amount, 35)
        XCTAssertEqual(newest.currency, "USD")
        XCTAssertEqual(newest.tags, ["Work", "Trip"])
        XCTAssertEqual(newest.claim, .pending)

        let back = RecordReimbursementIntent()
        back.record = RecordEntity(newest, store.db)
        let id = newest.id
        _ = try await back.perform()
        XCTAssertEqual(store.db.transaction(id)?.claim, .settled)

        intent.currency = "coins"
        do { _ = try await intent.perform(); XCTFail("A made-up currency was accepted") } catch {}
    }

    func testBudgetSummaryAndFiles() async throws {
        let set = SetBudgetIntent()
        set.amount = 900
        set.period = .month
        _ = try await set.perform()
        let get = GetBudgetIntent()
        get.period = .month
        get.figure = .limit
        let limit = try await get.perform().value
        XCTAssertEqual(limit, 900)

        let summary = GetSummaryIntent()
        summary.span = .month
        let text = try await summary.perform().value
        XCTAssertTrue(try XCTUnwrap(text).contains("Spent"))

        let export = ExportRecordsIntent()
        export.span = .month
        export.format = .csv
        let csv = try await export.perform().value
        XCTAssertGreaterThan(try XCTUnwrap(csv).data.count, 500)

        let backup = MakeBackupIntent()
        backup.photos = false
        let file = try await backup.perform().value
        let restored = try JSONDecoder().decode(Backup.self, from: try XCTUnwrap(file).data)
        XCTAssertEqual(restored.database.transactions.count, store.db.transactions.count)
    }

    func testMatchBalance() async throws {
        let intent = MatchBalanceIntent()
        intent.account = try await account("Everyday Bank")
        intent.balance = 1234.5
        intent.count = false
        _ = try await intent.perform()
        XCTAssertEqual(store.db.balance(intent.account.id), Decimal(string: "1234.5"))
    }

    func testCombinedActions() async throws {
        let add = AddRecordIntent()
        add.kind = .expense; add.amount = 12; add.payee = "Kopi"
        add.saving = .save; add.claim = true; add.noBudget = false
        _ = try await add.perform()
        XCTAssertEqual(newest.amount, 12)

        let back = MoneyBackIntent()
        back.kind = .claim
        back.record = RecordEntity(newest, store.db)
        let id = newest.id
        _ = try await back.perform()
        XCTAssertEqual(store.db.transaction(id)?.claim, .settled)

        let get = GetAmountIntent()
        get.what = .netWorth
        let worth = try await get.perform().value
        XCTAssertEqual(try XCTUnwrap(worth), store.db.netWorth().total.double, accuracy: 0.001)

        let file = SaveFileIntent()
        file.what = .csv; file.span = .month; file.app = .iRich
        let csv = try await file.perform().value
        XCTAssertGreaterThan(try XCTUnwrap(csv).data.count, 500)
    }

    func testGroupedActions() async throws {
        let smart = SmartRecordIntent()
        smart.source = .text; smart.text = "lunch 9"; smart.saving = .save
        _ = try await smart.perform()
        XCTAssertEqual(newest.amount, 9)

        let find = FindIntent()
        find.what = .account
        find.account = try await account(store.db.accounts[0].name)
        let name = try await find.perform().value
        XCTAssertEqual(name, store.db.accounts[0].name)

        // A filter that leaves one account picks it without a list.
        let narrowed = FindIntent()
        narrowed.what = .account
        narrowed.nameContains = "Everyday Bank"
        let only = try await narrowed.perform().value
        XCTAssertEqual(only, "Everyday Bank")

        let set = SetAmountIntent()
        set.what = .balance; set.amount = 321; set.count = false
        set.account = try await account("Everyday Bank")
        _ = try await set.perform()
        XCTAssertEqual(store.db.balance(set.account!.id), 321)

        let edit = EditRecordsIntent()
        edit.action = .change; edit.records = [RecordEntity(newest, store.db)]; edit.note = "Edited"
        _ = try await edit.perform()
        XCTAssertEqual(newest.note, "Edited")
    }

    func testFindCategoryAccountAndCurrency() async throws {
        let matchingFood = try await CategoryQuery().entities(matching: "Food")
        let food = try XCTUnwrap(matchingFood.first)
        let find = FindCategoryIntent()
        find.category = food
        let foundCategory = try await find.perform().value
        XCTAssertEqual(foundCategory?.id, food.id)

        let pick = FindAccountIntent()
        pick.account = try await account(store.db.accounts[0].name)
        let foundAccount = try await pick.perform().value
        XCTAssertEqual(foundAccount?.id, store.db.accounts[0].id)

        let currency = FindCurrencyIntent()
        currency.currency = CurrencyEntity(id: "USD", name: "US Dollar")
        let code = try await currency.perform().value
        XCTAssertEqual(code, "USD")
        let matches = try await CurrencyQuery().entities(matching: "dollar")
        XCTAssertFalse(matches.isEmpty)
    }
}
