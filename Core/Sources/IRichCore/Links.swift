import Foundation

/// What an `irich://` link asks the app to do.
public enum LinkAction: Hashable, Sendable {
    case accounts, stats, smart, computer, statement, add(TransactionKind)
    /// Open the entry screen already filled in, for the user to check and save.
    case draft(Transaction)
}

public enum Links {
    public static func action(for url: URL, in db: Database, now: Date = Date()) -> LinkAction? {
        guard url.scheme?.lowercased() == "irich", let host = url.host?.lowercased() else { return nil }
        let items = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        var q: [String: String] = [:]
        for item in items { q[item.name] = item.value }
        switch host {
        case "accounts": return .accounts
        case "stats": return .stats
        case "smart": return .smart
        case "computer": return .computer
        case "statement": return .statement
        case "add": return .add(.expense)
        case "expense", "income", "transfer":
            let kind = TransactionKind(rawValue: host)!
            guard let amount = q["amount"].flatMap({ Decimal(string: $0) }), amount > 0 else { return .add(kind) }
            func account(_ name: String?) -> UUID? {
                name.flatMap { n in db.accounts.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.id }
            }
            let from = account(q["account"] ?? q["from_account"]) ?? db.settings.defaultAccountID
            var t = Transaction(
                ledgerID: q["book"].flatMap { n in db.ledgers.first { $0.name.caseInsensitiveCompare(n) == .orderedSame }?.id } ?? db.settings.defaultLedgerID,
                kind: kind, amount: amount,
                currency: q["currency"]?.uppercased() ?? db.account(from)?.currency ?? db.settings.baseCurrency,
                date: date(q["date"], q["time"], db.periods.calendar, now))
            t.accountID = from
            t.toAccountID = kind == .transfer ? account(q["to_account"]) : nil
            if let name = q["category"], kind != .transfer {
                let wanted: CategoryKind = kind == .income ? .income : .expense
                t.categoryID = db.categories.first { $0.kind == wanted && $0.name.caseInsensitiveCompare(name) == .orderedSame }?.id
            }
            t.note = q["remark"] ?? q["note"] ?? ""
            t.payee = q["payee"] ?? ""
            t.tags = q["tag"]?.split(separator: "#").map(String.init) ?? []
            t.discount = q["discount"].flatMap { Decimal(string: $0) }.map { min(max($0, 0), amount) } ?? 0
            t.fee = q["fee"].flatMap { Decimal(string: $0) }.map { max($0, 0) } ?? 0
            t.excludeFromBudget = q["noBudget"] == "1"
            t.excludeFromStats = q["noCount"] == "1"
            if q["claim"] == "1", kind == .expense { t.claim = .pending }
            return .draft(t)
        default: return nil
        }
    }

    private static func date(_ day: String?, _ time: String?, _ calendar: Calendar, _ now: Date) -> Date {
        var parts = calendar.dateComponents([.year, .month, .day, .hour, .minute], from: now)
        let d = day?.split(separator: ".").compactMap { Int($0) } ?? []
        if d.count == 3 { parts.year = d[0]; parts.month = d[1]; parts.day = d[2] }
        let h = time?.split(separator: ":").compactMap { Int($0) } ?? []
        if h.count == 2 { parts.hour = h[0]; parts.minute = h[1] }
        guard parts.isValidDate(in: calendar) else { return now }
        return calendar.date(from: parts) ?? now
    }
}

/// The few figures the widgets show, written by the app and read by the widget.
public struct WidgetSnapshot: Codable, Hashable, Sendable {
    public struct Payable: Codable, Hashable, Sendable {
        public var name: String
        public var amount: Decimal
        public var currency: String
        public var due: Date
    }
    public var currency: String
    public var todayExpense: Decimal
    public var monthIncome: Decimal
    public var monthExpense: Decimal
    public var monthEnd: Date
    public var dayEnd: Date
    public var budgetLeft: Decimal?
    public var budgetFraction: Double?
    public var payables: [Payable]

    /// One ledger's figures, for widgets that show a ledger other than the one in use.
    public struct Book: Codable, Hashable, Sendable {
        public var id: UUID
        public var name: String
        public var todayExpense: Decimal
        public var monthIncome: Decimal
        public var monthExpense: Decimal
        public var budgetLeft: Decimal?
    }
    public struct Goal: Codable, Hashable, Sendable {
        public var name: String
        public var color: String
        public var saved: Decimal
        public var target: Decimal
        public var currency: String
    }
    public var books: [Book]?
    public var goals: [Goal]?

    /// The same figures for another ledger. A ledger that is gone falls back to the one in use.
    public func showing(_ ledger: UUID?) -> WidgetSnapshot {
        guard let ledger, let book = books?.first(where: { $0.id == ledger }) else { return self }
        var copy = self
        copy.todayExpense = book.todayExpense
        copy.monthIncome = book.monthIncome
        copy.monthExpense = book.monthExpense
        copy.budgetLeft = book.budgetLeft
        return copy
    }

    public init(_ db: Database, now: Date = Date()) {
        let p = db.periods
        let ledger = db.settings.defaultLedgerID
        let month = p.interval(.month, containing: now), day = p.interval(.day, containing: now)
        let totals = db.totals(ledgerID: ledger, in: month)
        currency = db.settings.baseCurrency
        todayExpense = db.totals(ledgerID: ledger, in: day).expense
        monthIncome = totals.income
        monthExpense = totals.expense
        monthEnd = month.end
        dayEnd = day.end
        let status = db.budgets.first { $0.ledgerID == ledger && $0.categoryID == nil && $0.period == .month }.map { db.budgetStatus($0, on: now) }
        budgetLeft = status?.remaining
        budgetFraction = status?.fraction
        payables = db.accounts.filter { !$0.archived && !$0.hidden }.compactMap { account in
            guard let credit = db.creditStatus(account.id, now: now), credit.statementDue > 0 else { return nil }
            return Payable(name: account.name, amount: credit.statementDue, currency: account.currency, due: credit.dueDate)
        }.sorted { $0.due < $1.due }
        books = db.ledgers.filter { !$0.archived }.map { book in
            let totals = db.totals(ledgerID: book.id, in: month)
            let budget = db.budgets.first { $0.ledgerID == book.id && $0.categoryID == nil && $0.period == .month }
            return Book(id: book.id, name: book.name, todayExpense: db.totals(ledgerID: book.id, in: day).expense, monthIncome: totals.income,
                        monthExpense: totals.expense, budgetLeft: budget.map { db.budgetStatus($0, on: now).remaining })
        }
        goals = db.savings.filter { $0.archived != true && $0.target > 0 }.map {
            Goal(name: $0.name, color: $0.color, saved: $0.saved, target: $0.target, currency: $0.currency)
        }
    }
}
