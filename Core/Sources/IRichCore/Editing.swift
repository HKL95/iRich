import Foundation

public enum ClaimShortfall: Sendable {
    /// Leave the unpaid part waiting for a later repayment.
    case keepPending
    /// Accept the loss and count it as your own spending.
    case recordExpense
}

public enum EntryProblem: String, Error, CaseIterable, Sendable {
    case amount = "Enter an amount above zero."
    case discount = "The discount is larger than the amount."
    case accounts = "Choose both accounts for the transfer."
    case sameAccount = "Choose two different accounts."
    case refundTooLarge = "The refund is larger than the expense."
    case hasRefunds = "This expense already has refunds. Remove them before making it smaller or changing its type."
    case settled = "This claim has been paid back. To change it, first delete its Claim received record."
    case ledger = "That ledger no longer exists."
}

public extension Database {
    // MARK: Transactions

    /// Checks and tidies a record before it is saved, whichever way it was entered.
    func checked(_ draft: Transaction) throws -> Transaction {
        var t = draft
        let old = transaction(t.id)
        guard t.amount > 0 else { throw EntryProblem.amount }
        guard t.discount >= 0, t.fee >= 0, t.discount <= t.amount else { throw EntryProblem.discount }
        guard ledger(t.ledgerID) != nil else { throw EntryProblem.ledger }
        if let old, old.isLocked { throw EntryProblem.settled }
        if t.kind == .transfer {
            guard let from = account(t.accountID), let to = account(t.toAccountID) else { throw EntryProblem.accounts }
            guard from.id != to.id else { throw EntryProblem.sameAccount }
            t.categoryID = nil
            if from.currency == to.currency { t.toAmount = nil }
        } else {
            t.toAccountID = nil
            t.toAmount = nil
            t.fee = 0
        }
        if t.kind != .expense { t.claim = .none }
        if let id = t.refundOf, let expense = transaction(id) {
            t.kind = .income
            guard t.amount <= expense.net - refunded(id) + (old?.amount ?? 0) else { throw EntryProblem.refundTooLarge }
        }
        let refunds = refunded(t.id)
        guard refunds == 0 || (t.kind == .expense && t.net >= refunds) else { throw EntryProblem.hasRefunds }
        // A plan can set its own effect on the account. That only holds while the money details are unchanged.
        // An amount the user typed for the account just now is kept.
        if let old, t.accountAmount == old.accountAmount, t.amount != old.amount || t.accountID != old.accountID || t.currency != old.currency
            || t.discount != old.discount || t.fee != old.fee || t.kind != old.kind { t.accountAmount = nil }
        t.note = t.note.trimmingCharacters(in: .whitespacesAndNewlines)
        t.payee = t.payee.trimmingCharacters(in: .whitespaces)
        return t
    }

    mutating func save(_ t: Transaction) {
        if let i = transactions.firstIndex(where: { $0.id == t.id }) { transactions[i] = t } else { transactions.append(t) }
    }

    /// Deletes transactions along with the refunds and repayments that hang off them.
    mutating func delete(_ ids: Set<UUID>) {
        let dependants = Set(transactions.filter { t in
            (t.refundOf.map(ids.contains) ?? false) || (t.claimOf.map(ids.contains) ?? false)
        }.map(\.id))
        // Removing only the repayment puts the expense back in the waiting list.
        let reopened = Set(transactions.filter { ids.contains($0.id) && $0.source == .claimPayment }.compactMap(\.claimOf)).subtracting(ids)
        transactions.removeAll {
            ids.contains($0.id) || dependants.contains($0.id) || ($0.claimOf.map(reopened.contains) ?? false)
                || ($0.source == .claimDifference && ($0.sourceID.map { ids.contains($0) || reopened.contains($0) } ?? false))
        }
        for i in transactions.indices where reopened.contains(transactions[i].id) { transactions[i].claim = .pending }
        for i in savings.indices {
            savings[i].deposits.removeAll { $0.transactionID.map(ids.contains) ?? false }
        }
    }

    // MARK: Refunds

    func refunded(_ id: UUID) -> Decimal {
        transactions.filter { $0.refundOf == id }.reduce(0) { $0 + $1.amount }
    }

    /// Records a refund, capped at what is left of the original expense.
    @discardableResult
    mutating func refund(_ id: UUID, amount: Decimal, to accountID: UUID?, date: Date = Date(), accountAmount: Decimal? = nil) -> Bool {
        guard let original = transaction(id), original.kind == .expense, amount > 0,
              amount <= original.net - refunded(id) else { return false }
        var t = Transaction(ledgerID: original.ledgerID, kind: .income, amount: amount, currency: original.currency, date: date)
        t.accountID = accountID
        t.accountAmount = accountAmount
        t.payee = original.payee
        t.note = tr("Refund") + (original.note.isEmpty ? "" : ": \(original.note)")
        t.refundOf = id
        t.excludeFromBudget = original.excludeFromBudget
        transactions.append(t)
        return true
    }

    // MARK: Reimbursements

    var pendingClaims: [Transaction] {
        transactions.filter { $0.claim == .pending }.sorted { $0.date > $1.date }
    }

    /// Settles a claimed expense with the amount actually paid back.
    @discardableResult
    mutating func settleClaim(_ id: UUID, received: Decimal, to accountID: UUID?, shortfall: ClaimShortfall, date: Date = Date(), accountAmount: Decimal? = nil) -> Bool {
        guard let i = transactions.firstIndex(where: { $0.id == id }), transactions[i].claim == .pending,
              received > 0, date >= transactions[i].date else { return false }
        let original = transactions[i]
        // Money already refunded is no longer yours to claim.
        let owed = original.net - refunded(id)
        guard owed > 0 else { return false }
        let gap = owed - received

        if gap > 0, shortfall == .keepPending {
            var rest = original
            rest.id = UUID()
            rest.amount = gap
            rest.discount = 0
            rest.accountAmount = original.accountAmount.map { ($0 * gap / original.net).rounded() }
            transactions[i].amount = original.net - gap
            transactions[i].discount = 0
            if let whole = original.accountAmount, let part = rest.accountAmount { transactions[i].accountAmount = whole - part }
            transactions.append(rest)
        } else if gap != 0 {
            // The cash already moved with the original and the repayment, so no account is set here.
            var t = Transaction(ledgerID: original.ledgerID, kind: gap > 0 ? .expense : .income, amount: abs(gap), currency: original.currency, date: date)
            t.categoryID = gap > 0 ? original.categoryID : nil
            t.payee = original.payee
            t.note = gap > 0 ? tr("Not paid back") : tr("Extra money from the claim")
            t.source = .claimDifference
            t.sourceID = id
            transactions.append(t)
        }

        transactions[i].claim = .settled
        var payment = Transaction(ledgerID: original.ledgerID, kind: .income, amount: received, currency: original.currency, date: date)
        payment.accountID = accountID
        payment.accountAmount = accountAmount
        payment.payee = original.payee
        payment.note = tr("Claim received") + (original.note.isEmpty ? "" : ": \(original.note)")
        payment.claimOf = id
        payment.source = .claimPayment
        transactions.append(payment)
        return true
    }

    // MARK: Categories, accounts and ledgers

    /// With a ledger, leaves out what is kept for other ledgers.
    func topCategories(_ kind: CategoryKind, in ledger: UUID? = nil) -> [Category] {
        categories.filter { $0.kind == kind && $0.parentID == nil && !$0.archived && $0.isOffered(in: ledger) }.sorted { $0.order < $1.order }
    }

    func children(of id: UUID, in ledger: UUID? = nil) -> [Category] {
        categories.filter { $0.parentID == id && !$0.archived && $0.isOffered(in: ledger) }.sorted { $0.order < $1.order }
    }

    /// Moves everything in one category to another, then deletes it.
    mutating func mergeCategory(_ id: UUID, into target: UUID?) {
        guard id != target else { return }
        let children = Set(categories.filter { $0.parentID == id }.map(\.id))
        if let target, children.contains(target) { return }
        func moved(_ old: UUID?) -> UUID? { old == id ? target : old }
        for i in transactions.indices { transactions[i].categoryID = moved(transactions[i].categoryID) }
        for i in recurring.indices { recurring[i].template.categoryID = moved(recurring[i].template.categoryID) }
        for i in templates.indices { templates[i].transaction.categoryID = moved(templates[i].transaction.categoryID) }
        for i in installments.indices { installments[i].categoryID = moved(installments[i].categoryID) }
        for i in accounts.indices where accounts[i].loan?.interestCategoryID == id { accounts[i].loan!.interestCategoryID = target }
        // Subcategories follow, one level deep at most.
        let newParent = target.flatMap { t in category(t)?.parentID ?? t }
        for i in categories.indices where categories[i].parentID == id { categories[i].parentID = newParent }
        budgets.removeAll { $0.categoryID == id }
        categoryRules = categoryRules?.compactMap { rule in
            var rule = rule
            if rule.categoryID == id { guard let target else { return nil }; rule.categoryID = target }
            return rule
        }
        categories.removeAll { $0.id == id }
    }

    func isUsed(account id: UUID) -> Bool {
        transactions.contains { $0.accountID == id || $0.toAccountID == id }
    }

    /// Deletes an account. Its history stays, but no longer points at an account.
    mutating func deleteAccount(_ id: UUID) {
        accounts.removeAll { $0.id == id }
        for i in transactions.indices {
            if transactions[i].accountID == id { transactions[i].accountID = nil }
            if transactions[i].toAccountID == id { transactions[i].toAccountID = nil }
        }
        for i in savings.indices where savings[i].accountID == id { savings[i].accountID = nil }
        for i in installments.indices where installments[i].accountID == id { installments[i].accountID = nil }
        if settings.defaultAccountID == id { settings.defaultAccountID = accounts.first { !$0.archived }?.id }
    }

    /// Copies a ledger's budgets, and its transactions if asked. Copies don't touch account balances.
    @discardableResult
    mutating func copyLedger(_ id: UUID, name: String, withTransactions: Bool) -> UUID? {
        guard var copy = ledger(id) else { return nil }
        copy.id = UUID()
        copy.name = name
        copy.archived = false
        ledgers.append(copy)
        for i in accounts.indices where accounts[i].ledgerIDs?.contains(id) == true { accounts[i].ledgerIDs!.append(copy.id) }
        for i in categories.indices where categories[i].ledgerIDs?.contains(id) == true { categories[i].ledgerIDs!.append(copy.id) }
        budgets += budgets.filter { $0.ledgerID == id }.map { var b = $0; b.id = UUID(); b.ledgerID = copy.id; return b }
        if withTransactions {
            let originals = transactions.filter { $0.ledgerID == id }
            let ids = Dictionary(uniqueKeysWithValues: originals.map { ($0.id, UUID()) })
            transactions += originals.map {
                var t = $0
                t.id = ids[$0.id]!
                t.ledgerID = copy.id
                t.accountID = nil
                t.toAccountID = nil
                t.accountAmount = nil
                t.toAmount = nil
                t.refundOf = $0.refundOf.flatMap { ids[$0] }
                t.claimOf = $0.claimOf.flatMap { ids[$0] }
                t.source = nil
                t.sourceID = nil
                t.sourceIndex = nil
                return t
            }
        }
        return copy.id
    }

    /// Deletes a ledger with everything in it. The last open ledger can't be deleted.
    @discardableResult
    mutating func deleteLedger(_ id: UUID) -> Bool {
        guard ledgers.contains(where: { $0.id != id && !$0.archived }) else { return false }
        ledgers.removeAll { $0.id == id }
        delete(Set(transactions.filter { $0.ledgerID == id }.map(\.id)))
        budgets.removeAll { $0.ledgerID == id }
        recurring.removeAll { $0.template.ledgerID == id }
        templates.removeAll { $0.transaction.ledgerID == id }
        installments.removeAll { $0.ledgerID == id }
        for i in accounts.indices { accounts[i].ledgerIDs = accounts[i].ledgerIDs.without(id) }
        for i in categories.indices { categories[i].ledgerIDs = categories[i].ledgerIDs.without(id) }
        let fallback = ledgers.first { !$0.archived }!.id
        for i in accounts.indices where accounts[i].loan?.ledgerID == id { accounts[i].loan!.ledgerID = fallback }
        if settings.defaultLedgerID == id { settings.defaultLedgerID = fallback }
        return true
    }

    // MARK: Batch changes

    mutating func batch(_ ids: Set<UUID>, change: (inout Transaction) -> Void) {
        for i in transactions.indices where ids.contains(transactions[i].id) { change(&transactions[i]) }
    }

    // MARK: Search

    func search(_ filter: SearchFilter) -> [Transaction] {
        let names = Dictionary(uniqueKeysWithValues: categories.map { ($0.id, $0.name.lowercased()) })
        let accountNames = Dictionary(uniqueKeysWithValues: accounts.map { ($0.id, $0.name.lowercased()) })
        let family = filter.categoryID.map { id in Set(categories.filter { $0.id == id || $0.parentID == id }.map(\.id)) }
        let words = filter.text.lowercased().split(separator: " ").map(String.init)
        return transactions.filter { t in
            if let v = filter.ledgerID, t.ledgerID != v { return false }
            if let v = filter.kind, t.kind != v { return false }
            if let v = filter.accountID, t.accountID != v, t.toAccountID != v { return false }
            if let family, !(t.categoryID.map(family.contains) ?? false) { return false }
            if let v = filter.tag, !t.tags.contains(v) { return false }
            if let v = filter.minAmount, t.net < v { return false }
            if let v = filter.maxAmount, t.net > v { return false }
            if !filter.matchesMore(t) { return false }
            if let v = filter.interval, t.date < v.start || t.date >= v.end { return false }
            if words.isEmpty { return true }
            let text = ([t.note, t.payee, t.place, "\(t.net)"] + t.tags).joined(separator: " ").lowercased()
                + " " + (t.categoryID.flatMap { names[$0] } ?? "") + " " + (t.accountID.flatMap { accountNames[$0] } ?? "")
                + " " + (t.toAccountID.flatMap { accountNames[$0] } ?? "")
            return words.allSatisfy { text.contains($0) }
        }.sorted(by: filter.order.areInOrder)
    }

    var allTags: [String] { Set(transactions.flatMap(\.tags)).sorted() }

    /// Payees, most used first.
    var allPayees: [String] {
        Dictionary(grouping: transactions.map(\.payee).filter { !$0.isEmpty }) { $0 }
            .sorted { ($0.value.count, $1.key) > ($1.value.count, $0.key) }.map(\.key)
    }
}

public struct SearchFilter: Codable, Hashable, Sendable {
    public var text = ""
    public var ledgerID: UUID?
    public var kind: TransactionKind?
    public var accountID: UUID?
    public var categoryID: UUID?
    public var tag: String?
    public var minAmount: Decimal?
    public var maxAmount: Decimal?
    public var interval: DateInterval?
    /// Further tags, on top of `tag`.
    public var tags: Set<String> = []
    public var needsEveryTag = false
    public var payee: String?
    public var currency: String?
    public var claim: ClaimState?
    public var noAccount = false
    public var noCategory = false
    public var hasPhotos = false
    public var isExcluded = false
    public var hasDiscount = false
    public var order = RecordOrder.newest
    public init() {}
}
