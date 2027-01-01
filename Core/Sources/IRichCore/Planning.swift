import Foundation

// How budgets and savings goals are going, and what to suggest for them.

public extension BudgetStatus {
    /// How much of the period has passed, from 0 to 1.
    func elapsed(now: Date = Date()) -> Double {
        interval.duration > 0 ? min(max(now.timeIntervalSince(interval.start) / interval.duration, 0), 1) : 1
    }

    /// Spending is ahead of the clock: more of the limit is used than of the period.
    func isOverPace(now: Date = Date()) -> Bool { spent > 0 && fraction > elapsed(now: now) }

    /// What the period ends at if spending goes on like this. nil in the first tenth, which says too little.
    func projected(now: Date = Date()) -> Decimal? {
        let part = elapsed(now: now)
        guard part >= 0.1, part < 1, spent > 0 else { return nil }
        return (spent / Decimal(part)).rounded(2)
    }
}

public struct BudgetSuggestion: Hashable, Sendable, Identifiable {
    /// nil is the whole ledger.
    public var categoryID: UUID?
    /// A month's usual spending, rounded up.
    public var amount: Decimal
    public var id: String { categoryID?.uuidString ?? "all" }
}

public struct SavingPace: Hashable, Sendable {
    /// What the plan expected to be saved by now.
    public var due: Decimal
    /// How far the goal is behind that. Zero when on track.
    public var behind: Decimal
    /// What is still to save.
    public var left: Decimal
    /// What to put aside each month to finish in time. nil when the end has passed or is unknown.
    public var monthly: Decimal?
    /// The first planned step not yet saved.
    public var nextStep: Int?
    public var end: Date?
}

public extension Database {
    /// A month's usual spending in each main category of a ledger, over the three months before this one,
    /// for categories that have no monthly budget yet. The largest come first, after the whole ledger.
    func budgetSuggestions(ledgerID: UUID, now: Date = Date()) -> [BudgetSuggestion] {
        let (entries, months) = recentSpending(ledgerID: ledgerID, now: now)
        guard months > 0 else { return [] }
        let parents = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.parentID ?? $0.id) })
        var sums: [UUID: Decimal] = [:]
        for entry in entries { if let category = entry.categoryID, let top = parents[category] { sums[top, default: 0] += entry.amount } }
        let taken = Set(budgets.filter { $0.ledgerID == ledgerID && $0.period == .month }.map { $0.categoryID })
        func round(_ total: Decimal) -> Decimal { (total / Decimal(months) / 10).rounded(0, .up) * 10 }
        var result = sums.filter { !taken.contains($0.key) && $0.value > 0 }
            .sorted { ($0.value, $0.key.uuidString) > ($1.value, $1.key.uuidString) }
            .prefix(5).map { BudgetSuggestion(categoryID: $0.key, amount: round($0.value)) }
        let total = entries.reduce(Decimal(0)) { $0 + $1.amount }
        if !taken.contains(nil), total > 0 { result.insert(BudgetSuggestion(categoryID: nil, amount: round(total)), at: 0) }
        return result
    }

    /// A month's usual spending, for the size of an emergency fund. Zero without earlier months.
    func usualMonthlySpending(ledgerID: UUID, now: Date = Date()) -> Decimal {
        let (entries, months) = recentSpending(ledgerID: ledgerID, now: now)
        return months > 0 ? (entries.reduce(Decimal(0)) { $0 + $1.amount } / Decimal(months)).rounded(2) : 0
    }

    /// Budgeted spending of up to three whole months before this one, and how many of them have any.
    private func recentSpending(ledgerID: UUID, now: Date) -> ([StatEntry], Int) {
        let p = periods, current = p.interval(.month, containing: now)
        let start = p.neighbour(.month, of: current, offset: -3).start
        let found = entries(ledgerID: ledgerID, in: DateInterval(start: start, end: current.start))
            .filter { !$0.isIncome && $0.countsInBudget && $0.date < current.start }
        return (found, Set(found.map { p.interval(.month, containing: $0.date).start }).count)
    }
}

public extension SavingGoal {
    func pace(_ p: Periods, now: Date = Date()) -> SavingPace {
        let plan = planned
        let left = max(0, target - saved)
        var due: Decimal = 0
        var end: Date?
        if mode == .flexible {
            end = endDate
            if let endDate, endDate > startDate {
                let part = min(max(now.timeIntervalSince(startDate) / endDate.timeIntervalSince(startDate), 0), 1)
                due = (amount * Decimal(part)).rounded(2)
            }
        } else if !plan.isEmpty {
            end = date(ofStep: plan.count - 1, p)
            for (step, value) in plan.enumerated() where date(ofStep: step, p) <= now { due += value }
        }
        var monthly: Decimal?
        if let end, end > now, left > 0 {
            let months = max(1, (end.timeIntervalSince(now) / (30.44 * 86400)).rounded(.up))
            monthly = (left / Decimal(months)).rounded(2, .up)
        }
        return SavingPace(due: due, behind: max(0, min(due - saved, left)), left: left, monthly: monthly,
                          nextStep: plan.indices.first { !isDone($0) }, end: end)
    }
}
