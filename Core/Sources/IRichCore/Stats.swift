import Foundation

/// One transaction's effect on income and expense, in the base currency.
public struct StatEntry: Hashable, Sendable {
    public var transactionID: UUID
    public var isIncome: Bool
    /// Negative for refunds, which lower the expense they belong to.
    public var amount: Decimal
    public var categoryID: UUID?
    public var payee: String
    public var tags: [String]
    public var accountID: UUID?
    public var date: Date
    public var countsInBudget: Bool
}

public struct Totals: Hashable, Sendable {
    public var income: Decimal = 0
    public var expense: Decimal = 0
    public var balance: Decimal { income - expense }
    public init() {}
}

public struct Slice: Identifiable, Hashable, Sendable {
    public var id: String
    public var categoryID: UUID?
    public var name: String
    public var amount: Decimal
    public var count: Int
    public var share: Double

    public init(id: String, categoryID: UUID? = nil, name: String, amount: Decimal, count: Int, share: Double) {
        (self.id, self.categoryID, self.name, self.amount, self.count, self.share) = (id, categoryID, name, amount, count, share)
    }
}

public struct TrendPoint: Identifiable, Hashable, Sendable {
    public var date: Date
    public var income: Decimal
    public var expense: Decimal
    public var id: Date { date }
}

public struct WorthPoint: Identifiable, Hashable, Sendable {
    public var date: Date
    public var value: Decimal
    public var id: Date { date }
    public init(date: Date, value: Decimal) { self.date = date; self.value = value }
}

public struct DayGroup: Identifiable, Hashable, Sendable {
    public var id: Date
    public var items: [Transaction]
    public var totals: Totals
}

public struct BudgetStatus: Hashable, Sendable {
    public var interval: DateInterval
    public var spent: Decimal
    public var carried: Decimal
    public var limit: Decimal
    public var remaining: Decimal { limit - spent }
    public var fraction: Double { limit > 0 ? (spent / limit).double : (spent > 0 ? 1 : 0) }
}

public struct YearSummary: Hashable, Sendable {
    public var totals: Totals
    public var count: Int
    public var daysRecorded: Int
    public var largestExpense: UUID?
    public var topCategories: [Slice]
    public var topPayee: Slice?
    public var busiestMonth: Date?
}

public enum SliceKey: String, CaseIterable, Sendable { case category, subcategory, payee, tag, account }

public extension Database {
    /// Income and expense entries. Pending and settled claims, repayments and plain transfers are left out.
    func entries(ledgerID: UUID?, in interval: DateInterval? = nil) -> [StatEntry] {
        // Refunds take their category from the expense they belong to.
        let refunded = Set(transactions.compactMap(\.refundOf))
        let originals = Dictionary(uniqueKeysWithValues: transactions.filter { refunded.contains($0.id) }.map { ($0.id, $0) })
        let feeCategory = category(Database.starterID("Interest & fees", .expense))?.id

        return transactions.compactMap { t in
            if let ledgerID, t.ledgerID != ledgerID { return nil }
            if let interval, t.date < interval.start || t.date >= interval.end { return nil }
            guard !t.excludeFromStats, t.claim == .none, t.claimOf == nil else { return nil }
            var amount = toBase(t.net, t.currency)
            var income = t.kind == .income
            var category = t.categoryID
            if t.kind == .transfer {
                let cost = t.fee - t.discount
                guard cost != 0 else { return nil }
                amount = toBase(cost, t.currency)
                category = feeCategory
            } else if let original = t.refundOf {
                // A refund of a claimed or hidden expense must not lower other spending.
                guard let source = originals[original], source.claim == .none, !source.excludeFromStats else { return nil }
                income = false
                amount = -amount
                category = source.categoryID
            }
            return StatEntry(transactionID: t.id, isIncome: income, amount: amount, categoryID: category, payee: t.payee,
                             tags: t.tags, accountID: t.accountID, date: t.date, countsInBudget: !t.excludeFromBudget)
        }
    }

    func totals(_ entries: [StatEntry]) -> Totals {
        entries.reduce(into: Totals()) { sum, e in
            if e.isIncome { sum.income += e.amount } else { sum.expense += e.amount }
        }
    }

    func totals(ledgerID: UUID?, in interval: DateInterval?) -> Totals {
        totals(entries(ledgerID: ledgerID, in: interval))
    }

    func slices(_ entries: [StatEntry], income: Bool, by key: SliceKey) -> [Slice] {
        var amounts: [String: (name: String, category: UUID?, sum: Decimal, count: Int)] = [:]
        func add(_ id: String, _ name: String, _ category: UUID?, _ amount: Decimal) {
            var row = amounts[id] ?? (name, category, 0, 0)
            row.sum += amount
            row.count += 1
            amounts[id] = row
        }
        let byID = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0) })
        for e in entries where e.isIncome == income {
            switch key {
            case .category:
                let own = e.categoryID.flatMap { byID[$0] }
                let top = own?.parentID.flatMap { byID[$0] } ?? own
                add(top?.id.uuidString ?? "none", top?.name ?? tr("Uncategorised"), top?.id, e.amount)
            case .subcategory:
                let own = e.categoryID.flatMap { byID[$0] }
                add(own?.id.uuidString ?? "none", own?.name ?? tr("Uncategorised"), own?.id, e.amount)
            case .payee:
                add(e.payee, e.payee.isEmpty ? tr("No payee") : e.payee, nil, e.amount)
            case .tag:
                if e.tags.isEmpty { add("", tr("No tag"), nil, e.amount) }
                for tag in e.tags { add(tag, tag, nil, e.amount) }
            case .account:
                add(e.accountID?.uuidString ?? "none", account(e.accountID)?.name ?? tr("No account"), nil, e.amount)
            }
        }
        let total = amounts.values.reduce(Decimal(0)) { $0 + max($1.sum, 0) }
        return amounts.map { id, row in
            Slice(id: id, categoryID: row.category, name: row.name, amount: row.sum, count: row.count,
                  share: total > 0 ? max(0, (row.sum / total).double) : 0)
        }.sorted { ($0.amount, $1.name) > ($1.amount, $0.name) }
    }

    func trend(_ entries: [StatEntry], in interval: DateInterval, by unit: PeriodUnit) -> [TrendPoint] {
        let p = periods
        var points: [TrendPoint] = []
        var bucket = p.interval(unit, containing: interval.start)
        while bucket.start < interval.end {
            points.append(TrendPoint(date: bucket.start, income: 0, expense: 0))
            bucket = p.neighbour(unit, of: bucket, offset: 1)
        }
        let index = Dictionary(uniqueKeysWithValues: points.enumerated().map { ($1.date, $0) })
        for e in entries {
            guard let i = index[p.interval(unit, containing: e.date).start] else { continue }
            if e.isIncome { points[i].income += e.amount } else { points[i].expense += e.amount }
        }
        return points
    }

    /// Net worth at the end of each of the last `count` periods, oldest first.
    func netWorthHistory(_ unit: PeriodUnit, count: Int, now: Date = Date()) -> [WorthPoint] {
        let p = periods
        let current = p.interval(unit, containing: now)
        let intervals = (0..<count).reversed().map { p.neighbour(unit, of: current, offset: -$0) }
        let worths = netWorth(at: intervals.map { min($0.end.addingTimeInterval(-0.001), now) })
        return zip(intervals, worths).map { WorthPoint(date: $0.start, value: $1.total) }
    }

    /// Transactions by day, newest day first, each with that day's totals.
    func dayGroups(_ list: [Transaction], calendar: Calendar = .current) -> [DayGroup] {
        guard !list.isEmpty else { return [] }
        let ids = Set(list.map(\.id))
        let entries = Dictionary(entries(ledgerID: nil).lazy.filter { ids.contains($0.transactionID) }.map { ($0.transactionID, $0) }, uniquingKeysWith: { $1 })
        var groups: [DayGroup] = [], index: [Date: Int] = [:]
        // Finding the start of a day is slow, so it is only looked up when the day changes.
        var day: DateInterval?, current = 0
        for t in list {
            if day.map({ t.date >= $0.start && t.date < $0.end }) != true {
                let next = calendar.dateInterval(of: .day, for: t.date) ?? DateInterval(start: calendar.startOfDay(for: t.date), duration: 86400)
                day = next
                current = index[next.start] ?? groups.count
                if current == groups.count {
                    index[next.start] = current
                    groups.append(DayGroup(id: next.start, items: [], totals: Totals()))
                }
            }
            groups[current].items.append(t)
            guard let e = entries[t.id] else { continue }
            if e.isIncome { groups[current].totals.income += e.amount } else { groups[current].totals.expense += e.amount }
        }
        return groups.sorted { $0.id > $1.id }
    }

    // MARK: Budgets

    func budgetStatus(_ budget: Budget, on date: Date = Date()) -> BudgetStatus {
        let p = periods
        let current = p.interval(budget.period, containing: date)
        let family = budget.categoryID.map { id in Set(categories.filter { $0.id == id || $0.parentID == id }.map(\.id)) }
        let first = min(p.interval(budget.period, containing: budget.startDate).start, current.start)
        let range = DateInterval(start: budget.carryForward ? first : current.start, end: current.end)
        let relevant = entries(ledgerID: budget.ledgerID, in: range).filter { e in
            guard !e.isIncome, e.countsInBudget else { return false }
            guard let family else { return true }
            return e.categoryID.map(family.contains) ?? false
        }
        let spent = relevant.filter { $0.date >= current.start }.reduce(Decimal(0)) { $0 + $1.amount }
        var carried: Decimal = 0
        if budget.carryForward {
            var past = 0
            var step = p.interval(budget.period, containing: first)
            while step.start < current.start {
                past += 1
                step = p.neighbour(budget.period, of: step, offset: 1)
            }
            let before = relevant.filter { $0.date < current.start }.reduce(Decimal(0)) { $0 + $1.amount }
            carried = budget.amount * Decimal(past) - before
        }
        return BudgetStatus(interval: current, spent: spent, carried: carried, limit: budget.amount + carried)
    }

    // MARK: Year in review

    func yearSummary(ledgerID: UUID?, containing date: Date) -> YearSummary {
        let p = periods
        let year = p.interval(.year, containing: date)
        let list = entries(ledgerID: ledgerID, in: year)
        let months = trend(list, in: year, by: .month)
        let busiest = months.max { $0.expense < $1.expense }
        return YearSummary(
            totals: totals(list), count: list.count,
            daysRecorded: Set(list.map { p.calendar.startOfDay(for: $0.date) }).count,
            largestExpense: list.filter { !$0.isIncome }.max { $0.amount < $1.amount }?.transactionID,
            topCategories: Array(slices(list, income: false, by: .category).prefix(5)),
            topPayee: slices(list, income: false, by: .payee).first { !$0.id.isEmpty },
            busiestMonth: (busiest?.expense ?? 0) > 0 ? busiest?.date : nil)
    }
}
