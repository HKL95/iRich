import Foundation

/// What iRich works out from the records already there, so the user is asked for less.
public extension Database {
    /// A record entered or found often, offered as one tap.
    struct Pick: Identifiable, Sendable {
        public var id: String
        public var transaction: Transaction
        public var count: Int
    }

    /// Something that has come round at a steady pace but has no recurring rule.
    struct Habit: Identifiable, Sendable {
        public var id: String
        /// The latest of them.
        public var transaction: Transaction
        public var unit: PeriodUnit
        public var every: Int
        public var count: Int
    }

    private func entered(since days: Int, now: Date) -> [Transaction] {
        let since = now.addingTimeInterval(-Double(days) * 86400)
        return transactions.filter {
            $0.date >= since && $0.date <= now && ($0.source == nil || $0.source == .imported) && $0.refundOf == nil && $0.claimOf == nil && $0.splitID == nil
        }
    }

    private static func who(_ t: Transaction) -> String { (t.payee.isEmpty ? t.note : t.payee).lowercased().trimmingCharacters(in: .whitespaces) }

    /// The records made most often lately, with the same amount, category and account.
    func quickPicks(_ kind: TransactionKind, ledgerID: UUID, limit: Int = 6, now: Date = Date()) -> [Pick] {
        let list = entered(since: 120, now: now).filter { $0.kind == kind && $0.ledgerID == ledgerID && $0.categoryID.map { category($0)?.archived == false } ?? (kind == .transfer) }
        let groups = Dictionary(grouping: list) { t in
            [t.categoryID?.uuidString ?? "", t.accountID?.uuidString ?? "", t.toAccountID?.uuidString ?? "", "\(t.amount)", t.currency, Self.who(t)].joined(separator: "|")
        }
        let found = groups.compactMap { key, list -> Pick? in
            guard list.count >= 2, let latest = list.max(by: { $0.date < $1.date }), canPost(latest) else { return nil }
            return Pick(id: key, transaction: latest, count: list.count)
        }
        return Array(found.sorted { ($0.count, $0.transaction.date, $0.id) > ($1.count, $1.transaction.date, $1.id) }.prefix(limit))
    }

    /// The account most used for a category lately. nil until there is a habit.
    func usualAccount(for categoryID: UUID, currency: String, ledgerID: UUID? = nil, now: Date = Date()) -> UUID? {
        var counts: [UUID: Int] = [:]
        for t in entered(since: 180, now: now) where t.categoryID == categoryID && (ledgerID == nil || t.ledgerID == ledgerID) {
            // Only one that this ledger still offers.
            if let id = t.accountID, let account = account(id), !account.archived, account.currency == currency,
               ledgerID == nil || account.ledgerIDs?.contains(ledgerID!) ?? true { counts[id, default: 0] += 1 }
        }
        return counts.filter { $0.value >= 2 }.max { ($0.value, $1.key.uuidString) < ($1.value, $0.key.uuidString) }?.key
    }

    /// Payments and income that look as if they repeat: at least three at a steady pace and a similar amount.
    func habits(limit: Int = 6, now: Date = Date()) -> [Habit] {
        let calendar = periods.calendar
        let groups = Dictionary(grouping: entered(since: 400, now: now).filter { !Self.who($0).isEmpty || $0.kind == .transfer }) { t in
            [t.kind.rawValue, t.ledgerID.uuidString, t.categoryID?.uuidString ?? "", t.accountID?.uuidString ?? "", t.toAccountID?.uuidString ?? "", Self.who(t)].joined(separator: "|")
        }
        let paces: [(days: ClosedRange<Int>, unit: PeriodUnit, every: Int)] = [(6...8, .week, 1), (13...15, .week, 2), (27...33, .month, 1), (360...370, .year, 1)]
        let found = groups.compactMap { key, list -> Habit? in
            let sorted = list.sorted { $0.date < $1.date }
            guard sorted.count >= 3, let latest = sorted.last, canPost(latest) else { return nil }
            let gaps = zip(sorted, sorted.dropFirst()).map { calendar.dateComponents([.day], from: calendar.startOfDay(for: $0.date), to: calendar.startOfDay(for: $1.date)).day ?? 0 }
            guard let pace = paces.first(where: { pace in gaps.filter { pace.days.contains($0) }.count * 3 >= gaps.count * 2 }) else { return nil }
            // It still happens, and for about the same each time.
            guard now.timeIntervalSince(latest.date) < Double(pace.days.upperBound) * 1.5 * 86400 else { return nil }
            let amounts = sorted.map(\.amount).sorted()
            let middle = amounts[amounts.count / 2]
            guard amounts.filter({ abs($0 - middle) * 5 <= middle }).count * 3 >= amounts.count * 2 else { return nil }
            let covered = recurring.contains { rule in
                let t = rule.template
                // Two subscriptions in one category are told apart by who they pay, or else by the amount.
                return t.kind == latest.kind && t.categoryID == latest.categoryID && t.accountID == latest.accountID && t.toAccountID == latest.toAccountID
                    && (Self.who(t) == Self.who(latest) || t.amount == latest.amount)
            }
            return covered ? nil : Habit(id: key, transaction: latest, unit: pace.unit, every: pace.every, count: sorted.count)
        }
        return Array(found.sorted { ($0.count, $0.id) > ($1.count, $1.id) }.prefix(limit))
    }

    /// Saves a record, or takes one already saved, and makes it repeat from its date. Only times still to come are added,
    /// so making an old record repeat doesn't record the months since a second time.
    @discardableResult
    mutating func repeatRecord(_ record: Transaction, unit: PeriodUnit, every: Int = 1, now: Date = Date()) -> UUID {
        var template = record
        template.source = nil; template.sourceID = nil; template.sourceIndex = nil; template.splitID = nil
        template.accountAmount = nil; template.photos = []
        if template.claim == .settled { template.claim = .pending }
        let name = !record.payee.isEmpty ? record.payee : category(record.categoryID)?.name ?? tr(record.kind.rawValue.capitalized)
        var rule = Recurring(name: name, template: template, unit: unit, every: every, startDate: record.date)
        var first = record
        first.source = .recurring
        first.sourceID = rule.id
        first.sourceIndex = 0
        save(first)
        rule.nextIndex = 1
        let p = periods
        while rule.date(at: rule.nextIndex, p) <= now { rule.nextIndex += 1 }
        recurring.append(rule)
        return rule.id
    }
}
