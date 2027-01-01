import Foundation
import IRichCore

/// What the phone tells the watch.
struct WatchState: Codable {
    struct Choice: Codable, Identifiable, Hashable { var id: UUID; var name: String; var icon: String; var color: String }
    var snapshot: WidgetSnapshot
    var expense: [Choice]
    var income: [Choice]
    var accounts: [Choice]
    var accountID: UUID?
    struct Quick: Codable, Identifiable, Hashable { var id: UUID; var name: String; var icon: String; var color: String; var amount: Decimal; var currency: String; var isIncome: Bool }
    struct Share: Codable, Hashable { var name: String; var color: String; var amount: Decimal }
    // Optional, so what an earlier version saved on the watch still reads.
    var templates: [Quick]?
    /// Spending on each of the last seven days, today last.
    var week: [Decimal]?
    /// This month's largest spending categories.
    var top: [Share]?

    init(_ db: Database) {
        func choices(_ kind: CategoryKind) -> [Choice] { db.topCategories(kind).map { Choice(id: $0.id, name: $0.name, icon: $0.icon, color: $0.color) } }
        snapshot = WidgetSnapshot(db)
        expense = choices(.expense)
        income = choices(.income)
        accounts = db.accounts.filter { !$0.archived && !$0.hidden }.sorted { $0.order < $1.order }.map { Choice(id: $0.id, name: $0.name, icon: $0.icon, color: $0.color) }
        accountID = db.settings.defaultAccountID
        templates = db.templates.sorted { $0.order < $1.order }.prefix(20).map { template in
            let t = template.transaction, category = db.category(t.categoryID)
            return Quick(id: template.id, name: template.name, icon: category?.icon ?? "bolt", color: category?.color ?? "blue",
                         amount: t.amount, currency: t.currency, isIncome: t.kind == .income)
        }
        let p = db.periods, ledger = db.settings.defaultLedgerID, now = Date()
        let today = p.calendar.startOfDay(for: now)
        let days = (-6...0).map { p.add(.day, $0, to: today) }
        var sums = [Decimal](repeating: 0, count: 7)
        for e in db.entries(ledgerID: ledger, in: DateInterval(start: days[0], end: p.add(.day, 1, to: today))) where !e.isIncome {
            if let i = days.lastIndex(where: { $0 <= e.date }) { sums[i] += e.amount }
        }
        week = sums
        let month = db.entries(ledgerID: ledger, in: p.interval(.month, containing: now))
        top = db.slices(month, income: false, by: .category).filter { $0.amount > 0 }.prefix(4).map {
            Share(name: $0.name, color: db.category($0.categoryID)?.color ?? "gray", amount: $0.amount)
        }
    }
}

/// What the watch sends back for the phone to save.
struct WatchRecord: Codable {
    var id = UUID()
    var isIncome: Bool
    var amount: Decimal
    var categoryID: UUID?
    var accountID: UUID?
    var date = Date()
    /// Set when a template was tapped. The amount, when above zero, replaces the template's.
    var templateID: UUID?
}
