import Foundation

/// What went through an account in one month, or in one statement of a card.
public struct AccountPeriod: Identifiable, Hashable, Sendable {
    public var interval: DateInterval
    public var moneyIn: Decimal
    public var moneyOut: Decimal
    /// Balance at the end.
    public var closing: Decimal
    public var count: Int
    public var id: Date { interval.start }
}

/// Something that a plan will record, or a card that has to be paid.
public struct Upcoming: Identifiable, Hashable, Sendable {
    public enum Source: Hashable, Sendable { case recurring, installment, loan, card, debt }
    public var source: Source
    public var sourceID: UUID
    public var name: String
    public var kind: TransactionKind
    public var amount: Decimal
    public var currency: String
    public var date: Date
    public var id: String { "\(sourceID).\(date.timeIntervalSince1970)" }
}

/// A group of records made close to each other, for the map.
public struct PlaceGroup: Identifiable, Hashable, Sendable {
    public var latitude: Double
    public var longitude: Double
    public var name: String
    public var ids: [UUID]
    public var spent: Decimal
    public var id: String { "\(latitude),\(longitude)" }
}

public extension BudgetStatus {
    /// Whole days left, counting today. nil once the period is over or before it starts.
    func daysLeft(now: Date = Date(), calendar: Calendar = .current) -> Int? {
        guard now >= interval.start, now < interval.end else { return nil }
        return calendar.dateComponents([.day], from: calendar.startOfDay(for: now), to: interval.end).day
    }

    /// What can still be spent each day.
    func perDay(now: Date = Date()) -> Decimal? {
        guard let days = daysLeft(now: now), days > 0, remaining > 0 else { return nil }
        return (remaining / Decimal(days)).rounded(2, .down)
    }
}

public extension Database {
    // MARK: Accounts

    /// Money in and out of an account for each statement or month, newest first.
    func accountPeriods(_ id: UUID, now: Date = Date()) -> [AccountPeriod] {
        guard let account = account(id) else { return [] }
        let list = transactions.filter { $0.accountID == id || $0.toAccountID == id }.sorted { $0.date < $1.date }
        guard let first = list.first?.date else { return [] }
        let p = periods, c = p.calendar
        // A statement closes at the end of its day, so the next one starts the day after. An allowance starts again on its day.
        let shift = account.type == .allowance ? 0 : 1
        func start(of date: Date) -> Date {
            guard let day = account.statementDay else { return p.interval(.month, containing: date).start }
            let close = p.add(.day, shift, to: p.day(day, inMonthOf: date))
            if date >= close { return close }
            let before = p.add(.month, -1, to: c.dateInterval(of: .month, for: date)!.start)
            return p.add(.day, shift, to: p.day(day, inMonthOf: before))
        }
        var result: [AccountPeriod] = [], from = start(of: first), balance = account.openingBalance, i = 0
        let last = max(now, list.last!.date)
        while from <= last {
            // 40 days on is always in the next period, never the one after it.
            let end = start(of: p.add(.day, 40, to: from))
            var period = AccountPeriod(interval: DateInterval(start: from, end: end), moneyIn: 0, moneyOut: 0, closing: 0, count: 0)
            while i < list.count, list[i].date < end {
                for move in movements(of: list[i]) where move.account == id {
                    balance += move.amount
                    if move.amount >= 0 { period.moneyIn += move.amount } else { period.moneyOut -= move.amount }
                }
                period.count += 1
                i += 1
            }
            period.closing = balance
            result.append(period)
            from = end
        }
        return result.reversed()
    }

    /// How much of a shared card's monthly allowance is spent, and when it starts again.
    func allowance(_ id: UUID, now: Date = Date()) -> (spent: Decimal, left: Decimal?, resets: Date)? {
        guard let account = account(id), account.type == .allowance else { return nil }
        let p = periods, day = account.statementDay ?? 1
        var start = p.day(day, inMonthOf: now)
        let month = p.calendar.dateInterval(of: .month, for: now)!.start
        if start > now { start = p.day(day, inMonthOf: p.add(.month, -1, to: month)) }
        let end = p.day(day, inMonthOf: p.add(.month, 1, to: p.calendar.dateInterval(of: .month, for: start)!.start))
        var spent: Decimal = 0
        for t in transactions where (t.accountID == id || t.toAccountID == id) && t.date >= start && t.date < end {
            for move in movements(of: t) where move.account == id { spent -= move.amount }
        }
        return (spent, account.creditLimit.map { $0 - spent }, end)
    }

    // MARK: Lending and borrowing

    /// Records money lent to someone, or borrowed from them. Someone with an open account keeps using it.
    @discardableResult
    mutating func lend(_ amount: Decimal, isBorrowed: Bool, person: String, account accountID: UUID, date: Date = Date(), settleBy: Date? = nil, note: String = "") -> UUID? {
        let person = person.trimmingCharacters(in: .whitespaces)
        guard amount > 0, !person.isEmpty, let own = account(accountID) else { return nil }
        let type: AccountType = isBorrowed ? .payable : .receivable
        let id: UUID
        if let i = accounts.firstIndex(where: { $0.type == type && $0.currency == own.currency && $0.name.caseInsensitiveCompare(person) == .orderedSame && $0.id != accountID }) {
            id = accounts[i].id
            accounts[i].archived = false
            if let settleBy { accounts[i].settleBy = settleBy }
        } else {
            var new = Account(name: person, type: type, currency: own.currency, color: isBorrowed ? "orange" : "blue")
            new.order = (accounts.map(\.order).max() ?? 0) + 1
            new.settleBy = settleBy
            accounts.append(new)
            id = new.id
        }
        var t = Transaction(ledgerID: settings.defaultLedgerID, kind: .transfer, amount: amount, currency: own.currency, date: date)
        t.accountID = isBorrowed ? id : accountID
        t.toAccountID = isBorrowed ? accountID : id
        t.note = note.isEmpty ? tr(isBorrowed ? "Borrowed" : "Lent") : note
        transactions.append(t)
        return id
    }

    /// Records a repayment, with any interest as its own income or expense.
    @discardableResult
    mutating func repay(_ debtID: UUID, amount: Decimal, interest: Decimal = 0, account accountID: UUID, date: Date = Date()) -> Bool {
        guard let debt = account(debtID), account(accountID) != nil, amount > 0, interest >= 0, debtID != accountID else { return false }
        let isBorrowed = debt.type == .payable
        var t = Transaction(ledgerID: settings.defaultLedgerID, kind: .transfer, amount: amount, currency: debt.currency, date: date)
        t.accountID = isBorrowed ? accountID : debtID
        t.toAccountID = isBorrowed ? debtID : accountID
        t.note = tr("Repayment")
        transactions.append(t)
        if interest > 0 {
            var extra = Transaction(ledgerID: settings.defaultLedgerID, kind: isBorrowed ? .expense : .income, amount: interest, currency: debt.currency, date: date)
            extra.accountID = accountID
            extra.payee = debt.name
            extra.note = tr("Interest")
            if isBorrowed { extra.categoryID = category(Database.starterID("Interest & fees", .expense))?.id }
            transactions.append(extra)
        }
        if balance(debtID) == 0, let i = accounts.firstIndex(where: { $0.id == debtID }) { accounts[i].settleBy = nil }
        return true
    }

    /// Closes a debt nobody will pay. What is left counts as an expense for the lender and income for the borrower.
    mutating func forgive(_ debtID: UUID, date: Date = Date()) {
        let left = balance(debtID)
        guard let debt = account(debtID), left != 0 else { return }
        var t = Transaction(ledgerID: settings.defaultLedgerID, kind: left > 0 ? .expense : .income, amount: abs(left), currency: debt.currency, date: date)
        t.accountID = debtID
        t.payee = debt.name
        t.note = tr("Debt written off")
        t.excludeFromBudget = true
        transactions.append(t)
        if let i = accounts.firstIndex(where: { $0.id == debtID }) { accounts[i].settleBy = nil }
    }

    // MARK: Budgets

    /// This period and the ones before it, newest first.
    func budgetHistory(_ budget: Budget, count: Int, now: Date = Date()) -> [BudgetStatus] {
        let p = periods, current = p.interval(budget.period, containing: now)
        return (0..<count).map { budgetStatus(budget, on: p.neighbour(budget.period, of: current, offset: -$0).start) }
    }

    // MARK: What is coming

    func upcoming(until end: Date, now: Date = Date()) -> [Upcoming] {
        let p = periods
        var result: [Upcoming] = []
        for rule in recurring where !rule.paused && canPost(rule.template) {
            var next = rule
            while !next.isFinished(p) {
                let date = next.date(at: next.nextIndex, p)
                guard date <= end else { break }
                if date > now {
                    result.append(Upcoming(source: .recurring, sourceID: rule.id, name: rule.name, kind: rule.template.kind, amount: rule.template.net, currency: rule.template.currency, date: date))
                }
                next.nextIndex += 1
            }
        }
        for plan in installments {
            for part in plan.schedule(p) where part.index >= max(plan.nextIndex, plan.postedPeriods) && part.date > now && part.date <= end {
                result.append(Upcoming(source: .installment, sourceID: plan.id, name: "\(plan.name) (\(part.index + 1)/\(plan.periods))", kind: .expense, amount: part.total, currency: plan.currency, date: part.date))
            }
        }
        for account in accounts where !account.archived {
            if let loan = account.loan, loan.payFromAccountID != nil {
                for part in loan.schedule(p) where part.index >= max(loan.nextIndex, loan.paidPeriods) && part.date > now && part.date <= end {
                    result.append(Upcoming(source: .loan, sourceID: account.id, name: account.name, kind: .transfer, amount: part.total, currency: account.currency, date: part.date))
                }
            }
            if let credit = creditStatus(account.id, now: now), credit.statementDue > 0, credit.dueDate <= end {
                result.append(Upcoming(source: .card, sourceID: account.id, name: account.name, kind: .transfer, amount: credit.statementDue, currency: account.currency, date: credit.dueDate))
            }
            if let day = account.settleBy, day <= end, account.type == .receivable || account.type == .payable {
                let left = abs(balance(account.id))
                if left > 0 { result.append(Upcoming(source: .debt, sourceID: account.id, name: account.name, kind: account.type == .payable ? .expense : .income, amount: left, currency: account.currency, date: day)) }
            }
        }
        return result.sorted { ($0.date, $0.name) < ($1.date, $1.name) }
    }

    /// Records the next occurrence today instead of waiting for its date.
    mutating func postNow(_ id: UUID, now: Date = Date()) {
        guard let i = recurring.firstIndex(where: { $0.id == id }), !recurring[i].isFinished(periods), canPost(recurring[i].template) else { return }
        let rule = recurring[i]
        var t = rule.template
        t.id = UUID(seed: "recurring.\(rule.id).\(rule.nextIndex)")
        t.date = now
        t.source = .recurring
        t.sourceID = rule.id
        t.sourceIndex = rule.nextIndex
        if transaction(t.id) == nil { transactions.append(t) }
        recurring[i].nextIndex += 1
    }

    mutating func skipNext(_ id: UUID) {
        guard let i = recurring.firstIndex(where: { $0.id == id }), !recurring[i].isFinished(periods) else { return }
        recurring[i].nextIndex += 1
    }

    // MARK: Savings

    /// Takes money back out of a goal, and moves it to an account when one is given.
    mutating func withdraw(_ amount: Decimal, from goalID: UUID, to accountID: UUID?, date: Date = Date(), note: String = "") {
        guard let i = savings.firstIndex(where: { $0.id == goalID }), amount > 0, amount <= savings[i].saved else { return }
        var entry = SavingDeposit(step: nil, amount: -amount, date: date)
        entry.note = note.isEmpty ? nil : note
        if let accountID, let from = savings[i].accountID, accountID != from {
            var t = Transaction(ledgerID: settings.defaultLedgerID, kind: .transfer, amount: amount, currency: savings[i].currency, date: date)
            t.accountID = from
            t.toAccountID = accountID
            t.note = savings[i].name
            t.source = .saving
            t.sourceID = goalID
            entry.transactionID = t.id
            transactions.append(t)
        }
        savings[i].deposits.append(entry)
    }

    // MARK: Statistics

    /// From the first record to the end of today, for looking at everything at once.
    func allTime(now: Date = Date()) -> DateInterval {
        let c = Calendar.current, end = c.date(byAdding: .day, value: 1, to: c.startOfDay(for: now))!
        let first = transactions.lazy.map(\.date).min() ?? now
        return DateInterval(start: min(c.startOfDay(for: first), c.startOfDay(for: now)), end: max(end, (transactions.lazy.map(\.date).max() ?? now).addingTimeInterval(1)))
    }

    // MARK: Map

    /// Records with a place on the map, put together when they are closer than `size` degrees.
    func placeGroups(_ list: [Transaction], size: Double) -> [PlaceGroup] {
        struct Cell: Hashable { var x: Int; var y: Int }
        let size = max(size, 0.00001)
        var cells: [Cell: [Transaction]] = [:]
        for t in list {
            guard let a = t.latitude, let b = t.longitude else { continue }
            cells[Cell(x: Int((a / size).rounded(.down)), y: Int((b / size).rounded(.down))), default: []].append(t)
        }
        return cells.values.map { group in
            let count = Double(group.count)
            let names = Dictionary(grouping: group.map(\.place).filter { !$0.isEmpty }) { $0 }
            let name = names.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key ?? ""
            return PlaceGroup(latitude: group.reduce(0) { $0 + $1.latitude! } / count, longitude: group.reduce(0) { $0 + $1.longitude! } / count, name: name,
                              ids: group.map(\.id), spent: group.reduce(Decimal(0)) { $0 + ($1.kind == .expense ? toBase($1.net, $1.currency) : 0) })
        }.sorted { $0.id < $1.id }
    }

    /// Written places that have no position on the map yet, most used first.
    var placesWithoutPosition: [String] {
        Dictionary(grouping: transactions.filter { !$0.place.isEmpty && $0.latitude == nil }.map(\.place)) { $0 }
            .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
    }

    mutating func setPosition(of place: String, latitude: Double, longitude: Double) {
        for i in transactions.indices where transactions[i].place == place && transactions[i].latitude == nil {
            transactions[i].latitude = latitude
            transactions[i].longitude = longitude
        }
    }
}
