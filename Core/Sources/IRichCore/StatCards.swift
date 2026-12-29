import Foundation

// The numbers behind the newer Statistics cards.

/// One month of this year next to the same month of the year before.
public struct YearMonth: Identifiable, Hashable, Sendable {
    /// The first day of the month, in the later year.
    public var date: Date
    /// nil for months that have not come yet.
    public var now: Decimal?
    public var before: Decimal
    public var id: Date { date }
}

/// One step on the way from income to what is left.
public struct BalanceStep: Identifiable, Hashable, Sendable {
    public enum Kind: Hashable, Sendable { case income, category, rest, left }
    public var id: String
    public var kind: Kind
    public var categoryID: UUID?
    public var name: String
    public var amount: Decimal
    public var from: Decimal
    public var to: Decimal
}

/// A category's spending now and in the period before.
public struct ShapePart: Identifiable, Hashable, Sendable {
    public var id: String
    public var categoryID: UUID?
    public var name: String
    public var now: Decimal
    public var before: Decimal
}

/// A single figure about a period.
public enum StatFigure: String, CaseIterable, Sendable {
    case expense, income, balance, savings, daily, count, average, quiet
    /// Whether the figure is an amount of money.
    public var isMoney: Bool { ![.savings, .count, .quiet].contains(self) }
}

public extension Database {
    /// Income minus spending, added up through the period. Stops at today.
    func runningBalance(_ entries: [StatEntry], in interval: DateInterval, by unit: PeriodUnit, now: Date = Date()) -> [WorthPoint] {
        var sum: Decimal = 0
        return trend(entries, in: interval, by: unit).filter { $0.date <= now }.map { point in
            sum += point.income - point.expense
            return WorthPoint(date: point.date, value: sum)
        }
    }

    /// Spending in each month of the year that holds `date`, and of the year before it.
    func yearOnYear(ledgerID: UUID?, accountID: UUID? = nil, containing date: Date, now: Date = Date()) -> [YearMonth] {
        let p = periods, year = p.interval(.year, containing: date), last = p.neighbour(.year, of: year, offset: -1)
        let list = entries(ledgerID: ledgerID, accountID: accountID, in: DateInterval(start: last.start, end: year.end))
        let these = trend(list, in: year, by: .month), those = trend(list, in: last, by: .month)
        return these.enumerated().map { i, month in
            YearMonth(date: month.date, now: month.date <= now ? month.expense : nil, before: i < those.count ? those[i].expense : 0)
        }
    }

    /// The largest expenses, or income, first.
    func largest(_ entries: [StatEntry], income: Bool = false, limit: Int) -> [StatEntry] {
        Array(entries.filter { $0.isIncome == income && $0.amount > 0 }.sorted { ($0.amount, $0.date) > ($1.amount, $1.date) }.prefix(limit))
    }

    /// Income, then each large category taken off it, then what is left. Empty without income or spending.
    func balanceSteps(_ entries: [StatEntry], limit: Int = 5) -> [BalanceStep] {
        let sums = totals(entries)
        let spending = slices(entries, income: false, by: .category).filter { $0.amount != 0 }
        guard sums.income != 0 || !spending.isEmpty else { return [] }
        var level = sums.income
        var steps = [BalanceStep(id: "income", kind: .income, categoryID: nil, name: tr("Income"), amount: sums.income, from: 0, to: level)]
        let kept = spending.count <= limit + 1 ? spending[...] : spending.prefix(limit)
        for slice in kept {
            steps.append(BalanceStep(id: slice.id, kind: .category, categoryID: slice.categoryID, name: slice.name, amount: slice.amount, from: level, to: level - slice.amount))
            level -= slice.amount
        }
        let rest = spending.dropFirst(kept.count).reduce(Decimal(0)) { $0 + $1.amount }
        if rest != 0 {
            steps.append(BalanceStep(id: "rest", kind: .rest, categoryID: nil, name: tr("Everything else"), amount: rest, from: level, to: level - rest))
            level -= rest
        }
        steps.append(BalanceStep(id: "left", kind: .left, categoryID: nil, name: tr("Balance left"), amount: level, from: 0, to: level))
        return steps
    }

    /// The biggest categories of both periods together, in the user's own category order so the shape keeps its corners.
    func spendingShape(_ entries: [StatEntry], before: [StatEntry], limit: Int = 6) -> [ShapePart] {
        let now = slices(entries, income: false, by: .category), old = slices(before, income: false, by: .category)
        var parts: [String: ShapePart] = [:]
        for s in now { parts[s.id] = ShapePart(id: s.id, categoryID: s.categoryID, name: s.name, now: max(s.amount, 0), before: 0) }
        for s in old {
            if parts[s.id] != nil { parts[s.id]!.before = max(s.amount, 0) } else { parts[s.id] = ShapePart(id: s.id, categoryID: s.categoryID, name: s.name, now: 0, before: max(s.amount, 0)) }
        }
        let place = Dictionary(uniqueKeysWithValues: categories.enumerated().map { ($1.id.uuidString, $0) })
        return parts.values.filter { $0.now + $0.before > 0 }
            .sorted { ($0.now + $0.before, $1.name) > ($1.now + $1.before, $0.name) }
            .prefix(limit)
            .sorted { (place[$0.id] ?? .max, $0.name) < (place[$1.id] ?? .max, $1.name) }
    }

    /// One figure for a period. Averages and quiet days count only days from `since` that have come. nil when it can't be worked out.
    func figure(_ figure: StatFigure, _ entries: [StatEntry], in interval: DateInterval, since: Date, now: Date = Date()) -> Decimal? {
        let sums = totals(entries), spending = entries.filter { !$0.isIncome && $0.amount > 0 }
        let start = max(interval.start, since), end = min(interval.end, now)
        let days = max(1, Int((end.timeIntervalSince(start) / 86400).rounded(.up)))
        switch figure {
        case .expense: return sums.expense
        case .income: return sums.income
        case .balance: return sums.balance
        case .savings: return sums.income > 0 ? sums.balance / sums.income : nil
        case .daily: return sums.expense / Decimal(days)
        case .count: return Decimal(Set(entries.map(\.transactionID)).count)
        case .average: return spending.isEmpty ? nil : spending.reduce(Decimal(0)) { $0 + $1.amount } / Decimal(spending.count)
        case .quiet:
            guard end > start else { return 0 }
            let c = periods.calendar
            let spent = Set(spending.filter { $0.date >= start && $0.date < end }.map { c.startOfDay(for: $0.date) })
            return Decimal(max(0, days - spent.count))
        }
    }
}
