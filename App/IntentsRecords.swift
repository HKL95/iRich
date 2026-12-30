import AppIntents
import IRichCore
import UniformTypeIdentifiers

// Finding, changing and asking about records, for shortcuts that do several things in a row.

enum KindChoice: String, AppEnum {
    case expense, income, transfer
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Type"
    static let caseDisplayRepresentations: [KindChoice: DisplayRepresentation] = [.expense: "Expense", .income: "Income", .transfer: "Transfer"]
}

/// A record whose details can each be used in the next action.
struct RecordEntity: AppEntity {
    static let typeDisplayRepresentation = TypeDisplayRepresentation(name: "Record", numericFormat: "\(placeholder: .int) records")
    static let defaultQuery = RecordQuery()
    var id: UUID
    @Property(title: "Amount") var amount: Double
    @Property(title: "Currency") var currency: String
    @Property(title: "Type") var kind: KindChoice
    @Property(title: "Category") var category: String
    @Property(title: "Account") var account: String
    @Property(title: "Payee") var payee: String
    @Property(title: "Note") var note: String
    @Property(title: "Tags") var tags: [String]
    @Property(title: "Date") var date: Date
    @Property(title: "Ledger") var ledger: String
    @Property(title: "To claim") var claim: Bool

    var displayRepresentation: DisplayRepresentation {
        let name = payee.isEmpty ? (note.isEmpty ? category : note) : payee
        return DisplayRepresentation(title: "\(Decimal(amount).rounded(2).money(currency)) \(name)", subtitle: "\(date.formatted(date: .abbreviated, time: .shortened))")
    }

    init(_ t: Transaction, _ db: Database) {
        id = t.id
        amount = t.net.double
        currency = t.currency
        kind = KindChoice(rawValue: t.kind.rawValue) ?? .expense
        category = db.categoryPath(t.categoryID)
        account = db.account(t.accountID)?.name ?? ""
        payee = t.payee
        note = t.note
        tags = t.tags
        date = t.date
        ledger = db.ledger(t.ledgerID)?.name ?? ""
        claim = t.claim == .pending
    }
}

struct RecordTest: Sendable {
    var passes: @Sendable (RecordEntity) -> Bool
}

/// Gives the Shortcuts app a Find Record action, with filters, sorting and a limit.
struct RecordQuery: EntityPropertyQuery, EntityStringQuery {
    static let properties = QueryProperties {
        Property(\RecordEntity.$amount) {
            EqualToComparator { value in RecordTest { $0.amount == value } }
            GreaterThanOrEqualToComparator { value in RecordTest { $0.amount >= value } }
            LessThanOrEqualToComparator { value in RecordTest { $0.amount <= value } }
        }
        Property(\RecordEntity.$date) {
            GreaterThanOrEqualToComparator { value in RecordTest { $0.date >= value } }
            LessThanOrEqualToComparator { value in RecordTest { $0.date <= value } }
        }
        Property(\RecordEntity.$kind) { EqualToComparator { value in RecordTest { $0.kind == value } } }
        Property(\RecordEntity.$category) {
            EqualToComparator { value in RecordTest { $0.category == value } }
            ContainsComparator { value in RecordTest { $0.category.localizedCaseInsensitiveContains(value) } }
        }
        Property(\RecordEntity.$account) { EqualToComparator { value in RecordTest { $0.account.caseInsensitiveCompare(value) == .orderedSame } } }
        Property(\RecordEntity.$payee) {
            EqualToComparator { value in RecordTest { $0.payee.caseInsensitiveCompare(value) == .orderedSame } }
            ContainsComparator { value in RecordTest { $0.payee.localizedCaseInsensitiveContains(value) } }
        }
        Property(\RecordEntity.$note) { ContainsComparator { value in RecordTest { $0.note.localizedCaseInsensitiveContains(value) } } }
        Property(\RecordEntity.$ledger) { EqualToComparator { value in RecordTest { $0.ledger.caseInsensitiveCompare(value) == .orderedSame } } }
        Property(\RecordEntity.$currency) { EqualToComparator { value in RecordTest { $0.currency.caseInsensitiveCompare(value) == .orderedSame } } }
        Property(\RecordEntity.$claim) { EqualToComparator { value in RecordTest { $0.claim == value } } }
    }

    static let sortingOptions = SortingOptions {
        SortableBy(\RecordEntity.$date)
        SortableBy(\RecordEntity.$amount)
        SortableBy(\RecordEntity.$payee)
    }

    @MainActor private func list(_ transactions: [Transaction]) -> [RecordEntity] {
        let db = Store.shared.db
        return transactions.map { RecordEntity($0, db) }
    }

    func entities(for ids: [UUID]) async throws -> [RecordEntity] {
        let wanted = Set(ids)
        return await list(Store.shared.db.transactions.filter { wanted.contains($0.id) })
    }

    func entities(matching text: String) async throws -> [RecordEntity] {
        var filter = SearchFilter()
        filter.text = text
        return await list(Array(Store.shared.db.search(filter).prefix(50)))
    }

    func suggestedEntities() async throws -> [RecordEntity] {
        await list(Array(Store.shared.db.search(SearchFilter()).prefix(50)))
    }

    func entities(matching tests: [RecordTest], mode: ComparatorMode, sortedBy: [EntityQuerySort<RecordEntity>], limit: Int?) async throws -> [RecordEntity] {
        // Newest first, unless the shortcut asks for another order.
        var found = await list(Store.shared.db.search(SearchFilter())).filter { record in
            tests.isEmpty || (mode == .and ? tests.allSatisfy { $0.passes(record) } : tests.contains { $0.passes(record) })
        }
        for sort in sortedBy.reversed() { Self.sort(&found, by: sort.by, up: sort.order == .ascending) }
        return limit.map { Array(found.prefix($0)) } ?? found
    }

    /// Apart from the search, because only the system can make the sort options it passes in.
    static func sort(_ records: inout [RecordEntity], by key: PartialKeyPath<RecordEntity>, up: Bool) {
        switch key {
        case \RecordEntity.$date: records.sort { up ? $0.date < $1.date : $0.date > $1.date }
        case \RecordEntity.$amount: records.sort { up ? $0.amount < $1.amount : $0.amount > $1.amount }
        case \RecordEntity.$payee: records.sort { ($0.payee.localizedCompare($1.payee) == .orderedAscending) == up && $0.payee != $1.payee }
        default: break
        }
    }
}

// MARK: Changing

struct ChangeRecordsIntent: AppIntent {
    static let title: LocalizedStringResource = "Change Records"
    static let description = IntentDescription("Changes the details you fill in, on one record or many. Everything else stays as it is.")

    @Parameter(title: "Records") var records: [RecordEntity]
    @Parameter(title: "Amount") var amount: Double?
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Tags to add") var addTags: [String]?
    @Parameter(title: "Tags to remove") var removeTags: [String]?
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?

    static var parameterSummary: some ParameterSummary {
        Summary("Change \(\.$records)") { \.$amount; \.$category; \.$account; \.$payee; \.$note; \.$addTags; \.$removeTags; \.$date; \.$ledger }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<[RecordEntity]> & ProvidesDialog {
        let store = Store.shared
        // Check every record first, so a problem with one changes none.
        let changed = try records.compactMap { store.db.transaction($0.id) }.map { old in
            var t = old
            if let amount { t.amount = try Recorder.money(amount) + (t.kind == .transfer ? 0 : t.discount) }
            if let category = store.db.category(category?.id) {
                guard category.kind.rawValue == t.kind.rawValue else { throw IntentProblem(localizedStringResource: "Choose a category of the same type.") }
                t.categoryID = category.id
            }
            if let account { t.accountID = account.id }
            if let payee { t.payee = payee }
            if let note { t.note = note }
            let removed = Set(Recorder.tidy(removeTags ?? []))
            t.tags = Recorder.tidy(t.tags + (addTags ?? [])).filter { !removed.contains($0) }
            if let date { t.date = date }
            if let ledger { t.ledgerID = ledger.id }
            return try Recorder.checked(t)
        }
        store.change { db in for t in changed { db.save(t) } }
        store.flush()
        return .result(value: changed.map { RecordEntity($0, store.db) }, dialog: "Records changed: \(changed.count)")
    }
}

struct DeleteRecordsIntent: AppIntent {
    static let title: LocalizedStringResource = "Delete Records"
    static let description = IntentDescription("Deletes records, along with their refunds and claim payments.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Records") var records: [RecordEntity]
    @Parameter(title: "Ask me first", default: true) var ask: Bool
    static var parameterSummary: some ParameterSummary { Summary("Delete \(\.$records)") { \.$ask } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        let ids = Set(records.map(\.id)).filter { store.db.transaction($0) != nil }
        if ask, !ids.isEmpty { try await requestConfirmation(dialog: "Delete \(ids.count) records?") }
        store.change { $0.delete(ids) }
        store.flush()
        return .result(dialog: "Records deleted: \(ids.count)")
    }
}

struct DeleteAllRecordsIntent: AppIntent {
    static let title: LocalizedStringResource = "Delete All Records"
    static let description = IntentDescription("Deletes every record, or every record in one ledger. Accounts, categories and budgets stay. It always asks first, and keeps a copy in iRich under More, Backups.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "Ledger", description: "Leave it empty to delete the records in every ledger.") var ledger: LedgerEntity?
    static var parameterSummary: some ParameterSummary { Summary("Delete all records") { \.$ledger } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        let count = store.db.transactions.filter { ledger == nil || $0.ledgerID == ledger?.id }.count
        guard count > 0 else { return .result(dialog: "There are no records to delete.") }
        // Always asks: there is no switch to turn this off, so an automation can't empty iRich by mistake.
        if let ledger { try await requestConfirmation(dialog: "Delete all \(count) records in \(ledger.name)?") }
        else { try await requestConfirmation(dialog: "Delete all \(count) records in iRich?") }
        let deleted = try store.deleteAllRecords(in: ledger?.id)
        return .result(dialog: "Records deleted: \(deleted). To undo it, restore the copy in iRich under More, Backups.")
    }
}

struct RecordRefundIntent: AppIntent {
    static let title: LocalizedStringResource = "Record a Refund"
    static let description = IntentDescription("Links a refund to the expense it belongs to, so your spending goes down.")

    @Parameter(title: "Expense") var record: RecordEntity
    @Parameter(title: "Amount", description: "Leave it empty to refund all that is left.") var amount: Double?
    @Parameter(title: "Account") var account: AccountEntity?
    static var parameterSummary: some ParameterSummary { Summary("Record a refund for \(\.$record)") { \.$amount; \.$account } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        guard let expense = store.db.transaction(record.id), expense.kind == .expense else { throw IntentProblem(localizedStringResource: "Choose an expense.") }
        let value = try amount.map { try Recorder.money($0) } ?? expense.net - store.db.refunded(expense.id)
        var done = false
        store.change { done = $0.refund(expense.id, amount: value, to: account?.id ?? expense.accountID) }
        guard done else { throw IntentProblem(localizedStringResource: "The refund is larger than the expense.") }
        store.flush()
        return .result(dialog: "Recorded a refund of \(value.money(expense.currency)).")
    }
}

struct RecordReimbursementIntent: AppIntent {
    static let title: LocalizedStringResource = "Mark Claim as Paid Back"
    static let description = IntentDescription("Records the money you got back for an expense marked To claim.")

    @Parameter(title: "Expense") var record: RecordEntity
    @Parameter(title: "Amount", description: "Leave it empty if you got all of it back.") var amount: Double?
    @Parameter(title: "Account") var account: AccountEntity?
    static var parameterSummary: some ParameterSummary { Summary("Mark \(\.$record) as paid back") { \.$amount; \.$account } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        guard let expense = store.db.transaction(record.id), expense.claim == .pending else {
            throw IntentProblem(localizedStringResource: "Choose an expense marked To claim.")
        }
        let value = try amount.map { try Recorder.money($0) } ?? expense.net
        store.change { $0.settleClaim(expense.id, received: value, to: account?.id ?? expense.accountID, shortfall: .recordExpense) }
        store.flush()
        return .result(dialog: "Recorded \(value.money(expense.currency)) received for the claim.")
    }
}

struct MatchBalanceIntent: AppIntent {
    static let title: LocalizedStringResource = "Correct Balance"
    static let description = IntentDescription("Corrects an account to its actual balance by recording the difference. Use a negative number for money you owe.")

    @Parameter(title: "Account") var account: AccountEntity
    @Parameter(title: "Actual balance") var balance: Double
    @Parameter(title: "Count the difference as income/expense", default: false) var count: Bool
    static var parameterSummary: some ParameterSummary { Summary("Set the balance of \(\.$account) to \(\.$balance)") { \.$count } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard balance.isFinite, abs(balance) < 1e12 else { throw IntentProblem(localizedStringResource: "That balance is too large.") }
        let store = Store.shared, value = Decimal(balance).rounded(2)
        store.change { $0.reconcile(account.id, actual: value, countInStats: count) }
        store.flush()
        return .result(dialog: "\(account.name): \(value.money(account.currency))")
    }
}

// MARK: Asking

struct GetTotalIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Total"
    static let description = IntentDescription("Gives your spending, income or balance left for a period.")

    @Parameter(title: "What to get", default: .expense) var figure: FigureChoice
    @Parameter(title: "Period", default: .month) var span: SpanChoice
    @Parameter(title: "From") var from: Date?
    @Parameter(title: "To") var to: Date?
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Tag") var tag: String?
    @Parameter(title: "Ledger", description: "Leave it empty to use the ledger that is open in iRich.") var ledger: LedgerEntity?

    static var parameterSummary: some ParameterSummary {
        When(\GetTotalIntent.$span, .equalTo, SpanChoice.custom) {
            Summary("Get \(\.$figure) for \(\.$span)") { \.$from; \.$to; \.$category; \.$account; \.$payee; \.$tag; \.$ledger }
        } otherwise: {
            Summary("Get \(\.$figure) for \(\.$span)") { \.$category; \.$account; \.$payee; \.$tag; \.$ledger }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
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

enum BudgetPeriod: String, AppEnum {
    case week, month, year
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Budget period"
    static let caseDisplayRepresentations: [BudgetPeriod: DisplayRepresentation] = [.week: "Weekly", .month: "Monthly", .year: "Yearly"]
    var unit: PeriodUnit { PeriodUnit(rawValue: rawValue)! }
}

enum BudgetFigure: String, AppEnum {
    case left, spent, limit, percent
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to get"
    static let caseDisplayRepresentations: [BudgetFigure: DisplayRepresentation] = [.left: "Budget left", .spent: "Spent", .limit: "Limit", .percent: "Percent used"]
}

struct GetBudgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Budget Left"
    static let description = IntentDescription("Gives what is left of a budget, for everything or for one category. It can also give what you spent, the limit or the percent used.")

    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Period", default: .month) var period: BudgetPeriod
    @Parameter(title: "What to get", default: .left) var figure: BudgetFigure
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    static var parameterSummary: some ParameterSummary { Summary("Get the budget left for \(\.$category)") { \.$period; \.$figure; \.$ledger } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let db = Store.shared.db, book = ledger?.id ?? db.settings.defaultLedgerID
        guard let budget = db.budgets.first(where: { $0.ledgerID == book && $0.categoryID == category?.id && $0.period == period.unit }) else {
            throw IntentProblem(localizedStringResource: "There is no budget for that yet.")
        }
        let status = db.budgetStatus(budget)
        if figure == .percent { return .result(value: (status.fraction * 100).rounded(), dialog: "\(status.fraction.formatted(.percent.precision(.fractionLength(0))))") }
        let value = figure == .left ? status.remaining : figure == .spent ? status.spent : status.limit
        return .result(value: value.double, dialog: "\(value.money(db.settings.baseCurrency))")
    }
}

struct SetBudgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Budget"
    static let description = IntentDescription("Adds a budget, or changes the limit of one you have.")

    @Parameter(title: "Limit") var amount: Double
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Period", default: .month) var period: BudgetPeriod
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    static var parameterSummary: some ParameterSummary { Summary("Set the budget for \(\.$category) to \(\.$amount)") { \.$period; \.$ledger } }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared, limit = try Recorder.money(amount), book = ledger?.id ?? store.db.settings.defaultLedgerID
        if let kind = store.db.category(category?.id)?.kind, kind != .expense { throw IntentProblem(localizedStringResource: "Choose an expense category.") }
        store.change { db in
            if let i = db.budgets.firstIndex(where: { $0.ledgerID == book && $0.categoryID == category?.id && $0.period == period.unit }) {
                db.budgets[i].amount = limit
            } else { db.budgets.append(Budget(ledgerID: book, categoryID: category?.id, period: period.unit, amount: limit, startDate: Date())) }
        }
        store.flush()
        return .result(dialog: "Budget set to \(limit.money(store.db.settings.baseCurrency)).")
    }
}

/// Text that fits a notification, a message or a journal entry.
struct GetSummaryIntent: AppIntent {
    static let title: LocalizedStringResource = "Get Summary"
    static let description = IntentDescription("Writes a short summary of a period, ready for a notification, a message or a note.")

    @Parameter(title: "Period", default: .day) var span: SpanChoice
    @Parameter(title: "From") var from: Date?
    @Parameter(title: "To") var to: Date?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    static var parameterSummary: some ParameterSummary {
        When(\GetSummaryIntent.$span, .equalTo, SpanChoice.custom) {
            Summary("Get a summary of \(\.$span)") { \.$from; \.$to; \.$ledger }
        } otherwise: {
            Summary("Get a summary of \(\.$span)") { \.$ledger }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let db = Store.shared.db, base = db.settings.baseCurrency, book = ledger?.id ?? db.settings.defaultLedgerID
        let entries = db.entries(ledgerID: book, in: span.interval(db.periods, from: from, to: to))
        let totals = db.totals(entries)
        var lines = [String(localized: "Spent \(totals.expense.money(base))"), String(localized: "Income \(totals.income.money(base))")]
        let top = db.slices(entries, income: false, by: .category).filter { $0.amount > 0 }.prefix(3)
        if !top.isEmpty { lines.append(top.map { "\($0.name) \($0.amount.money(base))" }.joined(separator: ", ")) }
        if let budget = db.budgets.first(where: { $0.ledgerID == book && $0.categoryID == nil && $0.period == .month }) {
            lines.append(String(localized: "Left in this month's budget: \(db.budgetStatus(budget).remaining.money(base))"))
        }
        let text = lines.joined(separator: "\n")
        return .result(value: text, dialog: "\(text)")
    }
}

// MARK: Files and settings

enum ExportFormat: String, AppEnum {
    case excel, csv
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Format"
    static let caseDisplayRepresentations: [ExportFormat: DisplayRepresentation] = [.excel: "Excel", .csv: "CSV"]
}

enum ExportApp: String, AppEnum {
    case iRich, iCost, moneyManager, qianji, signed
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "App"
    static let caseDisplayRepresentations: [ExportApp: DisplayRepresentation] = [.iRich: "iRich", .iCost: "iCost", .moneyManager: "Money Manager", .qianji: "Qianji", .signed: "Other apps"]
}

struct ExportRecordsIntent: AppIntent {
    static let title: LocalizedStringResource = "Export Records"
    static let description = IntentDescription("Makes an Excel or CSV file that you can save, mail or send with the next action.")

    @Parameter(title: "Period", default: .month) var span: SpanChoice
    @Parameter(title: "Format", default: .excel) var format: ExportFormat
    @Parameter(title: "Made for", description: "The app that will read the file.", default: .iRich) var app: ExportApp
    @Parameter(title: "From") var from: Date?
    @Parameter(title: "To") var to: Date?
    @Parameter(title: "Ledger", description: "Leave it empty to include every ledger.") var ledger: LedgerEntity?
    @Parameter(title: "Records", description: "Records from Find Record. They replace the period and ledger.") var records: [RecordEntity]?
    static var parameterSummary: some ParameterSummary {
        When(\ExportRecordsIntent.$span, .equalTo, SpanChoice.custom) {
            Summary("Export \(\.$span) as \(\.$format)") { \.$app; \.$from; \.$to; \.$ledger; \.$records }
        } otherwise: {
            Summary("Export \(\.$span) as \(\.$format)") { \.$app; \.$ledger; \.$records }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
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
        let made = db.exportFile(list, for: ExportTarget(rawValue: app.rawValue) ?? .iRich, excel: format == .excel)
        let types = ["xlsx": UTType(filenameExtension: "xlsx") ?? .spreadsheet, "tsv": .tabSeparatedText, "csv": .commaSeparatedText]
        let file = IntentFile(data: made.data, filename: "iRich-\(Store.stamp("yyyy-MM-dd")).\(made.fileExtension)", type: types[made.fileExtension])
        return .result(value: file)
    }
}

struct MakeBackupIntent: AppIntent {
    static let title: LocalizedStringResource = "Make Backup File"
    static let description = IntentDescription("Makes a full backup file. Follow it with Save File to keep it in iCloud Drive. The file isn't encrypted.")

    @Parameter(title: "Include photos", default: true) var photos: Bool
    static var parameterSummary: some ParameterSummary { Summary("Make a backup file") { \.$photos } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<IntentFile> {
        let db = Store.shared.db, photos = photos
        let data = try await Task.detached { try Backup(database: db, withPhotos: photos).data() }.value
        return .result(value: IntentFile(data: data, filename: "iRich-\(Store.stamp("yyyy-MM-dd-HHmm")).irich", type: .data))
    }
}

struct SwitchLedgerIntent: AppIntent {
    static let title: LocalizedStringResource = "Switch Ledger"
    static let description = IntentDescription("Changes which ledger is open and gets new records. Use it in an automation, such as when you arrive at work.")

    @Parameter(title: "Ledger") var ledger: LedgerEntity
    static var parameterSummary: some ParameterSummary { Summary("Switch to \(\.$ledger)") }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        guard store.db.ledger(ledger.id) != nil else { throw IntentProblem(localizedStringResource: "That ledger no longer exists.") }
        store.change { $0.settings.defaultLedgerID = ledger.id }
        store.flush()
        return .result(dialog: "iRich now uses \(ledger.name).")
    }
}

struct SyncIntent: AppIntent {
    static let title: LocalizedStringResource = "Sync iRich"
    static let description = IntentDescription("Sends and fetches changes through your sync folder, without opening iRich.")

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard SyncFolder.url != nil else { throw IntentProblem(localizedStringResource: "Choose a sync folder in iRich first.") }
        await Store.shared.sync()
        if let problem = Store.shared.syncProblem { return .result(dialog: "\(problem)") }
        return .result(dialog: "iRich is up to date.")
    }
}
