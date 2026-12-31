import AppIntents
import IRichCore
import UniformTypeIdentifiers

// The actions the Shortcuts app offers in place of several similar ones, and the lists they pick from.
// The older actions still run in shortcuts already made, but are no longer offered.

// MARK: Lists to choose from

/// Categories of the given kinds that the ledger offers. Without a ledger, the one switched on in iRich.
@MainActor func categoryChoices(_ kinds: [CategoryKind], ledger: LedgerEntity?, under group: CategoryEntity? = nil) -> [CategoryEntity] {
    let db = Store.shared.db, book = ledger?.id ?? db.settings.defaultLedgerID
    let all = kinds.flatMap { kind in db.topCategories(kind, in: book).flatMap { [$0] + db.children(of: $0.id, in: book) } }
    let kept = group.map { g in all.filter { $0.id == g.id || $0.parentID == g.id } } ?? all
    return kept.map { CategoryEntity(id: $0.id, name: db.categoryPath($0.id)) }
}

struct AddRecordCategories: DynamicOptionsProvider {
    @IntentParameterDependency<AddRecordIntent>(\.$kind) var byKind
    @IntentParameterDependency<AddRecordIntent>(\.$ledger) var byLedger

    @MainActor func results() async throws -> [CategoryEntity] {
        let kind: KindChoice = byKind?.kind ?? .expense
        let ledger: LedgerEntity? = byLedger?.ledger
        return categoryChoices(kind == .income ? [.income] : [.expense], ledger: ledger)
    }
}

struct AmountCategories: DynamicOptionsProvider {
    @IntentParameterDependency<GetAmountIntent>(\.$what) var byWhat
    @IntentParameterDependency<GetAmountIntent>(\.$ledger) var byLedger

    @MainActor func results() async throws -> [CategoryEntity] {
        let what: AmountChoice = byWhat?.what ?? .spending
        let ledger: LedgerEntity? = byLedger?.ledger
        return categoryChoices(what == .income ? [.income] : what == .balance ? CategoryKind.allCases : [.expense], ledger: ledger)
    }
}

/// The main categories, to shorten the category list in Find Category.
struct MainCategories: DynamicOptionsProvider {
    @IntentParameterDependency<FindCategoryIntent>(\.$kind) var byKind
    @IntentParameterDependency<FindCategoryIntent>(\.$ledger) var byLedger

    @MainActor func results() async throws -> [CategoryEntity] {
        let kind: CategoryKindChoice = byKind?.kind ?? .any
        let ledger: LedgerEntity? = byLedger?.ledger
        let db = Store.shared.db, book = ledger?.id ?? db.settings.defaultLedgerID
        return kind.kinds.flatMap { db.topCategories($0, in: book) }.map { CategoryEntity(id: $0.id, name: $0.name) }
    }
}

struct FoundCategories: DynamicOptionsProvider {
    @IntentParameterDependency<FindCategoryIntent>(\.$kind) var byKind
    @IntentParameterDependency<FindCategoryIntent>(\.$ledger) var byLedger
    @IntentParameterDependency<FindCategoryIntent>(\.$group) var byGroup

    @MainActor func results() async throws -> [CategoryEntity] {
        let kind: CategoryKindChoice = byKind?.kind ?? .any
        let ledger: LedgerEntity? = byLedger?.ledger
        let group: CategoryEntity? = byGroup?.group
        return categoryChoices(kind.kinds, ledger: ledger, under: group)
    }
}

struct PayeeChoices: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { Store.shared.db.allPayees }
}

struct TagChoices: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] { Store.shared.db.allTags }
}

/// Currency codes in use first.
struct CurrencyChoices: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] {
        let db = Store.shared.db
        var seen = Set<String>()
        let used = [db.settings.baseCurrency] + db.accounts.map(\.currency)
        return (used + Locale.commonISOCurrencyCodes).filter { !$0.isEmpty && seen.insert($0).inserted }
    }
}

struct MoneyBackRecords: DynamicOptionsProvider {
    @IntentParameterDependency<MoneyBackIntent>(\.$kind) var byKind

    @MainActor func results() async throws -> [RecordEntity] {
        let kind: MoneyBackChoice = byKind?.kind ?? .refund
        let db = Store.shared.db
        return db.search(SearchFilter()).filter { t in
            kind == .claim ? t.claim == .pending : t.kind == .expense && t.net - db.refunded(t.id) > 0
        }.prefix(50).map { RecordEntity($0, db) }
    }
}

// MARK: Adding

struct AddRecordIntent: AppIntent {
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Add Record"
    static let description = IntentDescription("Records an expense, income or transfer without opening iRich.")

    @Parameter(title: "Type", default: .expense) var kind: KindChoice
    @Parameter(title: "Amount") var amount: Double?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Account", description: "For a transfer, the account the money leaves.") var account: AccountEntity?
    @Parameter(title: "To account") var to: AccountEntity?
    @Parameter(title: "Category", optionsProvider: AddRecordCategories()) var category: CategoryEntity?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Tags") var tags: [String]?
    @Parameter(title: "Discount") var discount: Double?
    @Parameter(title: "Fee") var fee: Double?
    @Parameter(title: "Received", description: "For accounts in different currencies. Leave it empty to use the saved exchange rate.") var received: Double?
    @Parameter(title: "Currency", description: "Leave it empty to use the account's currency, which is the usual case.", optionsProvider: CurrencyChoices()) var currency: String?
    @Parameter(title: "To claim", default: false) var claim: Bool
    @Parameter(title: "Exclude from budget", default: false) var noBudget: Bool
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice
    @Parameter(title: "Amount question") var amountQuestion: String?
    @Parameter(title: "Also ask for") var askFor: [AskField]?
    @Parameter(title: "Category question") var categoryQuestion: String?
    @Parameter(title: "Account question") var accountQuestion: String?
    @Parameter(title: "Payee question") var payeeQuestion: String?
    @Parameter(title: "Note question") var noteQuestion: String?
    @Parameter(title: "Reply message", description: "You can use {amount}, {category}, {account} and {payee}.") var message: String?

    static var parameterSummary: some ParameterSummary {
        Switch(\AddRecordIntent.$kind) {
            Case(KindChoice.transfer) {
                Summary("Add \(\.$kind) of \(\.$amount)") { \.$ledger; \.$account; \.$to; \.$fee; \.$received; \.$note; \.$date; \.$tags; \.$saving; \.$amountQuestion; \.$askFor; \.$accountQuestion; \.$noteQuestion; \.$message }
            }
            Case(KindChoice.income) {
                Summary("Add \(\.$kind) of \(\.$amount)") { \.$ledger; \.$account; \.$category; \.$payee; \.$note; \.$date; \.$tags; \.$saving; \.$amountQuestion; \.$askFor; \.$categoryQuestion; \.$accountQuestion; \.$payeeQuestion; \.$noteQuestion; \.$message }
            }
            DefaultCase {
                Summary("Add \(\.$kind) of \(\.$amount)") { \.$ledger; \.$account; \.$category; \.$payee; \.$note; \.$date; \.$tags; \.$discount; \.$claim; \.$noBudget; \.$saving; \.$amountQuestion; \.$askFor; \.$categoryQuestion; \.$accountQuestion; \.$payeeQuestion; \.$noteQuestion; \.$message }
            }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
        guard let amount else { throw $amount.needsValueError(question(amountQuestion, "How much?")) }
        let transfer = kind == .transfer
        for field in askFor ?? [] {
            switch field {
            case .category: if !transfer, category == nil { throw $category.needsValueError(question(categoryQuestion, "Which category?")) }
            case .account: if account == nil { throw $account.needsValueError(question(accountQuestion, "Which account?")) }
            case .payee: if !transfer, payee == nil { throw $payee.needsValueError(question(payeeQuestion, "Who was it?")) }
            case .note: if note == nil { throw $note.needsValueError(question(noteQuestion, "Any note?")) }
            }
        }
        if transfer {
            guard account != nil else { throw $account.needsValueError("Which account does the money leave?") }
            guard to != nil else { throw $to.needsValueError("Which account does it go to?") }
        }
        let details = RecordDetails(category: transfer ? nil : category, account: account, to: transfer ? to : nil, ledger: ledger, currency: transfer ? nil : currency,
                                    payee: payee, note: note, tags: tags, date: date, discount: kind == .expense ? discount : nil, fee: transfer ? fee : nil,
                                    received: transfer ? received : nil, claim: kind == .expense && claim, noBudget: kind == .expense && noBudget)
        let made = TransactionKind(rawValue: kind.rawValue) ?? .expense
        let done = try await finish(try Recorder.draft(made, amount, details), saving)
        return .result(value: done.record, dialog: reply(message, done.record, done.dialog))
    }
}

// MARK: Asking

enum AmountChoice: String, AppEnum {
    case spending, income, balance, account, netWorth, budgetLeft, budgetSpent, budgetLimit, budgetPercent
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to get"
    static let caseDisplayRepresentations: [AmountChoice: DisplayRepresentation] = [
        .spending: "Spending", .income: "Income", .balance: "Balance left", .account: "Account balance", .netWorth: "Net worth",
        .budgetLeft: "Budget left", .budgetSpent: "Budget spent", .budgetLimit: "Budget limit", .budgetPercent: "Budget percent used",
    ]
}

/// The figures behind Get Amount and the older actions it replaces.
@MainActor enum Figures {
    static func total(_ figure: FigureChoice, span: SpanChoice, from: Date?, to: Date?, category: CategoryEntity?, account: AccountEntity?,
                      payee: String?, tag: String?, ledger: LedgerEntity?) -> (value: Double, text: String) {
        let db = Store.shared.db
        var entries = db.entries(ledgerID: ledger?.id ?? db.settings.defaultLedgerID, in: span.interval(db.periods, from: from, to: to))
        if let id = category?.id {
            let family = Set([id] + db.children(of: id).map(\.id))
            entries = entries.filter { $0.categoryID.map(family.contains) ?? false }
        }
        if let account { entries = entries.filter { $0.accountID == account.id } }
        if let payee { entries = entries.filter { $0.payee.localizedCaseInsensitiveContains(payee) } }
        if let tag = Recorder.tidy([tag ?? ""]).first { entries = entries.filter { $0.tags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame } } }
        let totals = db.totals(entries)
        let value = figure == .expense ? totals.expense : figure == .income ? totals.income : totals.balance
        return (value.double, value.money(db.settings.baseCurrency))
    }

    static func balance(_ account: AccountEntity?) -> (value: Double, text: String) {
        let db = Store.shared.db
        if let found = db.account(account?.id) {
            let value = db.balance(found.id)
            return (value.double, "\(found.name): \(value.money(found.currency))")
        }
        let value = db.netWorth().total
        return (value.double, value.money(db.settings.baseCurrency))
    }

    static func budget(_ figure: BudgetFigure, category: CategoryEntity?, period: BudgetPeriod, ledger: LedgerEntity?) throws -> (value: Double, text: String) {
        let db = Store.shared.db, book = ledger?.id ?? db.settings.defaultLedgerID
        guard let budget = db.budgets.first(where: { $0.ledgerID == book && $0.categoryID == category?.id && $0.period == period.unit }) else {
            throw IntentProblem(localizedStringResource: "There is no budget for that yet.")
        }
        let status = db.budgetStatus(budget)
        if figure == .percent { return ((status.fraction * 100).rounded(), status.fraction.formatted(.percent.precision(.fractionLength(0)))) }
        let value = figure == .left ? status.remaining : figure == .spent ? status.spent : status.limit
        return (value.double, value.money(db.settings.baseCurrency))
    }
}

struct GetAmountIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Amount"
    static let description = IntentDescription("Gives your spending, income, a balance, your net worth or a budget figure.")

    @Parameter(title: "What to get", default: .spending) var what: AmountChoice
    @Parameter(title: "Period", default: .month) var span: SpanChoice
    @Parameter(title: "From") var from: Date?
    @Parameter(title: "To") var to: Date?
    @Parameter(title: "Budget period", default: .month) var period: BudgetPeriod
    @Parameter(title: "Ledger", description: "Leave it empty to use the ledger that is open in iRich.") var ledger: LedgerEntity?
    @Parameter(title: "Category", optionsProvider: AmountCategories()) var category: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Payee", optionsProvider: PayeeChoices()) var payee: String?
    @Parameter(title: "Tag", optionsProvider: TagChoices()) var tag: String?

    static var parameterSummary: some ParameterSummary {
        Switch(\GetAmountIntent.$what) {
            Case(AmountChoice.account) { Summary("Get \(\.$what)") { \.$ledger; \.$account } }
            Case(AmountChoice.netWorth) { Summary("Get \(\.$what)") }
            Case(AmountChoice.budgetLeft) { Summary("Get \(\.$what)") { \.$period; \.$ledger; \.$category } }
            Case(AmountChoice.budgetSpent) { Summary("Get \(\.$what)") { \.$period; \.$ledger; \.$category } }
            Case(AmountChoice.budgetLimit) { Summary("Get \(\.$what)") { \.$period; \.$ledger; \.$category } }
            Case(AmountChoice.budgetPercent) { Summary("Get \(\.$what)") { \.$period; \.$ledger; \.$category } }
            DefaultCase {
                Summary("Get \(\.$what) for \(\.$span)") { \.$from; \.$to; \.$ledger; \.$category; \.$account; \.$payee; \.$tag }
            }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let answer: (value: Double, text: String)
        switch what {
        case .spending, .income, .balance:
            let figure: FigureChoice = what == .spending ? .expense : what == .income ? .income : .balance
            answer = Figures.total(figure, span: span, from: from, to: to, category: category, account: account, payee: payee, tag: tag, ledger: ledger)
        case .account:
            guard account != nil else { throw $account.needsValueError("Which account?") }
            answer = Figures.balance(account)
        case .netWorth:
            answer = Figures.balance(nil)
        case .budgetLeft, .budgetSpent, .budgetLimit, .budgetPercent:
            let figure: BudgetFigure = what == .budgetLeft ? .left : what == .budgetSpent ? .spent : what == .budgetLimit ? .limit : .percent
            answer = try Figures.budget(figure, category: category, period: period, ledger: ledger)
        }
        return .result(value: answer.value, dialog: "\(answer.text)")
    }
}

// MARK: Money coming back

enum MoneyBackChoice: String, AppEnum {
    case refund, claim
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Kind of money back"
    static let caseDisplayRepresentations: [MoneyBackChoice: DisplayRepresentation] = [.refund: "Refund", .claim: "Claim paid back"]
}

@MainActor enum MoneyBack {
    static func refund(_ record: RecordEntity, amount: Double?, account: AccountEntity?) throws -> String {
        let store = Store.shared
        guard let expense = store.db.transaction(record.id), expense.kind == .expense else { throw IntentProblem(localizedStringResource: "Choose an expense.") }
        let value = try amount.map { try Recorder.money($0) } ?? expense.net - store.db.refunded(expense.id)
        var done = false
        store.change { done = $0.refund(expense.id, amount: value, to: account?.id ?? expense.accountID) }
        guard done else { throw IntentProblem(localizedStringResource: "The refund is larger than the expense.") }
        store.flush()
        return String(localized: "Recorded a refund of \(value.money(expense.currency)).")
    }

    static func claim(_ record: RecordEntity, amount: Double?, account: AccountEntity?) throws -> String {
        let store = Store.shared
        guard let expense = store.db.transaction(record.id), expense.claim == .pending else {
            throw IntentProblem(localizedStringResource: "Choose an expense marked To claim.")
        }
        let value = try amount.map { try Recorder.money($0) } ?? expense.net
        store.change { $0.settleClaim(expense.id, received: value, to: account?.id ?? expense.accountID, shortfall: .recordExpense) }
        store.flush()
        return String(localized: "Recorded \(value.money(expense.currency)) received for the claim.")
    }
}

struct MoneyBackIntent: AppIntent {
    static let title: LocalizedStringResource = "Record Money Back"
    static let description = IntentDescription("Records a refund, or the money you got back for an expense marked To claim.")

    @Parameter(title: "Kind", default: .refund) var kind: MoneyBackChoice
    @Parameter(title: "Expense", optionsProvider: MoneyBackRecords()) var record: RecordEntity
    @Parameter(title: "Amount", description: "Leave it empty if you got all of it back.") var amount: Double?
    @Parameter(title: "Account") var account: AccountEntity?
    static var parameterSummary: some ParameterSummary { Summary("Record \(\.$kind) for \(\.$record)") { \.$amount; \.$account } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let text = try kind == .refund ? MoneyBack.refund(record, amount: amount, account: account) : MoneyBack.claim(record, amount: amount, account: account)
        return .result(dialog: "\(text)")
    }
}

// MARK: Files

enum FileChoice: String, AppEnum {
    case excel, csv, backup, folder
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "File"
    static let caseDisplayRepresentations: [FileChoice: DisplayRepresentation] = [.excel: "Excel export", .csv: "CSV export", .backup: "Full backup", .folder: "Backup to iRich's folder"]
}

struct SaveFileIntent: AppIntent {
    static let title: LocalizedStringResource = "Make File"
    static let description = IntentDescription("Makes an Excel or CSV export, or a full backup file. Follow it with Save File or Send Email.")

    @Parameter(title: "File", default: .excel) var what: FileChoice
    @Parameter(title: "Period", default: .month) var span: SpanChoice
    @Parameter(title: "From") var from: Date?
    @Parameter(title: "To") var to: Date?
    @Parameter(title: "Ledger", description: "Leave it empty to include every ledger.") var ledger: LedgerEntity?
    @Parameter(title: "Made for", description: "The app that will read the file.", default: .iRich) var app: ExportApp
    @Parameter(title: "Records", description: "Records from Find Record. They replace the period and ledger.") var records: [RecordEntity]?
    @Parameter(title: "Include photos", default: true) var photos: Bool

    static var parameterSummary: some ParameterSummary {
        Switch(\SaveFileIntent.$what) {
            Case(FileChoice.backup) { Summary("Make a \(\.$what)") { \.$photos } }
            Case(FileChoice.folder) { Summary("Make a \(\.$what)") }
            DefaultCase { Summary("Make a \(\.$what) for \(\.$span)") { \.$from; \.$to; \.$ledger; \.$app; \.$records } }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        if what == .folder {
            do { try await Store.shared.backUp() } catch { throw IntentProblem(localizedStringResource: "\(error.localizedDescription)") }
        }
        if what == .backup || what == .folder { return .result(value: try await Files.backup(photos: photos)) }
        return .result(value: Files.export(span: span, excel: what == .excel, app: app, from: from, to: to, ledger: ledger, records: records))
    }
}

/// The files behind Make File and the older actions it replaces.
@MainActor enum Files {
    static func export(span: SpanChoice, excel: Bool, app: ExportApp, from: Date?, to: Date?, ledger: LedgerEntity?, records: [RecordEntity]?) -> IntentFile {
        let db = Store.shared.db
        let list: [Transaction]
        if let records, !records.isEmpty {
            let ids = Set(records.map(\.id))
            list = db.transactions.filter { ids.contains($0.id) }
        } else {
            var filter = SearchFilter()
            filter.ledgerID = ledger?.id
            filter.interval = span.interval(db.periods, from: from, to: to)
            list = db.search(filter)
        }
        let made = db.exportFile(list, for: ExportTarget(rawValue: app.rawValue) ?? .iRich, excel: excel)
        let types = ["xlsx": UTType(filenameExtension: "xlsx") ?? .spreadsheet, "tsv": .tabSeparatedText, "csv": .commaSeparatedText]
        return IntentFile(data: made.data, filename: "iRich-\(Store.stamp("yyyy-MM-dd")).\(made.fileExtension)", type: types[made.fileExtension])
    }

    static func backup(photos: Bool) async throws -> IntentFile {
        let db = Store.shared.db
        let data = try await Task.detached { try Backup(database: db, withPhotos: photos).data() }.value
        return IntentFile(data: data, filename: "iRich-\(Store.stamp("yyyy-MM-dd-HHmm")).irich", type: .data)
    }
}
