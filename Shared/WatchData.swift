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

    init(_ db: Database) {
        func choices(_ kind: CategoryKind) -> [Choice] { db.topCategories(kind).map { Choice(id: $0.id, name: $0.name, icon: $0.icon, color: $0.color) } }
        snapshot = WidgetSnapshot(db)
        expense = choices(.expense)
        income = choices(.income)
        accounts = db.accounts.filter { !$0.archived && !$0.hidden }.sorted { $0.order < $1.order }.map { Choice(id: $0.id, name: $0.name, icon: $0.icon, color: $0.color) }
        accountID = db.settings.defaultAccountID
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
}
