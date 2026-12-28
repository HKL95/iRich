import Foundation

public struct CreditStatus: Hashable, Sendable {
    /// Everything owed right now, as a positive number.
    public var outstanding: Decimal
    /// What is still unpaid from the last closed statement.
    public var statementDue: Decimal
    public var lastStatement: Date
    public var dueDate: Date
    public var available: Decimal?
}

public extension Database {
    func ledger(_ id: UUID?) -> Ledger? { ledgers.first { $0.id == id } }
    func account(_ id: UUID?) -> Account? { accounts.first { $0.id == id } }
    func category(_ id: UUID?) -> Category? { categories.first { $0.id == id } }
    func transaction(_ id: UUID?) -> Transaction? { transactions.first { $0.id == id } }
    var periods: Periods { Periods(settings: settings) }

    func categoryPath(_ id: UUID?) -> String {
        guard let category = category(id) else { return tr("Uncategorised") }
        if let parent = self.category(category.parentID) { return "\(parent.name) › \(category.name)" }
        return category.name
    }

    /// Value of one unit of `currency` in the base currency. Unknown currencies return nil.
    func rate(_ currency: String) -> Decimal? {
        currency == settings.baseCurrency ? 1 : settings.rates[currency]
    }

    func convert(_ amount: Decimal, from: String, to: String) -> Decimal {
        guard from != to, let source = rate(from), let target = rate(to), target != 0 else { return amount }
        return (amount * source / target).rounded()
    }

    func toBase(_ amount: Decimal, _ currency: String) -> Decimal {
        convert(amount, from: currency, to: settings.baseCurrency)
    }

    /// Currencies in use that have no exchange rate yet, so totals can't be trusted.
    var currenciesMissingRates: [String] {
        let used = Set(accounts.map(\.currency) + transactions.map(\.currency) + savings.map(\.currency))
        return used.filter { rate($0) == nil }.sorted()
    }

    /// How a transaction moves each account, in the account's own currency.
    func movements(of t: Transaction) -> [(account: UUID, amount: Decimal)] {
        var result: [(account: UUID, amount: Decimal)] = []
        func inCurrency(of id: UUID, _ value: Decimal) -> Decimal {
            guard let account = account(id) else { return value }
            return convert(value, from: t.currency, to: account.currency)
        }
        if let from = t.accountID {
            switch t.kind {
            case .expense: result.append((from, -(t.accountAmount ?? inCurrency(of: from, t.net))))
            case .income: result.append((from, t.accountAmount ?? inCurrency(of: from, t.net)))
            case .transfer: result.append((from, -(t.accountAmount ?? inCurrency(of: from, t.amount + t.fee - t.discount))))
            }
        }
        if t.kind == .transfer, let to = t.toAccountID {
            result.append((to, t.toAmount ?? inCurrency(of: to, t.amount)))
        }
        return result
    }

    /// Balance of every account, counting transactions up to and including `date`.
    func balances(asOf date: Date = .distantFuture) -> [UUID: Decimal] {
        var result = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.openingBalance) })
        // Look accounts up once: this runs over every transaction.
        let currencies = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.currency) })
        for t in transactions where t.date <= date {
            if let from = t.accountID, let currency = currencies[from] {
                let sign: Decimal = t.kind == .income ? 1 : -1
                let raw = t.kind == .transfer ? t.amount + t.fee - t.discount : t.net
                result[from]! += sign * (t.accountAmount ?? convert(raw, from: t.currency, to: currency))
            }
            if t.kind == .transfer, let to = t.toAccountID, let currency = currencies[to] {
                result[to]! += t.toAmount ?? convert(t.amount, from: t.currency, to: currency)
            }
        }
        return result
    }

    func balance(_ accountID: UUID, asOf date: Date = .distantFuture) -> Decimal {
        balances(asOf: date)[accountID] ?? 0
    }

    struct NetWorth: Hashable, Sendable {
        public var assets: Decimal = 0
        public var debts: Decimal = 0
        public var total: Decimal { assets - debts }
    }

    func netWorth(asOf date: Date = .distantFuture) -> NetWorth {
        let all = balances(asOf: date)
        var result = NetWorth()
        for account in accounts where !account.excludeFromNetWorth && !account.archived {
            let value = toBase(all[account.id] ?? 0, account.currency)
            if value >= 0 { result.assets += value } else { result.debts -= value }
        }
        return result
    }

    /// Statement figures for a card that has a statement day and a due day.
    func creditStatus(_ accountID: UUID, now: Date = Date()) -> CreditStatus? {
        guard let account = account(accountID), let statementDay = account.statementDay, let dueDay = account.dueDay else { return nil }
        let p = periods
        let today = p.calendar.startOfDay(for: now)
        // A statement closes at the end of its day.
        var statement = p.day(statementDay, inMonthOf: today)
        if statement >= today {
            let previous = p.calendar.date(byAdding: .month, value: -1, to: p.calendar.dateInterval(of: .month, for: today)!.start)!
            statement = p.day(statementDay, inMonthOf: previous)
        }
        let close = p.add(.day, 1, to: statement)
        var due = p.day(dueDay, inMonthOf: statement)
        if due <= statement {
            due = p.day(dueDay, inMonthOf: p.add(.month, 1, to: p.calendar.dateInterval(of: .month, for: statement)!.start))
        }
        let owedAtClose = -balance(accountID, asOf: close.addingTimeInterval(-0.001))
        var paidSince: Decimal = 0
        for t in transactions where t.date >= close && t.date <= now {
            for move in movements(of: t) where move.account == accountID && move.amount > 0 { paidSince += move.amount }
        }
        let owedNow = max(0, -balance(accountID, asOf: now))
        return CreditStatus(
            outstanding: owedNow,
            statementDue: max(0, owedAtClose - paidSince),
            lastStatement: statement, dueDate: due,
            available: account.creditLimit.map { $0 - owedNow }
        )
    }

    /// Records the gap between the app's balance and the real one.
    @discardableResult
    mutating func reconcile(_ accountID: UUID, actual: Decimal, countInStats: Bool, date: Date = Date()) -> Transaction? {
        guard let account = account(accountID) else { return nil }
        let gap = actual - balance(accountID)
        guard gap != 0 else { return nil }
        var t = Transaction(ledgerID: settings.defaultLedgerID, kind: gap > 0 ? .income : .expense, amount: abs(gap), currency: account.currency, date: date)
        t.accountID = accountID
        t.note = tr("Balance adjustment")
        t.excludeFromStats = !countInStats
        t.excludeFromBudget = true
        t.source = .reconcile
        transactions.append(t)
        return t
    }
}
