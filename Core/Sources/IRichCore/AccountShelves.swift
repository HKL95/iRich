import Foundation

/// A type of account and the accounts in it, in the order they show.
public struct AccountShelf: Identifiable, Hashable, Sendable {
    public var heading: String
    public var ids: [UUID]
    public var id: String { heading }
    public init(heading: String, ids: [UUID]) { self.heading = heading; self.ids = ids }
}

/// The shelves as one list of rows, which is how they are dragged.
public enum ShelfRow: Hashable, Sendable { case type(String), account(UUID) }

public extension Array where Element == AccountShelf {
    var rows: [ShelfRow] { flatMap { [.type($0.heading)] + $0.ids.map(ShelfRow.account) } }

    /// The shelves after the row at `from` is dropped before the row at `to`, both counted in `rows`.
    /// A type keeps its accounts and only changes its place. An account joins the type above where it lands.
    func moving(row from: Int, to: Int) -> [AccountShelf] {
        var list = rows
        guard list.indices.contains(from), (0...list.count).contains(to) else { return self }
        let moved = list.remove(at: from)
        list.insert(moved, at: to > from ? to - 1 : to)
        switch moved {
        case .type:
            return list.compactMap { row in
                if case .type(let name) = row { first { $0.heading == name } } else { nil }
            }
        case .account(let id):
            var shelves = self
            for i in shelves.indices { shelves[i].ids.removeAll { $0 == id } }
            // Above the first type there is nothing to join, so it goes to the top of the first one.
            var heading = first?.heading, place = 0, seen = 0
            for row in list {
                if row == moved { place = seen; break }
                if case .type(let name) = row { heading = name; seen = 0 } else { seen += 1 }
            }
            if let i = shelves.firstIndex(where: { $0.heading == heading }) { shelves[i].ids.insert(id, at: Swift.min(place, shelves[i].ids.count)) }
            return shelves
        }
    }
}

public extension Database {
    /// The open accounts by type, in the user's order. Types of the user's own that hold nothing come last.
    var shelves: [AccountShelf] {
        var shelves: [AccountShelf] = []
        for account in accounts.filter({ !$0.archived }).sorted(by: { $0.order < $1.order }) {
            if let i = shelves.firstIndex(where: { $0.heading == account.heading }) { shelves[i].ids.append(account.id) }
            else { shelves.append(AccountShelf(heading: account.heading, ids: [account.id])) }
        }
        let used = Set(shelves.map(\.heading))
        return shelves + kinds.filter { !used.contains($0.name) }.map { AccountShelf(heading: $0.name, ids: []) }
    }

    /// Saves types and accounts in this order, for one ledger or for all, moving accounts that changed type everywhere. Returns those that couldn't move.
    @discardableResult
    mutating func shelve(_ shelves: [AccountShelf], in ledger: UUID? = nil) -> [Account] {
        // Looked up before anything moves, because a type that only its accounts name is gone once they leave.
        let moves = shelves.map { shelf in
            (ids: Set(shelf.ids.filter { id in account(id).map { $0.heading != shelf.heading } ?? false }),
             home: kind(shelf.heading) == nil ? AccountType.allCases.first { $0.title == shelf.heading }.map(AccountHome.type) ?? .kind(shelf.heading) : .kind(shelf.heading))
        }
        var left: [Account] = []
        for move in moves where !move.ids.isEmpty { left += self.move(move.ids, to: move.home) }
        arrange(shelves.flatMap(\.ids), in: ledger)
        return left
    }
}
