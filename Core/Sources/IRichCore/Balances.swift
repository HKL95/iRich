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
        func counts(_ id: UUID) -> Bool { account(id)?.startDate.map { t.date >= $0 } ?? true }
        if let from = t.accountID, counts(from) {
            switch t.kind {
            case .expense: result.append((from, -(t.accountAmount ?? inCurrency(of: from, t.net))))
            case .income: result.append((from, t.accountAmount ?? inCurrency(of: from, t.net)))
            case .transfer: result.append((from, -(t.accountAmount ?? inCurrency(of: from, t.amount + t.fee - t.discount))))
            }
        }
        if t.kind == .transfer, let to = t.toAccountID, counts(to) {
            result.append((to, t.toAmount ?? inCurrency(of: to, t.amount)))
        }
        return result
    }

    /// The little that adding up needs to know about an account.
    private struct Side {
        var currency: String
        var start: Date?
        init(_ account: Account) { currency = account.currency; start = account.startDate }
        func counts(_ date: Date) -> Bool { start.map { date >= $0 } ?? true }
    }

    /// How one transaction moves the accounts in `sides`. Built once and reused, because callers go over every transaction.
    private func eachMove(of t: Transaction, _ sides: [UUID: Side], _ body: (UUID, Decimal) -> Void) {
        if let from = t.accountID, let side = sides[from], side.counts(t.date) {
            let sign: Decimal = t.kind == .income ? 1 : -1
            let raw = t.kind == .transfer ? t.amount + t.fee - t.discount : t.net
            body(from, sign * (t.accountAmount ?? convert(raw, from: t.currency, to: side.currency)))
        }
        if t.kind == .transfer, let to = t.toAccountID, let side = sides[to], side.counts(t.date) {
            body(to, t.toAmount ?? convert(t.amount, from: t.currency, to: side.currency))
        }
    }

    /// Balance of every account, counting transactions up to and including `date`.
    func balances(asOf date: Date = .distantFuture) -> [UUID: Decimal] {
        var result = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.openingBalance) })
        let sides = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, Side($0)) })
        for t in transactions where t.date <= date {
            eachMove(of: t, sides) { result[$0]! += $1 }
        }
        // Holdings at live prices count for now, not for a past date.
        if Self.isCurrent(date) { for account in accounts where account.tracksPrices { result[account.id, default: 0] += liveHoldingsValue(account.id) } }
        return result
    }

    func balance(_ accountID: UUID, asOf date: Date = .distantFuture) -> Decimal {
        guard let account = account(accountID) else { return 0 }
        let sides = [accountID: Side(account)]
        var result = account.openingBalance
        for t in transactions where (t.accountID == accountID || t.toAccountID == accountID) && t.date <= date {
            eachMove(of: t, sides) { result += $1 }
        }
        return result
    }

    /// What each account that counts towards net worth held at each of `dates`, in the base currency.
    /// The dates must be in order. One pass over the records covers them all.
    /// With `all`, the accounts that net worth leaves out are in it too.
    func accountValues(at dates: [Date], all: Bool = false) -> [[UUID: Decimal]] {
        let counted = accounts.filter { all || !$0.excludeFromNetWorth && !$0.archived && $0.type != .allowance }
        let sides = Dictionary(uniqueKeysWithValues: counted.map { ($0.id, Side($0)) })
        var changes = [[UUID: Decimal]](repeating: [:], count: dates.count)
        for t in transactions {
            guard let i = dates.firstIndex(where: { t.date <= $0 }) else { continue }
            eachMove(of: t, sides) { changes[i][$0, default: 0] += $1 }
        }
        var balances = Dictionary(uniqueKeysWithValues: counted.map { ($0.id, $0.openingBalance) })
        return zip(dates, changes).map { date, change in
            balances.merge(change) { $0 + $1 }
            let live = Self.isCurrent(date)
            return Dictionary(uniqueKeysWithValues: counted.map { account in
                (account.id, toBase((balances[account.id] ?? 0) + (live ? liveHoldingsValue(account.id) : 0), account.currency))
            })
        }
    }

    /// Net worth at each of `dates`, which must be in order, in a single pass over the records.
    func netWorth(at dates: [Date]) -> [NetWorth] {
        accountValues(at: dates).map { values in
            values.values.reduce(into: NetWorth()) { sum, value in if value >= 0 { sum.assets += value } else { sum.debts -= value } }
        }
    }

    struct NetWorth: Hashable, Sendable {
        public var assets: Decimal = 0
        public var debts: Decimal = 0
        public var total: Decimal { assets - debts }
    }

    func netWorth(asOf date: Date = .distantFuture) -> NetWorth {
        netWorth(at: [date])[0]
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
        // Everything is added up in one pass, since account lists ask for this on every row.
        var atClose = account.openingBalance, atNow = account.openingBalance, paidSince: Decimal = 0
        let sides = [accountID: Side(account)]
        for t in transactions where (t.accountID == accountID || t.toAccountID == accountID) && t.date <= max(now, close) {
            eachMove(of: t, sides) { _, amount in
                if t.date < close { atClose += amount }
                if t.date <= now {
                    atNow += amount
                    if t.date >= close, amount > 0 { paidSince += amount }
                }
            }
        }
        let owedNow = max(0, -atNow)
        return CreditStatus(
            outstanding: owedNow,
            statementDue: max(0, -atClose - paidSince),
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
