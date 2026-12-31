import AppIntents
import IRichCore

// MARK: Finding things by name, so a shortcut can use them in the next step

enum CategoryKindChoice: String, AppEnum {
    case any, expense, income
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Category type"
    static let caseDisplayRepresentations: [CategoryKindChoice: DisplayRepresentation] = [.any: "Any", .expense: "Expense", .income: "Income"]
    var kinds: [CategoryKind] { self == .any ? CategoryKind.allCases : self == .expense ? [.expense] : [.income] }
}

/// Gives a category picked from a list to the next action. The ledger, type and main category shorten the list.
struct FindCategoryIntent: AppIntent {
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Find Category"
    static let description = IntentDescription("Lets you pick a category from a list, so the next action can use it.")

    @Parameter(title: "Category", optionsProvider: FoundCategories()) var category: CategoryEntity
    @Parameter(title: "Ledger", description: "Leave it empty to use the ledger that is open in iRich.") var ledger: LedgerEntity?
    @Parameter(title: "Type", default: .expense) var kind: CategoryKindChoice
    @Parameter(title: "Main category", optionsProvider: MainCategories()) var group: CategoryEntity?
    static var parameterSummary: some ParameterSummary { Summary("Find the category \(\.$category)") { \.$ledger; \.$kind; \.$group } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<CategoryEntity> & ProvidesDialog {
        .result(value: category, dialog: "\(category.name)")
    }
}

/// Gives an account picked from a list to the next action, with its currency and balance in the reply.
struct FindAccountIntent: AppIntent {
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Find Account"
    static let description = IntentDescription("Lets you pick an account from a list, so the next action can use it.")

    @Parameter(title: "Account") var account: AccountEntity
    @Parameter(title: "Ledger", description: "Leave it empty to use the ledger that is open in iRich.") var ledger: LedgerEntity?
    @Parameter(title: "Currency", description: "Shows only accounts in this currency.") var currency: CurrencyEntity?
    static var parameterSummary: some ParameterSummary { Summary("Find the account \(\.$account)") { \.$ledger; \.$currency } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<AccountEntity> & ProvidesDialog {
        let db = Store.shared.db
        guard let found = db.account(account.id) else { throw IntentProblem(localizedStringResource: "That account no longer exists.") }
        let balance = db.balance(found.id)
        return .result(value: AccountEntity(found, balance: balance, credit: db.creditStatus(found.id)), dialog: "\(found.name), \(found.currency), \(balance.money(found.currency))")
    }
}

/// A currency, found by its code or its name. Currencies in use come first.
struct CurrencyEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Currency"
    static let defaultQuery = CurrencyQuery()
    var id: String
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(id) · \(name)") }
}

struct CurrencyQuery: EntityStringQuery {
    @IntentParameterDependency<FindIntent>(\.$nameContains) var searchingName

    @MainActor private func all() -> [CurrencyEntity] {
        let db = Store.shared.db
        let inUse = Set([db.settings.baseCurrency] + db.accounts.map(\.currency))
        return Locale.commonISOCurrencyCodes.map { code in
            (code, Locale.current.localizedString(forCurrencyCode: code) ?? code)
        }
        .sorted { (inUse.contains($0.0) ? 0 : 1, $0.0) < (inUse.contains($1.0) ? 0 : 1, $1.0) }
        .map { CurrencyEntity(id: $0.0, name: $0.1) }
    }
    @MainActor private func shown() -> [CurrencyEntity] {
        let part: String? = searchingName?.nameContains
        return all().filter { Matches.has("\($0.id) \($0.name)", part) }
    }
    func entities(for ids: [String]) async throws -> [CurrencyEntity] { await all().filter { ids.contains($0.id) } }
    func entities(matching text: String) async throws -> [CurrencyEntity] {
        await all().filter { $0.id.localizedCaseInsensitiveContains(text) || $0.name.localizedCaseInsensitiveContains(text) }
    }
    func suggestedEntities() async throws -> [CurrencyEntity] { Array(await shown().prefix(12)) }
}

/// Finds a currency by its code, such as USD, or its name, such as Dollar, and gives the code to the next action.
struct FindCurrencyIntent: AppIntent {
    static let isDiscoverable = false
    static let title: LocalizedStringResource = "Find Currency"
    static let description = IntentDescription("Finds a currency by its code or name, such as USD or Dollar, so the next action can use it.")

    @Parameter(title: "Currency") var currency: CurrencyEntity
    static var parameterSummary: some ParameterSummary { Summary("Find the currency \(\.$currency)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let db = Store.shared.db
        let rate = db.settings.rates[currency.id].map { "\($0)" }
        let line = rate.map { "\(currency.id) · \(currency.name), 1 \(currency.id) = \($0) \(db.settings.baseCurrency)" } ?? "\(currency.id) · \(currency.name)"
        return .result(value: currency.id, dialog: "\(line)")
    }
}
