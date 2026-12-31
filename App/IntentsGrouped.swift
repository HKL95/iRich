import AppIntents
import IRichCore
import UniformTypeIdentifiers

// One action for each job. The single-purpose actions they replace still run in shortcuts already made.

// MARK: Questions and replies the user can write

/// The dialog to ask with: the user's own question when there is one.
func question(_ own: String?, _ usual: LocalizedStringResource) -> IntentDialog {
    let text = own?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    return text.isEmpty ? IntentDialog(usual) : "\(text)"
}

/// The reply the user wrote, with {amount}, {category}, {account} and {payee} filled in. Without one, the usual reply.
func reply(_ own: String?, _ record: RecordEntity?, _ usual: IntentDialog) -> IntentDialog {
    guard let own, !own.trimmingCharacters(in: .whitespaces).isEmpty, let record else { return usual }
    var text = own
    for (key, value) in [("{amount}", Decimal(record.amount).rounded(2).money(record.currency)), ("{category}", record.category), ("{account}", record.account), ("{payee}", record.payee)] {
        text = text.replacingOccurrences(of: key, with: value)
    }
    return "\(text)"
}

enum AskField: String, AppEnum {
    case category, account, payee, note
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Also ask for"
    static let caseDisplayRepresentations: [AskField: DisplayRepresentation] = [.category: "Category", .account: "Account", .payee: "Payee", .note: "Note"]
}

// MARK: Record from text or a picture

enum SmartSource: String, AppEnum {
    case text, picture
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "From"
    static let caseDisplayRepresentations: [SmartSource: DisplayRepresentation] = [.text: "Text", .picture: "Picture"]
}

struct SmartCategories: DynamicOptionsProvider {
    @IntentParameterDependency<SmartRecordIntent>(\.$ledger) var byLedger
    @MainActor func results() async throws -> [CategoryEntity] {
        let ledger: LedgerEntity? = byLedger?.ledger
        return categoryChoices(CategoryKind.allCases, ledger: ledger)
    }
}

struct SmartRecordIntent: AppIntent {
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "Smart Record"
    static let description = IntentDescription("Reads a sentence, a bank message, a receipt or a payment screenshot and records it.")

    @Parameter(title: "From", default: .text) var source: SmartSource
    @Parameter(title: "Text") var text: String?
    @Parameter(title: "Picture", supportedContentTypes: [.image]) var picture: IntentFile?
    @Parameter(title: "Question to ask") var ask: String?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Category", optionsProvider: SmartCategories()) var category: CategoryEntity?
    @Parameter(title: "Tags") var tags: [String]?
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Reply message", description: "You can use {amount}, {category}, {account} and {payee}.") var message: String?
    @Parameter(title: "How to save", default: .save) var saving: SaveChoice

    static var parameterSummary: some ParameterSummary {
        When(\SmartRecordIntent.$source, .equalTo, SmartSource.picture) {
            Summary("Record from \(\.$source) \(\.$picture)") { \.$ledger; \.$account; \.$category; \.$tags; \.$date; \.$message; \.$saving }
        } otherwise: {
            Summary("Record from \(\.$source) \(\.$text)") { \.$ask; \.$ledger; \.$account; \.$category; \.$tags; \.$date; \.$message; \.$saving }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<RecordEntity?> & ProvidesDialog {
        let store = Store.shared
        var found: Transaction?
        var photo: Data?
        if source == .picture {
            guard let picture else { throw $picture.needsValueError(question(ask, "Which picture?")) }
            photo = picture.data
            found = SmartEntry.parseReceipt(await TextReader.lines(in: picture.data), in: store.db)
        } else {
            guard let text, !text.isEmpty else { throw $text.needsValueError(question(ask, "What should I record?")) }
            found = SmartEntry.parse(text, in: store.db)
        }
        guard var t = found else { throw IntentProblem(localizedStringResource: "No amount was found, so nothing was recorded.") }
        if let ledger { t.ledgerID = ledger.id }
        if let account { t.accountID = account.id; t.currency = store.db.account(account.id)?.currency ?? t.currency }
        if let chosen = store.db.category(category?.id), chosen.kind.rawValue == t.kind.rawValue { t.categoryID = chosen.id }
        if let tags { t.tags = Recorder.tidy(t.tags + tags) }
        if let date { t.date = date }
        if let photo, let saved = store.addPhoto(photo) { t.photos = [saved] }
        let done = try await finish(t, saving)
        return .result(value: done.record, dialog: reply(message, done.record, done.dialog))
    }
}

// MARK: Find

enum FindChoice: String, AppEnum {
    case account, category, currency
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to find"
    static let caseDisplayRepresentations: [FindChoice: DisplayRepresentation] = [.account: "Account", .category: "Category", .currency: "Currency"]
}

struct FindIntentCategories: DynamicOptionsProvider {
    @IntentParameterDependency<FindIntent>(\.$kind) var byKind
    @IntentParameterDependency<FindIntent>(\.$ledger) var byLedger
    @IntentParameterDependency<FindIntent>(\.$group) var byGroup
    @IntentParameterDependency<FindIntent>(\.$nameContains) var byName

    @MainActor func results() async throws -> [CategoryEntity] {
        let kind: CategoryKindChoice = byKind?.kind ?? .any
        let ledger: LedgerEntity? = byLedger?.ledger
        let group: CategoryEntity? = byGroup?.group
        let name: String? = byName?.nameContains
        return Matches.categories(kind.kinds, ledger: ledger, under: group, name: name)
    }
}

struct FindMainCategories: DynamicOptionsProvider {
    @IntentParameterDependency<FindIntent>(\.$kind) var byKind
    @IntentParameterDependency<FindIntent>(\.$ledger) var byLedger

    @MainActor func results() async throws -> [CategoryEntity] {
        let kind: CategoryKindChoice = byKind?.kind ?? .any
        let ledger: LedgerEntity? = byLedger?.ledger
        let db = Store.shared.db, book = ledger?.id ?? db.settings.defaultLedgerID
        return kind.kinds.flatMap { db.topCategories($0, in: book) }.map { CategoryEntity(id: $0.id, name: $0.name) }
    }
}

/// The account types in use, such as Bank or E-wallet, and the user's own types.
struct AccountTypeChoices: DynamicOptionsProvider {
    @MainActor func results() async throws -> [String] {
        Set(Store.shared.db.accounts.filter { !$0.archived }.map(Matches.type)).sorted()
    }
}

/// What the filters of Find leave.
@MainActor enum Matches {
    static func type(_ account: Account) -> String { account.group.isEmpty ? account.type.title : account.group }

    static func has(_ text: String, _ part: String?) -> Bool {
        let part = part?.trimmingCharacters(in: .whitespaces) ?? ""
        return part.isEmpty || text.localizedCaseInsensitiveContains(part)
    }

    static func accounts(ledger: LedgerEntity?, currency: CurrencyEntity?, type: String?, name: String?) -> [Account] {
        let db = Store.shared.db
        return ShortcutAdvisor.accounts(in: ledger?.id ?? db.settings.defaultLedgerID, db)
            .filter { (currency == nil || $0.currency == currency?.id) && (type == nil || Matches.type($0) == type) && has($0.name, name) }
            .sorted { $0.order < $1.order }
    }

    static func categories(_ kinds: [CategoryKind], ledger: LedgerEntity?, under group: CategoryEntity?, name: String?) -> [CategoryEntity] {
        categoryChoices(kinds, ledger: ledger, under: group).filter { has($0.name, name) }
    }
}

struct FindIntent: AppIntent {
    static let title: LocalizedStringResource = "Find"
    static let description = IntentDescription("Lets you pick an account, category or currency from a list and gives its name or code to the next action.")

    @Parameter(title: "What to find", default: .account) var what: FindChoice
    @Parameter(title: "Name contains", description: "Shows only items with this in their name. When one is left, it is chosen.") var nameContains: String?
    @Parameter(title: "Account type", optionsProvider: AccountTypeChoices()) var accountType: String?
    @Parameter(title: "Main category", optionsProvider: FindMainCategories()) var group: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Category", optionsProvider: FindIntentCategories()) var category: CategoryEntity?
    @Parameter(title: "Currency") var currency: CurrencyEntity?
    @Parameter(title: "Ledger", description: "Leave it empty to use the ledger that is open in iRich.") var ledger: LedgerEntity?
    @Parameter(title: "Category type", default: .expense) var kind: CategoryKindChoice
    @Parameter(title: "Question to ask") var ask: String?

    static var parameterSummary: some ParameterSummary {
        Switch(\FindIntent.$what) {
            Case(FindChoice.account) { Summary("Find the \(\.$what) \(\.$account)") { \.$nameContains; \.$ledger; \.$currency; \.$accountType; \.$ask } }
            Case(FindChoice.category) { Summary("Find the \(\.$what) \(\.$category)") { \.$nameContains; \.$ledger; \.$kind; \.$group; \.$ask } }
            DefaultCase { Summary("Find the \(\.$what) \(\.$currency)") { \.$nameContains; \.$ask } }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        switch what {
        case .account:
            var picked = Store.shared.db.account(account?.id)
            if picked == nil, nameContains != nil || accountType != nil {
                let left = Matches.accounts(ledger: ledger, currency: currency, type: accountType, name: nameContains)
                guard !left.isEmpty else { throw IntentProblem(localizedStringResource: "Nothing matches.") }
                if left.count == 1 { picked = left[0] }
            }
            guard let found = picked else { throw $account.needsValueError(question(ask, "Which account?")) }
            let balance = Store.shared.db.balance(found.id)
            return .result(value: found.name, dialog: "\(found.name), \(found.currency), \(balance.money(found.currency))")
        case .category:
            var picked = category
            if picked == nil, nameContains != nil || group != nil {
                let left = Matches.categories(kind.kinds, ledger: ledger, under: group, name: nameContains)
                guard !left.isEmpty else { throw IntentProblem(localizedStringResource: "Nothing matches.") }
                if left.count == 1 { picked = left[0] }
            }
            guard let found = picked else { throw $category.needsValueError(question(ask, "Which category?")) }
            return .result(value: found.name, dialog: "\(found.name)")
        case .currency:
            guard let currency else { throw $currency.needsValueError(question(ask, "Which currency?")) }
            return .result(value: currency.id, dialog: "\(currency.id) · \(currency.name)")
        }
    }
}

// MARK: Changing and deleting

enum EditChoice: String, AppEnum {
    case change, delete, deleteAll
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to do"
    static let caseDisplayRepresentations: [EditChoice: DisplayRepresentation] = [.change: "Change", .delete: "Delete", .deleteAll: "Delete all"]
}

struct EditRecordsIntent: AppIntent {
    static let title: LocalizedStringResource = "Edit Records"
    static let description = IntentDescription("Changes or deletes records. Delete all always asks first and keeps a copy under Backups.")
    static let authenticationPolicy: IntentAuthenticationPolicy = .requiresAuthentication

    @Parameter(title: "What to do", default: .change) var action: EditChoice
    @Parameter(title: "Records") var records: [RecordEntity]?
    @Parameter(title: "Amount") var amount: Double?
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Payee") var payee: String?
    @Parameter(title: "Note") var note: String?
    @Parameter(title: "Tags to add") var addTags: [String]?
    @Parameter(title: "Tags to remove") var removeTags: [String]?
    @Parameter(title: "Date") var date: Date?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Ask me first", default: true) var confirm: Bool

    static var parameterSummary: some ParameterSummary {
        Switch(\EditRecordsIntent.$action) {
            Case(EditChoice.delete) { Summary("\(\.$action) \(\.$records)") { \.$confirm } }
            Case(EditChoice.deleteAll) { Summary("\(\.$action) records") { \.$ledger } }
            DefaultCase {
                Summary("\(\.$action) \(\.$records)") { \.$amount; \.$category; \.$account; \.$payee; \.$note; \.$addTags; \.$removeTags; \.$date; \.$ledger }
            }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        if action == .deleteAll {
            let store = Store.shared
            let count = store.db.transactions.filter { ledger == nil || $0.ledgerID == ledger?.id }.count
            guard count > 0 else { return .result(dialog: "There are no records to delete.") }
            // Always asks, so an automation can't empty iRich by mistake.
            if let ledger { try await requestConfirmation(dialog: "Delete all \(count) records in \(ledger.name)?") }
            else { try await requestConfirmation(dialog: "Delete all \(count) records in iRich?") }
            let deleted = try store.deleteAllRecords(in: ledger?.id)
            return .result(dialog: "Records deleted: \(deleted). To undo it, restore the copy in iRich under More, Backups.")
        }
        guard let records, !records.isEmpty else { throw $records.needsValueError("Which records?") }
        if action == .delete {
            let store = Store.shared
            let ids = Set(records.map(\.id)).filter { store.db.transaction($0) != nil }
            if confirm, !ids.isEmpty { try await requestConfirmation(dialog: "Delete \(ids.count) records?") }
            store.change { $0.delete(ids) }
            store.flush()
            return .result(dialog: "Records deleted: \(ids.count)")
        }
        let changed = try Changes.apply(to: records, amount: amount, category: category, account: account, payee: payee, note: note,
                                        addTags: addTags, removeTags: removeTags, date: date, ledger: ledger)
        return .result(dialog: "Records changed: \(changed.count)")
    }
}

/// Changes made by Edit Records and Change Records.
@MainActor enum Changes {
    static func apply(to records: [RecordEntity], amount: Double?, category: CategoryEntity?, account: AccountEntity?, payee: String?, note: String?,
                      addTags: [String]?, removeTags: [String]?, date: Date?, ledger: LedgerEntity?) throws -> [Transaction] {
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
        return changed
    }
}

// MARK: Setting a figure

enum SetChoice: String, AppEnum {
    case budget, balance
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to set"
    static let caseDisplayRepresentations: [SetChoice: DisplayRepresentation] = [.budget: "Budget limit", .balance: "Account balance"]
}

struct SetAmountIntent: AppIntent {
    static let title: LocalizedStringResource = "Set Amount"
    static let description = IntentDescription("Sets a budget limit, or corrects an account to its actual balance.")

    @Parameter(title: "What to set", default: .budget) var what: SetChoice
    @Parameter(title: "Amount") var amount: Double?
    @Parameter(title: "Question to ask") var ask: String?
    @Parameter(title: "Category") var category: CategoryEntity?
    @Parameter(title: "Budget period", default: .month) var period: BudgetPeriod
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Account") var account: AccountEntity?
    @Parameter(title: "Count the difference as income/expense", default: false) var count: Bool

    static var parameterSummary: some ParameterSummary {
        When(\SetAmountIntent.$what, .equalTo, SetChoice.balance) {
            Summary("Set the \(\.$what) of \(\.$account) to \(\.$amount)") { \.$ask; \.$count }
        } otherwise: {
            Summary("Set the \(\.$what) to \(\.$amount)") { \.$category; \.$period; \.$ledger; \.$ask }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        guard let amount else { throw $amount.needsValueError(question(ask, "How much?")) }
        let store = Store.shared
        if what == .balance {
            guard let account else { throw $account.needsValueError("Which account?") }
            guard amount.isFinite, abs(amount) < 1e12 else { throw IntentProblem(localizedStringResource: "That balance is too large.") }
            let value = Decimal(amount).rounded(2)
            store.change { $0.reconcile(account.id, actual: value, countInStats: count) }
            store.flush()
            return .result(dialog: "\(account.name): \(value.money(account.currency))")
        }
        let limit = try Recorder.money(amount), book = ledger?.id ?? store.db.settings.defaultLedgerID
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

// MARK: Running iRich

enum ControlChoice: String, AppEnum {
    case open, switchLedger, sync
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to do"
    static let caseDisplayRepresentations: [ControlChoice: DisplayRepresentation] = [.open: "Open a screen", .switchLedger: "Switch ledger", .sync: "Sync"]
}

struct ControlIntent: AppIntent {
    static let supportedModes: IntentModes = [.background, .foreground(.dynamic)]
    static let title: LocalizedStringResource = "iRich Controls"
    static let description = IntentDescription("Opens a screen, switches the ledger or syncs.")

    @Parameter(title: "What to do", default: .open) var action: ControlChoice
    @Parameter(title: "Screen", default: .add) var screen: ScreenChoice
    @Parameter(title: "Ledger") var ledger: LedgerEntity?

    static var parameterSummary: some ParameterSummary {
        Switch(\ControlIntent.$action) {
            Case(ControlChoice.switchLedger) { Summary("\(\.$action) to \(\.$ledger)") }
            Case(ControlChoice.sync) { Summary("\(\.$action) iRich") }
            DefaultCase { Summary("\(\.$action): \(\.$screen)") }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ProvidesDialog {
        let store = Store.shared
        switch action {
        case .open:
            try await continueInForeground(alwaysConfirm: false)
            store.pendingLink = screen.link
            return .result(dialog: "")
        case .switchLedger:
            guard let ledger, store.db.ledger(ledger.id) != nil else { throw $ledger.needsValueError("Which ledger?") }
            store.change { $0.settings.defaultLedgerID = ledger.id }
            store.flush()
            return .result(dialog: "iRich now uses \(ledger.name).")
        case .sync:
            guard SyncFolder.url != nil else { throw IntentProblem(localizedStringResource: "Choose a sync folder in iRich first.") }
            await store.sync()
            if let problem = store.syncProblem { return .result(dialog: "\(problem)") }
            return .result(dialog: "iRich is up to date.")
        }
    }
}
