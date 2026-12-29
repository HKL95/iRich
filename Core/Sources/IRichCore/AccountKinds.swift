import Foundation

/// A type of account the user made. Accounts belong to it by name, through `Account.group`.
/// A name that accounts use without an entry here still works.
public struct AccountKind: Codable, Identifiable, Hashable, Sendable {
    public var id: UUID
    public var name: String
    public var icon = "folder"
    public var color = "blue"
    /// What an account becomes when it moves here. nil leaves it working the way it did.
    public var worksLike: AccountType?

    public init(name: String, icon: String = "folder", color: String = "blue", worksLike: AccountType? = nil) {
        // Two devices that make the same type have to agree on its id.
        id = UUID(seed: "accountkind.\(name)")
        self.name = name; self.icon = icon; self.color = color; self.worksLike = worksLike
    }
}

/// Where an account can be moved to: one of the types iRich comes with, or one the user made.
public enum AccountHome: Hashable, Sendable {
    case type(AccountType), kind(String)
    public var title: String { switch self { case .type(let type): type.title; case .kind(let name): name } }
}

public extension Account {
    var home: AccountHome { group.isEmpty ? .type(type) : .kind(group) }

    /// Has terms that a change of type would leave without a use.
    var hasTerms: Bool { loan != nil || type == .allowance || creditLimit != nil || statementDay != nil }
}

public extension Database {
    /// Every type the user made, in alphabetical order.
    var kinds: [AccountKind] {
        let known = accountKinds ?? [], names = Set(known.map(\.name))
        let others = Set(accounts.map(\.group)).subtracting(names).subtracting([""])
        return (known + others.map { AccountKind(name: $0) }).sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    func kind(_ name: String) -> AccountKind? { name.isEmpty ? nil : accountKinds?.first { $0.name == name } ?? (accounts.contains { $0.group == name } ? AccountKind(name: name) : nil) }

    /// Adds a type or changes one. `old` is the name it had, so its accounts follow when it is renamed.
    mutating func saveKind(_ kind: AccountKind, old: String? = nil) {
        let name = kind.name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !name.isEmpty else { return }
        var list = (accountKinds ?? []).filter { $0.name != name && $0.name != old }
        list.append(AccountKind(name: name, icon: kind.icon, color: kind.color, worksLike: kind.worksLike))
        accountKinds = list
        if let old, !old.isEmpty, old != name { for i in accounts.indices where accounts[i].group == old { accounts[i].group = name } }
    }

    /// Its accounts go back under the type they work like.
    mutating func deleteKind(_ name: String) {
        accountKinds?.removeAll { $0.name == name }
        for i in accounts.indices where accounts[i].group == name { accounts[i].group = "" }
    }

    /// Moves accounts to another type. Balances and records stay as they are.
    /// An account with terms, such as a loan or a card's limit, can move under a type the user made but keeps working the way it did.
    /// Returns the accounts that couldn't move.
    @discardableResult
    mutating func move(_ ids: Set<UUID>, to home: AccountHome) -> [Account] {
        var left: [Account] = []
        for i in accounts.indices where ids.contains(accounts[i].id) {
            let account = accounts[i]
            var type = account.type
            switch home {
            case .type(let new):
                // These two need terms that a move can't give.
                if account.type != new, account.hasTerms || new == .loan || new == .allowance { left.append(account); continue }
                type = new
                accounts[i].group = ""
            case .kind(let name):
                accounts[i].group = name
                if !account.hasTerms, let new = kind(name)?.worksLike, new != .loan, new != .allowance { type = new }
            }
            if accounts[i].icon == account.type.icon { accounts[i].icon = type.icon }
            accounts[i].type = type
        }
        return left
    }

    /// Puts the headings of the account list in this order. Accounts keep their order inside each one.
    mutating func arrangeHeadings(_ order: [String]) {
        let places = Dictionary(order.enumerated().map { ($1, $0) }, uniquingKeysWith: { first, _ in first })
        let sorted = accounts.enumerated().sorted {
            (places[$0.element.heading] ?? .max, $0.element.order, $0.offset) < (places[$1.element.heading] ?? .max, $1.element.order, $1.offset)
        }
        for (n, item) in sorted.enumerated() { accounts[item.offset].order = n }
    }

    /// Puts these accounts in this order, in the places they already take among the others.
    mutating func arrange(_ ids: [UUID]) {
        // Accounts made before sorting can share a number, so every account gets its own first.
        for (n, item) in accounts.enumerated().sorted(by: { ($0.element.order, $0.offset) < ($1.element.order, $1.offset) }).enumerated() { accounts[item.offset].order = n }
        let slots = accounts.filter { ids.contains($0.id) }.map(\.order).sorted()
        for (slot, id) in zip(slots, ids) { if let i = accounts.firstIndex(where: { $0.id == id }) { accounts[i].order = slot } }
    }
}
