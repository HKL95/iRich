import AppIntents
import IRichCore
import UniformTypeIdentifiers

// MARK: Things a shortcut can pick from a list

struct AccountEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
    static let defaultQuery = AccountQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct AccountQuery: EntityStringQuery {
    @MainActor private func all() -> [AccountEntity] {
        Store.shared.db.accounts.filter { !$0.archived }.sorted { $0.order < $1.order }.map { AccountEntity(id: $0.id, name: $0.name) }
    }
    func entities(for ids: [UUID]) async throws -> [AccountEntity] { await all().filter { ids.contains($0.id) } }
    func entities(matching text: String) async throws -> [AccountEntity] { await all().filter { $0.name.localizedCaseInsensitiveContains(text) } }
    func suggestedEntities() async throws -> [AccountEntity] { await all() }
}

struct CategoryEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Category"
    static let defaultQuery = CategoryQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct CategoryQuery: EntityStringQuery {
    @MainActor private func all() -> [CategoryEntity] {
        let db = Store.shared.db
        return CategoryKind.allCases.flatMap { kind in db.topCategories(kind).flatMap { [$0] + db.children(of: $0.id) } }.map { CategoryEntity(id: $0.id, name: db.categoryPath($0.id)) }
    }
    func entities(for ids: [UUID]) async throws -> [CategoryEntity] { await all().filter { ids.contains($0.id) } }
    func entities(matching text: String) async throws -> [CategoryEntity] { await all().filter { $0.name.localizedCaseInsensitiveContains(text) } }
    func suggestedEntities() async throws -> [CategoryEntity] { await all() }
}

struct TemplateEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Template"
    static let defaultQuery = TemplateQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct TemplateQuery: EntityQuery {
    @MainActor private func all() -> [TemplateEntity] {
        Store.shared.db.templates.sorted { $0.order < $1.order }.map { TemplateEntity(id: $0.id, name: $0.name) }
    }
    func entities(for ids: [UUID]) async throws -> [TemplateEntity] { await all().filter { ids.contains($0.id) } }
    func suggestedEntities() async throws -> [TemplateEntity] { await all() }
}

enum SpanChoice: String, AppEnum {
    case day, week, month, year
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Period"
    static let caseDisplayRepresentations: [SpanChoice: DisplayRepresentation] = [.day: "Today", .week: "This week", .month: "This month", .year: "This year"]
    var unit: PeriodUnit { PeriodUnit(rawValue: rawValue)! }
}

enum FigureChoice: String, AppEnum {
    case expense, income, balance
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Figure"
    static let caseDisplayRepresentations: [FigureChoice: DisplayRepresentation] = [.expense: "Spending", .income: "Income", .balance: "Left over"]
}

enum ScreenChoice: String, AppEnum {
    case add, smart, stats, accounts
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
    static let caseDisplayRepresentations: [ScreenChoice: DisplayRepresentation] = [.add: "New record", .smart: "Smart entry", .stats: "Statistics", .accounts: "Accounts"]
}

struct IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource
}

@MainActor
private enum Recorder {
    static func save(_ kind: TransactionKind, amount: Double, category: UUID?, account: UUID?, to: UUID? = nil, payee: String?, note: String?, date: Date?) throws -> Transaction {
        let store = Store.shared, db = store.db
        guard amount > 0, amount < 1e12 else { throw IntentProblem(localizedStringResource: "Enter an amount above zero.") }
        let chosen = db.account(account) ?? db.account(db.settings.defaultAccountID)
        var t = Transaction(ledgerID: db.settings.defaultLedgerID, kind: kind, amount: Decimal(amount).rounded(2),
                            currency: chosen?.currency ?? db.settings.baseCurrency, date: date ?? Date())
        t.accountID = chosen?.id
        t.toAccountID = to
        t.payee = payee ?? ""
        t.note = note ?? ""
        t.categoryID = category
        if category == nil, kind != .transfer {
            // Let the words pick a category when none is chosen.
            let guess = SmartEntry.parse("\(t.payee) \(t.note) 1.00", in: db)
            if guess?.kind == kind { t.categoryID = guess?.categoryID }
        }
        return try commit(t)
    }

    static func commit(_ draft: Transaction) throws -> Transaction {
        let store = Store.shared
        do {
            let t = try store.db.checked(draft)
            store.change { $0.save(t) }
            store.flush()
            return t
        } catch let problem as EntryProblem {
            throw IntentProblem(localizedStringResource: LocalizedStringResource(String.LocalizationValue(problem.rawValue)))
        }
    }

    static func summary(_ t: Transaction) -> IntentDialog {
        let amount = t.net.money(t.currency)
        if t.kind == .transfer { return "Recorded a transfer of \(amount)." }
        guard let name = Store.shared.db.category(t.categoryID)?.name else { return "Recorded \(amount)." }
        return "Recorded \(amount) for \(name)."
    }
}

// MARK: Recording

struct AddExpenseIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Expense"
    static let description = IntentDescription("Records an expense without opening iRich.")

    @Parameter(title: "Amount", requestValueDialog: "How much did you spend?") var amount: Double
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Date") var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Add an expense of \(\.$amount)") { \.$category; \.$account; \.$payee; \.$note; \.$date }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = try Recorder.save(.expense, amount: amount, category: category?.id, account: account?.id, payee: payee, note: note, date: date)
        return .result(dialog: Recorder.summary(t))
    }
}

struct AddIncomeIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Income"
    static let description = IntentDescription("Records income without opening iRich.")

    @Parameter(title: "Amount", requestValueDialog: "How much did you receive?") var amount: Double
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Date") var date: Date?

    static var parameterSummary: some ParameterSummary {
        Summary("Add income of \(\.$amount)") { \.$category; \.$account; \.$payee; \.$note; \.$date }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = try Recorder.save(.income, amount: amount, category: category?.id, account: account?.id, payee: payee, note: note, date: date)
        return .result(dialog: Recorder.summary(t))
    }
}

struct AddTransferIntent: AppIntent {
    static let title: LocalizedStringResource = "Add Transfer"
    static let description = IntentDescription("Records money moved between two of your accounts.")

    @Parameter(title: "Amount", requestValueDialog: "How much did you move?") var amount: Double
    @Parameter(title: "From") var from: AccountEntity
    @Parameter(title: "To") var to: AccountEntity
    @Parameter(title: "Note") var note: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Transfer \(\.$amount) from \(\.$from) to \(\.$to)") { \.$note }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let t = try Recorder.save(.transfer, amount: amount, category: nil, account: from.id, to: to.id, payee: nil, note: note, date: nil)
        return .result(dialog: Recorder.summary(t))
    }
}

/// Made for the Shortcuts app's Transaction automation, which passes text such as "S$12.50".
struct RecordPaymentIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Apple Pay Payment"
    static let description = IntentDescription("Use this in a Transaction automation. Pass it the Amount, Merchant and Card from the payment.")

    @Parameter(title: "Amount") var amount: String
    @Parameter(title: "Merchant") var merchant: String?
    @Parameter(title: "Card", description: "Matched to an account with the same name.") var card: String?

    static var parameterSummary: some ParameterSummary { Summary("Record a payment of \(\.$amount) at \(\.$merchant) with \(\.$card)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let db = Store.shared.db
        guard var t = SmartEntry.parse(amount, in: db) else { throw IntentProblem(localizedStringResource: "No amount was found, so nothing was recorded.") }
        let account = card.flatMap { name in
            db.accounts.first { !$0.archived && ($0.name.localizedCaseInsensitiveContains(name) || (!$0.name.isEmpty && name.localizedCaseInsensitiveContains($0.name))) }
        }
        // Without a currency sign in the text, use the card's own currency.
        if let account {
            if t.currency == db.account(t.accountID)?.currency { t.currency = account.currency }
            t.accountID = account.id
        }
        t.kind = .expense
        t.payee = merchant ?? ""
        t.note = ""
        t.categoryID = Self.usual(for: t.payee, db) ?? SmartEntry.parse("\(t.payee) 1.00", in: db).flatMap { $0.kind == .expense ? $0.categoryID : nil }
        return .result(dialog: Recorder.summary(try Recorder.commit(t)))
    }

    /// The category last used for this shop.
    private static func usual(for payee: String, _ db: Database) -> UUID? {
        guard !payee.isEmpty else { return nil }
        return db.transactions.filter { $0.kind == .expense && $0.categoryID != nil && $0.payee.caseInsensitiveCompare(payee) == .orderedSame }.max { $0.date < $1.date }?.categoryID
    }
}

struct RecordTextIntent: AppIntent {
    static let title: LocalizedStringResource = "Record from Text"
    static let description = IntentDescription("Reads a sentence or a bank message, such as “lunch 12.50 yesterday”, and records it.")

    @Parameter(title: "Text", requestValueDialog: "What should I record?") var text: String
    static var parameterSummary: some ParameterSummary { Summary("Record \(\.$text)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let t = SmartEntry.parse(text, in: Store.shared.db) else { throw IntentProblem(localizedStringResource: "No amount was found, so nothing was recorded.") }
        return .result(dialog: Recorder.summary(try Recorder.commit(t)))
    }
}

struct RecordPictureIntent: AppIntent {
    static let title: LocalizedStringResource = "Record from Picture"
    static let description = IntentDescription("Reads a receipt or a payment screenshot and records it. Put Take Screenshot before it to record what is on screen.")

    @Parameter(title: "Picture", supportedTypeIdentifiers: ["public.image"]) var picture: IntentFile
    static var parameterSummary: some ParameterSummary { Summary("Record from \(\.$picture)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared, data = picture.data
        let lines = await TextReader.lines(in: data)
        guard var t = SmartEntry.parseReceipt(lines, in: store.db) else { throw IntentProblem(localizedStringResource: "No amount was found, so nothing was recorded.") }
        if let photo = store.addPhoto(data) { t.photos = [photo] }
        return .result(dialog: Recorder.summary(try Recorder.commit(t)))
    }
}

struct UseTemplateIntent: AppIntent {
    static let title: LocalizedStringResource = "Record a Template"
    static let description = IntentDescription("Records one of your saved templates.")

    @Parameter(title: "Template") var template: TemplateEntity
    static var parameterSummary: some ParameterSummary { Summary("Record \(\.$template)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard var t = Store.shared.db.templates.first(where: { $0.id == template.id })?.transaction else { throw IntentProblem(localizedStringResource: "That template no longer exists.") }
        t.id = UUID()
        t.date = Date()
        return .result(dialog: Recorder.summary(try Recorder.commit(t)))
    }
}

// MARK: Asking

struct GetTotalIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Total"
    static let description = IntentDescription("Gives your spending, income or what is left over for a period.")

    @Parameter(title: "Figure", default: .expense) var figure: FigureChoice
    @Parameter(title: "Period", default: .month) var span: SpanChoice
    @Parameter(title: "Category") var category: CategoryEntity?

    static var parameterSummary: some ParameterSummary { Summary("Get \(\.$figure) for \(\.$span)") { \.$category } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let db = Store.shared.db
        var entries = db.entries(ledgerID: db.settings.defaultLedgerID, in: db.periods.interval(span.unit, containing: Date()))
        if let id = category?.id {
            let family = Set([id] + db.children(of: id).map(\.id))
            entries = entries.filter { $0.categoryID.map(family.contains) ?? false }
        }
        let totals = db.totals(entries)
        let value = figure == .expense ? totals.expense : figure == .income ? totals.income : totals.balance
        return .result(value: value.double, dialog: "\(value.money(db.settings.baseCurrency))")
    }
}

struct GetBalanceIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Balance"
    static let description = IntentDescription("Gives an account's balance, or your net worth when no account is chosen.")

    @Parameter(title: "Account") var account: AccountEntity?
    static var parameterSummary: some ParameterSummary { Summary("Get the balance of \(\.$account)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let db = Store.shared.db
        if let found = db.account(account?.id) {
            let value = db.balance(found.id)
            return .result(value: value.double, dialog: "\(found.name): \(value.money(found.currency))")
        }
        let value = db.netWorth().total
        return .result(value: value.double, dialog: "\(value.money(db.settings.baseCurrency))")
    }
}

struct GetBudgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Budget Left"
    static let description = IntentDescription("Gives what is left of this month's budget, for everything or for one category.")

    @Parameter(title: "Category") var category: CategoryEntity?
    static var parameterSummary: some ParameterSummary { Summary("Get the budget left for \(\.$category)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let db = Store.shared.db
        guard let budget = db.budgets.first(where: { $0.ledgerID == db.settings.defaultLedgerID && $0.categoryID == category?.id && $0.period == .month }) else {
            throw IntentProblem(localizedStringResource: "There is no monthly budget for that yet.")
        }
        let left = db.budgetStatus(budget).remaining
        return .result(value: left.double, dialog: "\(left.money(db.settings.baseCurrency))")
    }
}

// MARK: Opening

struct OpenScreenIntent: AppIntent {
    static let title: LocalizedStringResource = "Open Screen"
    static let description = IntentDescription("Opens iRich on the screen you choose.")
    static let openAppWhenRun = true

    @Parameter(title: "Screen", default: .add) var screen: ScreenChoice
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.shared.pendingLink = switch screen {
        case .add: .add(.expense)
        case .smart: .smart
        case .stats: .stats
        case .accounts: .accounts
        }
        return .result()
    }
}

struct IRichShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddExpenseIntent(), phrases: ["Add an expense in \(.applicationName)"], shortTitle: "Add Expense", systemImageName: "minus.circle")
        AppShortcut(intent: AddIncomeIntent(), phrases: ["Add income in \(.applicationName)"], shortTitle: "Add Income", systemImageName: "plus.circle")
        AppShortcut(intent: RecordTextIntent(), phrases: ["Record in \(.applicationName)"], shortTitle: "Record from Text", systemImageName: "text.bubble")
        AppShortcut(intent: UseTemplateIntent(), phrases: ["Record \(\.$template) in \(.applicationName)", "Use a template in \(.applicationName)"], shortTitle: "Record a Template", systemImageName: "bolt")
        AppShortcut(intent: GetTotalIntent(), phrases: ["How much have I spent in \(.applicationName)"], shortTitle: "Get Total", systemImageName: "sum")
        AppShortcut(intent: GetBalanceIntent(), phrases: ["What is my balance in \(.applicationName)"], shortTitle: "Get Balance", systemImageName: "creditcard")
        AppShortcut(intent: GetBudgetIntent(), phrases: ["How much budget is left in \(.applicationName)"], shortTitle: "Get Budget Left", systemImageName: "gauge.with.needle")
        AppShortcut(intent: OpenScreenIntent(), phrases: ["New record in \(.applicationName)", "Open \(\.$screen) in \(.applicationName)"], shortTitle: "Open Screen", systemImageName: "square.grid.2x2")
    }
}
