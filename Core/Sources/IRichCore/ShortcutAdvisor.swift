import Foundation

/// Finds shortcuts worth making from records the user already has, and reads a short phrase into one. Rules only, nothing leaves the device.
public enum ShortcutAdvisor {
    public struct Suggestion: Identifiable, Hashable, Sendable {
        public var id: String
        public var name: String
        /// How many records made this suggestion.
        public var count: Int
        public var transaction: Transaction
    }

    /// Repeated records in the last 180 days, grouped by kind, category, accounts and payee. Records made by recurring, installment or other automatic sources are left out.
    public static func suggestions(in db: Database, ledgerID: UUID?, limit: Int = 5, now: Date = Date()) -> [Suggestion] {
        let since = Calendar.current.date(byAdding: .day, value: -180, to: now) ?? .distantPast
        let recent = db.transactions.filter {
            $0.date >= since && $0.date <= now && $0.source == nil && $0.refundOf == nil && $0.claimOf == nil
                && (ledgerID == nil || $0.ledgerID == ledgerID)
        }
        let groups = Dictionary(grouping: recent) { Key($0) }
        var found: [Suggestion] = []
        for (key, list) in groups where list.count >= 3 {
            // A group needs a payee to be recognisable, unless it is a transfer between the same two accounts.
            guard key.kind == .transfer || !key.payee.isEmpty else { continue }
            guard let latest = list.max(by: { $0.date < $1.date }) else { continue }
            var template = latest
            template.id = UUID()
            template.date = now
            template.amount = median(list.map(\.amount))
            template.discount = 0
            template.fee = list.map(\.fee).max() ?? 0
            template.photos = []
            template.note = ""
            template.source = nil
            // Skip a group that already has a shortcut doing the same thing.
            guard !db.templates.contains(where: { matches($0.transaction, template) }) else { continue }
            let name = displayName(template, in: db, fallback: latest.payee)
            found.append(Suggestion(id: key.id, name: name, count: list.count, transaction: template))
        }
        return Array(found.sorted { ($0.count, $0.id) > ($1.count, $1.id) }.prefix(limit))
    }

    /// Reads a phrase such as "lunch 12 card" into the record it describes. nil when no amount or kind can be found.
    public static func draft(from text: String, in db: Database, now: Date = Date()) -> Suggestion? {
        let phrase = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !phrase.isEmpty, var t = SmartEntry.parse(phrase, in: db, now: now), t.amount > 0 else { return nil }
        t.id = UUID()
        t.date = now
        t.source = nil
        let name = displayName(t, in: db, fallback: phrase)
        return Suggestion(id: phrase.lowercased(), name: name, count: 0, transaction: t)
    }

    /// The accounts a ledger offers. An account with no ledgers listed is offered in every ledger.
    public static func accounts(in ledgerID: UUID?, _ db: Database) -> [Account] {
        db.accounts.filter { account in
            guard !account.archived else { return false }
            guard let ledgerID, let ids = account.ledgerIDs else { return true }
            return ids.contains(ledgerID)
        }
    }

    // MARK: Helpers

    private struct Key: Hashable {
        var kind: TransactionKind
        var category: UUID?
        var account: UUID?
        var target: UUID?
        var payee: String

        init(_ t: Transaction) {
            kind = t.kind
            category = t.categoryID
            account = t.accountID
            target = t.toAccountID
            payee = t.payee.trimmingCharacters(in: .whitespaces).lowercased()
        }

        var id: String { "\(kind.rawValue)|\(category?.uuidString ?? "-")|\(account?.uuidString ?? "-")|\(target?.uuidString ?? "-")|\(payee)" }
    }

    private static func matches(_ a: Transaction, _ b: Transaction) -> Bool {
        a.kind == b.kind && a.categoryID == b.categoryID && a.accountID == b.accountID && a.toAccountID == b.toAccountID
            && a.payee.trimmingCharacters(in: .whitespaces).lowercased() == b.payee.trimmingCharacters(in: .whitespaces).lowercased()
    }

    private static func median(_ values: [Decimal]) -> Decimal {
        let sorted = values.sorted()
        guard !sorted.isEmpty else { return 0 }
        let mid = sorted.count / 2
        return sorted.count.isMultiple(of: 2) ? ((sorted[mid - 1] + sorted[mid]) / 2).rounded(2) : sorted[mid]
    }

    private static func displayName(_ t: Transaction, in db: Database, fallback: String) -> String {
        let payee = t.payee.trimmingCharacters(in: .whitespaces)
        if !payee.isEmpty { return payee }
        if t.kind == .transfer {
            let from = db.account(t.accountID)?.name ?? "", to = db.account(t.toAccountID)?.name ?? ""
            return [from, to].filter { !$0.isEmpty }.joined(separator: " → ")
        }
        return db.category(t.categoryID)?.name ?? fallback
    }
}
