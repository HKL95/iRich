import AppIntents
import IRichCore

/// The user's own words with the figures filled in, or the usual reply.
private func worded(_ own: String?, _ usual: String, _ values: [String: String]) -> IntentDialog {
    var text = own?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
    if text.isEmpty { return "\(usual)" }
    for (key, value) in values { text = text.replacingOccurrences(of: "{\(key)}", with: value) }
    return "\(text)"
}

// MARK: Budgets

enum BudgetCheck: String, AppEnum {
    case left, spent, percent, perDay, daysLeft, overPace
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to get"
    static let caseDisplayRepresentations: [BudgetCheck: DisplayRepresentation] = [
        .left: "Budget left", .spent: "Spent", .percent: "Percent used", .perDay: "Safe to spend a day", .daysLeft: "Days left",
        .overPace: "Spending ahead of time (1 or 0)",
    ]
}

struct CheckBudgetIntent: AppIntent {
    static let title: LocalizedStringResource = "Check Budget"
    static let description = IntentDescription("Gives a budget figure as a number, for If actions and notifications, with a reply in your own words.")

    @Parameter(title: "What to get", default: .left) var what: BudgetCheck
    @Parameter(title: "Budget period", default: .month) var period: BudgetPeriod
    @Parameter(title: "Category", optionsProvider: CheckCategories()) var category: CategoryEntity?
    @Parameter(title: "Ledger") var ledger: LedgerEntity?
    @Parameter(title: "Reply message", description: "You can use {left}, {spent}, {limit}, {percent}, {perday} and {days}.") var message: String?

    static var parameterSummary: some ParameterSummary {
        Summary("Check \(\.$what)") { \.$period; \.$category; \.$ledger; \.$message }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let db = Store.shared.db, book = ledger?.id ?? db.settings.defaultLedgerID, base = db.settings.baseCurrency
        guard let budget = db.budgets.first(where: { $0.ledgerID == book && $0.categoryID == category?.id && $0.period == period.unit }) else {
            throw IntentProblem(localizedStringResource: "There is no budget for that yet.")
        }
        let status = db.budgetStatus(budget), perDay = status.perDay() ?? 0, days = status.daysLeft() ?? 0
        let percent = status.fraction.formatted(.percent.precision(.fractionLength(0)))
        let value: Double
        let usual: String
        switch what {
        case .left: (value, usual) = (status.remaining.double, status.remaining.money(base))
        case .spent: (value, usual) = (status.spent.double, status.spent.money(base))
        case .percent: (value, usual) = ((status.fraction * 100).rounded(), percent)
        case .perDay: (value, usual) = (perDay.double, perDay.money(base))
        case .daysLeft: (value, usual) = (Double(days), String(days))
        case .overPace: (value, usual) = status.isOverPace() ? (1, String(localized: "Yes")) : (0, String(localized: "No"))
        }
        let words = ["left": status.remaining.money(base), "spent": status.spent.money(base), "limit": status.limit.money(base),
                     "percent": percent, "perday": perDay.money(base), "days": String(days)]
        return .result(value: value, dialog: worded(message, usual, words))
    }
}

struct CheckCategories: DynamicOptionsProvider {
    @IntentParameterDependency<CheckBudgetIntent>(\.$ledger) var byLedger
    @MainActor func results() async throws -> [CategoryEntity] {
        let ledger: LedgerEntity? = byLedger?.ledger
        return categoryChoices([.expense], ledger: ledger)
    }
}

// MARK: Savings

struct GoalEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Savings goal"
    static let defaultQuery = GoalQuery()
    var id: UUID
    var name: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct GoalQuery: EntityQuery {
    @MainActor private func all() -> [GoalEntity] {
        Store.shared.db.savings.filter { $0.archived != true }.map { GoalEntity(id: $0.id, name: $0.name) }
    }
    func entities(for ids: [UUID]) async throws -> [GoalEntity] { await all().filter { ids.contains($0.id) } }
    func suggestedEntities() async throws -> [GoalEntity] { await all() }
}

enum SavingsChoice: String, AppEnum {
    case putIn, takeOut, nextStep, progress
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "What to do"
    static let caseDisplayRepresentations: [SavingsChoice: DisplayRepresentation] = [
        .putIn: "Put money in", .takeOut: "Take money out", .nextStep: "Save the next step", .progress: "Check progress",
    ]
}

struct SavingsGoalIntent: AppIntent {
    static let title: LocalizedStringResource = "Savings"
    static let description = IntentDescription("Puts money into a savings goal, takes it out, ticks off the next step or tells you how far you are.")

    @Parameter(title: "What to do", default: .putIn) var action: SavingsChoice
    @Parameter(title: "Savings goal") var goal: GoalEntity
    @Parameter(title: "Amount") var amount: Double?
    @Parameter(title: "Question to ask") var ask: String?
    @Parameter(title: "Account", description: "Records a transfer between this account and the goal's account.") var account: AccountEntity?
    @Parameter(title: "Reply message", description: "You can use {goal}, {saved}, {target}, {left} and {percent}.") var message: String?

    static var parameterSummary: some ParameterSummary {
        Switch(\SavingsGoalIntent.$action) {
            Case(SavingsChoice.progress) { Summary("\(\.$action) of \(\.$goal)") { \.$message } }
            Case(SavingsChoice.nextStep) { Summary("\(\.$action) of \(\.$goal)") { \.$account; \.$message } }
            DefaultCase { Summary("\(\.$action): \(\.$amount) for \(\.$goal)") { \.$account; \.$ask; \.$message } }
        }
    }

    @MainActor
    func perform() async throws -> some IntentResult & ReturnsValue<Double> & ProvidesDialog {
        let store = Store.shared
        guard let found = store.db.savings.first(where: { $0.id == goal.id }) else { throw IntentProblem(localizedStringResource: "That goal no longer exists.") }
        let from = account?.id
        switch action {
        case .progress: break
        case .nextStep:
            guard let step = found.pace(store.db.periods).nextStep else { throw IntentProblem(localizedStringResource: "That goal has no step left to save.") }
            let value = found.planned[step]
            store.change { $0.deposit(value, to: found.id, step: step, from: from) }
        case .putIn, .takeOut:
            guard let amount else { throw $amount.needsValueError(question(ask, "How much?")) }
            let value = try Recorder.money(amount)
            if action == .takeOut {
                guard value <= found.saved else { throw IntentProblem(localizedStringResource: "The goal doesn't hold that much.") }
                store.change { $0.withdraw(value, from: found.id, to: from, date: Date(), note: "") }
            } else {
                store.change { $0.deposit(value, to: found.id, step: nil, from: from, date: Date(), note: "") }
            }
        }
        store.flush()
        let now = store.db.savings.first { $0.id == found.id } ?? found
        let percent = now.fraction.formatted(.percent.precision(.fractionLength(0)))
        let usual = "\(now.name): \(now.saved.money(now.currency)) / \(now.target.money(now.currency)) (\(percent))"
        let words = ["goal": now.name, "saved": now.saved.money(now.currency), "target": now.target.money(now.currency),
                     "left": max(0, now.target - now.saved).money(now.currency), "percent": percent]
        return .result(value: now.saved.double, dialog: worded(message, usual, words))
    }
}
