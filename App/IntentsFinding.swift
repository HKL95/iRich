import AppIntents
import IRichCore

// MARK: Finding things by name, so a shortcut can use them in the next step

enum CategoryKindChoice: String, AppEnum {
    case any, expense, income
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Category type"
    static let caseDisplayRepresentations: [CategoryKindChoice: DisplayRepresentation] = [.any: "Any", .expense: "Expense", .income: "Income"]
}

/// Finds a category by its name, or the name of its main category, and gives it to the next action.
struct FindCategoryIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Category"
    static let description = IntentDescription("Finds a category by its name, such as Food or Groceries, so the next action can use it.")

    @Parameter(title: "Name") var text: String
    @Parameter(title: "Type", default: .any) var kind: CategoryKindChoice
    static var parameterSummary: some ParameterSummary { Summary("Find the category \(\.$text)") { \.$kind } }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<CategoryEntity> & ProvidesDialog {
        let db = Store.shared.db
        let kinds: [CategoryKind] = kind == .any ? CategoryKind.allCases : kind == .expense ? [.expense] : [.income]
        let found = CategoryKind.allCases.filter(kinds.contains).flatMap { k in db.topCategories(k).flatMap { [$0] + db.children(of: $0.id) } }
            .filter { $0.name.localizedCaseInsensitiveContains(text) || db.categoryPath($0.id).localizedCaseInsensitiveContains(text) }
        // An exact name wins over a part of one.
        guard let best = found.first(where: { $0.name.caseInsensitiveCompare(text) == .orderedSame }) ?? found.first else {
            throw IntentProblem(localizedStringResource: "No category is called \(text).")
        }
        let entity = CategoryEntity(id: best.id, name: db.categoryPath(best.id))
        return .result(value: entity, dialog: "\(entity.name)")
    }
}

/// Finds an account by its name and gives it to the next action, with its currency and balance in the reply.
struct FindAccountIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Account"
    static let description = IntentDescription("Finds an account by its name, so the next action can use it.")

    @Parameter(title: "Name") var text: String
    static var parameterSummary: some ParameterSummary { Summary("Find the account \(\.$text)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<AccountEntity> & ProvidesDialog {
        let db = Store.shared.db, balances = db.balances()
        let found = db.accounts.filter { !$0.archived && $0.name.localizedCaseInsensitiveContains(text) }.sorted { $0.order < $1.order }
        guard let best = found.first(where: { $0.name.caseInsensitiveCompare(text) == .orderedSame }) ?? found.first else {
            throw IntentProblem(localizedStringResource: "No account is called \(text).")
        }
        let entity = AccountEntity(best, balance: balances[best.id] ?? 0, credit: db.creditStatus(best.id))
        return .result(value: entity, dialog: "\(best.name), \(best.currency), \((balances[best.id] ?? 0).money(best.currency))")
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
    @MainActor private func all() -> [CurrencyEntity] {
        let db = Store.shared.db
        let inUse = Set([db.settings.baseCurrency] + db.accounts.map(\.currency))
        return Locale.commonISOCurrencyCodes.map { code in
            (code, Locale.current.localizedString(forCurrencyCode: code) ?? code)
        }
        .sorted { (inUse.contains($0.0) ? 0 : 1, $0.0) < (inUse.contains($1.0) ? 0 : 1, $1.0) }
        .map { CurrencyEntity(id: $0.0, name: $0.1) }
    }
    func entities(for ids: [String]) async throws -> [CurrencyEntity] { await all().filter { ids.contains($0.id) } }
    func entities(matching text: String) async throws -> [CurrencyEntity] {
        await all().filter { $0.id.localizedCaseInsensitiveContains(text) || $0.name.localizedCaseInsensitiveContains(text) }
    }
    func suggestedEntities() async throws -> [CurrencyEntity] { Array(await all().prefix(12)) }
}

/// Finds a currency by its code, such as USD, or its name, such as Dollar, and gives the code to the next action.
struct FindCurrencyIntent: AppIntent {
    static let title: LocalizedStringResource = "Find Currency"
    static let description = IntentDescription("Finds a currency by its code or name, such as USD or Dollar, so the next action can use it.")

    @Parameter(title: "Currency") var currency: CurrencyEntity?
    static var parameterSummary: some ParameterSummary { Summary("Find the currency \(\.$currency)") }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        guard let currency else { throw IntentProblem(localizedStringResource: "Choose a currency.") }
        let db = Store.shared.db
        let rate = db.settings.rates[currency.id].map { "\($0)" }
        let line = rate.map { "\(currency.id) · \(currency.name), 1 \(currency.id) = \($0) \(db.settings.baseCurrency)" } ?? "\(currency.id) · \(currency.name)"
        return .result(value: currency.id, dialog: "\(line)")
    }
}
