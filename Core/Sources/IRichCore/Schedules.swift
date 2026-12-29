import Foundation

public struct InstallmentPart: Hashable, Sendable {
    public var index: Int
    public var date: Date
    public var principal: Decimal
    public var interest: Decimal
    public var total: Decimal { principal + interest }
}

public struct LoanPart: Identifiable, Hashable, Sendable {
    public var index: Int
    public var date: Date
    public var principal: Decimal
    public var interest: Decimal
    public var remaining: Decimal
    public var id: Int { index }
    public var total: Decimal { principal + interest }
}

/// Splits `total` into cents that add up exactly, putting the leftover in one slot.
func split(_ total: Decimal, into count: Int, rounding slot: RoundingSlot) -> [Decimal] {
    guard count > 0 else { return [] }
    let each = (total / Decimal(count)).rounded(2, .down)
    var parts = Array(repeating: each, count: count)
    parts[slot == .first ? 0 : count - 1] += total - each * Decimal(count)
    return parts
}

public extension Recurring {
    /// Counted from the start date each time, so the 31st returns after a short month.
    func date(at index: Int, _ p: Periods) -> Date { p.add(unit, index * max(every, 1), to: startDate) }

    func isFinished(_ p: Periods) -> Bool {
        if let maxCount, nextIndex >= maxCount { return true }
        if let endDate, p.calendar.startOfDay(for: date(at: nextIndex, p)) > endDate { return true }
        return false
    }
}

public extension InstallmentPlan {
    func schedule(_ p: Periods) -> [InstallmentPart] {
        let principals = split(principal, into: periods, rounding: rounding)
        var interests = split(totalInterest, into: periods, rounding: rounding)
        if interest == .firstPeriod, periods > 0 {
            interests = Array(repeating: 0, count: periods)
            interests[0] = totalInterest
        }
        return principals.indices.map {
            InstallmentPart(index: $0, date: p.add(.month, $0, to: firstDate), principal: principals[$0], interest: interests[$0])
        }
    }
}

public extension LoanTerms {
    /// False when hand-entered principal figures don't add up to the loan.
    var customPrincipalIsValid: Bool {
        guard let customPrincipal else { return true }
        return customPrincipal.count == periods && customPrincipal.reduce(0, +) == principal
    }

    func schedule(_ p: Periods) -> [LoanPart] {
        guard periods > 0 else { return [] }
        let changes = rateChanges.sorted { $0.effective < $1.effective }
        let custom = customPrincipalIsValid ? customPrincipal : nil
        let evenPrincipal = split(principal, into: periods, rounding: .last)
        var remaining = principal
        var payment: Decimal = 0
        var lastRate: Decimal?
        return (0..<periods).map { index in
            let date = p.add(.month, index, to: firstRepayment)
            let annual = changes.last { $0.effective <= date }?.rate ?? annualRate
            let monthly = annual / 1200
            let isLast = index == periods - 1
            var part: Decimal
            var interest = (remaining * monthly).rounded()
            switch method {
            case .equalPayment:
                if annual != lastRate {
                    payment = Self.payment(remaining, monthly: monthly, periods: periods - index)
                }
                part = payment - interest
            case .equalPrincipal:
                part = evenPrincipal[index]
            case .interestFirst:
                part = 0
            case .flatInterest:
                part = evenPrincipal[index]
                interest = (principal * monthly).rounded()
            }
            lastRate = annual
            if let custom { part = custom[index] }
            if isLast { part = remaining }
            part = min(max(part, 0), remaining)
            remaining -= part
            return LoanPart(index: index, date: date, principal: part, interest: interest, remaining: remaining)
        }
    }

    private static func payment(_ principal: Decimal, monthly: Decimal, periods: Int) -> Decimal {
        guard monthly > 0 else { return (principal / Decimal(periods)).rounded() }
        let growth = pow(1 + monthly.double, Double(periods))
        return Decimal(principal.double * monthly.double * growth / (growth - 1)).rounded()
    }
}

public extension SavingGoal {
    var target: Decimal { mode == .flexible ? amount : planned.reduce(0, +) }
    var saved: Decimal { deposits.reduce(0) { $0 + $1.amount } }
    var fraction: Double { target > 0 ? min(1, (saved / target).double) : 0 }

    /// The amount to put aside at each step. Empty in flexible mode.
    var planned: [Decimal] {
        let count: Int = switch mode {
        case .fixed: max(steps, 0)
        case .flexible: 0
        case .weeks52: 52
        case .days365: 365
        }
        return (0..<count).map { amount + (mode == .fixed ? 0 : increment * Decimal($0)) }
    }

    func date(ofStep step: Int, _ p: Periods) -> Date {
        switch mode {
        case .fixed: p.add(unit, step, to: startDate)
        case .weeks52: p.add(.week, step, to: startDate)
        case .days365: p.add(.day, step, to: startDate)
        case .flexible: startDate
        }
    }

    func isDone(_ step: Int) -> Bool { deposits.contains { $0.step == step } }
}

public extension Database {
    /// Records every scheduled entry that has come due. Safe to call as often as you like.
    @discardableResult
    mutating func postDue(now: Date = Date()) -> Int {
        let before = transactions.count
        let known = Set(transactions.map(\.id))
        let p = periods

        for i in recurring.indices where !recurring[i].paused {
            while !recurring[i].isFinished(p) {
                let rule = recurring[i]
                let date = rule.date(at: rule.nextIndex, p)
                guard date <= now, canPost(rule.template) else { break }
                var t = rule.template
                // Two synced devices record the same occurrence under the same id.
                t.id = UUID(seed: "recurring.\(rule.id).\(rule.nextIndex)")
                t.date = date
                t.source = .recurring
                t.sourceID = rule.id
                t.sourceIndex = rule.nextIndex
                if !known.contains(t.id) { transactions.append(t) }
                recurring[i].nextIndex += 1
            }
        }

        for i in installments.indices {
            let plan = installments[i]
            guard ledger(plan.ledgerID) != nil else { continue }
            for part in plan.schedule(p) where part.index >= plan.nextIndex {
                let alreadyBilled = part.index < plan.postedPeriods
                guard alreadyBilled || part.date <= now else { break }
                installments[i].nextIndex = part.index + 1
                if alreadyBilled && !plan.recordPostedPeriods { continue }
                transactions += installmentBills(plan, part).filter { !known.contains($0.id) }
            }
        }

        for i in accounts.indices {
            guard let loan = accounts[i].loan, let payFrom = loan.payFromAccountID, account(payFrom) != nil,
                  ledger(loan.ledgerID) != nil else { continue }
            for part in loan.schedule(p) where part.index >= max(loan.nextIndex, loan.paidPeriods) {
                guard part.date <= now else { break }
                accounts[i].loan!.nextIndex = part.index + 1
                transactions += loanBills(part, account: accounts[i], loan: loan, payFrom: payFrom).filter { !known.contains($0.id) }
            }
        }
        return transactions.count - before
    }

    /// False once a ledger or account that a schedule relies on is gone.
    func canPost(_ t: Transaction) -> Bool {
        guard ledger(t.ledgerID) != nil else { return false }
        if let id = t.accountID, account(id) == nil { return false }
        if let id = t.toAccountID, account(id) == nil { return false }
        return true
    }

    // MARK: Installments

    private func installmentBills(_ plan: InstallmentPlan, _ part: InstallmentPart) -> [Transaction] {
        guard plan.isCardBill == true else { return [installmentBill(plan, part)] }
        // The purchases were counted when they were made, so the principal only goes back on the card.
        var principal = installmentBill(plan, part), interest = principal
        principal.amount = part.principal
        principal.accountAmount = nil
        principal.excludeFromStats = true
        principal.excludeFromBudget = true
        interest.id = UUID(seed: "installment.\(plan.id).\(part.index).interest")
        interest.amount = part.interest
        interest.accountAmount = nil
        interest.note += " " + tr("interest")
        return (plan.debt == .perPeriod && part.principal > 0 ? [principal] : []) + (part.interest > 0 ? [interest] : [])
    }

    private func installmentBill(_ plan: InstallmentPlan, _ part: InstallmentPart) -> Transaction {
        var t = Transaction(ledgerID: plan.ledgerID, kind: .expense, amount: part.total, currency: plan.currency, date: part.date)
        t.id = UUID(seed: "installment.\(plan.id).\(part.index)")
        t.accountID = plan.accountID
        t.categoryID = plan.categoryID
        t.note = "\(plan.name) (\(part.index + 1)/\(plan.periods))"
        t.source = .installment
        t.sourceID = plan.id
        t.sourceIndex = part.index
        if plan.debt == .upfront, let account = account(plan.accountID) {
            // The principal is already on the card, so only the interest moves it.
            t.accountAmount = convert(part.interest, from: plan.currency, to: account.currency)
        }
        return t
    }

    /// Adds a plan, or replaces the one with the same id and rebuilds its bills.
    mutating func saveInstallment(_ plan: InstallmentPlan, now: Date = Date()) {
        removeInstallment(plan.id, keepBills: false)
        var plan = plan
        plan.nextIndex = 0
        installments.append(plan)
        if plan.isCardBill == true, plan.debt == .perPeriod, plan.accountID != nil {
            // Takes what is still to be billed off the card, which frees that much of the limit.
            let settled = plan.recordPostedPeriods ? 0 : plan.schedule(periods).prefix(plan.postedPeriods).reduce(Decimal(0)) { $0 + $1.principal }
            var t = Transaction(ledgerID: plan.ledgerID, kind: .income, amount: plan.principal - settled, currency: plan.currency, date: plan.postedPeriods > 0 ? min(now, plan.firstDate) : now)
            t.id = UUID(seed: "installment.\(plan.id).full")
            t.accountID = plan.accountID
            t.note = "\(plan.name) (\(tr("moved to installments")))"
            t.excludeFromStats = true
            t.excludeFromBudget = true
            t.source = .installment
            t.sourceID = plan.id
            if t.amount > 0 { transactions.append(t) }
        }
        if plan.isCardBill != true, plan.debt == .upfront, plan.accountID != nil {
            // Principal billed before the plan was added is settled, unless those bills are recorded here too.
            let settled = plan.recordPostedPeriods ? 0 : plan.schedule(periods).prefix(plan.postedPeriods).reduce(Decimal(0)) { $0 + $1.principal }
            if plan.principal > settled {
                var t = Transaction(ledgerID: plan.ledgerID, kind: .expense, amount: plan.principal - settled, currency: plan.currency, date: plan.postedPeriods > 0 ? min(now, plan.firstDate) : now)
                t.id = UUID(seed: "installment.\(plan.id).full")
                t.accountID = plan.accountID
                t.categoryID = plan.categoryID
                t.note = "\(plan.name) (\(tr("full amount on card")))"
                t.excludeFromStats = true
                t.excludeFromBudget = true
                t.source = .installment
                t.sourceID = plan.id
                transactions.append(t)
            }
        }
        postDue(now: now)
    }

    mutating func removeInstallment(_ id: UUID, keepBills: Bool) {
        installments.removeAll { $0.id == id }
        if !keepBills { transactions.removeAll { $0.source == .installment && $0.sourceID == id } }
    }

    // MARK: Loans

    private func loanBills(_ part: LoanPart, account loanAccount: Account, loan: LoanTerms, payFrom: UUID) -> [Transaction] {
        var bills: [Transaction] = []
        func make(_ kind: TransactionKind, _ amount: Decimal, _ note: String) -> Transaction {
            var t = Transaction(ledgerID: loan.ledgerID, kind: kind, amount: amount, currency: loanAccount.currency, date: part.date)
            t.id = UUID(seed: "loan.\(loanAccount.id).\(part.index).\(note)")
            t.accountID = payFrom
            t.note = "\(loanAccount.name) \(tr(note)) (\(part.index + 1)/\(loan.periods))"
            t.source = .loan
            t.sourceID = loanAccount.id
            t.sourceIndex = part.index
            return t
        }
        if part.principal > 0 {
            var t = make(.transfer, part.principal, "repayment")
            t.toAccountID = loanAccount.id
            bills.append(t)
        }
        if part.interest > 0 {
            var t = make(.expense, part.interest, "interest")
            t.categoryID = loan.interestCategoryID
            bills.append(t)
        }
        return bills
    }

    /// Adds or updates a loan account. Repayments already recorded are kept.
    mutating func saveLoan(_ account: Account, now: Date = Date()) {
        guard let loan = account.loan else { return }
        var account = account
        let isNew = self.account(account.id) == nil
        let repaid = loan.schedule(periods).prefix(loan.paidPeriods).reduce(Decimal(0)) { $0 + $1.principal }
        // With a receiving account, a transfer below records the borrowed money leaving the loan.
        let hasPayout = loan.receivingAccountID != nil
        account.openingBalance = hasPayout ? repaid : repaid - loan.principal
        if isNew { accounts.append(account) } else if let i = accounts.firstIndex(where: { $0.id == account.id }) { accounts[i] = account }

        let payoutDate = transactions.first { $0.source == .loan && $0.sourceID == account.id && $0.sourceIndex == nil }?.date
        transactions.removeAll { $0.source == .loan && $0.sourceID == account.id && $0.sourceIndex == nil }
        if let receiving = loan.receivingAccountID {
            var t = Transaction(ledgerID: loan.ledgerID, kind: .transfer, amount: loan.principal, currency: account.currency,
                                date: payoutDate ?? min(now, periods.add(.month, -1, to: loan.firstRepayment)))
            t.id = UUID(seed: "loan.\(account.id).payout")
            t.accountID = account.id
            t.toAccountID = receiving
            t.note = "\(account.name) \(tr("paid out"))"
            t.source = .loan
            t.sourceID = account.id
            transactions.append(t)
        }
        postDue(now: now)
    }

    // MARK: Savings

    /// Ticks off a planned step or adds a free deposit, moving real money when `from` is given.
    mutating func deposit(_ amount: Decimal, to goalID: UUID, step: Int?, from accountID: UUID?, date: Date = Date(), note: String = "") {
        guard let i = savings.firstIndex(where: { $0.id == goalID }), amount > 0 else { return }
        if let step, savings[i].isDone(step) { return }
        var deposit = SavingDeposit(step: step, amount: amount, date: date)
        deposit.note = note.isEmpty ? nil : note
        if let accountID, let target = savings[i].accountID, accountID != target {
            var t = Transaction(ledgerID: settings.defaultLedgerID, kind: .transfer, amount: amount, currency: savings[i].currency, date: date)
            t.accountID = accountID
            t.toAccountID = target
            t.note = savings[i].name
            t.source = .saving
            t.sourceID = goalID
            deposit.transactionID = t.id
            transactions.append(t)
        }
        savings[i].deposits.append(deposit)
    }

    mutating func removeDeposit(_ depositID: UUID, from goalID: UUID) {
        guard let i = savings.firstIndex(where: { $0.id == goalID }),
              let j = savings[i].deposits.firstIndex(where: { $0.id == depositID }) else { return }
        let removed = savings[i].deposits.remove(at: j)
        if let id = removed.transactionID { transactions.removeAll { $0.id == id } }
    }
}
