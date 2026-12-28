import AppIntents
import IRichCore

struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Expense"
    static let description = IntentDescription("Records an expense in iRich without opening the app.")

    @Parameter(title: "Amount") var amount: Double
    @Parameter(title: "Category") var category: String?
    @Parameter(title: "Account") var account: String?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Note") var note: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Add an expense of \(\.$amount)") {
            \.$category
            \.$account
            \.$payee
            \.$note
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        guard amount > 0, amount < 1e12 else { throw $amount.needsValueError("How much did you spend?") }
        // Let the words pick a category when none is named.
        let words = [category, payee, note].compactMap { $0 }.joined(separator: " ")
        let guess = SmartEntry.parse("\(words) 1.00", in: store.db)
        var t = Transaction(ledgerID: store.db.settings.defaultLedgerID, kind: .expense, amount: Decimal(amount).rounded(2),
                            currency: store.db.settings.baseCurrency, date: Date())
        let chosen = store.db.accounts.first { a in account.map { a.name.caseInsensitiveCompare($0) == .orderedSame } ?? false }
            ?? store.db.account(store.db.settings.defaultAccountID)
        t.accountID = chosen?.id
        t.currency = chosen?.currency ?? t.currency
        t.categoryID = store.db.categories.first { c in c.kind == .expense && category.map { c.name.caseInsensitiveCompare($0) == .orderedSame } ?? false }?.id
            ?? (guess?.kind == .expense ? guess?.categoryID : nil)
        t.payee = payee ?? ""
        t.note = note ?? ""
        store.change { $0.save(t) }
        store.flush()
        return .result(dialog: "Recorded \(t.amount.money(t.currency)) for \(store.db.category(t.categoryID)?.name ?? "an uncategorised expense").")
    }
}

struct RecordTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Record from Text"
    static let description = IntentDescription("Reads a sentence such as “lunch 12.50 yesterday” and records it in iRich.")

    @Parameter(title: "Text") var text: String

    static var parameterSummary: some ParameterSummary { Summary("Record \(\.$text)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        guard let t = SmartEntry.parse(text, in: store.db) else { return .result(dialog: "No amount was found, so nothing was recorded.") }
        store.change { $0.save(t) }
        store.flush()
        return .result(dialog: "Recorded \(t.kind.rawValue) of \(t.amount.money(t.currency)).")
    }
}

struct NewRecordIntent: AppIntent {
    static let title: LocalizedStringResource = "New Record"
    static let description = IntentDescription("Opens iRich ready to type an amount.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.shared.pendingLink = .add(.expense)
        return .result()
    }
}

struct IRichShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewRecordIntent(), phrases: ["New record in \(.applicationName)", "Open \(.applicationName) to add a record"],
                    shortTitle: "New Record", systemImageName: "plus")
        AppShortcut(intent: AddExpenseIntent(), phrases: ["Add an expense in \(.applicationName)"], shortTitle: "Add Expense", systemImageName: "creditcard")
        AppShortcut(intent: RecordTextIntent(), phrases: ["Record in \(.applicationName)"], shortTitle: "Record from Text", systemImageName: "text.bubble")
    }
}
