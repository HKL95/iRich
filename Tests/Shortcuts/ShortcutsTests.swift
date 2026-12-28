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
}
