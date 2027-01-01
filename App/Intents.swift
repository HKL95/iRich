import AppIntents
import IRichCore
import UniformTypeIdentifiers

// MARK: Things a shortcut can pick from a list

struct AccountEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Account"
    static let defaultQuery = AccountQuery()
    var id: UUID
    @Property(title: "Name") var name: String
    @Property(title: "Balance") var balance: Double
    @Property(title: "Currency") var currency: String
    @Property(title: "Type") var type: String
    @Property(title: "Statement amount due") var statementDue: Double?
    @Property(title: "Due date") var dueDate: Date?
    @Property(title: "Available credit") var available: Double?
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }

    init(_ account: Account, balance: Decimal, credit: CreditStatus?) {
        id = account.id
        name = account.name
        self.balance = balance.double
        currency = account.currency
        type = account.type.title
        statementDue = credit?.statementDue.double
        dueDate = credit?.dueDate
        available = credit?.available?.double
    }
}

/// Listing every account gives the Shortcuts app a Find Account action with filters.
/// Lists the accounts of the Ledger chosen in the same action, or else the ledger switched on in iRich. Accounts already saved in a shortcut still resolve.
struct AccountQuery: EntityStringQuery {
    @IntentParameterDependency<AddRecordIntent>(\.$ledger) var adding
    @IntentParameterDependency<GetAmountIntent>(\.$ledger) var asking
    @IntentParameterDependency<FindAccountIntent>(\.$ledger) var finding
    @IntentParameterDependency<FindAccountIntent>(\.$currency) var inCurrency
    @IntentParameterDependency<FindIntent>(\.$ledger) var searching
    @IntentParameterDependency<FindIntent>(\.$currency) var searchingCurrency
    @IntentParameterDependency<FindIntent>(\.$nameContains) var searchingName
    @IntentParameterDependency<FindIntent>(\.$accountType) var searchingType

    @MainActor private func all(shortlisted: Bool = true) -> [AccountEntity] {
        let db = Store.shared.db, balances = db.balances()
        let chosen: LedgerEntity? = adding?.ledger ?? asking?.ledger ?? finding?.ledger ?? searching?.ledger
        let currency: CurrencyEntity? = inCurrency?.currency ?? searchingCurrency?.currency
        var accounts = shortlisted ? ShortcutAdvisor.accounts(in: chosen?.id ?? db.settings.defaultLedgerID, db) : db.accounts.filter { !$0.archived }
        if shortlisted, let currency { accounts = accounts.filter { $0.currency == currency.id } }
        let name: String? = searchingName?.nameContains, type: String? = searchingType?.accountType
        if shortlisted { accounts = accounts.filter { Matches.has($0.name, name) && (type == nil || Matches.type($0) == type) } }
        return accounts.sorted { $0.order < $1.order }.map {
            AccountEntity($0, balance: balances[$0.id] ?? 0, credit: db.creditStatus($0.id))
        }
    }
    func entities(for ids: [UUID]) async throws -> [AccountEntity] { await all(shortlisted: false).filter { ids.contains($0.id) } }
    func entities(matching text: String) async throws -> [AccountEntity] { await all().filter { $0.name.localizedCaseInsensitiveContains(text) } }
    func suggestedEntities() async throws -> [AccountEntity] { await all() }
}

struct LedgerEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Ledger"
    static let defaultQuery = LedgerQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct LedgerQuery: EntityStringQuery {
    @MainActor private func all() -> [LedgerEntity] { Store.shared.db.ledgers.filter { !$0.archived }.map { LedgerEntity(id: $0.id, name: $0.name) } }
    func entities(for ids: [UUID]) async throws -> [LedgerEntity] { await all().filter { ids.contains($0.id) } }
    func entities(matching text: String) async throws -> [LedgerEntity] { await all().filter { $0.name.localizedCaseInsensitiveContains(text) } }
    func suggestedEntities() async throws -> [LedgerEntity] { await all() }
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
    case day, yesterday, week, lastWeek, month, lastMonth, year, lastYear, all, custom
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Period"
    static let caseDisplayRepresentations: [SpanChoice: DisplayRepresentation] = [
        .day: "Today", .yesterday: "Yesterday", .week: "This week", .lastWeek: "Last week", .month: "This month", .lastMonth: "Last month",
        .year: "This year", .lastYear: "Last year", .all: "All dates", .custom: "Between two dates",
    ]

    /// nil means every date. The end date is included.
    func interval(_ p: Periods, from: Date?, to: Date?) -> DateInterval? {
        func period(_ unit: PeriodUnit, _ offset: Int = 0) -> DateInterval { p.neighbour(unit, of: p.interval(unit, containing: Date()), offset: offset) }
        switch self {
        case .day: return period(.day)
        case .yesterday: return period(.day, -1)
        case .week: return period(.week)
        case .lastWeek: return period(.week, -1)
        case .month: return period(.month)
        case .lastMonth: return period(.month, -1)
        case .year: return period(.year)
        case .lastYear: return period(.year, -1)
        case .all: return nil
        case .custom:
            let start = p.calendar.startOfDay(for: from ?? .distantPast)
            return DateInterval(start: start, end: max(start, to.map { p.add(.day, 1, to: p.calendar.startOfDay(for: $0)) } ?? .distantFuture))
        }
    }
}

enum FigureChoice: String, AppEnum {
    case expense, income, balance
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to get"
    static let caseDisplayRepresentations: [FigureChoice: DisplayRepresentation] = [.expense: "Spending", .income: "Income", .balance: "Balance left"]
}

enum ScreenChoice: String, AppEnum {
    case add, income, transfer, smart, stats, accounts, computer
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Screen"
    static let caseDisplayRepresentations: [ScreenChoice: DisplayRepresentation] = [
        .add: "New record", .income: "New income", .transfer: "New transfer", .smart: "Smart entry", .stats: "Statistics", .accounts: "Accounts", .computer: "Edit on a computer",
    ]
}

enum SaveChoice: String, AppEnum {
    case save, ask, open
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "How to save"
    static let caseDisplayRepresentations: [SaveChoice: DisplayRepresentation] = [.save: "Save right away", .ask: "Ask me first", .open: "Open in iRich to check"]
}

struct IntentProblem: Error, CustomLocalizedStringResourceConvertible {
    var localizedStringResource: LocalizedStringResource
}

/// The details an action can fill in. Anything left out falls back to the user's defaults.
struct RecordDetails {
    var category: CategoryEntity?
    var account: AccountEntity?
    var to: AccountEntity?
    var ledger: LedgerEntity?
    var currency: String?
    var payee: String?
    var note: String?
    var tags: [String]?
    var date: Date?
    var discount: Double?
    var fee: Double?
    var received: Double?
    var claim = false
    var noBudget = false
}

@MainActor
enum Recorder {
    static func draft(_ kind: TransactionKind, _ amount: Double, _ d: RecordDetails) throws -> Transaction {
        let db = Store.shared.db
        let ledgerID = d.ledger?.id ?? db.settings.defaultLedgerID
        for picked in [d.account, d.to] {
            if let account = db.account(picked?.id), let ids = account.ledgerIDs, !ids.contains(ledgerID) {
                throw IntentProblem(localizedStringResource: "That account is not in this ledger.")
            }
        }
        let chosen = db.account(d.account?.id) ?? db.account(db.settings.defaultAccountID)
        var t = Transaction(ledgerID: ledgerID, kind: kind, amount: try money(amount),
                            currency: try code(d.currency) ?? chosen?.currency ?? db.settings.baseCurrency, date: d.date ?? Date())
        t.accountID = chosen?.id
        t.toAccountID = d.to?.id
        t.payee = d.payee ?? ""
        t.note = d.note ?? ""
        t.tags = tidy(d.tags ?? [])
        t.discount = try d.discount.map { try money($0, zero: true) } ?? 0
        t.fee = try d.fee.map { try money($0, zero: true) } ?? 0
        t.toAmount = try d.received.map { try money($0) }
        t.claim = d.claim ? .pending : .none
        t.excludeFromBudget = d.noBudget
        if let category = db.category(d.category?.id) {
            guard category.kind.rawValue == kind.rawValue else { throw IntentProblem(localizedStringResource: "Choose a category of the same type.") }
            t.categoryID = category.id
        } else if kind != .transfer {
            // Let the words pick a category when none is chosen.
            let guess = SmartEntry.parse("\(t.payee) \(t.note) 1.00", in: db)
            if guess?.kind == kind { t.categoryID = guess?.categoryID }
        }
        return t
    }

    static func money(_ value: Double, zero: Bool = false) throws -> Decimal {
        guard value.isFinite, value > 0 || (zero && value == 0), value < 1e12 else { throw IntentProblem(localizedStringResource: "Enter an amount above zero.") }
        return Decimal(value).rounded(4)
    }

    /// A tag can arrive as "#food" or with spaces around it.
    static func tidy(_ tags: [String]) -> [String] {
        var seen: Set<String> = []
        return tags.map { $0.trimmingCharacters(in: CharacterSet(charactersIn: "# \n")) }.filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private static func code(_ text: String?) throws -> String? {
        guard let text = text?.trimmingCharacters(in: .whitespaces).uppercased(), !text.isEmpty else { return nil }
        guard Locale.commonISOCurrencyCodes.contains(text) else { throw IntentProblem(localizedStringResource: "Use a currency code such as USD.") }
        return text
    }

    static func checked(_ draft: Transaction) throws -> Transaction {
        do { return try Store.shared.db.checked(draft) } catch let problem as EntryProblem {
            throw IntentProblem(localizedStringResource: LocalizedStringResource(String.LocalizationValue(problem.rawValue)))
        }
    }

    static func commit(_ draft: Transaction) throws -> Transaction {
        let t = try checked(draft)
        Store.shared.change { $0.save(t) }
        Store.shared.flush()
        return t
    }

    static func describe(_ t: Transaction) -> String {
        [t.net.money(t.currency), Store.shared.db.category(t.categoryID)?.name ?? "", t.payee].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    static func summary(_ t: Transaction) -> IntentDialog {
        let amount = t.net.money(t.currency)
        if t.kind == .transfer { return "Recorded a transfer of \(amount)." }
        guard let name = Store.shared.db.category(t.categoryID)?.name else { return "Recorded \(amount)." }
        return "Recorded \(amount) for \(name)."
    }
}

extension AppIntent {
    /// Saves a record the way the user chose. Gives nothing back when it was only opened in the app.
    @MainActor
    func finish(_ draft: Transaction, _ how: SaveChoice) async throws -> (record: RecordEntity?, dialog: IntentDialog) {
        let t = try Recorder.checked(draft)
        switch how {
        case .save: break
        case .ask: try await requestConfirmation(dialog: "Record \(Recorder.describe(t))?")
        case .open:
            try await continueInForeground(alwaysConfirm: false)
            Store.shared.pendingLink = .draft(t)
            return (nil, "Check the record in iRich, then save it.")
        }
        let saved = try Recorder.commit(t)
        return (RecordEntity(saved, Store.shared.db), Recorder.summary(saved))
    }
}

// MARK: Recording

struct AddExpenseIntent: AppIntent {
    static let isDiscoverable = false
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Add Expense"
    static let description = IntentDescription("Records an expense without opening iRich.")

    @Parameter(title: "Amount", requestValueDialog: "How much did you spend?") var amount: Double
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Tags") var tags: [String]?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Currency", description: "A code such as USD. Leave it empty to use the account's currency, which is the usual case.") var currency: String?
    @Parameter(title: "Discount") var discount: Double?
    @Parameter(title: "To claim", default: false) var claim: Bool
    @Parameter(title: "Exclude from budget", default: false) var noBudget: Bool
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Add an expense of \(\.$amount)") {
            \.$ledger; \.$account; \.$category; \.$payee; \.$note; \.$date; \.$tags; \.$discount; \.$claim; \.$noBudget; \.$saving
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
        let details = RecordDetails(category: category, account: account, ledger: ledger, currency: currency, payee: payee, note: note, tags: tags, date: date, discount: discount, claim: claim, noBudget: noBudget)
        let done = try await finish(try Recorder.draft(.expense, amount, details), saving)
        return .result(value: done.record, dialog: done.dialog)
    }
}

struct AddIncomeIntent: AppIntent {
    static let isDiscoverable = false
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Add Income"
    static let description = IntentDescription("Records income without opening iRich.")

    @Parameter(title: "Amount", requestValueDialog: "How much did you receive?") var amount: Double
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Tags") var tags: [String]?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Currency", description: "A code such as USD. Leave it empty to use the account's currency, which is the usual case.") var currency: String?
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Add income of \(\.$amount)") {
            \.$ledger; \.$account; \.$category; \.$payee; \.$note; \.$date; \.$tags; \.$saving
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
        let details = RecordDetails(category: category, account: account, ledger: ledger, currency: currency, payee: payee, note: note, tags: tags, date: date)
        let done = try await finish(try Recorder.draft(.income, amount, details), saving)
        return .result(value: done.record, dialog: done.dialog)
    }
}

struct AddTransferIntent: AppIntent {
    static let isDiscoverable = false
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Add Transfer"
    static let description = IntentDescription("Records money moved between two of your accounts.")

    @Parameter(title: "Amount", requestValueDialog: "How much did you move?") var amount: Double
    @Parameter(title: "From") var from: AccountEntity
    @Parameter(title: "To") var to: AccountEntity
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Fee") var fee: Double?
    @Parameter(title: "Received", description: "For accounts in different currencies. Leave it empty to use the saved exchange rate.") var received: Double?
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Tags") var tags: [String]?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Transfer \(\.$amount) from \(\.$from) to \(\.$to)") { \.$ledger; \.$note; \.$fee; \.$received; \.$date; \.$tags; \.$saving }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
        let details = RecordDetails(account: from, to: to, ledger: ledger, note: note, tags: tags, date: date, fee: fee, received: received)
        let done = try await finish(try Recorder.draft(.transfer, amount, details), saving)
        return .result(value: done.record, dialog: done.dialog)
    }
}

/// Made for the Shortcuts app's Transaction automation, which passes text such as "S$12.50".
struct RecordPaymentIntent: AppIntent {
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Record Apple Pay Payment"
    static let description = IntentDescription("Use this in a Transaction automation. Pass it the Amount, Merchant and Card from the payment.")

    @Parameter(title: "Amount") var amount: String
    @Parameter(title: "Merchant") var merchant: String?
    @Parameter(title: "Card", description: "Matched to an account with the same name.") var card: String?
    @Parameter(title: "Category", description: "Leave it empty to use the category you last chose for this shop.") var category: CategoryEntity?
    @Parameter(title: "Tags") var tags: [String]?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice

    static var parameterSummary: some ParameterSummary {
        Summary("Record a payment of \(\.$amount) at \(\.$merchant) with \(\.$card)") { \.$category; \.$tags; \.$ledger; \.$saving }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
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
        t.tags = Recorder.tidy(tags ?? [])
        if let ledger { t.ledgerID = ledger.id }
        t.categoryID = category?.id ?? Self.usual(for: t.payee, db) ?? SmartEntry.parse("\(t.payee) 1.00", in: db).flatMap { $0.kind == .expense ? $0.categoryID : nil }
        let done = try await finish(t, saving)
        return .result(value: done.record, dialog: done.dialog)
    }

    /// The category last used for this shop.
    private static func usual(for payee: String, _ db: Database) -> UUID? {
        guard !payee.isEmpty else { return nil }
        return db.transactions.filter { $0.kind == .expense && $0.categoryID != nil && $0.payee.caseInsensitiveCompare(payee) == .orderedSame }.max { $0.date < $1.date }?.categoryID
    }
}

struct RecordTextIntent: AppIntent {
    static let isDiscoverable = false
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Record from Text"
    static let description = IntentDescription("Reads a sentence or a bank message, such as “lunch 12.50 yesterday”, and records it.")

    @Parameter(title: "Text", requestValueDialog: "What should I record?") var text: String
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice
    static var parameterSummary: some ParameterSummary { Summary("Record \(\.$text)") { \.$saving } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
        guard let t = SmartEntry.parse(text, in: Store.shared.db) else { throw IntentProblem(localizedStringResource: "No amount was found, so nothing was recorded.") }
        let done = try await finish(t, saving)
        return .result(value: done.record, dialog: done.dialog)
    }
}

struct RecordPictureIntent: AppIntent {
    static let isDiscoverable = false
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Record from Picture"
    static let description = IntentDescription("Reads a receipt or a payment screenshot and records it. Put Take Screenshot before it to record what is on screen.")

    @Parameter(title: "Picture", supportedContentTypes: [.image]) var picture: IntentFile
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice
    static var parameterSummary: some ParameterSummary { Summary("Record from \(\.$picture)") { \.$saving } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
        let store = Store.shared, data = picture.data
        let lines = await TextReader.lines(in: data)
        guard var t = SmartEntry.parseReceipt(lines, in: store.db) else { throw IntentProblem(localizedStringResource: "No amount was found, so nothing was recorded.") }
        if let photo = store.addPhoto(data) { t.photos = [photo] }
        let done = try await finish(t, saving)
        return .result(value: done.record, dialog: done.dialog)
    }
}

struct UseTemplateIntent: AppIntent {
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Record a Template"
    static let description = IntentDescription("Records one of your saved templates.")

    @Parameter(title: "Template") var template: TemplateEntity
    @Parameter(title: "Amount", description: "Leave it empty to use the amount in the template.") var amount: Double?
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Question to ask") var ask: String?
    @Parameter(title: "Reply message", description: "You can use {amount}, {category}, {account} and {payee}.") var message: String?
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice
    static var parameterSummary: some ParameterSummary { Summary("Record \(\.$template)") { \.$amount; \.$ask; \.$account; \.$note; \.$date; \.$message; \.$saving } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
        guard var t = Store.shared.db.templates.first(where: { $0.id == template.id })?.transaction else { throw IntentProblem(localizedStringResource: "That template no longer exists.") }
        t.id = UUID()
        t.date = date ?? Date()
        if let amount { t.amount = try Recorder.money(amount) + t.discount }
        // A template without an amount asks for it each time.
        guard t.amount > 0 else { throw $amount.needsValueError(question(ask, "How much?")) }
        if let note { t.note = note }
        if let account { t.accountID = account.id; t.currency = Store.shared.db.account(account.id)?.currency ?? t.currency }
        let done = try await finish(t, saving)
        return .result(value: done.record, dialog: reply(message, done.record, done.dialog))
    }
}

// MARK: Opening

extension ScreenChoice {
    var link: LinkAction {
        switch self {
        case .add: .add(.expense)
        case .income: .add(.income)
        case .transfer: .add(.transfer)
        case .smart: .smart
        case .stats: .stats
        case .accounts: .accounts
        case .computer: .computer
        }
    }
}

struct OpenScreenIntent: AppIntent {
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Open Screen"
    static let description = IntentDescription("Opens iRich on the screen you choose.")
    static let openAppWhenRun = true

    @Parameter(title: "Screen", default: .add) var screen: ScreenChoice
    static var parameterSummary: some ParameterSummary { Summary("Open \(\.$screen)") }

    @MainActor
    func perform() async throws -> some IntentResult {
        Store.shared.pendingLink = screen.link
        return .result()
    }
}

struct IRichShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: AddRecordIntent(), phrases: ["Add a record in \(.applicationName)", "Add \(\.$kind) in \(.applicationName)"], shortTitle: "Add Record", systemImageName: "plus.circle")
        AppShortcut(intent: SmartRecordIntent(), phrases: ["Record in \(.applicationName)", "Read a receipt with \(.applicationName)"], shortTitle: "Smart Record", systemImageName: "text.bubble")
        AppShortcut(intent: UseTemplateIntent(), phrases: ["Record \(\.$template) in \(.applicationName)", "Use a template in \(.applicationName)"], shortTitle: "Record a Template", systemImageName: "bolt")
        AppShortcut(intent: GetAmountIntent(), phrases: ["How much have I spent in \(.applicationName)", "Get \(\.$what) in \(.applicationName)"], shortTitle: "Get Amount", systemImageName: "sum")
        AppShortcut(intent: GetSummaryIntent(), phrases: ["Give me my summary from \(.applicationName)"], shortTitle: "Get Summary", systemImageName: "text.alignleft")
        AppShortcut(intent: FindIntent(), phrases: ["Find in \(.applicationName)"], shortTitle: "Find", systemImageName: "magnifyingglass")
        AppShortcut(intent: CheckBudgetIntent(), phrases: ["Check my budget in \(.applicationName)"], shortTitle: "Check Budget", systemImageName: "gauge.with.needle")
        AppShortcut(intent: SavingsGoalIntent(), phrases: ["Save money in \(.applicationName)"], shortTitle: "Savings", systemImageName: "star")
        AppShortcut(intent: ControlIntent(), phrases: ["New record in \(.applicationName)", "Open \(\.$screen) in \(.applicationName)"], shortTitle: "iRich Controls", systemImageName: "square.grid.2x2")
    }
}
